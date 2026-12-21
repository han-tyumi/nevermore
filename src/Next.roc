import Age
import Fixture
import Item
import Kind
import Level
import Owned
import Reach
import Ready
import Resistances
import Resisted
import Runes
import Stash
import Support
import Upgrade
import Verdict

## What to do next, going by everything that's known.
Next :: [].{

	## The checked items are the ones in the bag. What was seen in the stash tells how old the
	## counts of the orbs are, even if there are none, and what's known about the runes. The gems in
	## the stash come best first. Some items are known not to be for the build without checking
	## them. The level a seller's gear was last seen at says whether a seller may have something
	## new.
	Known : {
		worn : List(Item),
		unsure_of : List(Kind.Slot),
		checked : List({ item : Item, verdict : Verdict, is_in_sight : Bool }),
		has_unchecked : Bool,
		some_not_for_build : Bool,
		level : Level.Known,
		area : Try(Ready.Area, [Unsure]),
		resistances : Resistances.Current,
		orbs : Verdict.Orbs,
		refused : Upgrade.Refused,
		in_stash : Owned.InStash,
		orbs_in_sight : List(Verdict.Orb),
		stashed_runes : List({ rune : Item, is_in_sight : Bool }),
		stashed_gems : List({ gem : Item, reason : Verdict.Reason, age : Age.Known }),
		materials : List({ material : Verdict.Material, is_in_sight : Bool }),
		seller_seen_at : Try(U64, [NeverSeen]),
		now : Age.Moment,
	}

	## Where the item to use an orb on is: it's worn, or it's in the bag, where it can be out of
	## sight.
	ItemPlace : [Worn, InSight, InBag]

	## Where a rune or gem to use is: in sight, in the bag, or in the stash, where it was seen a
	## while ago.
	KeptPlace : [InSight, InBag, InStash(Age.Known)]

	## What could make the character less likely to die again in an area: reaching the level it
	## needs, raising the lowest resistance or looking at it first, and worn gear with nothing that
	## keeps them alive, or without the energy shield the build wants on it.
	DeathFix : [
		ReachLevel(U64),
		RaiseResistance(
			{
				damages : List(Resisted.Damage),
				percent : I64,
				target : I64,
				age : Age.Known,
			},
		),
		AddDefence(List(Item)),
		AddEnergyShield(List(Item)),
		SeeResistances(Resistances.WhyLook),
	]

	## Something to do next, for [Cards.status] to word. The orbs and runes come with how old what's
	## known about them is, and the sellers with the level one was last seen at.
	Step : [
		PointAtGear(List(Kind.Slot)),
		Wear(
			List({ item : Item, level_to_check : Try(U64, [LevelIsFine]) }),
		),
		CheckBag({ some_are_outlined : Bool }),
		UseOrb(
			{
				orb : Verdict.Orb,
				item : Item,
				item_place : ItemPlace,
				last_count : U64,
				count_age : Age.Known,
				is_in_sight : Bool,
			},
		),
		UseRune(
			{
				rune : Item,
				item : Item,
				stat : Str,
				rune_place : KeptPlace,
				basis : Runes.Basis,
			},
		),
		UseMaterial(
			{
				material : Verdict.Material,
				gear : Item,
				is_worn : Bool,
				is_in_sight : Bool,
			},
		),
		UseGem({ gem : Item, reason : Verdict.Reason, gem_place : KeptPlace }),
		LevelUp({ level : U64, area : Ready.Area, level_to_reach : U64 }),
		Died({ area : Ready.Area, fixes : List(DeathFix) }),
		CountOrbs(Age.Known),
		SeeRunes(Age.Known),
		LookAtSellers({ last_seen_at : Try(U64, [NeverSeen]) }),
	]

	## The most useful steps, with the best first. Dying again and again comes first, because it's
	## what's most in the way. A gem comes right after the gear, because it makes a skill stronger
	## at once and only waits in the bag. Each of the others relies on the ones before it: what's
	## worn decides what's better, and orbs are wasted on gear that's about to be replaced. What
	## sellers have comes last, after everything about what the character already owns.
	steps : Known, Verdict.Profile -> List(Step)
	steps = |known, profile| {
		died = after_deaths(known, profile)
		better = better_items(known)
		kept = Upgrade.staying(for_orbs(known, profile)).drop_if(
			|item| Next.is_unsure(item, known.unsure_of),
		)

		# Someone whose stash has shown the one tab can be expected to have the other.
		best_rune = Verdict.best_rune(
			Runes.lowest_first(Stash.runes, known.resistances),
			{ worn: kept, level: known.level, profile },
		)
		stashed_rune = Verdict.best_rune(
			Runes.lowest_first(known.stashed_runes.map(|{ rune, .. }| rune), known.resistances),
			{ worn: kept, level: known.level, profile },
		)
		runes_age = Owned.runes_age(known.in_stash, known.now)
		can_see_runes =
			match runes_age {
				NeverRead => known.in_stash.is_counted and best_rune.is_ok()
				Old(_) => best_rune.is_ok() and stashed_rune.is_err()
				Fresh | Aged(_) => False
			}
		gear = if (known.unsure_of.is_empty()) [] else [PointAtGear(known.unsure_of)]
		level_to_check = |item|
			if known.level.is_err() and item.level_needed > 0 {
				Ok(item.level_needed)
			} else {
				Err(LevelIsFine)
			}
		to_wear = better.map(
			|item| { item, level_to_check: level_to_check(item) },
		)
		wear = if (better.is_empty()) [] else [Wear(to_wear)]
		is_outlined = known.some_not_for_build or !known.checked.is_empty()
		bag = if (known.has_unchecked) [CheckBag({ some_are_outlined: is_outlined })] else []
		would_use_orbs = !orb_uses({ ..known, orbs: a_few }, profile).is_empty()
		orbs_age = if known.in_stash.is_counted {
			Owned.count_age(known.in_stash, { orbs: Verdict.every_orb, now: known.now })
		} else {
			NeverRead
		}
		can_count_orbs =
			known.orbs == Verdict.no_orbs and Age.needs_look(orbs_age) and would_use_orbs
		died
			.concat(gear)
			.concat(wear)
			.concat(gem_to_use(known))
			.concat(bag)
			.concat(improvement(known, { kept, profile }))
			.concat(if (died.is_empty()) levelling(known) else [])
			.concat(if (can_count_orbs) [CountOrbs(orbs_age)] else [])
			.concat(if (can_see_runes) [SeeRunes(runes_age)] else [])
			.concat(sellers(known))
			.take_first(3)
	}

	## Whether what's worn in an item's place has changed since it was read. What's in one hand can
	## keep the other from being used.
	is_unsure : Item, List(Kind.Slot) -> Bool
	is_unsure = |item, unsure_of| {
		places = if (Kind.is_held(item.class)) [Weapon, OffHand] else Kind.slots_for(item.class)
		places.any(|place| unsure_of.contains(place))
	}
}

