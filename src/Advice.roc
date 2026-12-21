import Fixture
import Forgemark
import Gems
import Item
import Kind
import Memory
import Next
import Play
import Resistances
import Runes
import Squares
import Support
import Upgrade
import Verdict
import Worn

## Decides what to do with each item, going by everything that's remembered.
Advice :: [].{

	## What to do with a checked item in the bag. It isn't settled if it can change once it's known
	## what's worn in the item's place. An item that's carried over may be another by now.
	InBag : {
		item : Item,
		place : Squares.Place,
		verdict : Verdict,
		is_settled : Bool,
		is_carried_over : Bool,
	}

	## What to do with everything checked in the bag, apart from what's worn.
	on_bag : Memory, { unsure_of : List(Kind.Slot), profile : Verdict.Profile } -> List(InBag)
	on_bag = |memory, { unsure_of, profile }| {
		worn = staying_worn(memory, { unsure_of, profile })
		judge_bag(memory, profile).map(
			|{ item, place, is_carried_over, verdict: as_gear }| {
				as_material = |material| {
					advice = Forgemark.advise(material, { worn, level: memory.level, profile })
					{ ..as_gear, action: advice.action }
				}
				verdict =
					Forgemark.material(item).map_ok(as_material)
						?? with_place_for(as_gear, { item, memory, unsure_of, profile })
				player = {
					level: memory.level,
					can_salvage: memory.can_salvage,
					gear: Worn.beside(memory.worn, { item, profile }),
				}
				stays_beside = |worn_score| {
					beside = Verdict.decide(item, { worn_score, profile, player })
					beside.action == verdict.action
				}
				is_settled =
					!Next.is_unsure(item, unsure_of)
						or (stays_beside(0) and stays_beside(unbeatable_score))
				{ item, place, verdict, is_settled, is_carried_over }
			},
		)
	}

	## What to do with an item that isn't one of those, next to them.
	on_item : Item, Memory, { unsure_of : List(Kind.Slot), profile : Verdict.Profile } -> Verdict
	on_item = |item, memory, { unsure_of, profile }|
		with_place_for(
			Upgrade.decide(item, known_beside(item, Advice.known_to(memory, profile))),
			{ item, memory, unsure_of, profile },
		)

	## Judges an item a seller has, at its price, next to what's worn and the gold there is.
	on_sale :
		Item,
		Memory,
		{
			price : Try(U64, [Unclear]),
			gold : Try(U64, [Unclear]),
			profile : Verdict.Profile,
		} -> Verdict
	on_sale = |item, memory, { price, gold, profile }|
		Upgrade.buy(item, known_beside(item, Advice.known_to(memory, profile)), { price, gold })

	## The orb to use next on an item that's worn.
	on_worn : Item, { memory : Memory, profile : Verdict.Profile } -> Verdict.OrbTip
	on_worn = |item, { memory, profile }| Upgrade.improve(item, Advice.known_to(memory, profile))

	## The rune for the socket of an item that's worn, unless it's about to be replaced.
	rune_for_worn :
		Item, { memory : Memory, profile : Verdict.Profile } -> Try(Runes.Tip, Runes.NoTip)
	rune_for_worn = |item, { memory, profile }| {
		staying = Upgrade.staying(Advice.known_to(memory, profile))
		if Worn.holds(staying, { item, profile }) {
			Advice.rune_for(item, { memory, profile })
		} else {
			Err(NoneFits)
		}
	}

	## The rune for the socket of an item that's worn or to be worn.
	rune_for :
		Item, { memory : Memory, profile : Verdict.Profile } -> Try(Runes.Tip, Runes.NoTip)
	rune_for = |item, { memory, profile }| {
		{ worn, level, .. } = memory
		resistances = Resistances.current(memory.resistances, memory.now())
		Runes.tip_for(item, { worn, level, resistances, profile })
	}

	## Whether to take a rune from a reward. It's for a socket that can be open now, or else for the
	## gear that the next Artificer's Orb goes on.
	on_rune_offer :
		Item,
		Memory,
		{ unsure_of : List(Kind.Slot), profile : Verdict.Profile } -> Try(
			{ choice : Runes.Choice, needs_socket : Bool },
			[NotCompared],
		)
	on_rune_offer = |rune, memory, { unsure_of, profile }| {
		resistances = Resistances.current(memory.resistances, memory.now())
		choose_for = |gear|
			Runes.choose(rune, { gear, level: memory.level, resistances, profile })
		match choose_for(staying_worn(memory, { unsure_of, profile })) {
			Ok(choice) => Ok({ choice, needs_socket: False })
			Err(NotCompared) => {
				without_socket = Upgrade.without_socket(Advice.known_to(memory, profile))
				next = without_socket.find_first(|gear| !Next.is_unsure(gear, unsure_of)) ? |_|
					NotCompared
				choice = choose_for([{ ..next, socket: Empty }])?
				Ok({ choice, needs_socket: True })
			}
		}
	}

	## Whether to use an orb on an item in the crafting menu.
	on_orb :
		Item,
		{ orb : Upgrade.MenuOrb, memory : Memory, profile : Verdict.Profile } -> {
			action : Verdict.Action,
			reason : Upgrade.Reason,
		}
	on_orb = |item, { orb, memory, profile }|
		Upgrade.craft(item, { orb, known: known_beside(item, Advice.known_to(memory, profile)) })

	## What `Upgrade` has to know about what's remembered. When a checked item is put on, the old
	## one takes its place in the bag and can look the same, so the ones that are worn are left out.
	## What resistances are worth goes by what the character resists now.
	known_to : Memory, Verdict.Profile -> Upgrade.Known
	known_to = |memory, wanted| {
		{ level, orbs, refused, worn, bag, can_salvage, .. } = memory
		profile = { ..wanted, resisted: memory.resisted() }
		found = bag.checked
			.map(|entry| entry.item)
			.drop_if(|item| Worn.holds(worn, { item, profile }))
		{ worn, found, level, can_salvage, orbs, refused, profile }
	}

	## Which skill to spend an uncut gem on. There are only offers where it's spent.
	on_uncut :
		Gems.Uncut,
		Memory,
		{ offers : List(Gems.Offer), profile : Verdict.Profile } -> Try(
			Gems.Use,
			[NotSeen, NoneBelow],
		)
	on_uncut = |uncut, memory, { offers, profile }| {
		{ skill_levels: known, level, worn, .. } = memory
		{ skills, level_order, .. } = profile
		from_gear = Gems.levels_from_gear(worn)
		play = Play.at(profile.play, memory.character())
		Gems.use_on(
			uncut,
			{ known, offers, from_gear, level, skills, level_order, play },
		)
	}

	## Which support to make from an uncut support gem, or which skill a support goes in. A build
	## that lists no supports says nothing about them.
	on_support :
		Item,
		Memory,
		Verdict.Profile -> Try(
			{ action : Verdict.Action, reason : Verdict.Reason },
			[NotASupport, NonePlanned],
		)
	on_support = |item, memory, profile| {
		about = Advice.about_supports(memory, profile)
		uncut = Gems.uncut_support_in(item.name)
		if uncut.is_err() and item.class != SupportGems {
			return Err(NotASupport)
		}
		if about.supports.all(|{ wanted, .. }| wanted.is_empty()) {
			return Err(NonePlanned)
		}
		match uncut {
			Ok(gem_level) =>
				match Support.make(gem_level, about) {
					Ok(making) => Ok({ action: Use, reason: MakeSupport(making) })
					Err(why) => Ok({ action: Keep, reason: NoSupportToMake(why) })
				}
			Err(NotUncut) =>
				match Support.place(item.name, about) {
					Ok(placing) => Ok({ action: Use, reason: PutSupport(placing) })
					Err(why) => {
						action = if (why == Replaced or why == NotInBuild) Stash else Keep
						Ok({ action, reason: NoPlaceForSupport(why) })
					}
				}
		}
	}

	## What a choice between supports goes by. The skills to use at the character's level come
	## first, as they do for an uncut skill gem.
	about_supports : Memory, Verdict.Profile -> Support.About
	about_supports = |memory, profile| {
		{ skill_levels: known, level, support_room, .. } = memory
		{ skills, supports, play, .. } = profile
		used_now = Play.at(play, memory.character()).map_ok(Play.used_against) ?? []
		{
			supports: Support.in_order(supports, used_now),
			is_had: |skill| Gems.is_had(skill, { known, level, skills }),
			level,
			room: Support.room_in(support_room),
		}
	}

	## Which worn item to use a forgemark material on.
	on_material :
		Item,
		Memory,
		{ unsure_of : List(Kind.Slot), profile : Verdict.Profile } -> Try(
			{ target : Try(Item, [NoneFits]), action : Verdict.Action, reason : Forgemark.Reason },
			[NotAMaterial],
		)
	on_material = |item, memory, { unsure_of, profile }|
		Forgemark.material(item).map_ok(
			|material| {
				worn = staying_worn(memory, { unsure_of, profile })
				Forgemark.advise(material, { worn, level: memory.level, profile })
			},
		)
}

