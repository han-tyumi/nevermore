import Item
import Kind
import Ready
import Stash
import Upgrade
import Verdict

## What to do next, going by everything that's known.
Next := [].{
	Step : [
		PointAtGear,
		Wear(List({ name : Str, level_to_check : Try(U64, [LevelIsFine]) })),
		CheckBag({ some_are_checked : Bool }),
		UseOrb({ orb : Str, item : Item, item_place : ItemPlace, last_count : U64, is_in_sight : Bool }),
		UseRune({ rune : Item, item : Item, stat : Str, rune_place : RunePlace }),
		LevelUp({ level : U64, area : Ready.Area, level_to_reach : U64 }),
		CountOrbs,
		SeeRunes,
	]

	## Where the item to use an orb on is: it's worn, or it's in the bag, where it can be out of sight.
	ItemPlace : [Worn, InSight, InBag]

	RunePlace : [InSight, InBag, InStash]

	## The checked items are the ones in the bag. The orbs are counted once the stash has shown how many
	## there are, even if that's none, and the runes are seen once it has shown which ones there are.
	Known : {
		worn : List(Item),
		unsure_of : List(Str),
		checked : List({ item : Item, verdict : Verdict, is_in_sight : Bool }),
		has_unchecked : Bool,
		level : U64,
		area : Try(Ready.Area, [Unsure]),
		orbs : Verdict.Orbs,
		has_counted_orbs : Bool,
		orbs_in_sight : List(Str),
		stashed_runes : List({ rune : Item, is_in_sight : Bool }),
		has_seen_runes : Bool,
	}

	## The most useful steps, with the best first. Each one relies on the ones before it: what's worn
	## decides what's better, and orbs are wasted on gear that's about to be replaced.
	steps : Known, Verdict.Profile -> List(Step)
	steps = |known, profile| {
		better = better_items(known)
		kept = known.worn.drop_if(|item| Next.is_unsure(item, known.unsure_of) or better.any(|other| Kind.compete(item.class, other.class)))

		# Someone whose stash has shown the one tab can be expected to have the other.
		can_see_runes = known.has_counted_orbs and !(known.has_seen_runes) and Verdict.best_rune({ runes: Stash.runes, worn: kept, level: known.level }, profile).is_ok()
		gear = if (known.unsure_of.is_empty()) [] else [PointAtGear]
		wear = if (better.is_empty()) [] else [Wear(better.map(|item| { name: item.name, level_to_check: if (known.level == Verdict.unknown_level and item.level_needed > 0) Ok(item.level_needed) else Err(LevelIsFine) }))]
		bag = if (known.has_unchecked) [CheckBag({ some_are_checked: !(known.checked.is_empty()) })] else []
		gear
			.concat(wear)
			.concat(bag)
			.concat(improvement(known, kept, profile))
			.concat(levelling(known))
			.concat(if (known.orbs == Verdict.no_orbs and !(known.has_counted_orbs) and could_use_orbs(known, kept, profile)) [CountOrbs] else [])
			.concat(if (can_see_runes) [SeeRunes] else [])
			.take_first(3)
	}

	## Whether what's worn in an item's place has changed since it was read. What's in one hand can
	## keep the other from being used.
	is_unsure : Item, List(Str) -> Bool
	is_unsure = |item, unsure_of| {
		places = if (Kind.is_held(item.class)) ["weapon", "off hand"] else Kind.slots_for(item.class)
		places.any(|place| unsure_of.contains(place))
	}
}

## The checked items to wear now, without any that would take each other's place.
better_items : Next.Known -> List(Item)
better_items = |{ checked, unsure_of, .. }|
	checked
		.keep_if(|{ item, verdict, .. }| verdict.action == "Wear" and !(Next.is_unsure(item, unsure_of)))
		.sort_by(|{ verdict, .. }| verdict.worn_score - verdict.score)
		.fold([], |better, { item, .. }| if (better.any(|other| Kind.compete(item.class, other.class))) better else better.append(item))