## A death is worth saying on the screen after it and just after coming back, and from the second
## one in the same area for as long as the character is there. It comes with at most two things that
## could help, the surest first: levelling when the area is too far above the character, raising the
## lowest resistance when it's under what the area needs, then the gear. Without a number for the
## resistances, looking at them comes last.
after_deaths : Next.Known, Verdict.Profile -> List(Next.Step)
after_deaths = |known, profile| {
	{ level, area, resistances, .. } = known
	match area {
		Ok(last) if last.deaths >= 2 or last.latest_death != NotRecent => {
			target = Resistances.target(last.level).percent
			level_for_area = Ready.level_for(last.level)
			reach = if (Level.is_below(level, level_for_area)) [ReachLevel(level_for_area)] else []
			{ raise, see } = match resistances {
				Err(why) => { raise: [], see: [SeeResistances(why)] }
				Ok({ known: resisted, age }) =>
					match Resisted.lowest(resisted) {
						Ok({ damages, percent }) if percent < target => {
							raise: [RaiseResistance({ damages, percent, target, age })],
							see: [],
						}
						_ => { raise: [], see: [] }
					}
			}
			fixes = reach.concat(raise).concat(gear_fixes(known, profile)).concat(see)
			[Died({ area: last, fixes: fixes.take_first(2) })]
		}
		_ => []
	}
}

## The worn armour and jewellery with nothing that keeps the character alive, then the armour
## without the energy shield that the build wants on it. Gear whose place may have changed is left
## out.
gear_fixes : Next.Known, Verdict.Profile -> List(Next.DeathFix)
gear_fixes = |{ worn, unsure_of, .. }, profile| {
	known_worn = worn.drop_if(|item| Next.is_unsure(item, unsure_of))
	is_protective_kind = |item| Kind.is_armour(item.class) or Kind.is_jewellery(item.class)
	without_defence = known_worn.keep_if(|item| is_protective_kind(item) and !has_defence(item))
	wants_shield = |item|
		profile.slots.any(|slot| slot.class == item.class and slot.needs_energy_shield)
	without_shield = known_worn.keep_if(
		|item| wants_shield(item) and item.energy_shield == 0 and !without_defence.contains(item),
	)
	defence = if (without_defence.is_empty()) [] else [AddDefence(without_defence)]
	shield = if (without_shield.is_empty()) [] else [AddEnergyShield(without_shield)]
	defence.concat(shield)
}

## Whether an item gives life, energy shield, armour, evasion or a resistance, which all help to
## stay alive. Breaking armour and what minions get don't count.
has_defence : Item -> Bool
has_defence = |item| {
	is_defence = |{ pattern, .. }| {
		name = pattern.with_ascii_lowercased()
		is_about_others = ["minion", "allies", "break"].any(|word| name.contains(word))
		is_defence_word = defence_words.any(|word| name.contains(word))
		!is_about_others and (is_defence_word or !Resisted.raised_by(pattern).is_empty())
	}
	item.energy_shield > 0 or item.has_armour_or_evasion or item.stats.any(is_defence)
}

## Words in the stats that make an item better at keeping its wearer alive.
defence_words : List(Str)
defence_words = ["life", "energy shield", "armour", "evasion rating"]

## One gem to use, from the bag or else from the stash, where it has to be fetched: for a skill
## first, then for a support. When there's no more to say about an uncut gem than to look at the
## skills, that comes last.
gem_to_use : Next.Known -> List(Next.Step)
gem_to_use = |{ checked, stashed_gems, .. }| {
	in_bag = checked.map(
		|{ item, verdict, is_in_sight }| {
			gem: item,
			reason: verdict.reason,
			gem_place: if (is_in_sight) InSight else InBag,
		},
	)
	owned = in_bag.map(|{ gem, .. }| gem).concat(stashed_gems.map(|{ gem, .. }| gem))
	in_stash = stashed_gems.drop_if(|{ reason, .. }| is_made(reason, owned)).map(
		|{ gem, reason, age }| { gem, reason, gem_place: InStash(age) },
	)
	needs_skills = |reason| reason == SeeSkills
	[
		in_bag.find_first(|{ reason, .. }| is_for_skill(reason)),
		in_bag.find_first(|{ reason, .. }| is_for_support(reason)),
		in_stash.find_first(|{ reason, .. }| is_for_skill(reason)),
		in_stash.find_first(|{ reason, .. }| is_for_support(reason)),
		in_bag.find_first(|{ reason, .. }| needs_skills(reason)),
		in_stash.find_first(|{ reason, .. }| needs_skills(reason)),
	]
		.keep_oks(|found| found)
		.take_first(1)
		.map(|found| UseGem(found))
}

## Whether the support to make is one of these items already, and only has to be put in.
is_made : Verdict.Reason, List(Item) -> Bool
is_made = |reason, owned|
	match reason {
		MakeSupport({ support, .. }) => owned.any(|item| Support.is_same(item.name, support))
		_ => False
	}

is_for_skill : Verdict.Reason -> Bool
is_for_skill = |reason|
	match reason {
		CutSkill(_) | LevelSkill(_) => True
		_ => False
	}

is_for_support : Verdict.Reason -> Bool
is_for_support = |reason|
	match reason {
		MakeSupport(_) | PutSupport(_) => True
		_ => False
	}

## Enough to be worth counting, with the common ones going on almost anything.
a_few : Verdict.Orbs
a_few = { transmutation: 3, augmentation: 3, regal: 2, exalted: 2 }