## Far more than any item scores.
unbeatable_score : Dec
unbeatable_score = 1000000

judge_bag :
	Memory,
	Verdict.Profile -> List(
		{ item : Item, place : Squares.Place, verdict : Verdict, is_carried_over : Bool },
	)
judge_bag = |memory, profile| {
	found = memory.bag.checked.drop_if(|{ item, .. }| Worn.holds(memory.worn, { item, profile }))
	found.map2(
		Upgrade.judge(Advice.known_to(memory, profile)),
		|{ item, place, is_carried_over, .. }, verdict|
			{ item, place, verdict, is_carried_over },
	)
}

## Says where to use an Artificer's Orb, a Jeweller's Orb, a gem, an Orb of Alchemy or a quality
## material, if that's what it is.
with_place_for :
	Verdict,
	{
		item : Item,
		memory : Memory,
		unsure_of : List(Kind.Slot),
		profile : Verdict.Profile,
	} -> Verdict
with_place_for = |verdict, { item, memory, unsure_of, profile }| {
	match (Advice.on_support(item, memory, profile), Gems.uncut_in(item.name)) {
		(Ok({ action, reason }), _) => { ..verdict, action, reason }
		(_, Ok(uncut)) =>
			match Advice.on_uncut(uncut, memory, { offers: [], profile }) {
				Ok(Cut(skill)) => { ..verdict, reason: CutSkill(skill) }
				Ok(Level(levelled)) => { ..verdict, reason: LevelSkill(levelled) }
				Err(NotSeen) => { ..verdict, reason: SeeSkills }
				Err(NoneBelow) => { ..verdict, action: Keep, reason: NoneBelow(uncut.level) }
			}
		_ => with_gear_for(verdict, { item, memory, unsure_of, profile })
	}
}

