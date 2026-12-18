import Fixture
import Item
import Kind
import Verdict
import Worn

## Decides which gear to use orbs on. An item that's no better than what's worn can still be worth
## one, if a good stat or two would change that. Which stat an orb adds is up to chance.
Upgrade :: [].{

	## What's worn, the items that were found, and what there is to improve them with.
	Known : { worn : List(Item), found : List(Item), level : U64, can_salvage : Bool, orbs : Verdict.Orbs }

	## An orb for an item that's worn, or that was found, by its place in that list. It takes this many
	## more good stats to beat what's worn, or none if it already does.
	Use : { orb : Verdict.Orb, item : Item, place : [Worn, Found(U64)], missing_stats : U64 }

	## The best uses of the orbs, with the best first. Each item takes its orb out of what the ones
	## before it leave, so whatever says where an orb goes has to go by this.
	uses : Known, Verdict.Profile -> List(Use)
	uses = |known, profile| share_out(known, judge_each(known, profile), profile)

	## What's worn, without what's about to be replaced. Nothing that can't be undone is worth it on that.
	staying : Known, Verdict.Profile -> List(Item)
	staying = |known, profile| staying_beside(next_worn(known, judge_each(known, profile), profile), known.worn, profile)

	## The best item that was found for each slot, to wear now or soon.
	replacements : Known, Verdict.Profile -> List(Item)
	replacements = |known, profile| next_worn(known, judge_each(known, profile), profile).map(|{ item, .. }| item)

	## What to do with each item that was found, in the same order. They share the orbs, so only as
	## many are upgrades as those can serve.
	judge : Known, Verdict.Profile -> List(Verdict)
	judge = |known, profile| {
		judged = judge_each(known, profile)
		chosen = share_out(known, judged, profile)
		judged.map_with_index(
			|{ verdict, .. }, place|
				match chosen.find_first(|use| use.place == Found(place)) {
					Ok({ orb, missing_stats: 0, .. }) => { ..verdict, orb_tip: Ok(tip_for(orb, known.orbs)) }
					Ok({ orb, missing_stats, .. }) => { ..verdict, action: Upgrade, reason: WouldBeat({ missing_stats, level_to_check: Err(LevelIsFine) }), orb_tip: Ok(tip_for(orb, known.orbs)) }
					Err(_) => verdict
				},
		)
	}

	## What to do with one more item, next to the others that were found.
	decide : Item, Known, Verdict.Profile -> Verdict
	decide = |item, known, profile| Upgrade.judge({ ..known, found: known.found.append(item) }, profile).last() ?? judge_alone(item, known, profile)

	## The orb to use next on an item that's worn.
	improve : Item, Known, Verdict.Profile -> Verdict.OrbTip
	improve = |item, known, profile|
		Upgrade.uses(known, profile)
			.find_first(|use| use.place == Worn and Worn.holds([use.item], { item, profile }))
			.map_ok(|{ orb, .. }| tip_for(orb, known.orbs))
			.map_err(|_| NoOrb)

	## Whether an item for sale is worth its price as it is, or to use an orb on. That can go wrong, so
	## one more good stat has to be enough, for a quarter of the gold at most.
	buy : Item, { price : Try(U64, [Unclear]), gold : Try(U64, [Unclear]) }, Known, Verdict.Profile -> Verdict
	buy = |item, { price, gold }, known, profile| {
		{ worn, found, level, can_salvage, orbs } = known
		{ missing_gold, is_cheap } = match (price, gold) {
			(Ok(cost), Ok(owned)) => { missing_gold: cost.minus_saturated(owned), is_cheap: cost <= Upgrade.gold_to_risk(owned) }
			_ => { missing_gold: 0, is_cheap: False }
		}
		as_it_is = Verdict.buy(item, { worn_score: Worn.score_to_beat(worn, { item, profile }), profile, player: { level, can_salvage, gear: Worn.beside(worn, { item, profile }) }, missing_gold })
		upgrade = Upgrade.uses({ ..known, found: found.append(item) }, profile).find_first(|{ place, missing_stats, .. }| place == Found(found.len()) and missing_stats == 1)
		match upgrade {
			Ok({ orb, .. }) if is_cheap => {
				level_to_check = if (level == Verdict.unknown_level and item.level_needed > 0) Ok(item.level_needed) else Err(LevelIsFine)
				{ ..as_it_is, action: BuyToUpgrade, reason: WouldBeat({ missing_stats: 1, level_to_check }), orb_tip: Ok(tip_for(orb, orbs)) }
			}
			_ => as_it_is
		}
	}

	## The most gold to spend on something that can turn out to be no use.
	gold_to_risk : U64 -> U64
	gold_to_risk = |owned| owned // share_to_risk

	## How much gold there has to be before a price isn't more than that.
	gold_needed_to_risk : U64 -> U64
	gold_needed_to_risk = |price| price * share_to_risk

	## The gear to add a socket to with an Artificer's Orb, with the best first. A weapon gets the most
	## out of a rune.
	without_socket : Known, Verdict.Profile -> List(Item)
	without_socket = |known, profile| {
		gear = gear_to_keep(known, next_worn(known, judge_each(known, profile), profile), profile)
			.map(|{ item, .. }| item)
			.keep_if(|item| item.socket == NoSocket and !item.is_corrupted and Verdict.is_keeper(item, profile))
		weapons = gear.keep_if(|item| Kind.is_martial(item.class) or Kind.is_caster(item.class))
		weapons.concat(gear.keep_if(|item| Kind.is_armour(item.class)))
	}

	## An orb the crafting menu can show, going by its name there.
	MenuOrb : [Counted(Verdict.Orb), Artificers, Unknown]

	## Which orb the crafting menu shows, going by its name there.
	menu_orb : Str -> MenuOrb
	menu_orb = |name|
		match Verdict.orb_named(name) {
			Ok(orb) => Counted(orb)
			Err(NotAnOrb) if name == "Artificer's Orb" => Artificers
			Err(NotAnOrb) => Unknown
		}

	## Why to use an orb in the crafting menu or not, for `Cards` to word. What to do with the item as it
	## is can be the reason. The game says why it refuses an orb.
	Reason : [
		NotForBuild,
		UnknownOrb,
		Adds({ orb : Verdict.Orb, good_stats : U64 }),
		WouldBeat({ missing_stats : U64, level_to_check : Try(U64, [LevelIsFine]) }),
		LastOne,
		TooFewGoodStats,
		RoomForAugmentation,
		BetterInBag,
		NeedsItMore({ name : Str, class : Str, is_worn : Bool }),
		NeedsTwoGoodStats,
		AddsSocket,
		AsItIs(Verdict.Reason),
		Refused(Str),
	]

	## Whether to use an orb on an item in the crafting menu.
	craft : MenuOrb, Item, Known, Verdict.Profile -> { action : Verdict.Action, reason : Reason }
	craft = |in_menu, item, known, profile| {
		if !Verdict.suits(item, profile) {
			return { action: SaveIt, reason: NotForBuild }
		}
		match in_menu {
			Artificers => add_socket(item, known, profile)
			Unknown => { action: YourCall, reason: UnknownOrb }
			Counted(orb) => {
				# The menu only lets an orb be used that's owned, on an item with room for what it adds.
				count = Verdict.count_of(known.orbs, orb)
				orbs = if (count == 0) Verdict.with_count(known.orbs, { orb, count: 2 }) else known.orbs
				target = if (orb == Regal) item else { ..item, modifier_lines: 1 }
				is_same = |other| Worn.holds([other], { item, profile })
				about = if known.worn.any(is_same) {
					{ ..known, orbs, worn: known.worn.map(|other| if (is_same(other)) target else other) }
				} else {
					{ ..known, orbs, found: known.found.append(target) }
				}
				fitting_orb = next_orb(target, profile, orbs)
				good_stats = Verdict.count_good_stats(item, profile)
				all_uses = Upgrade.uses(about, profile)
				match all_uses.find_first(|use| use.item == target) {
					Ok({ orb: best_orb, missing_stats, .. }) if best_orb == orb => { action: UseIt, reason: if (missing_stats == 0) Adds({ orb, good_stats }) else WouldBeat({ missing_stats, level_to_check: Err(LevelIsFine) }) }
					_ if fitting_orb.is_err() => { action: SaveIt, reason: if (orb == Exalted and count == 1 and good_stats >= 3) LastOne else TooFewGoodStats }
					_ if fitting_orb != Ok(orb) => { action: SaveIt, reason: RoomForAugmentation }
					_ => { action: SaveIt, reason: why_not(target, about, { all_uses, orb }, profile) }
				}
			}
		}
	}
}