## One orb, rune or material to use. What's in sight comes first, because it can be used now. An Orb
## of Alchemy does the most where it's worth using at all, and Orbs of Transmutation would go on the
## same gear. Another orb comes before a rune, which can't be taken back out, and quality adds the
## least.
improvement : Next.Known, { kept : List(Item), profile : Verdict.Profile } -> List(Next.Step)
improvement = |known, { kept, profile }| {
	{ checked, level, resistances, orbs_in_sight, stashed_runes, in_stash, now, .. } = known
	in_bag = checked.map(|{ item, is_in_sight, .. }| { rune: item, is_in_sight })
	runes = in_bag.concat(stashed_runes)
	use_orb = |{ orb, item, item_place, last_count }, { is_in_sight }| {
		count_age = Owned.count_age(in_stash, { orbs: [orb], now })
		UseOrb({ orb, item, item_place, last_count, count_age, is_in_sight })
	}
	use_rune = |{ rune, item, stat }, { is_in_sight }| {
		rune_place = if is_in_sight {
			InSight
		} else if in_bag.any(|other| other.rune == rune) {
			InBag
		} else {
			InStash(Owned.runes_age(in_stash, now))
		}
		UseRune({ rune, item, stat, rune_place, basis: Runes.basis(stat, resistances) })
	}
	uses_when = |is_in_sight| {
		materials = material_uses(known, profile).keep_if(|use| use.is_in_sight == is_in_sight)
		alchemy = materials.keep_if(|{ material, .. }| material == Alchemy)
		quality = materials.drop_if(|{ material, .. }| material == Alchemy)
		orbs = orb_uses(known, profile).keep_if(
			|{ orb, .. }| orbs_in_sight.contains(orb) == is_in_sight,
		)
		at_hand = runes.keep_if(|rune| rune.is_in_sight == is_in_sight).map(|{ rune, .. }| rune)
		best_rune = Verdict.best_rune(
			Runes.lowest_first(at_hand, resistances),
			{ worn: kept, level, profile },
		)
		alchemy.map(|use| UseMaterial(use))
			.concat(orbs.map(|use| use_orb(use, { is_in_sight: is_in_sight })))
			.concat(best_rune.map_ok(|use| [use_rune(use, { is_in_sight: is_in_sight })]) ?? [])
			.concat(quality.map(|use| UseMaterial(use)))
	}
	uses_when(True).concat(uses_when(False)).take_first(1)
}

MaterialToUse : {
	material : Verdict.Material,
	gear : Item,
	is_worn : Bool,
	is_in_sight : Bool,
}

## The materials that have a use now, without those for gear that may have changed or that has to be
## put on first.
material_uses : Next.Known, Verdict.Profile -> List(MaterialToUse)
material_uses = |known, profile| {
	about = for_orbs(known, profile)
	to_put_on = better_items(known)
	is_unsure = |item| Next.is_unsure(item, known.unsure_of) or to_put_on.contains(item)
	known.materials.keep_oks(
		|{ material, is_in_sight }|
			match Upgrade.material_use(material, about, { is_unsure: is_unsure }) {
				UseOn({ gear, is_worn }) => Ok({ material, gear, is_worn, is_in_sight })
				SaveUntil(_) | NoneGoodEnough | NothingTakesIt => Err(NoUse)
			},
	)
}

## The checked items to wear now, without any that would take each other's place.
better_items : Next.Known -> List(Item)
better_items = |{ checked, unsure_of, .. }|
	checked
		.keep_if(
			|{ item, verdict, .. }| verdict.action == Wear and !Next.is_unsure(item, unsure_of),
		)
		.sort_by(|{ verdict, .. }| verdict.worn_score - verdict.score)
		.fold(
			[],
			|better, { item, .. }| if better.any(|other| Kind.compete(item.class, other.class)) {
				better
			} else {
				better.append(item)
			},
		)

OrbUse : { orb : Verdict.Orb, item : Item, item_place : Next.ItemPlace, last_count : U64 }

## The best uses of the orbs, without those on gear that may have changed or that has to be put on
## first.
orb_uses : Next.Known, Verdict.Profile -> List(OrbUse)
orb_uses = |known, profile| {
	is_left_out = |{ item, place, missing_stats, .. }|
		Next.is_unsure(item, known.unsure_of) or (place != Worn and missing_stats == 0)
	is_seen = |index| known.checked.get(index).map_ok(|found| found.is_in_sight) ?? False
	Upgrade.uses(for_orbs(known, profile))
		.drop_if(is_left_out)
		.map(
			|{ orb, item, place, .. }| {
				item_place = match place {
					Worn => Worn
					Found(index) => if (is_seen(index)) InSight else InBag
				}
				{ orb, item, item_place, last_count: Verdict.count_of(known.orbs, orb) }
			},
		)
}

## What `Upgrade` has to know.
for_orbs : Next.Known, Verdict.Profile -> Upgrade.Known
for_orbs = |{ worn, checked, level, orbs, refused, .. }, profile| {
	worn,
	found: checked.map(|{ item, .. }| item),
	level,
	can_salvage: False,
	orbs,
	refused,
	profile,
}

## Going back for a few levels, when the last area is too far above the character.
levelling : Next.Known -> List(Next.Step)
levelling = |{ level, area, .. }|
	match (area, level) {
		(Ok(last), Ok(now)) if now < Ready.level_for(last.level) => [
			LevelUp({ level: now, area: last, level_to_reach: Ready.level_for(last.level) }),
		]
		_ => []
	}

## Sellers can have new things at each level, so they're worth a look in a town or hideout once the
## character is higher than when a seller's gear was last seen, or if it never was. Out in an area
## there's no seller to look at, and where the character is isn't always known.
sellers : Next.Known -> List(Next.Step)
sellers = |{ level, area, seller_seen_at, .. }| {
	is_home = area.map_ok(|last| !last.is_there) ?? False
	has_levelled = seller_seen_at.map_ok(|seen_at| Level.is_above(level, seen_at)) ?? level.is_ok()
	if (is_home and has_levelled) [LookAtSellers({ last_seen_at: seller_seen_at })] else []
}

test_item : Str -> Item
test_item = |text| Fixture.item("Item Class: ${text}")

# What's in one hand can keep the other from being used, so a held item is unsure if either is.
expect {
	wand = test_item("Wands\nRarity: Normal\nWand")
	[[OffHand], [Weapon], [Belt]].map(|unsure_of| Next.is_unsure(wand, unsure_of)) == [
		True,
		True,
		False,
	]
}

boots : Item
boots = test_item("Boots\nRarity: Magic\nBoots\n--------\n+5 to maximum Life")

expect [[Boots], [Gloves]].map(|unsure_of| Next.is_unsure(boots, unsure_of)) == [True, False]

names : List(Next.Step) -> List(Str)
names = |found|
	found.map(
		|step|
			match step {
				PointAtGear(_) => "gear"
				Wear(items) => "wear ${items.map(|{ item, .. }| item.name) |> Str.join_with(", ")}"
				CheckBag(_) => "bag"
				UseOrb({ orb, item, .. }) => "${Verdict.orb_name(orb)} on ${item.name}"
				UseRune({ rune: used, item, .. }) => "${used.name} in ${item.name}"
				UseMaterial({ material, gear, .. }) =>
					"${Verdict.material_name(material)} on ${gear.name}"
				UseGem({ gem, .. }) => "use ${gem.name}"
				LevelUp({ level_to_reach, .. }) => "reach ${level_to_reach.to_str()}"
				Died({ area, .. }) => "died ${area.deaths.to_str()}"
				CountOrbs(_) => "count"
				SeeRunes(_) => "see runes"
				LookAtSellers(_) => "sellers"
			},
	)

