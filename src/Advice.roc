import Forgemark
import Gems
import Item
import Memory
import Next
import Reach
import Skill
import Squares
import Upgrade
import Verdict
import Worn

## Decides what to do with each item, going by everything that's remembered.
Advice := [].{

	## What to do with a checked item in the bag. It isn't settled if it can change once it's known
	## what's worn in the item's place.
	InBag : { item : Item, place : Squares.Place, verdict : Verdict, is_settled : Bool }

	## What to do with everything checked in the bag, apart from what's worn.
	on_bag : Memory, { unsure_of : List(Str), profile : Verdict.Profile } -> List(InBag)
	on_bag = |memory, { unsure_of, profile }| {
		worn = staying_worn(memory, { unsure_of, profile })
		judge_bag(memory, profile).map(
			|{ item, place, verdict: as_gear }| {
				verdict = Forgemark.material(item).map_ok(|material| { ..as_gear, action: Forgemark.advise(material, { worn, level: memory.level }, profile).action }).ok_or(with_place_for(as_gear, item, memory, { unsure_of, profile }))
				is_settled = !(Next.is_unsure(item, unsure_of)) or Verdict.decide(item, 0, profile, { level: memory.level, can_salvage: memory.can_salvage, gear: Worn.beside(memory.worn, item, profile) }).action == verdict.action
				{ item, place, verdict, is_settled }
			},
		)
	}

	## What to do with an item that isn't one of those, next to them.
	on_item : Item, Memory, { unsure_of : List(Str), profile : Verdict.Profile } -> Verdict
	on_item = |item, memory, { unsure_of, profile }| with_place_for(Upgrade.decide(item, known_beside(item, memory, profile), profile), item, memory, { unsure_of, profile })

	on_sale : Item, { price : Try(U64, [Unclear]), gold : Try(U64, [Unclear]) }, Memory, Verdict.Profile -> Verdict
	on_sale = |item, cost, memory, profile| Upgrade.buy(item, cost, known_beside(item, memory, profile), profile)

	## What `Upgrade` has to know about what's remembered. When a checked item is put on, the old one takes
	## its place in the bag and can look the same, so the ones that are worn are left out.
	known_to : Memory, Verdict.Profile -> Upgrade.Known
	known_to = |{ level, orbs, worn, bag, can_salvage, .. }, profile| { worn, found: bag.checked.map(|entry| entry.item).drop_if(|item| Worn.holds(worn, item, profile)), level, can_salvage, orbs }

	## The orb to use next on an item that's worn.
	on_worn : Item, Memory, Verdict.Profile -> Verdict.OrbTip
	on_worn = |item, memory, profile| Upgrade.improve(item, Advice.known_to(memory, profile), profile)

	## Whether to use an orb on an item in the crafting menu.
	on_orb : Upgrade.MenuOrb, Item, Memory, Verdict.Profile -> { action : Verdict.Action, reason : Upgrade.Reason }
	on_orb = |orb, item, memory, profile| Upgrade.craft(orb, item, known_beside(item, memory, profile), profile)

	## Which worn item to use a forgemark material on.
	on_material : Item, Memory, { unsure_of : List(Str), profile : Verdict.Profile } -> Try({ target : Try(Item, [NoneFits]), action : Verdict.Action, reason : Forgemark.Reason }, [NotAMaterial])
	on_material = |item, memory, { unsure_of, profile }|
		Forgemark.material(item).map_ok(
			|material| {
				worn = staying_worn(memory, { unsure_of, profile })
				Forgemark.advise(material, { worn, level: memory.level }, profile)
			},
		)
}