## Says which gear or skill an orb or a material is for.
with_gear_for :
	Verdict,
	{
		item : Item,
		memory : Memory,
		unsure_of : List(Kind.Slot),
		profile : Verdict.Profile,
	} -> Verdict
with_gear_for = |verdict, { item, memory, unsure_of, profile }| {
	{ skill_levels: known, level, worn, .. } = memory
	{ support_order, skills, .. } = profile
	count = item.stack_size
	is_unsure = |gear| Next.is_unsure(gear, unsure_of)
	about = Advice.known_to(memory, profile)
	without_socket = Upgrade.without_socket(about).drop_if(is_unsure)
	skill_row = Gems.socket_on(item.name, { support_order, known, level, skills })
	match (Verdict.material_named(item.name), without_socket.first(), skill_row) {
		(Ok(material), _, _) => {
			use = Upgrade.material_use(material, about, { is_unsure: is_unsure })
			{ ..verdict, reason: MaterialFor({ count, material, use }) }
		}
		(_, Ok(gear), _) if item.name == "Artificer's Orb" => {
			..verdict,
			reason: ArtificerFor({ count, gear, is_worn: worn.contains(gear) }),
		}
		(_, _, Ok({ skill, next, sockets })) => {
			..verdict,
			reason: JewellerFor({ count, skill, next, sockets }),
		}
		_ => verdict
	}
}

## What's known for judging one item, without that item itself, which can be a checked one.
known_beside : Item, Upgrade.Known -> Upgrade.Known
known_beside = |item, known| {
	is_the_item = |other| Worn.holds([item], { item: other, profile: known.profile })
	{ ..known, found: known.found.drop_if(is_the_item) }
}