next_steps : Next.Known -> List(Next.Step)
next_steps = |known| Next.steps(known, test_profile)

# One gem is named, after gear to put on. One for a skill comes before one for a support, and asking
# for a look at the skills comes last.
expect {
	gem = |name, reason| {
		item = test_item("Uncut Gems\nRarity: Currency\n${name}")
		checked([item]).map(
			|entry| { ..entry, verdict: { ..entry.verdict, action: Use, reason } },
		)
	}
	unseen = gem("Unseen Gem", SeeSkills)
	for_support = gem(
		"Support Gem",
		PutSupport({ skill: "BoneCage", next: Err(NoneNext), takes: Err(Unsaid) }),
	)
	for_skill = gem("Skill Gem", CutSkill("BoneCage"))
	steps_with = |gems| names(next_steps({ ..all_done, checked: gems }))
	[
		steps_with(unseen),
		steps_with(unseen.concat(for_support)),
		steps_with(for_support.concat(for_skill).concat(checked([better_boots]))),
	] == [
		["use Unseen Gem"],
		["use Support Gem"],
		["wear ${better_boots.name}", "use Skill Gem"],
	]
}

## The gem to use, out of these in the bag and in the stash.
gem_step :
	{
		in_bag : List({ name : Str, reason : Verdict.Reason }),
		in_stash : List({ name : Str, reason : Verdict.Reason }),
	} -> List({ gem : Str, gem_place : Next.KeptPlace })
gem_step = |{ in_bag, in_stash }| {
	as_item = |name| test_item("Uncut Gems\nRarity: Currency\n${name}")
	in_sight = in_bag.join_map(
		|{ name, reason }| checked([as_item(name)]).map(
			|entry| { ..entry, verdict: { ..entry.verdict, reason } },
		),
	)
	stashed_gems = in_stash.map(
		|{ name, reason }| { gem: as_item(name), reason, age: Aged(AtLevel(7)) },
	)
	next_steps({ ..all_done, checked: in_sight, stashed_gems }).keep_oks(
		|step|
			match step {
				UseGem({ gem, gem_place, .. }) => Ok({ gem: gem.name, gem_place })
				_ => Err(NoGem)
			},
	)
}

# What's in the bag comes before what has to be fetched, and asking for a look at the skills comes
# last.
expect {
	for_support = {
		name: "Support Gem",
		reason: PutSupport({ skill: "BoneCage", next: Err(NoneNext), takes: Err(Unsaid) }),
	}
	for_skill = { name: "Skill Gem", reason: CutSkill("BoneCage") }
	unseen = { name: "Unseen Gem", reason: SeeSkills }
	no_use = { name: "Low Gem", reason: NoneBelow(1) }
	in_stash = InStash(Aged(AtLevel(7)))
	[
		gem_step({ in_bag: [for_support], in_stash: [for_skill] }),
		gem_step({ in_bag: [unseen], in_stash: [for_support, for_skill] }),
		gem_step({ in_bag: [], in_stash: [unseen, for_support] }),
		gem_step({ in_bag: [unseen], in_stash: [unseen] }),
		gem_step({ in_bag: [no_use], in_stash: [unseen] }),
		gem_step({ in_bag: [], in_stash: [no_use] }),
	] == [
		[{ gem: "Support Gem", gem_place: InSight }],
		[{ gem: "Skill Gem", gem_place: in_stash }],
		[{ gem: "Support Gem", gem_place: in_stash }],
		[{ gem: "Unseen Gem", gem_place: InSight }],
		[{ gem: "Unseen Gem", gem_place: in_stash }],
		[],
	]
}

# A support that's made already, in the bag or the stash, doesn't have to be made from another gem.
expect {
	to_make = {
		name: "Uncut Support Gem (level 1)",
		reason: MakeSupport({
			support: "Tempo I",
			skill: "BoneCage",
			takes: Err(Unsaid),
			first_short: Err(NoneShort),
			options: [],
		}),
	}
	made = |name| { name, reason: NoPlaceForSupport(Replaced) }
	put_in = {
		name: "Tempo I",
		reason: PutSupport({ skill: "BoneCage", next: Err(NoneNext), takes: Err(Unsaid) }),
	}
	[
		gem_step({ in_bag: [], in_stash: [to_make] }),
		gem_step({ in_bag: [], in_stash: [to_make, made("Heft")] }),
		gem_step({ in_bag: [made("TEMPO I")], in_stash: [to_make] }),
		gem_step({ in_bag: [], in_stash: [to_make, put_in] }),
	].map(|steps| steps.map(|{ gem, .. }| gem)) == [
		["Uncut Support Gem (level 1)"],
		["Uncut Support Gem (level 1)"],
		[],
		["Tempo I"],
	]
}

# With everything to do, only the most useful is said.
busy : Next.Known
busy = {
	..all_done,
	worn: [boots, belt],
	unsure_of: [LeftRing],
	checked: checked([better_boots]),
	has_unchecked: True,
	orbs: a_few,
}

## Nothing is left to do here.
all_done : Next.Known
all_done = {
	worn: [],
	unsure_of: [],
	checked: [],
	has_unchecked: False,
	some_not_for_build: False,
	level: Ok(8),
	area: Err(Unsure),
	resistances: Err(NeverRead),
	orbs: Verdict.no_orbs,
	refused: Err(NoneRefused),
	in_stash: { ..Owned.nothing.in_stash, runes_seen_at: Ok(at_level(8)) },
	orbs_in_sight: [],
	stashed_runes: [],
	stashed_gems: [],
	materials: [],
	seller_seen_at: Ok(8),
	now: at_level(8),
}

## A stash that was counted at level 8, with the runes seen at another level or never.
counted_stash : Try(Age.Moment, [NeverRead]) -> Owned.InStash
counted_stash = |runes_seen_at| {
	..Owned.nothing.in_stash,
	is_counted: True,
	counts: Verdict.every_orb.map(|orb| { orb, at: at_level(8) }),
	runes_seen_at,
}

at_level : U64 -> Age.Moment
at_level = |level| { level: Ok(level), area_level: Err(Unsure), day: Err(Untold) }

read : Resisted.Known -> Resistances.Current
read = |known| Ok({ known, age: Fresh })

belt : Item
belt = test_item("Belts\nRarity: Normal\nBelt\n--------\nHas 1 Charm Slot")

## Checks some items in the bag while wearing nothing that scores.
checked : List(Item) -> List({ item : Item, verdict : Verdict, is_in_sight : Bool })
checked = |items|
	items.map(
		|item| {
			item,
			verdict: Verdict.decide(
				item,
				{
					worn_score: 0,
					profile: test_profile,
					player: { level: Ok(8), can_salvage: False, gear: Reach.nothing_worn },
				},
			),
			is_in_sight: True,
		},
	)

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: [Boots, Gloves, Belts, Rings, LifeFlasks].map(
		|class| { class, needs_energy_shield: False },
	),
	weights: [
		{ stat: "+# to maximum Life", weight: 1 },
		{ stat: "+#% to Fire Resistance", weight: 1 },
	],
}