## Says where to use an Artificer's Orb or an uncut gem, if that's what it is.
with_place_for : Verdict, Item, Memory, { unsure_of : List(Str), profile : Verdict.Profile } -> Verdict
with_place_for = |verdict, item, memory, { unsure_of, profile }|
	match Gems.uncut_in(item.name) {
		Ok(uncut) =>
			match Gems.use_on(uncut, { known: memory.skill_levels, level: memory.level, skills: profile.skills }) {
				Ok(Cut(skill)) => { ..verdict, reason: Said("Cut ${Skill.readable(skill)} from it.") }
				Ok(Level({ skill, to })) => { ..verdict, reason: Said("Level ${Skill.readable(skill)} to ${to.to_str()}.") }
				Err(NotSeen) => { ..verdict, reason: Said("Look once with the skills window open, so I can say which skill to level.") }
				Err(NoneBelow) => { ..verdict, action: Keep, reason: Said("None of your build's skills is below level ${uncut.level.to_str()}. Save it for later.") }
			}
		Err(NotUncut) =>
			match Upgrade.without_socket(Advice.known_to(memory, profile), profile).find_first(|gear| !(Next.is_unsure(gear, unsure_of))) {
				Ok(gear) if item.name == "Artificer's Orb" => { ..verdict, reason: Said("You have ${item.stack_size.to_str()}. Use one on ${if (memory.worn.contains(gear)) Worn.your(gear) else gear.name}, for a rune.") }
				_ => verdict
			}
	}

judge_bag : Memory, Verdict.Profile -> List({ item : Item, place : Squares.Place, verdict : Verdict })
judge_bag = |memory, profile| {
	found = memory.bag.checked.drop_if(|{ item, .. }| Worn.holds(memory.worn, item, profile))
	List.map2(found, Upgrade.judge(Advice.known_to(memory, profile), profile), |{ item, place, .. }, verdict| { item, place, verdict })
}

## What's worn and can be relied on to stay, without what's outlined or has something better in the bag.
staying_worn : Memory, { unsure_of : List(Str), profile : Verdict.Profile } -> List(Item)
staying_worn = |memory, { unsure_of, profile }| Upgrade.staying(Advice.known_to(memory, profile), profile).drop_if(|item| Next.is_unsure(item, unsure_of))

## The same for judging one item, leaving out that item itself, which can be a checked one.
known_beside : Item, Memory, Verdict.Profile -> Upgrade.Known
known_beside = |item, memory, profile| {
	known = Advice.known_to(memory, profile)
	{ ..known, found: known.found.drop_if(|other| Worn.holds([item], other, profile)) }
}

test_profile : Verdict.Profile
test_profile = {
	slots: [{ class: "Wands", needs_energy_shield: False }, { class: "Belts", needs_energy_shield: False }],
	granted_skills: [],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "#% increased Mana Regeneration Rate", weight: 1 }, { stat: "#% increased Mana Recovery from Flasks", weight: 0.1 }],
	skills: [],
	plan: Reach.no_plan,
	play: { sources: [], stages: [] },
}

## What's remembered after these were worn and checked, along with some orbs.
remember : { worn : List(Str), in_bag : List(Str) } -> Memory
remember = |{ worn, in_bag }| {
	before = Memory.from_saved("")
	checked = in_bag.keep_oks(Item.parse).map_with_index(|item, column| { item, place: { column, row: 0, columns: 1, rows: 1 }, picture: [], lookalikes: 1 })
	{ ..before, level: 20, orbs: { ..Verdict.no_orbs, transmutation: 1 }, worn: worn.keep_oks(Item.parse), bag: { ..before.bag, checked } }
}

worn_belt = "Item Class: Belts\nRarity: Magic\nThing\n--------\n40% increased Mana Recovery from Flasks"

plain_belt = "Item Class: Belts\nRarity: Normal\nLinen Belt\n--------\n31% increased Mana Recovery from Flasks"

blue_wand = "Item Class: Wands\nRarity: Magic\nBone Wand\n--------\n20% increased Mana Regeneration Rate"

plain_bow = "Item Class: Bows\nRarity: Normal\nCrude Bow"

wand_with : U64 -> Str
wand_with = |regeneration| "Item Class: Wands\nRarity: Rare\nDoom Song ${regeneration.to_str()}\nBone Wand\n--------\n${regeneration.to_str()}% increased Mana Regeneration Rate"

forgemark_material = "Item Class: Stackable Currency\nRarity: Currency\nCrimson Copper\n--------\nMaximum Item Level: 35\nApply an Upgrading Forgemark to a modifier of your choice\non a Weapon or Quiver, allowing you to upgrade the tier of\nthe modifier at the Reforging Bench"