## What's worn and can be relied on to stay, without what's outlined or has something better in the
## bag.
staying_worn : Memory, { unsure_of : List(Kind.Slot), profile : Verdict.Profile } -> List(Item)
staying_worn = |memory, { unsure_of, profile }|
	Upgrade.staying(Advice.known_to(memory, profile))
		.drop_if(|item| Next.is_unsure(item, unsure_of))

## What's remembered after these were worn and checked, along with some orbs.
remember : { worn : List(Str), in_bag : List(Str) } -> Memory
remember = |{ worn, in_bag }| {
	before = Memory.fresh
	checked = in_bag.map(Fixture.item).map_with_index(
		|item, column| {
			item,
			place: { column, row: 0, columns: 1, rows: 1 },
			picture: [],
			is_carried_over: False,
		},
	)
	{
		..before,
		level: Ok(20),
		orbs: { ..Verdict.no_orbs, transmutation: 1 },
		worn: worn.map(Fixture.item),
		bag: { ..before.bag, checked },
	}
}

plain_belt : Str
plain_belt =
	\\Item Class: Belts
	\\Rarity: Normal
	\\Linen Belt
	\\--------
	\\31% increased Mana Recovery from Flasks

plain_bow : Str
plain_bow = "Item Class: Bows\nRarity: Normal\nCrude Bow"

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: [
		{ class: Wands, needs_energy_shield: False },
		{ class: Belts, needs_energy_shield: False },
	],
	weights: [
		{ stat: "#% increased Mana Regeneration Rate", weight: 1 },
		{ stat: "#% increased Mana Recovery from Flasks", weight: 0.1 },
	],
}

# Nothing this build could wear in its place changes what to do with the bow.
expect {
	memory = remember({ worn: [Fixture.copied_belt], in_bag: [plain_belt, plain_bow] })
	settled = |unsure_of|
		Advice.on_bag(memory, { unsure_of, profile: test_profile })
			.map(|{ is_settled, .. }| is_settled)
	[settled([]), settled([Weapon, Belt])] == [[True, True], [False, True]]
}

# What's better than nothing can still be beaten by what's worn there.
expect {
	memory = remember({ worn: [], in_bag: [plain_belt] })
	on_belt = |unsure_of|
		Advice.on_bag(memory, { unsure_of, profile: test_profile })
			.map(|{ verdict, is_settled, .. }| (verdict.action, is_settled))
	[on_belt([]), on_belt([Belt])] == [[(Wear, True)], [(Wear, False)]]
}

# An item that's read again doesn't compete with itself for the only orb.
expect {
	on_belt = |in_bag| {
		memory = remember({ worn: [Fixture.copied_belt], in_bag })
		belt = Item.parse(plain_belt)?
		Ok(Advice.on_item(belt, memory, { unsure_of: [], profile: test_profile }).action)
	}
	[[], [plain_belt]].map(on_belt) == [Ok(Upgrade), Ok(Upgrade)]
}

forgemark_material : Str
forgemark_material =
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Crimson Copper
	\\--------
	\\Maximum Item Level: 35
	\\Apply an Upgrading Forgemark to a modifier of your choice
	\\on a Weapon or Quiver, allowing you to upgrade the tier of
	\\the modifier at the Reforging Bench

wand_with : U64 -> Str
wand_with = |regeneration|
	\\Item Class: Wands
	\\Rarity: Rare
	\\Doom Song ${regeneration.to_str()}
	\\Bone Wand
	\\--------
	\\${regeneration.to_str()}% increased Mana Regeneration Rate

# A forgemark isn't for a wand that may be gone, or is about to be.
expect {
	target = |in_bag, unsure_of| {
		advice = Item.parse(forgemark_material).map_ok(
			|item| Advice.on_material(
				item,
				remember({ worn: [wand_with(20)], in_bag }),
				{ unsure_of, profile: test_profile },
			),
		)
		match advice {
			Ok(Ok({ target: Ok(item), .. })) => item.name
			_ => ""
		}
	}
	[target([wand_with(10)], []), target([wand_with(30)], []), target([], [Weapon])] == [
		"Doom Song 20",
		"",
		"",
	]
}