better_boots : Item
better_boots = test_item(
	\\Boots
	\\Rarity: Rare
	\\Good Boots
	\\--------
	\\Requires: Level 7
	\\+9 to maximum Life
)

expect names(next_steps(busy)) == ["gear", "wear Good Boots", "bag"]
expect names(next_steps({ ..busy, unsure_of: [] })) == [
	"wear Good Boots",
	"bag",
	"Orb of Transmutation on Belt",
]
expect names(next_steps({ ..busy, unsure_of: [], checked: [], orbs: Verdict.no_orbs })) == [
	"bag",
	"count",
]
expect next_steps(all_done) == []

# Levelling comes after everything that can be done now, and before looking for more to do.
expect {
	behind = {
		..busy,
		unsure_of: [],
		area: Ok({ level: 14, is_there: True, deaths: 0, latest_death: NotRecent }),
	}
	knowns = [
		behind,
		{ ..behind, checked: [] },
		{ ..behind, checked: [], has_unchecked: False, orbs: Verdict.no_orbs },
	]
	knowns.map(|known| names(next_steps(known))) == [
		["wear Good Boots", "bag", "Orb of Transmutation on Belt"],
		["bag", "Orb of Augmentation on Boots", "reach 11"],
		["reach 11", "count"],
	]
}
expect [Ok(10), Ok(11), Err(UnknownLevel)].map(
	|level| names(
		next_steps({
			..all_done,
			level,
			seller_seen_at: Ok(11),
			area: Ok({ level: 14, is_there: False, deaths: 0, latest_death: NotRecent }),
		}),
	),
) == [["reach 11"], [], []]

# A death in an area comes before everything else, on the screen after it and just after coming
# back, and from the second one for as long as the character is there. It says to level instead of
# a step of its own.
expect {
	died = |deaths, latest_death| {
		area = Ok({ level: 14, is_there: True, deaths, latest_death })
		names(next_steps({ ..busy, unsure_of: [], area }))
	}
	usual = ["wear Good Boots", "bag", "Orb of Transmutation on Belt"]
	[
		died(1, NotRecent),
		died(2, NotRecent),
		died(1, OnDeathScreen),
		died(1, JustRevived),
	] == [
		usual,
		["died 2", "wear Good Boots", "bag"],
		["died 1", "wear Good Boots", "bag"],
		["died 1", "wear Good Boots", "bag"],
	]
}

## What could help after three deaths in an area, going by what's known.
fixes_for : Next.Known, Verdict.Profile -> Try(List(Next.DeathFix), [NoDeaths])
fixes_for = |known, profile|
	match Next.steps(
		{
			..known,
			seller_seen_at: Ok(12),
			area: known.area.map_ok(|area| { ..area, deaths: 3 }),
		},
		profile,
	) {
		[Died({ fixes, .. }), ..] => Ok(fixes)
		_ => Err(NoDeaths)
	}

## Resistances that are all enough for an area of level 14.
high : Resisted.Known
high = [
	{ damage: Fire, percent: 40 },
	{ damage: Lightning, percent: 30 },
	{ damage: Chaos, percent: -20 },
]

# Levelling comes first when the area is too far above the character, then the lowest resistance if
# it's under what the area needs, or looking at the resistances when there are no numbers for them.
expect {
	fixes = |{ level, area_level, resistances }|
		fixes_for(
			{
				..all_done,
				level,
				resistances,
				area: Ok(
					{ level: area_level, is_there: False, deaths: 3, latest_death: NotRecent },
				),
			},
			test_profile,
		)
	low = [{ damage: Fire, percent: 40 }, { damage: Lightning, percent: 0 }]
	raise_lightning = RaiseResistance({ damages: [Lightning], percent: 0, target: 30, age: Fresh })
	[
		fixes({ level: Ok(8), area_level: 14, resistances: read(low) }),
		fixes({ level: Ok(8), area_level: 14, resistances: Err(NeverRead) }),
		fixes({ level: Ok(12), area_level: 14, resistances: read(low) }),
		fixes({ level: Ok(12), area_level: 14, resistances: read(high) }),
		fixes({ level: Ok(12), area_level: 14, resistances: Err(GameLowered) }),
		fixes({ level: Err(UnknownLevel), area_level: 70, resistances: read(high) }),
	] == [
		Ok([ReachLevel(11), raise_lightning]),
		Ok([ReachLevel(11), SeeResistances(NeverRead)]),
		Ok([raise_lightning]),
		Ok([]),
		Ok([SeeResistances(GameLowered)]),
		Ok([RaiseResistance({ damages: [Lightning], percent: 30, target: 75, age: Fresh })]),
	]
}

## Worn gear, in an area of level 14 with resistances that are enough there.
dressed_in : List(Item), { resistances : Resistances.Current } -> Next.Known
dressed_in = |worn, { resistances }| {
	..all_done,
	level: Ok(12),
	worn,
	resistances,
	area: Ok({ level: 14, is_there: True, deaths: 3, latest_death: NotRecent }),
}

ring_without_defence : Item
ring_without_defence = test_item("Rings\nRarity: Magic\nRing\n--------\n9% increased Cold Damage")

armour_gloves : Item
armour_gloves = test_item("Gloves\nRarity: Normal\nGauntlets\n--------\nArmour: 15")

## Gloves with no defence at all, which is said once.
bare_gloves : Item
bare_gloves = test_item("Gloves\nRarity: Normal\nMitts")

## Gloves with only the energy shield of their base.
silk_gloves : Item
silk_gloves = test_item("Gloves\nRarity: Normal\nSilk Gloves\n--------\nEnergy Shield: 9")

## A build that wants energy shield on its gloves.
shield_profile : Verdict.Profile
shield_profile = {
	..test_profile,
	slots: test_profile.slots.map(
		|slot| if (slot.class == Gloves) { ..slot, needs_energy_shield: True } else slot,
	),
}