## Going back for a few levels, when the last area is too far above the character.
levelling : Next.Known -> List(Next.Step)
levelling = |{ level, area, .. }|
	match area {
		Ok(last) if level < Ready.level_for(last.level) => [LevelUp({ level, area: last, level_to_reach: Ready.level_for(last.level) })]
		_ => []
	}

## One orb or rune to use. What's in sight comes first, because it can be used now. An orb comes
## before a rune, which can't be taken back out.
improvement : Next.Known, List(Item), Verdict.Profile -> List(Next.Step)
improvement = |{ checked, unsure_of, level, orbs, orbs_in_sight, stashed_runes, .. }, kept, profile| {
	uses = orb_uses(kept, orbs, profile).concat(upgrades(checked, unsure_of))
	in_sight = uses.find_first(|{ orb, .. }| orbs_in_sight.contains(orb))
	best_rune = |runes| Verdict.best_rune({ runes, worn: kept, level }, profile)
	in_bag = checked.map(|{ item, is_in_sight, .. }| { rune: item, is_in_sight })
	runes = in_bag.concat(stashed_runes)
	rune_place = |rune| if (in_bag.any(|other| other.rune == rune)) InBag else InStash
	match (in_sight, best_rune(runes.keep_if(|{ is_in_sight, .. }| is_in_sight).map(|{ rune, .. }| rune)), uses.first(), best_rune(runes.map(|{ rune, .. }| rune))) {
		(Ok({ orb, item, item_place, last_count }), _, _, _) => [UseOrb({ orb, item, item_place, last_count, is_in_sight: True })]
		(_, Ok({ rune, item, stat }), _, _) => [UseRune({ rune, item, stat, rune_place: InSight })]
		(_, _, Ok({ orb, item, item_place, last_count }), _) => [UseOrb({ orb, item, item_place, last_count, is_in_sight: False })]
		(_, _, _, Ok({ rune, item, stat })) => [UseRune({ rune, item, stat, rune_place: rune_place(rune) })]
		_ => []
	}
}

OrbUse : { orb : Str, item : Item, item_place : Next.ItemPlace, last_count : U64 }

## Every worn item an orb would help, with the best one first and flasks after other gear.
orb_uses : List(Item), Verdict.Orbs, Verdict.Profile -> List(OrbUse)
orb_uses = |worn, orbs, profile|
	worn
		.sort_by(|item| 20 - 2 * Verdict.count_good_stats(item, profile).to_i64_wrap() + (if (Kind.is_flask(item.class)) 1 else 0))
		.map(|item| use_of(Upgrade.improve(item, profile, orbs), item, Worn))
		.drop_if(|{ orb, .. }| orb.is_empty())

## The checked items that an orb could make better than what's worn, with the closest first.
upgrades : List({ item : Item, verdict : Verdict, is_in_sight : Bool }), List(Str) -> List(OrbUse)
upgrades = |checked, unsure_of|
	checked
		.keep_if(|{ item, verdict, .. }| verdict.action == "Upgrade" and !(Next.is_unsure(item, unsure_of)))
		.sort_by(|{ verdict, .. }| verdict.worn_score - verdict.score)
		.map(|{ item, verdict, is_in_sight }| use_of(verdict.orb_tip, item, if (is_in_sight) InSight else InBag))

use_of : Verdict.OrbTip, Item, Next.ItemPlace -> OrbUse
use_of = |{ orb, last_count }, item, item_place| { orb, item, item_place, last_count }

could_use_orbs : Next.Known, List(Item), Verdict.Profile -> Bool
could_use_orbs = |{ worn, checked, level, .. }, kept, profile| {
	found = checked.map(|{ item, .. }| item)
	!(orb_uses(kept, a_few, profile).is_empty()) or Upgrade.judge({ worn, found, level, can_salvage: False, orbs: a_few }, profile).any(|verdict| verdict.action == "Upgrade")
}

a_few : Verdict.Orbs
a_few = { transmutation: 2, augmentation: 2, regal: 2, exalted: 2 }

test_profile : Verdict.Profile
test_profile = {
	slots: ["Boots", "Gloves", "Belts", "Rings", "Life Flasks"].map(|class| { class, needs_energy_shield: False }),
	granted_skills: [],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "+# to maximum Life", weight: 1 }, { stat: "+#% to Fire Resistance", weight: 1 }],
	skills: [],
}