# An Artificer's Orb says what to use it on, unless that may have changed.
expect {
	orb = "Stackable Currency\nRarity: Currency\nArtificer's Orb\n--------\nStack Size: 2/20"
	wand = "${wand_with(20)}\n10% increased Mana Recovery from Flasks"
	on_orb_with = |unsure_of| {
		memory = remember({ worn: [wand], in_bag: [] })
		item = Item.parse("Item Class: ${orb}")?
		Ok(Advice.on_item(item, memory, { unsure_of, profile: test_profile }).reason)
	}
	[[], [Weapon]].map(on_orb_with) == [
		Item.parse(wand).map_ok(|gear| ArtificerFor({ count: 2, gear, is_worn: True })),
		Ok(Stack({ name: "Artificer's Orb", count: 2 })),
	]
}

# An Orb of Alchemy does too.
expect {
	orb = "Stackable Currency\nRarity: Currency\nOrb of Alchemy\n--------\nStack Size: 2/20"
	wand = "Item Class: Wands\nRarity: Normal\nWhite Wand\n--------\nRequires: Level 18"
	on_orb_with = |unsure_of| {
		memory = remember({ worn: [wand], in_bag: [] })
		item = Item.parse("Item Class: ${orb}")?
		Ok(Advice.on_item(item, memory, { unsure_of, profile: test_profile }).reason)
	}
	reason = |use| MaterialFor({ count: 2, material: Alchemy, use })
	[[], [Weapon]].map(on_orb_with) == [
		Item.parse(wand).map_ok(|gear| reason(UseOn({ gear, is_worn: True }))),
		Ok(reason(NoneGoodEnough)),
	]
}

# A rune from a reward is for an open socket first, and else for the next one to add. Gear that may
# have changed doesn't count.
expect {
	weights = [
		{ stat: "#% increased Mana Regeneration Rate", weight: 1 },
		{ stat: "#% increased Mana Recovery from Flasks", weight: 1 },
		{ stat: "#% increased Spell Damage", weight: 1 },
	]
	wand = |sockets| "${wand_with(20)}\n10% increased Mana Recovery from Flasks${sockets}"
	offer = |worn, unsure_of| {
		rune =
			\\Item Class: Stackable Currency
			\\Rarity: Currency
			\\Lesser Iron Rune
			\\--------
			\\Wand or Staff: 25% increased Spell Damage
		profile = { ..test_profile, weights }
		memory = remember({ worn: [worn], in_bag: [] })
		Advice.on_rune_offer(Fixture.item(rune), memory, { unsure_of, profile })
			.map_ok(|{ needs_socket, .. }| needs_socket)
	}
	with_socket = wand("").replace_first("--------\n", "--------\nSockets: S\n")
	[
		offer(with_socket, []),
		offer(wand(""), []),
		offer(with_socket, [Weapon]),
		offer(wand(""), [Weapon]),
		offer(plain_belt, []),
	] == [Ok(False), Ok(True), Err(NotCompared), Err(NotCompared), Err(NotCompared)]
}

blue_wand : Str
blue_wand =
	\\Item Class: Wands
	\\Rarity: Magic
	\\Bone Wand
	\\--------
	\\20% increased Mana Regeneration Rate

# The card and the menu both leave the only orb to what needs it more. A belt that's put on takes
# the old one's place in the bag, where it isn't something to use an orb on.
expect {
	orbs = { ..Verdict.no_orbs, augmentation: 1 }
	memory = {
		..remember({
			worn: [Fixture.copied_belt, blue_wand],
			in_bag: [Fixture.copied_belt, plain_bow],
		}),
		orbs,
	}
	on_both = |text| {
		item = Item.parse(text)?
		tip = Advice.on_worn(item, { memory, profile: test_profile })
		orb = Counted(Augmentation)
		crafting = Advice.on_orb(item, { orb, memory, profile: test_profile })
		Ok((tip.map_ok(|{ orb: tipped, .. }| tipped), crafting.action))
	}
	[Fixture.copied_belt, blue_wand].map(on_both) == [
		Ok((Err(NoOrb), SaveIt)),
		Ok((Ok(Augmentation), UseIt)),
	]
}
expect {
	orbs = { ..Verdict.no_orbs, augmentation: 1 }
	memory = {
		..remember({
			worn: [Fixture.copied_belt, blue_wand],
			in_bag: [Fixture.copied_belt, plain_bow],
		}),
		orbs,
	}
	advice = Advice.on_bag(memory, { unsure_of: [], profile: test_profile })
	advice.map(|{ item, verdict, .. }| (item.name, verdict.action)) == [("Crude Bow", Sell)]
}