# Jewellery or armour with nothing that keeps its wearer alive is named, and then armour without the
# energy shield the build wants on it, even with life. What's worn where it may have changed isn't.
expect {
	gear_fixes_with = |worn, unsure_of|
		fixes_for({ ..dressed_in(worn, { resistances: read(high) }), unsure_of }, shield_profile)
	[
		gear_fixes_with([ring_without_defence, belt, life_flask, white_wand], []),
		gear_fixes_with([ring_without_defence, armour_gloves], []),
		gear_fixes_with([ring_without_defence, armour_gloves], [LeftRing]),
		gear_fixes_with([boots, rare_gloves], []),
		gear_fixes_with([bare_gloves], []),
		gear_fixes_with([silk_gloves], []),
	] == [
		Ok([AddDefence([ring_without_defence, belt])]),
		Ok([AddDefence([ring_without_defence]), AddEnergyShield([armour_gloves])]),
		Ok([AddEnergyShield([armour_gloves])]),
		Ok([AddEnergyShield([rare_gloves])]),
		Ok([AddDefence([bare_gloves])]),
		Ok([]),
	]
}

# Life, energy shield, armour, evasion and resistances all keep the wearer alive. Breaking armour
# and what minions get don't.
expect {
	amulet_with = |stat| test_item("Amulets\nRarity: Magic\nAmulet\n--------\n${stat}")
	stats = [
		"+12 to Maximum Life",
		"1.4 Life Regeneration per Second",
		"+20 to maximum Energy Shield",
		"11% increased Armour",
		"+8 to Evasion Rating",
		"+9% to Fire Resistance",
		"+5% to all Elemental Resistances",
		"Breaks 20% increased Armour",
		"Minions have 10% increased maximum Life",
	]
	amulets = stats.map(amulet_with)
	fixes_for(dressed_in(amulets, { resistances: read(high) }), test_profile) == Ok(
		[AddDefence(amulets.drop_first(7))],
	)
}

# The gear comes before looking at the resistances, and after raising one.
expect {
	worn = [ring_without_defence]
	low = [{ damage: Fire, percent: 10 }]
	[read(low), Err(NeverRead)].map(
		|resistances| fixes_for(
			dressed_in(
				worn,
				{ resistances: resistances },
			),
			test_profile,
		),
	) == [
		Ok([
			RaiseResistance({ damages: [Fire], percent: 10, target: 30, age: Fresh }),
			AddDefence(worn),
		]),
		Ok([AddDefence(worn), SeeResistances(NeverRead)]),
	]
}

# Only the two surest are said.
expect {
	low = read([{ damage: Fire, percent: 10 }])
	behind = { ..dressed_in([ring_without_defence], { resistances: low }), level: Ok(8) }
	fixes_for(behind, test_profile) == Ok([
		ReachLevel(11),
		RaiseResistance({ damages: [Fire], percent: 10, target: 30, age: Fresh }),
	])
}

## Back in town at level 12, from an area of level 10.
in_town : Next.Known
in_town = {
	..all_done,
	level: Ok(12),
	area: Ok({ level: 10, is_there: False, deaths: 0, latest_death: NotRecent }),
}

# Sellers are worth a look once the character is higher than when one was last seen, or if none was.
expect [Ok(10), Ok(11), Ok(12), Ok(14), Err(NeverSeen)].map(
	|seller_seen_at| names(next_steps({ ..in_town, seller_seen_at })),
) == [["sellers"], ["sellers"], [], [], ["sellers"]]

# Only in a town or hideout, and only at a known level.
expect [Ok({ level: 10, is_there: True, deaths: 0, latest_death: NotRecent }), Err(Unsure)].map(
	|area| next_steps({ ..in_town, area, seller_seen_at: Err(NeverSeen) }),
) == [[], []]
expect [Ok(100), Err(UnknownLevel)].map(
	|level| names(next_steps({ ..in_town, level, seller_seen_at: Err(NeverSeen) })),
) == [["sellers"], []]
expect next_steps({ ..in_town, level: Err(UnknownLevel), seller_seen_at: Ok(10) }) == []

# It comes after what's owned, and makes way for it.
expect {
	owning = |known| names(next_steps({ ..known, level: Ok(12), area: in_town.area }))
	[owning({ ..busy, unsure_of: [], checked: [], orbs: Verdict.no_orbs }), owning(busy)] == [
		["bag", "count", "sellers"],
		["gear", "wear Good Boots", "bag"],
	]
}

# What was read last could be another item by now.
expect names(next_steps({ ..busy, unsure_of: [Boots], has_unchecked: False })) == [
	"gear",
	"Orb of Transmutation on Belt",
]

best_boots : Item
best_boots = test_item("Boots\nRarity: Rare\nBest Boots\n--------\n+12 to maximum Life")

expect names(
	next_steps({ ..all_done, checked: checked([better_boots, best_boots]) }),
) == ["wear Best Boots"]
expect {
	flask = test_item("Life Flasks\nRarity: Normal\nFlask\n---\nRecovers 90 Life over 5 Seconds")
	found = checked([{ ..better_boots, level_needed: 0 }, flask]).map(
		|{ item, verdict, .. }| {
			item,
			verdict: { ..verdict, action: Wear },
			is_in_sight: True,
		},
	)
	next_steps({ ..all_done, checked: found }) == [
		Wear([
			{ item: { ..better_boots, level_needed: 0 }, level_to_check: Err(LevelIsFine) },
			{ item: flask, level_to_check: Err(LevelIsFine) },
		]),
	]
}
expect {
	steps_at = |level| next_steps({ ..all_done, level, checked: checked([better_boots]) })
	wear_at = |level_to_check| [Wear([{ item: better_boots, level_to_check }])]
	[Ok(8), Ok(100), Err(UnknownLevel)].map(steps_at) == [
		Err(LevelIsFine),
		Err(LevelIsFine),
		Ok(7),
	].map(wear_at)
}

# The item with the most good stats is worth the most, unless only another one's orb is at hand.
worn_gear : Next.Known
worn_gear = { ..all_done, worn: [life_flask, belt, boots], orbs: a_few }

life_flask : Item
life_flask = test_item(
	\\Life Flasks
	\\Rarity: Normal
	\\Flask
	\\--------
	\\Recovers 90 Life over 5 Seconds
)

expect names(next_steps(worn_gear)) == ["Orb of Augmentation on Boots"]
expect names(next_steps({ ..worn_gear, orbs_in_sight: [Transmutation] })) == [
	"Orb of Transmutation on Belt",
]

with_rune : Next.Known
with_rune = { ..worn_gear, worn: worn_gear.worn.append(rare_gloves), checked: checked([rune]) }

rare_gloves : Item
rare_gloves = test_item(
	\\Gloves
	\\Rarity: Rare
	\\Gloves
	\\--------
	\\Sockets: S
	\\+9 to maximum Life
	\\+8 to maximum Life
)

rune : Item
rune = test_item(
	\\Stackable Currency
	\\Rarity: Currency
	\\Desert Rune
	\\--------
	\\Armour: +10% to Fire Resistance
)