## Whether to use an Artificer's Orb on an item. How many there are is only known from a stack in the
## bag, so otherwise it counts as the only one.
add_socket : Item, Upgrade.Known, Verdict.Profile -> { action : Verdict.Action, reason : Upgrade.Reason }
add_socket = |item, known, profile| {
	is_same = |other| Worn.holds([other], { item, profile })
	about = if (known.worn.any(is_same)) known else { ..known, found: known.found.append(item) }
	waiting = Upgrade.without_socket(about, profile)
	count = known.found.keep_if(|other| other.name == "Artificer's Orb").map(|stack| stack.stack_size).sum().max(1)
	is_kept = gear_to_keep(about, next_worn(about, judge_each(about, profile), profile), profile).any(|gear| is_same(gear.item))
	if !Verdict.is_keeper(item, profile) {
		{ action: SaveIt, reason: NeedsTwoGoodStats }
	} else if !is_kept {
		{ action: SaveIt, reason: if (known.worn.any(is_same)) BetterInBag else AsItIs(judge_alone(item, known, profile).reason) }
	} else {
		match waiting.first() {
			Ok(first) if (waiting.find_first_index(is_same) ?? waiting.len()) >= count => { action: SaveIt, reason: NeedsItMore({ name: first.name, class: first.class, is_worn: known.worn.contains(first) }) }
			_ => { action: UseIt, reason: AddsSocket }
		}
	}
}

## Why an orb that suits an item goes to something else.
why_not : Item, Upgrade.Known, { all_uses : List(Upgrade.Use), orb : Verdict.Orb }, Verdict.Profile -> Upgrade.Reason
why_not = |item, known, { all_uses, orb }, profile| {
	is_worn = known.worn.contains(item)
	verdict = judge_alone(item, known, profile)
	gap = verdict.worn_score - verdict.score
	in_bag = next_worn(known, judge_each(known, profile), profile).map(|other| other.item).concat(all_uses.keep_if(|use| use.place != Worn).map(|use| use.item))
	has_better = if (is_worn) !Upgrade.staying(known, profile).contains(item) else in_bag.any(|other| other != item and Kind.compete(other.class, item.class))
	could_use_it = is_worn or verdict.action == Wear or use_on_find({ item, gap }, known, profile).is_ok()
	match all_uses.find_first(|use| use.orb == orb) {
		_ if has_better => BetterInBag
		Ok(first) if could_use_it => NeedsItMore({ name: first.item.name, class: first.item.class, is_worn: first.place == Worn })
		_ => AsItIs(verdict.reason)
	}
}