# An uncut gem says which skill to level, once the skills window has been seen.
expect {
	gem = Item.parse("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 3)")
	profile = {
		..test_profile,
		skills: [{ name: "BoneCage", note: Err(NoNote), from_level: 1, is_cut: True }],
	}
	advice_with = |skill_levels| {
		memory = { ..remember({ worn: [], in_bag: [] }), skill_levels }
		{ action, reason, .. } = Advice.on_item(gem?, memory, { unsure_of: [], profile })
		Ok((action, reason))
	}
	now = Memory.fresh.now()
	seen_at = |level| [{ name: "BONE CAGE", level, is_raised: False, seen_at: now }]
	[[], seen_at(2), seen_at(3)].map(advice_with) == [
		Ok((Use, SeeSkills)),
		Ok((Use, LevelSkill({ skill: "BoneCage", to: 3, why: NextInBuild }))),
		Ok((Keep, NoneBelow(3))),
	]
}

uncut_support : Str
uncut_support = "Item Class: Uncut Gems\nRarity: Currency\nUncut Support Gem (level 1)"

# The support to make is for the skill to use now, though another comes first in the file.
expect {
	bonestorm = { skill: "Bonestorm", how: Err(Unsaid) }
	stage = {
		needs: [Level(1)],
		rule: Err(Unsaid),
		against: [{ what: "Bosses", seen_as: Err(Unsaid), use: [bonestorm] }],
		others: [],
	}
	made_for = |stages| {
		profile = { ..Fixture.supported_profile, play: { sources: [], stages } }
		memory = remember({ worn: [], in_bag: [] })
		match Advice.on_item(Fixture.item(uncut_support), memory, { unsure_of: [], profile }) {
			{ reason: MakeSupport({ support, skill, .. }), .. } => (support, skill)
			_ => ("", "")
		}
	}
	[made_for([]), made_for([stage])] == [("Tempo I", "BoneCage"), ("Brutality I", "Bonestorm")]
}

# A build that lists no supports says nothing more about an uncut gem or a support than what it is.
expect {
	made_support = "Item Class: Support Gems\nRarity: Gem\nBurgeon I"
	{ supports: planned, .. } = Fixture.supported_profile
	advice_with = |supports| {
		profile = { ..Fixture.supported_profile, supports }
		memory = remember({ worn: [], in_bag: [] })
		[uncut_support, made_support].map(
			|text| {
				item = Fixture.item(text)
				{ action, reason, .. } = Advice.on_item(item, memory, { unsure_of: [], profile })
				(action, reason)
			},
		)
	}
	plain = [(Use, UncutSupport), (Keep, UnknownKind)]
	without_any = planned.map(|entry| { ..entry, wanted: [] })
	[advice_with([]), advice_with(without_any)] == [plain, plain]
}

# What a resistance is worth goes by how much there is, both for an item that's pointed at and for
# one in the bag.
expect {
	ring = |name, stats| "Item Class: Rings\nRarity: Magic\n${name}\n--------\n${stats}"
	cold_ring = ring("Cold Ring", "+27% to Cold Resistance")
	profile = {
		..Fixture.profile,
		slots: [{ class: Rings, needs_energy_shield: False }],
		weights: ["Fire", "Cold"].map(
			|damage| { stat: "+#% to ${damage} Resistance", weight: 1 },
		),
	}
	memory = remember({
		worn: [
			ring("Fire Ring", "+25% to Fire Resistance"),
			ring("Better Cold Ring", "+40% to Cold Resistance"),
		],
		in_bag: [cold_ring],
	})
	on_item = Advice.on_item(Fixture.item(cold_ring), memory, { unsure_of: [], profile })
	in_bag = Advice.on_bag(memory, { unsure_of: [], profile }).map(|{ verdict, .. }| verdict)
	[on_item].concat(in_bag).map(|{ action, .. }| action) == [Disenchant, Disenchant]
}