expect names(next_steps(with_rune)) == ["Desert Rune in Gloves"]
expect names(next_steps({ ..with_rune, orbs_in_sight: [Augmentation] })) == [
	"Orb of Augmentation on Boots",
]

# A socket is kept for a rune that raises the lowest resistance.
expect {
	advice = |damage|
		names(next_steps({ ..with_rune, resistances: read([{ damage, percent: 6 }]) }))
	[advice(Fire), advice(Cold)] == [["Desert Rune in Gloves"], ["Orb of Augmentation on Boots"]]
}

# The rune tab doesn't show a rune for the cold yet, so it isn't worth opening for that.
expect {
	advice = |damage|
		next_steps({
			..all_done,
			worn: [rare_gloves],
			in_stash: counted_stash(Err(NeverRead)),
			resistances: read([{ damage, percent: 6 }]),
		})
	[advice(Fire), advice(Cold)] == [[SeeRunes(NeverRead)], []]
}

# Orbs that wouldn't be used don't need counting.
expect names(next_steps({ ..worn_gear, orbs: Verdict.no_orbs })) == ["count"]

# Once the stash has shown that there are none, there's nothing to point at, until that's old.
expect {
	advice = |level|
		next_steps({
			..worn_gear,
			orbs: Verdict.no_orbs,
			in_stash: counted_stash(Ok(at_level(8))),
			now: at_level(level),
		})
	[advice(8), advice(9), advice(10)] == [[], [], [CountOrbs(Old(AtLevel(8)))]]
}

# A stack that was used up says nothing about the other orbs.
expect {
	one_count = [{ orb: Regal, at: at_level(8) }]
	in_stash = { ..counted_stash(Err(NeverRead)), is_counted: False, counts: one_count }
	next_steps({ ..worn_gear, orbs: Verdict.no_orbs, in_stash }) == [CountOrbs(NeverRead)]
}

# Runes seen a while ago are worth another look, unless one of them is already for a socket.
expect {
	advice = |level, stashed_runes|
		next_steps({
			..all_done,
			worn: [rare_gloves],
			in_stash: counted_stash(Ok(at_level(8))),
			stashed_runes,
			now: at_level(level),
		})
	there = [{ rune, is_in_sight: False }]
	use_rune = UseRune({
		rune,
		item: rare_gloves,
		stat: "+10% to Fire Resistance",
		rune_place: InStash(Old(AtLevel(8))),
		basis: LookFirst(NeverRead),
	})
	[advice(12, []), advice(13, []), advice(13, there)] == [
		[],
		[SeeRunes(Old(AtLevel(8)))],
		[use_rune],
	]
}

# A rune that isn't at hand comes last, because it's for good and has to be fetched.
expect {
	advice = |is_in_sight, orbs|
		names(
			next_steps({
				..worn_gear,
				worn: worn_gear.worn.append(rare_gloves),
				orbs,
				in_stash: counted_stash(Ok(at_level(8))),
				stashed_runes: [{ rune, is_in_sight }],
			}),
		)
	[advice(True, a_few), advice(False, a_few), advice(False, Verdict.no_orbs)] == [
		["Desert Rune in Gloves"],
		["Orb of Augmentation on Boots"],
		["Desert Rune in Gloves"],
	]
}
expect next_steps({ ..all_done, worn: [rare_gloves] }) == []

## A white wand, boots with energy shield, and what to use on them.
with_materials : Next.Known
with_materials = {
	..all_done,
	worn: [white_wand, rare_boots],
	level: Ok(30),
	in_stash: counted_stash(Ok(at_level(8))),
	materials: [Alchemy, Scrap].map(|material| { material, is_in_sight: False }),
}

white_wand : Item
white_wand = test_item("Wands\nRarity: Normal\nWhite Wand\n--------\nRequires: Level 28")

rare_boots : Item
rare_boots = test_item(
	\\Boots
	\\Rarity: Rare
	\\Good Boots
	\\--------
	\\Energy Shield: 20
	\\--------
	\\+30 to maximum Life
	\\+31 to maximum Life
	\\+32 to maximum Life
)

material_steps : Next.Known -> List(Str)
material_steps = |known| {
	profile = {
		..test_profile,
		slots: test_profile.slots.append({ class: Wands, needs_energy_shield: False }),
		energy_shield_weight: 1,
	}
	names(Next.steps(known, profile))
}

# An Orb of Alchemy comes first and quality last, unless only the quality is in sight.
expect {
	orbs = { ..Verdict.no_orbs, transmutation: 5, exalted: 5 }
	steps_for = |orbs_in_sight, scrap_in_sight| material_steps({
		..with_materials,
		orbs,
		orbs_in_sight,
		materials: [
			{ material: Scrap, is_in_sight: scrap_in_sight },
			{ material: Alchemy, is_in_sight: False },
		],
	})
	[steps_for([], False), steps_for([], True), steps_for([Exalted], True)] == [
		["Orb of Alchemy on White Wand"],
		["Armourer's Scrap on Good Boots"],
		["Exalted Orb on Good Boots"],
	]
}
expect material_steps({
	..with_materials,
	orbs: { ..Verdict.no_orbs, exalted: 5 },
	materials: [{ material: Scrap, is_in_sight: False }],
}) == ["Exalted Orb on Good Boots"]
expect material_steps({ ..with_materials, level: Ok(29) }) == ["Orb of Alchemy on White Wand"]

# Neither is used on gear that may have changed, or that's put on first.
expect material_steps({ ..with_materials, unsure_of: [Weapon] }) == [
	"gear",
	"Armourer's Scrap on Good Boots",
]
expect material_steps({
	..with_materials,
	worn: [],
	materials: [{ material: Scrap, is_in_sight: True }],
	checked: checked([rare_boots]),
}) == ["wear Good Boots"]

# The same rune is in the bag here, where it's out of sight.
expect {
	hidden = checked([rune]).map(|entry| { ..entry, is_in_sight: False })
	next_steps({ ..all_done, worn: [rare_gloves], checked: hidden }) == [
		UseRune({
			rune,
			item: rare_gloves,
			stat: "+10% to Fire Resistance",
			rune_place: InBag,
			basis: LookFirst(NeverRead),
		}),
	]
}

# A rune is wasted on gear that's about to be replaced, even if that takes two more levels.
expect {
	gloves_at = |level| test_item(
		\\Gloves
		\\Rarity: Rare
		\\Mitts
		\\--------
		\\Requires: Level ${level.to_str()}
		\\+90 to maximum Life
	)
	[10, 11].map(
		|level| names(
			next_steps({
				..all_done,
				worn: [rare_gloves],
				checked: checked([rune, gloves_at(level)]),
			}),
		),
	) == [[], ["Desert Rune in Gloves"]]
}