## What to do with each item that was found, without any orbs.
judge_each : Upgrade.Known, Verdict.Profile -> List({ item : Item, verdict : Verdict })
judge_each = |known, profile| known.found.map(|item| { item, verdict: judge_alone(item, known, profile) })

judge_alone : Item, Upgrade.Known, Verdict.Profile -> Verdict
judge_alone = |item, { worn, level, can_salvage, .. }, profile| Verdict.decide(item, { worn_score: Worn.score_to_beat(worn, { item, profile }), profile, player: { level, can_salvage, gear: Worn.beside(worn, { item, profile }) } })

tip_for : Verdict.Orb, Verdict.Orbs -> { orb : Verdict.Orb, last_count : U64 }
tip_for = |orb, orbs| { orb, last_count: Verdict.count_of(orbs, orb) }

## It leaves enough for anything else that comes up.
share_to_risk : U64
share_to_risk = 4

## With this many of an orb, one can go on something less certain.
several : U64
several = 3

## How many good stats an item has to have for an orb, going by how many of that there are.
needed : U64, U64 -> U64
needed = |usually, count| if (count >= several) usually - 1 else usually

## The orb that can make the most of an item, if any. The more there are, the fewer good stats it
## takes. The last Exalted Orb is kept, and a flask can't be yellow.
next_orb : Item, Verdict.Profile, Verdict.Orbs -> Try(Verdict.Orb, [NoOrb])
next_orb = |item, profile, orbs| {
	good_stats = Verdict.count_good_stats(item, profile)
	if item.is_corrupted or !item.is_identified or !Verdict.suits(item, profile) {
		return Err(NoOrb)
	}
	match item.rarity {
		Normal if orbs.transmutation > 0 => Ok(Transmutation)
		Magic if good_stats >= needed(1, orbs.augmentation) and item.has_room() and orbs.augmentation > 0 => Ok(Augmentation)
		Magic if good_stats >= needed(2, orbs.regal) and !Kind.is_flask(item.class) and orbs.regal > 0 => Ok(Regal)
		Rare if good_stats >= needed(3, orbs.exalted) and item.has_room() and orbs.exalted > 1 => Ok(Exalted)
		Normal | Magic | Rare | Unique | Currency | Gem | Other(_) => Err(NoOrb)
	}
}

## The orb that can add another stat after one of the common ones has added a good one.
orb_after : Verdict.Orb, Item, Verdict.Profile, Verdict.Orbs -> Try(Verdict.Orb, [NoOrb])
orb_after = |orb, item, profile, orbs|
	match orb {
		Transmutation if orbs.augmentation > 0 => Ok(Augmentation)
		Augmentation if orbs.regal > 0 and Verdict.count_good_stats(item, profile) + 1 >= needed(2, orbs.regal) => Ok(Regal)
		Transmutation | Augmentation | Regal | Exalted => Err(NoOrb)
	}

## What's kept for a higher level is about to be worn when it's this close.
levels_ahead : U64
levels_ahead = 2

## The best item that was found for each slot, if it can be worn now or soon.
next_worn : Upgrade.Known, List({ item : Item, verdict : Verdict }), Verdict.Profile -> List({ item : Item, place : U64, is_wearable : Bool })
next_worn = |known, judged, profile|
	judged
		.map_with_index(|{ item, verdict }, place| { item, place, is_wearable: verdict.action == Wear, gap: verdict.worn_score - verdict.score })
		.keep_if(|{ item, is_wearable, .. }| is_wearable or judge_alone(item, { ..known, level: known.level + levels_ahead }, profile).action == Wear)
		.sort_by(|{ gap, .. }| gap)
		.fold([], |best, { item, place, is_wearable, .. }| if (best.any(|other| Kind.compete(item.class, other.item.class))) best else best.append({ item, place, is_wearable }))

staying_beside : List({ item : Item, place : U64, is_wearable : Bool }), List(Item), Verdict.Profile -> List(Item)
staying_beside = |replacements, worn, profile| worn.drop_if(|item| replacements.any(|other| Worn.replaced_by(worn, { item: other.item, profile }).contains(item)))

## What's worn or about to be, with the best first. The more an item's own stats are worth, the longer
## it lasts. Flasks come last.
gear_to_keep : Upgrade.Known, List({ item : Item, place : U64, is_wearable : Bool }), Verdict.Profile -> List({ item : Item, place : [Worn, Found(U64)] })
gear_to_keep = |{ worn, .. }, replacements, profile| {
	about_to_be_worn = replacements.keep_if(|{ is_wearable, .. }| is_wearable).map(|{ item, place, .. }| { item, place: Found(place) })
	gear = staying_beside(replacements, worn, profile)
		.map(|item| { item, place: Worn })
		.concat(about_to_be_worn)
		.sort_by_reversed(|{ item, .. }| Verdict.worth_of_own(item, profile))
	gear.drop_if(|{ item, .. }| Kind.is_flask(item.class)).concat(gear.keep_if(|{ item, .. }| Kind.is_flask(item.class)))
}