# Nothing this build could wear in its place changes what to do with the bow.
expect {
	memory = remember({ worn: [worn_belt], in_bag: [plain_belt, plain_bow] })
	settled = |unsure_of| Advice.on_bag(memory, { unsure_of, profile: test_profile }).map(|{ is_settled, .. }| is_settled)
	[settled([]), settled(["weapon", "belt"])] == [[True, True], [False, True]]
}

# An item that's read again doesn't compete with itself for the only orb.
expect {
	on_belt = |in_bag| Item.parse(plain_belt).map_ok(|item| Advice.on_item(item, remember({ worn: [worn_belt], in_bag }), { unsure_of: [], profile: test_profile }).action)
	[[], [plain_belt]].map(on_belt) == [Ok(Upgrade), Ok(Upgrade)]
}

# A forgemark isn't for a wand that may be gone, or is about to be.
expect {
	target = |in_bag, unsure_of| {
		advice = Item.parse(forgemark_material).map_ok(|item| Advice.on_material(item, remember({ worn: [wand_with(20)], in_bag }), { unsure_of, profile: test_profile }))
		match advice {
			Ok(Ok({ target: Ok(item), .. })) => item.name
			_ => ""
		}
	}
	[target([wand_with(10)], []), target([wand_with(30)], []), target([], ["weapon"])] == ["Doom Song 20", "", ""]
}

# An Artificer's Orb says what to use it on, unless that may have changed.
expect {
	orb = "Stackable Currency\nRarity: Currency\nArtificer's Orb\n--------\nStack Size: 2/20"
	wand = "${wand_with(20)}\n10% increased Mana Recovery from Flasks"
	on_orb_with = |unsure_of| Item.parse("Item Class: ${orb}").map_ok(|item| Advice.on_item(item, remember({ worn: [wand], in_bag: [] }), { unsure_of, profile: test_profile }).reason)
	[[], ["weapon"]].map(on_orb_with) == [Ok(Said("You have 2. Use one on your wand, for a rune.")), Ok(Stack({ name: "Artificer's Orb", count: 2 }))]
}

# The card and the menu both leave the only orb to what needs it more. A belt that's put on takes the
# old one's place in the bag, where it isn't something to use an orb on.
expect {
	orbs = { ..Verdict.no_orbs, augmentation: 1 }
	memory = { ..remember({ worn: [worn_belt, blue_wand], in_bag: [worn_belt, plain_bow] }), orbs }
	on_both = |text| Item.parse(text).map_ok(|item| (Advice.on_worn(item, memory, test_profile).map_ok(|tip| tip.orb), Advice.on_orb(Counted(Augmentation), item, memory, test_profile).action))
	[worn_belt, blue_wand].map(on_both) == [Ok((Err(NoOrb), SaveIt)), Ok((Ok(Augmentation), UseIt))] and Advice.on_bag(memory, { unsure_of: [], profile: test_profile }).map(|{ item, verdict, .. }| (item.name, verdict.action)) == [("Crude Bow", Sell)]
}

# An uncut gem says which skill to level, once the skills window has been seen.
expect {
	gem = Item.parse("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 3)")
	profile = { ..test_profile, skills: [{ name: "BoneCage", note: "", from_level: 1, is_cut: True }] }
	advice_with = |skill_levels| gem.map_ok(|item| Advice.on_item(item, { ..remember({ worn: [], in_bag: [] }), skill_levels }, { unsure_of: [], profile })).map_ok(|{ action, reason, .. }| (action, reason))
	[[], [{ name: "BONE CAGE", level: 2, is_raised: False }], [{ name: "BONE CAGE", level: 3, is_raised: False }]].map(advice_with) == [
		Ok((Use, Said("Look once with the skills window open, so I can say which skill to level."))),
		Ok((Use, Said("Level Bone Cage to 3."))),
		Ok((Keep, Said("None of your build's skills is below level 3. Save it for later."))),
	]
}