# The rune tab is only worth opening for gear that a rune could go in.
expect [rare_gloves, boots].map(
	|item| names(
		next_steps({ ..all_done, worn: [item], in_stash: counted_stash(Err(NeverRead)) }),
	),
) == [["see runes"], []]
expect next_steps({
	..all_done,
	worn: [rare_gloves],
	in_stash: { ..counted_stash(Err(NeverRead)), is_counted: False },
}) == []

# An orb goes on what's worn before it goes on a find that could be better, unless only the find's
# is at hand. Nothing is improved that may have been replaced.
expect {
	full = |class, life| test_item(
		\\${class}
		\\Rarity: Magic
		\\Thing of Life
		\\--------
		\\+${life} to maximum Life
		\\+1 to Accuracy
	)
	mitts = test_item("Gloves\nRarity: Normal\nMitts")
	dressed = { ..all_done, worn: [full("Gloves", "4"), full("Belts", "9")], orbs: a_few }
	verdicts = Upgrade.judge({
		worn: dressed.worn,
		found: [mitts],
		level: Ok(8),
		can_salvage: False,
		orbs: a_few,
		refused: Err(NoneRefused),
		profile: test_profile,
	})
	with_mitts = {
		..dressed,
		checked: verdicts.map(|verdict| { item: mitts, verdict, is_in_sight: True }),
	}
	with_boots = { ..with_mitts, worn: dressed.worn.append(boots) }
	knowns = [
		with_mitts,
		with_boots,
		{ ..with_boots, orbs_in_sight: [Transmutation] },
		{ ..with_mitts, unsure_of: [Gloves] },
		{ ..dressed, orbs: Verdict.no_orbs, checked: checked([mitts]) },
	]
	knowns.map(|known| names(next_steps(known))) == [
		["Orb of Transmutation on Mitts"],
		["Orb of Augmentation on Boots"],
		["Orb of Transmutation on Mitts"],
		["gear"],
		["count"],
	]
}

## Some gloves, belts and rings to spend orbs on, worn or in the bag.
blue_item : Str, { life : U64, others : Str } -> Item
blue_item = |class, { life, others }| test_item(
	\\${class}
	\\Rarity: Magic
	\\Thing ${life.to_str()}
	\\--------
	\\${others}+${life.to_str()} to maximum Life
)

full_item : Str, { life : U64 } -> Item
full_item = |class, { life }| test_item(
	\\${class}
	\\Rarity: Magic
	\\Full Thing ${life.to_str()} of Fire
	\\--------
	\\+${life.to_str()} to maximum Life
	\\+${life.to_str()}% to Fire Resistance
)

## Whether every item's card, the crafting menu and the next step say the same about each orb.
says_the_same : { worn : List(Item), found : List(Item), orbs : Verdict.Orbs } -> Bool
says_the_same = |{ worn, found, orbs }| {
	about = {
		worn,
		found,
		level: Ok(8),
		can_salvage: False,
		orbs,
		refused: Err(NoneRefused),
		profile: test_profile,
	}
	verdicts = Upgrade.judge(about)
	worn_cards = worn.map(
		|item| {
			item,
			orb: Upgrade.improve(item, about).map_ok(|tip| tip.orb),
			is_put_on_first: False,
		},
	)
	found_cards = found.map2(
		verdicts,
		|item, { action, orb_tip, .. }| {
			item,
			orb: orb_tip.map_ok(|tip| tip.orb),
			is_put_on_first: action == Wear,
		},
	)
	cards = worn_cards.concat(found_cards)
	agrees_on = |{ item, orb, .. }| {
		others = { ..about, found: found.drop_if(|known| known == item) }
		offered = Verdict.every_orb.keep_if(
			|other| Verdict.count_of(orbs, other) > 0 and is_offered(other, item),
		)
		offered.all(
			|other| {
				crafted = Upgrade.craft(item, { orb: Counted(other), known: others })
				(crafted.action == UseIt) == (orb == Ok(other))
			},
		)
	}
	menu_agrees = cards.all(agrees_on)
	judged = found.map2(verdicts, |item, verdict| { item, verdict, is_in_sight: False })
	steps = next_steps({ ..all_done, worn, orbs, checked: judged })
	used = steps.keep_oks(
		|step|
			match step {
				UseOrb({ orb, item, .. }) => Ok({ item, orb: Ok(orb), is_put_on_first: False })
				PointAtGear(_)
				| Wear(_)
				| CheckBag(_)
				| UseRune(_)
				| UseMaterial(_)
				| UseGem(_)
				| LevelUp(_)
				| Died(_)
				| CountOrbs(_)
				| SeeRunes(_)
				| LookAtSellers(_) => Err(NoOrb)
			},
	)
	has_orb_to_use = cards.any(|{ orb, is_put_on_first, .. }| orb.is_ok() and !is_put_on_first)
	menu_agrees and used.all(|use| cards.contains(use)) and used.is_empty() == !has_orb_to_use
}

## What the crafting menu lets an orb be used on.
is_offered : Verdict.Orb, Item -> Bool
is_offered = |orb, item|
	match orb {
		Transmutation => item.rarity == Normal
		Augmentation => item.rarity == Magic and item.has_room()
		Regal => item.rarity == Magic
		Exalted => item.rarity == Rare and item.has_room()
	}

# Every item's card, the crafting menu and the next step say the same about each orb, however many
# there are and whatever else could use them.
expect {
	worn_sets = [
		[
			blue_item("Gloves", { life: 9, others: "" }),
			blue_item("Belts", { life: 12, others: "" }),
			full_item("Boots", { life: 10 }),
		],
		[
			full_item("Gloves", { life: 8 }),
			full_item("Boots", { life: 10 }),
			belt,
			full_item("Rings", { life: 7 }),
			full_item("Rings", { life: 9 }),
		],
		[rare_gloves, boots, life_flask],
	]
	found_sets = [
		[],
		[
			blue_item("Gloves", { life: 30, others: "" }),
			blue_item("Belts", { life: 8, others: "" }),
		],
		[
			blue_item("Gloves", { life: 90, others: "Requires: Level 10\n" }),
			blue_item("Boots", { life: 14, others: "" }),
			blue_item("Boots", { life: 15, others: "" }),
		],
		[
			blue_item("Rings", { life: 40, others: "" }),
			test_item("Gloves\nRarity: Normal\nMitts"),
			full_item("Belts", { life: 3 }),
		],
	]
	orb_sets = [1, 2, 3, 12]
		.map(|count| { transmutation: count, augmentation: count, regal: count, exalted: count })
		.append({ ..Verdict.no_orbs, augmentation: 5 })
	orb_sets.all(
		|orbs| worn_sets.all(|worn| found_sets.all(|found| says_the_same({ worn, found, orbs }))),
	)
}