## Hands out the orbs. They add the most to what's worn, or is about to be, so that comes first. The
## closest find for each slot comes after.
share_out : Upgrade.Known, List({ item : Item, verdict : Verdict }), Verdict.Profile -> List(Upgrade.Use)
share_out = |known, judged, profile| {
	replacements = next_worn(known, judged, profile)
	on_gear = gear_to_keep(known, replacements, profile).fold(
		{ chosen: [], spare: known.orbs },
		|before, { item, place }| {
			match next_orb(item, profile, before.spare) {
				Ok(orb) => { chosen: before.chosen.append({ orb, item, place, missing_stats: 0 }), spare: Verdict.use_one(before.spare, orb) }
				Err(NoOrb) => before
			}
		},
	)
	judged
		.map_with_index(|{ item, verdict }, place| { item, place, gap: verdict.worn_score - verdict.score })
		.sort_by(|{ gap, .. }| gap)
		.fold(
			{ chosen: on_gear.chosen, spare: on_gear.spare, served: replacements.map(|{ item, .. }| item) },
			|before, { item, place, gap }|
				match use_on_find({ item, gap }, { ..known, orbs: before.spare }, profile) {
					Ok({ orb, then, missing_stats }) if !before.served.any(|other| Kind.compete(item.class, other.class)) => {
						spare = Verdict.use_one(before.spare, orb)
						{
							chosen: before.chosen.append({ orb, item, place: Found(place), missing_stats }),
							spare: then.map_ok(|next| Verdict.use_one(spare, next)) ?? spare,
							served: before.served.append(item),
						}
					}
					_ => before
				},
		)
		.chosen
}

## The orb that could make a find better than what's worn, and the one to follow it if it takes two.
## Only the common ones are worth using when it does. A good stat is taken to be worth what it usually is.
use_on_find : { item : Item, gap : Dec }, Upgrade.Known, Verdict.Profile -> Try({ orb : Verdict.Orb, then : Try(Verdict.Orb, [NoOrb]), missing_stats : U64 }, [NotWorthIt])
use_on_find = |{ item, gap }, { worn, level, orbs, .. }, profile| {
	orb = next_orb(item, profile, orbs) ? |_| NotWorthIt
	{ worth, is_common } = usual_stat_on(worn, profile)
	has_good_stat = [item].concat(Worn.replaced_by(worn, { item, profile })).any(|either| Verdict.count_good_stats(either, profile) > 0)
	then = orb_after(orb, item, profile, orbs)

	# A flask is mostly worth what it recovers, which says nothing about its stats.
	if !has_good_stat or !Verdict.missing_for(item, level).is_empty() or Kind.is_flask(item.class) {
		Err(NotWorthIt)
	} else if worth > gap {
		Ok({ orb, then: Err(NoOrb), missing_stats: 1 })
	} else if worth * 2 > gap and is_common and Verdict.count_of(orbs, orb) >= several and then.is_ok() {
		Ok({ orb, then, missing_stats: 2 })
	} else {
		Err(NotWorthIt)
	}
}