test_item : Str -> Item
test_item = |text|
	match Item.parse("Item Class: ${text}") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

boots : Item
boots = test_item("Boots\nRarity: Magic\nBoots\n--------\n+5 to maximum Life")

better_boots : Item
better_boots = test_item("Boots\nRarity: Rare\nGood Boots\n--------\nRequires: Level 7\n+9 to maximum Life")

best_boots : Item
best_boots = test_item("Boots\nRarity: Rare\nBest Boots\n--------\n+12 to maximum Life")

belt : Item
belt = test_item("Belts\nRarity: Normal\nBelt\n--------\nHas 1 Charm Slot")

life_flask : Item
life_flask = test_item("Life Flasks\nRarity: Normal\nFlask\n--------\nRecovers 90 Life over 5 Seconds")

rare_gloves : Item
rare_gloves = test_item("Gloves\nRarity: Rare\nGloves\n--------\nSockets: S\n+9 to maximum Life\n+8 to maximum Life")

rune : Item
rune = test_item("Stackable Currency\nRarity: Currency\nDesert Rune\n--------\nArmour: +10% to Fire Resistance")

## Nothing is left to do here.
all_done : Next.Known
all_done = { worn: [], unsure_of: [], checked: [], has_unchecked: False, level: 8, area: Err(Unsure), orbs: Verdict.no_orbs, has_counted_orbs: False, orbs_in_sight: [], stashed_runes: [], has_seen_runes: True }

next_steps : Next.Known -> List(Next.Step)
next_steps = |known| Next.steps(known, test_profile)

## Checks some items in the bag while wearing nothing that scores.
checked : List(Item) -> List({ item : Item, verdict : Verdict, is_in_sight : Bool })
checked = |items| items.map(|item| { item, verdict: Verdict.decide(item, 0, test_profile, { level: 8, can_salvage: False }), is_in_sight: True })

names : List(Next.Step) -> List(Str)
names = |found|
	found.map(
		|step|
			match step {
				PointAtGear => "gear"
				Wear(items) => "wear ${items.map(|item| item.name) |> Str.join_with(", ")}"
				CheckBag(_) => "bag"
				UseOrb({ orb, item, .. }) => "${orb} on ${item.name}"
				UseRune({ rune: used, item, .. }) => "${used.name} in ${item.name}"
				LevelUp({ level_to_reach, .. }) => "reach ${level_to_reach.to_str()}"
				CountOrbs => "count"
				SeeRunes => "see runes"
			},
	)

# With everything to do, only the most useful is said.
busy : Next.Known
busy = { ..all_done, worn: [boots, belt], unsure_of: ["left ring"], checked: checked([better_boots]), has_unchecked: True, orbs: a_few }

expect names(next_steps(busy)) == ["gear", "wear Good Boots", "bag"]
expect names(next_steps({ ..busy, unsure_of: [] })) == ["wear Good Boots", "bag", "Orb of Transmutation on Belt"]
expect names(next_steps({ ..busy, unsure_of: [], checked: [], orbs: Verdict.no_orbs })) == ["bag", "count"]
expect next_steps(all_done) == []

# Levelling comes after everything that can be done now, and before looking for more to do.
expect {
	behind = { ..busy, unsure_of: [], area: Ok({ level: 14, is_there: True }) }
	[behind, { ..behind, checked: [] }, { ..behind, checked: [], has_unchecked: False, orbs: Verdict.no_orbs }].map(|known| names(next_steps(known))) == [
		["wear Good Boots", "bag", "Orb of Transmutation on Belt"],
		["bag", "Orb of Augmentation on Boots", "reach 11"],
		["reach 11", "count"],
	]
}
expect [10, 11, Verdict.unknown_level].map(|level| names(next_steps({ ..all_done, level, area: Ok({ level: 14, is_there: False }) }))) == [["reach 11"], [], []]

# What was read last could be another item by now.
expect names(next_steps({ ..busy, unsure_of: ["boots"], has_unchecked: False })) == ["gear", "Orb of Transmutation on Belt"]

expect names(next_steps({ ..all_done, checked: checked([better_boots, best_boots]) })) == ["wear Best Boots"]
expect [8, Verdict.unknown_level].map(|level| next_steps({ ..all_done, level, checked: checked([better_boots]) })) == [Err(LevelIsFine), Ok(7)].map(|level_to_check| [Wear([{ name: "Good Boots", level_to_check }])])

# The item with the most good stats is worth the most, unless only another one's orb is at hand.
worn_gear : Next.Known
worn_gear = { ..all_done, worn: [life_flask, belt, boots], orbs: a_few }

expect names(next_steps(worn_gear)) == ["Orb of Augmentation on Boots"]
expect names(next_steps({ ..worn_gear, orbs_in_sight: ["Orb of Transmutation"] })) == ["Orb of Transmutation on Belt"]

with_rune : Next.Known
with_rune = { ..worn_gear, worn: worn_gear.worn.append(rare_gloves), checked: checked([rune]) }

expect names(next_steps(with_rune)) == ["Desert Rune in Gloves"]
expect names(next_steps({ ..with_rune, orbs_in_sight: ["Orb of Augmentation"] })) == ["Orb of Augmentation on Boots"]

# Orbs that wouldn't be used don't need counting.
expect names(next_steps({ ..worn_gear, orbs: Verdict.no_orbs })) == ["count"]

# Once the stash has shown that there are none, there's nothing to point at.
expect next_steps({ ..worn_gear, orbs: Verdict.no_orbs, has_counted_orbs: True }) == []

# A rune that isn't at hand comes last, because it's for good and has to be fetched.
expect {
	advice = |is_in_sight, orbs| names(next_steps({ ..worn_gear, worn: worn_gear.worn.append(rare_gloves), orbs, has_counted_orbs: True, stashed_runes: [{ rune, is_in_sight }] }))
	[advice(True, a_few), advice(False, a_few), advice(False, Verdict.no_orbs)] == [["Desert Rune in Gloves"], ["Orb of Augmentation on Boots"], ["Desert Rune in Gloves"]]
}
expect next_steps({ ..all_done, worn: [rare_gloves] }) == []

# The same rune is in the bag here, where it's out of sight.
expect {
	hidden = checked([rune]).map(|entry| { ..entry, is_in_sight: False })
	next_steps({ ..all_done, worn: [rare_gloves], checked: hidden }) == [UseRune({ rune, item: rare_gloves, stat: "+10% to Fire Resistance", rune_place: InBag })]
}

# The rune tab is only worth opening for gear that a rune could go in.
expect [rare_gloves, boots].map(|item| names(next_steps({ ..all_done, worn: [item], has_counted_orbs: True, has_seen_runes: False }))) == [["see runes"], []]
expect next_steps({ ..all_done, worn: [rare_gloves], has_seen_runes: False }) == []

# An orb goes on what's worn before it goes on a find that could be better, unless only the find's is at
# hand. Nothing is improved that may have been replaced.
expect {
	full = |class, life| test_item("${class}\nRarity: Magic\nThing of Life\n--------\n+${life} to maximum Life\n+1 to Accuracy")
	mitts = test_item("Gloves\nRarity: Normal\nMitts")
	dressed = { ..all_done, worn: [full("Gloves", "4"), full("Belts", "9")], orbs: a_few }
	verdicts = Upgrade.judge({ worn: dressed.worn, found: [mitts], level: 8, can_salvage: False, orbs: a_few }, test_profile)
	with_mitts = { ..dressed, checked: verdicts.map(|verdict| { item: mitts, verdict, is_in_sight: True }) }
	with_boots = { ..with_mitts, worn: dressed.worn.append(boots) }
	[with_mitts, with_boots, { ..with_boots, orbs_in_sight: ["Orb of Transmutation"] }, { ..with_mitts, unsure_of: ["gloves"] }, { ..dressed, orbs: Verdict.no_orbs, checked: checked([mitts]) }].map(|known| names(next_steps(known))) == [["Orb of Transmutation on Mitts"], ["Orb of Augmentation on Boots"], ["Orb of Transmutation on Mitts"], ["gear"], ["count"]]
}