## What a good stat is worth by now, going by the one in the middle of those on the worn gear, and
## whether at least a third of the stats there are good.
usual_stat_on : List(Item), Verdict.Profile -> { worth : Dec, is_common : Bool }
usual_stat_on = |worn, profile| {
	worths = worn.drop_if(|item| Kind.is_flask(item.class) or item.rarity == Unique).join_map(|item| item.modifiers.map(|modifier| Verdict.worth_of(modifier, { item, profile })))
	good = worths.keep_if(|worth| worth > 0).sort_by(|worth| worth)
	{ worth: good.get(good.len() // 2) ?? 0, is_common: good.len() * 3 >= worths.len() }
}

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: ["Wands", "Boots", "Gloves", "Belts", "Rings", "Life Flasks"].map(|class| { class, needs_energy_shield: False }),
	weights: [{ stat: "+# to maximum Life", weight: 1 }, { stat: "+# to maximum Mana", weight: 1 }, { stat: "+# to Spirit", weight: 1 }],
}

test_item : Str -> Item
test_item = |text| Fixture.item("Item Class: ${text}")

## A blue item with room for a prefix, and a yellow one with room for any.
blue : Str, Str -> Item
blue = |class, stats| test_item("${class}\nRarity: Magic\nThing of Skill\n--------\n${stats}")

yellow : Str, Str -> Item
yellow = |class, stats| test_item("${class}\nRarity: Rare\nGood Thing\nThing\n--------\n${stats}")

life : U64 -> Str
life = |amount| "+${amount.to_str()} to maximum Life"

one_each : Verdict.Orbs
one_each = { transmutation: 1, augmentation: 1, regal: 1, exalted: 1 }

ten_each : Verdict.Orbs
ten_each = { transmutation: 10, augmentation: 10, regal: 10, exalted: 10 }

## A good stat on this gear is usually worth 10, and all of it is full.
known : Upgrade.Known
known = { worn: [yellow("Boots", "+10 to maximum Life\n+10 to maximum Mana\n+10 to Spirit\n+9 to maximum Life\n+10 to maximum Life\n+11 to maximum Mana")], found: [], level: 8, can_salvage: False, orbs: one_each }

wearing : Str, Str -> Upgrade.Known
wearing = |class, stats| { ..known, worn: known.worn.append(yellow(class, "${stats}\n+1 to Accuracy\n+1 to Accuracy\n+1 to Accuracy\n+1 to Accuracy\n+1 to Accuracy")) }

advice : Item, Upgrade.Known -> (Verdict.Action, Try(Verdict.Orb, [NoOrb]))
advice = |item, about| {
	verdict = Upgrade.decide(item, about, test_profile)
	(verdict.action, verdict.orb_tip.map_ok(|tip| tip.orb))
}

## Says that this many more good stats would beat what's worn.
beat : U64 -> Verdict.Reason
beat = |missing_stats| WouldBeat({ missing_stats, level_to_check: Err(LevelIsFine) })

# Gloves with 5 life are as good as any with 14 after one more stat, but not with 15.
expect [14, 15].map(|amount| advice(blue("Gloves", life(5)), wearing("Gloves", life(amount)))) == [(Upgrade, Ok(Augmentation)), (Disenchant, Err(NoOrb))]
expect Upgrade.decide(blue("Gloves", life(5)), { ..wearing("Gloves", life(14)), orbs: { ..one_each, augmentation: 2 } }, test_profile).orb_tip == Ok({ orb: Augmentation, last_count: 2 })

# With three of a common orb, it can take two more stats.
expect {
	far = |amount, augmentation| Upgrade.decide(blue("Gloves", life(5)), { ..wearing("Gloves", life(amount)), orbs: { ..one_each, augmentation } }, test_profile)
	[far(24, 2).action, far(25, 3).action] == [Disenchant, Disenchant]
}
expect {
	far = |amount, augmentation| Upgrade.decide(blue("Gloves", life(5)), { ..wearing("Gloves", life(amount)), orbs: { ..one_each, augmentation } }, test_profile)
	[far(24, 3).reason, far(14, 3).reason] == [beat(2), beat(1)]
}

# That's too hopeful when less than a third of the worn stats are good: 7 of 21 here, and then of 22.
expect {
	among = |others| {
		poor_gear = [Str.join_with(List.repeat("+1 to Accuracy", others), "\n")].map(|stats| yellow("Belts", stats))
		gloves = yellow("Gloves", "+24 to maximum Life")
		advice(blue("Gloves", life(5)), { ..known, worn: known.worn.concat(poor_gear).append(gloves), orbs: ten_each }).0
	}
	[among(14), among(15)] == [Upgrade, Disenchant]
}

# A Regal Orb takes two good stats, or one with three orbs. It only counts on one more.
expect {
	full = |stats, worn, regal| advice(blue("Gloves", stats), { ..wearing("Gloves", life(worn)), orbs: { ..one_each, augmentation: 0, regal } }).0
	two_good = "+5 to maximum Life\n+5 to maximum Mana"
	one_good = "+10 to maximum Life\n+5 to Accuracy"
	[full(two_good, 19, 1), full(two_good, 20, 10), full(one_good, 19, 2), full(one_good, 19, 3)] == [Upgrade, Disenchant, Disenchant, Upgrade]
}

# An Exalted Orb takes three, or two with three orbs, and the last one is kept.
expect {
	worth_it = |stats, exalted| advice(yellow("Gloves", stats), { ..wearing("Gloves", life(19)), orbs: { ..Verdict.no_orbs, exalted } }).0
	two_good = "+5 to maximum Life\n+5 to maximum Mana"
	[worth_it("${two_good}\n+1 to Spirit", 1), worth_it("${two_good}\n+1 to Spirit", 2), worth_it(two_good, 2), worth_it(two_good, 3)] == [Disenchant, Upgrade, Disenchant, Upgrade]
}

# An orb is no use on an item that's full, corrupted, for another build, or for a higher level or more
# of an attribute.
expect [
	blue("Gloves", "+5 to maximum Life\n+1 to Accuracy"),
	blue("Gloves", "+5 to maximum Life\nCorrupted"),
	blue("Helmets", life(5)),
	blue("Gloves", "Requires: Level 9\n+5 to maximum Life"),
	blue("Gloves", "Requires: 9 (unmet) Str\n+5 to maximum Life"),
	blue("Life Flasks", life(5)),
].map(|item| advice(item, { ..wearing(item.class, life(5)), orbs: { ..one_each, regal: 0 } }).0) == [Disenchant, Disenchant, Disenchant, Disenchant, Disenchant, Disenchant]

# Nothing is known to be good about either of these.
expect advice(test_item("Gloves\nRarity: Normal\nThing"), { ..known, worn: known.worn.append(blue("Gloves", "+1 to Accuracy\n+1 to Accuracy")) }).0 == Sell
expect advice(test_item("Gloves\nRarity: Normal\nThing"), wearing("Gloves", life(5))) == (Upgrade, Ok(Transmutation))

# What an item replaces can be what makes it wearable, when it gives an attribute the item needs. Gems
# can need it too, but a loss of less than 5 is too small to say.
expect {
	reasons = |requirements, stats| {
		gloves = blue("Gloves", "Requires: ${requirements}\n+15 to maximum Life")
		about = { ..known, worn: [yellow("Gloves", "+5 to maximum Life\n${stats}"), yellow("Belts", "+9 to Intelligence")] }
		[Upgrade.decide(gloves, about, test_profile).reason, Upgrade.buy(gloves, { price: Ok(1), gold: Ok(100) }, about, test_profile).reason]
	}
	intelligence = { name: Intelligence, amount: 20, is_unmet: False }
	strength = { name: Strength, amount: 9, is_unmet: False }
	[reasons("Level 5, 20 Int", "+9 to Intelligence"), reasons("20 Int, 9 Str", "+9 to all Attributes"), reasons("20 Int", "+9 to Strength"), reasons("Level 5", "+9 to Intelligence"), reasons("Level 5", "+4 to Intelligence"), reasons("20 (unmet) Int", "+9 to Intelligence")] == [
		List.repeat(BetterIfYouKeep([intelligence]), 2),
		List.repeat(BetterIfYouKeep([intelligence, strength]), 2),
		List.repeat(BetterButLoses({ attributes: [strength], is_needed_by_gear: False }), 2),
		List.repeat(BetterButLoses({ attributes: [{ name: Intelligence, amount: 9, is_unmet: False }], is_needed_by_gear: False }), 2),
		[Better, Better],
		List.repeat(Needs({ missing: [Attribute({ ..intelligence, is_unmet: True })], near: [{ name: Intelligence, passives: 1 }] }), 2),
	]
}

## What each of some items would be.
actions : List(Item), Upgrade.Known -> List(Verdict.Action)
actions = |found, about| Upgrade.judge({ ..about, found }, test_profile).map(|verdict| verdict.action)

well_dressed : Upgrade.Known
well_dressed = { ..known, worn: wearing("Gloves", life(14)).worn.append(yellow("Belts", "+14 to maximum Life\n${Str.join_with(List.repeat("+1 to Accuracy", 5), "\n")}")) }

# The closest one gets the only orb. With more, each slot gets one.
expect {
	found = [blue("Gloves", life(5)), blue("Belts", life(6)), blue("Gloves", life(7)), blue("Gloves", life(7))]
	owning = |augmentation| actions(found, { ..well_dressed, orbs: { ..one_each, augmentation } })
	[owning(0), owning(1), owning(2), owning(9)] == [List.repeat(Disenchant, 4), [Disenchant, Disenchant, Upgrade, Disenchant], [Disenchant, Upgrade, Upgrade, Disenchant], [Disenchant, Upgrade, Upgrade, Disenchant]]
}

# What's worn needs the orb more, and so does what's about to be, which is better to begin with.
expect {
	find = blue("Gloves", life(7))
	with_ring = { ..well_dressed, worn: well_dressed.worn.append(blue("Rings", life(10))) }
	actions([find], with_ring) == [Disenchant]
}
expect {
	find = blue("Gloves", life(7))
	better_belt = blue("Belts", life(15))
	actions([find, better_belt], well_dressed) == [Disenchant, Wear]
}
expect {
	better_belt = blue("Belts", life(15))
	actions([blue("Belts", life(14)), better_belt], { ..well_dressed, orbs: ten_each }) == [Disenchant, Wear]
}
expect advice(blue("Belts", life(15)), well_dressed) == (Wear, Ok(Augmentation))

## What the card says about some gloves for sale, with 100 gold.
for_sale : Item, { price : U64, about : Upgrade.Known } -> { action : Verdict.Action, reason : Verdict.Reason, orb : Try(Verdict.Orb, [NoOrb]) }
for_sale = |item, { price, about }| {
	{ action, reason, orb_tip, .. } = Upgrade.buy(item, { price: Ok(price), gold: Ok(100) }, about, test_profile)
	{ action, reason, orb: orb_tip.map_ok(|tip| tip.orb) }
}

no_better : { action : Verdict.Action, reason : Verdict.Reason, orb : Try(Verdict.Orb, [NoOrb]) }
no_better = { action: DontBuy, reason: Recycle(NoBetter), orb: Err(NoOrb) }

# Only a cheap item is worth the risk, when one stat is enough and the orb is there to be used.
expect {
	gloves = blue("Gloves", life(5))
	near = wearing("Gloves", life(14))
	[for_sale(gloves, { price: 25, about: near }), for_sale(gloves, { price: 26, about: near }), for_sale(gloves, { price: 25, about: { ..wearing("Gloves", life(24)), orbs: ten_each } }), for_sale(gloves, { price: 25, about: { ..near, orbs: Verdict.no_orbs } }), for_sale(gloves, { price: 25, about: { ..near, found: [blue("Gloves", life(6))] } })] == [{ action: BuyToUpgrade, reason: beat(1), orb: Ok(Augmentation) }, no_better, no_better, no_better, no_better]
}
expect for_sale(blue("Gloves", "Requires: Level 8\n+5 to maximum Life"), { price: 1, about: { ..wearing("Gloves", life(14)), level: Verdict.unknown_level } }).reason == WouldBeat({ missing_stats: 1, level_to_check: Ok(8) })
expect for_sale(blue("Gloves", life(15)), { price: 100, about: wearing("Gloves", life(14)) }).action == Buy
expect Upgrade.buy(blue("Gloves", life(5)), { price: Err(Unclear), gold: Ok(100) }, wearing("Gloves", life(14)), test_profile).action == DontBuy

suggested_for : Str -> Try(Verdict.Orb, [NoOrb])
suggested_for = |text| {
	item = test_item(text)
	Upgrade.improve(item, { ..known, worn: [item], orbs: { ..one_each, exalted: 2 } }, test_profile).map_ok(|tip| tip.orb)
}

# What's worn gets a common orb whenever there's room, but what its base comes with has to be told apart.
expect ["", " (implicit)"].map(|tag| suggested_for("Rings\nRarity: Magic\nRing of Skill\n--------\n+9 to Strength${tag}\n--------\n+9 to maximum Life")) == [Err(NoOrb), Ok(Augmentation)]
expect ["Rings", "Life Flasks"].map(|class| suggested_for("${class}\nRarity: Magic\nThing of Skill\n--------\n+9 to maximum Life\n+9 to maximum Mana")) == [Ok(Regal), Err(NoOrb)]

## What the crafting menu's card says about an orb on some gloves.
crafting : Str, Item, Upgrade.Known -> { action : Verdict.Action, reason : Upgrade.Reason }
crafting = |orb, item, about| Upgrade.craft(Upgrade.menu_orb(orb), item, about, test_profile)

# The menu shows any orb, and only some are counted.
expect ["Regal Orb", "Artificer's Orb", "Chaos Orb"].map(Upgrade.menu_orb) == [Counted(Regal), Artificers, Unknown]

# The menu agrees with the item's own card, even when the orbs haven't been counted.
expect [life(5), "+5 to Accuracy"].map(|stats| crafting("Orb of Augmentation", blue("Gloves", stats), { ..wearing("Gloves", life(14)), orbs: Verdict.no_orbs })) == [
	{ action: UseIt, reason: WouldBeat({ missing_stats: 1, level_to_check: Err(LevelIsFine) }) },
	{ action: SaveIt, reason: TooFewGoodStats },
]
expect crafting("Orb of Augmentation", blue("Gloves", "Requires: 9 (unmet) Str\n+15 to maximum Life"), wearing("Gloves", life(14))) == { action: SaveIt, reason: AsItIs(Needs({ missing: [Attribute({ name: Strength, amount: 9, is_unmet: True })], near: [{ name: Strength, passives: 1 }] })) }
expect {
	worn_gloves = blue("Gloves", "+5 to maximum Life\n+5 to Accuracy")
	about = { ..known, worn: [worn_gloves] }
	[crafting("Regal Orb", worn_gloves, about), crafting("Regal Orb", worn_gloves, { ..about, orbs: ten_each })] == [
		{ action: SaveIt, reason: TooFewGoodStats },
		{ action: UseIt, reason: Adds({ orb: Regal, good_stats: 1 }) },
	]
}
expect {
	worn_gloves = yellow("Gloves", "+5 to maximum Life\n+5 to maximum Mana\n+5 to Spirit")
	[1, 2].map(|exalted| crafting("Exalted Orb", worn_gloves, { ..known, worn: [worn_gloves], orbs: { ..one_each, exalted } }).reason) == [LastOne, Adds({ orb: Exalted, good_stats: 3 })]
}

# More energy shield is a good stat on armour, where it's part of the item's.
expect {
	worn_gloves = blue("Gloves", "Energy Shield: 30\n50% increased Energy Shield\n+5 to maximum Life")
	Upgrade.craft(Counted(Regal), worn_gloves, { ..known, worn: [worn_gloves] }, { ..test_profile, energy_shield_weight: 0.5 }).reason == Adds({ orb: Regal, good_stats: 2 })
}

# Gear the build doesn't wear is kept for another, whatever the orb.
expect {
	helmet = blue("Helmets", "+5 to maximum Life")
	[Counted(Augmentation), Artificers, Unknown].map(|orb| Upgrade.craft(orb, helmet, { ..known, worn: [helmet] }, test_profile)) == List.repeat({ action: SaveIt, reason: NotForBuild }, 3)
}

# The menu wouldn't offer an orb for a full item, so two lines must be from one modifier.
expect crafting("Orb of Augmentation", blue("Gloves", "+5 to maximum Life\n+5 to Accuracy"), wearing("Gloves", life(14))).action == UseIt

## Which items the orbs go on, in order.
served : List(Item), Upgrade.Known -> List(Str)
served = |worn, about| Upgrade.uses({ ..about, worn }, test_profile).map(|{ orb, item, .. }| "${Verdict.orb_name(orb)} on ${item.class}")

# What's worth the most goes first, not what has the most good stats. A flask comes last.
expect {
	strong_gloves = blue("Gloves", "+30 to maximum Life\n+1 to Accuracy")
	two_weak_stats = blue("Belts", "+5 to maximum Life\n+5 to maximum Mana")
	served([two_weak_stats, strong_gloves], { ..known, orbs: { ..Verdict.no_orbs, regal: 3 } }) == ["Regal Orb on Gloves", "Regal Orb on Belts"]
}
expect served([blue("Life Flasks", life(30)), blue("Gloves", life(5))], known) == ["Orb of Augmentation on Gloves"]

# What a belt comes with is there on any other like it, so it doesn't count.
expect served([blue("Belts", "+30 to maximum Life (implicit)\n--------\n+4 to maximum Life"), blue("Gloves", life(5))], known) == ["Orb of Augmentation on Gloves"]

# An Orb of Augmentation takes a good stat, or three orbs.
expect [2, 3].map(|augmentation| served([blue("Gloves", "+5 to Accuracy")], { ..known, orbs: { ..Verdict.no_orbs, augmentation } })) == [[], ["Orb of Augmentation on Gloves"]]

# An upgrade that takes two stats takes both orbs, so another can't count on the second one.
expect {
	about = |regal| { ..well_dressed, worn: well_dressed.worn.map(|item| if (item.class == "Boots") item else yellow(item.class, "+24 to maximum Life\n+1 to Accuracy")), orbs: { ..Verdict.no_orbs, augmentation: 9, regal } }
	[0, 1, 2].map(|regal| actions([blue("Gloves", life(6)), blue("Belts", life(5))], about(regal))) == [[Disenchant, Disenchant], [Upgrade, Disenchant], [Upgrade, Upgrade]]
}

# Worn gear gets nothing when there's something better in the bag to wear now or within two levels.
expect {
	gloves = blue("Gloves", life(5))
	better_at = |level| blue("Gloves", "Requires: Level ${level.to_str()}\n+50 to maximum Life\n+1 to Accuracy")
	[8, 10, 11].map(|level| served([gloves], { ..known, found: [better_at(level)] })) == [[], [], ["Orb of Augmentation on Gloves"]]
}
expect {
	gloves = blue("Gloves", life(5))
	better_at = |level| blue("Gloves", "Requires: Level ${level.to_str()}\n+50 to maximum Life\n+1 to Accuracy")
	[8, 10, 11].map(|level| Upgrade.staying({ ..known, worn: [gloves], found: [better_at(level)] }, test_profile)) == [[], [], [gloves]]
}
expect {
	gloves = blue("Gloves", life(5))
	better_at = |level| blue("Gloves", "Requires: Level ${level.to_str()}\n+50 to maximum Life\n+1 to Accuracy")
	crafting("Orb of Augmentation", gloves, { ..known, worn: [gloves], found: [better_at(10)] }) == { action: SaveIt, reason: BetterInBag }
}

# A better item that only lacks an attribute can take long to wear, so worn gear still gets the orb.
expect {
	gloves = blue("Gloves", life(5))
	lacking = { ..known, worn: [gloves], found: [blue("Gloves", "Requires: Level 8, 9 (unmet) Str\n+50 to maximum Life\n+1 to Accuracy")] }
	served([gloves], lacking) == ["Orb of Augmentation on Gloves"]
}
expect {
	gloves = blue("Gloves", life(5))
	lacking = { ..known, worn: [gloves], found: [blue("Gloves", "Requires: Level 8, 9 (unmet) Str\n+50 to maximum Life\n+1 to Accuracy")] }
	Upgrade.staying(lacking, test_profile) == [gloves]
}
expect {
	gloves = blue("Gloves", life(5))
	lacking = { ..known, worn: [gloves], found: [blue("Gloves", "Requires: Level 8, 9 (unmet) Str\n+50 to maximum Life\n+1 to Accuracy")] }
	crafting("Orb of Augmentation", gloves, lacking).action == UseIt
}

# The menu names what needs the orb more, but only when there isn't enough for both.
expect {
	gloves = blue("Gloves", life(5))
	saved_for = |other, augmentation| crafting("Orb of Augmentation", gloves, { ..known, worn: [gloves, other], orbs: { ..Verdict.no_orbs, augmentation } }).reason
	worn_for = |class| NeedsItMore({ name: "Thing of Skill", class, is_worn: True })
	[saved_for(blue("Boots", life(9)), 1), saved_for(blue("Belts", life(9)), 1), saved_for(blue("Rings", life(9)), 1), saved_for(blue("Belts", life(9)), 2)] == [worn_for("Boots"), worn_for("Belts"), worn_for("Rings"), Adds({ orb: Augmentation, good_stats: 1 })]
}

## Gear with two good stats, with or without a socket.
keeper : Str, { life : U64, others : Str } -> Item
keeper = |class, stats| blue(class, "${stats.others}+${stats.life.to_str()} to maximum Life\n+1 to maximum Mana")

# An Artificer's Orb goes on a weapon first, then on the armour that's worth the most. Anything else
# can't have a socket, and one is enough.
expect {
	wand = keeper("Wands", { life: 3, others: "" })
	gloves = keeper("Gloves", { life: 5, others: "" })
	boots = keeper("Boots", { life: 9, others: "" })
	about = { ..known, worn: [gloves, keeper("Rings", { life: 30, others: "" }), boots, wand] }
	Upgrade.without_socket(about, test_profile) == [wand, boots, gloves]
}
expect {
	open_gloves = keeper("Gloves", { life: 5, others: "Sockets: S\n--------\n" })
	Upgrade.without_socket({ ..known, worn: [open_gloves, blue("Boots", life(5)), keeper("Wands", { life: 5, others: "Corrupted\n" })] }, test_profile) == []
}

# The menu goes by the same order, and by how many there are in the bag.
expect {
	gloves = keeper("Gloves", { life: 5, others: "" })
	boots = keeper("Boots", { life: 9, others: "" })
	stack = test_item("Stackable Currency\nRarity: Currency\nArtificer's Orb\n--------\nStack Size: 2/20")
	about = { ..known, worn: [gloves, boots] }
	better_gloves = keeper("Gloves", { life: 50, others: "" })
	add_to = |item, found| crafting("Artificer's Orb", item, { ..about, found })
	[add_to(boots, []), add_to(gloves, []), add_to(gloves, [stack]), add_to(gloves, [stack, better_gloves]), add_to(blue("Gloves", life(50)), [])] == [
		{ action: UseIt, reason: AddsSocket },
		{ action: SaveIt, reason: NeedsItMore({ name: "Thing of Skill", class: "Boots", is_worn: True }) },
		{ action: UseIt, reason: AddsSocket },
		{ action: SaveIt, reason: BetterInBag },
		{ action: SaveIt, reason: NeedsTwoGoodStats },
	]
}
