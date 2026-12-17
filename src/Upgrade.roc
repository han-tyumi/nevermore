import Item
import Kind
import Verdict
import Worn

## Decides which gear to use orbs on. An item that's no better than what's worn can still be worth
## one, if a good stat or two would change that. Which stat an orb adds is up to chance.
Upgrade := [].{

	## What's worn, the items that were found, and what there is to improve them with.
	Known : { worn : List(Item), found : List(Item), level : U64, can_salvage : Bool, orbs : Verdict.Orbs }

	## What to do with each item that was found, in the same order. They share the orbs, so only as
	## many are upgrades as those can serve.
	judge : Known, Verdict.Profile -> List(Verdict)
	judge = |known, profile| {
		judged = judge_each(known, profile)
		chosen = choose(known, judged, profile)
		judged.map_with_index(
			|{ item, verdict }, place|
				match chosen.find_first(|choice| choice.place == place) {
					Ok({ orb, missing_stats, .. }) => { ..verdict, action: "Upgrade", reason: "${if (missing_stats == 1) "One more good stat" else "Two more good stats"} would beat yours.", orb_tip: tip_for(orb, known.orbs) }
					Err(_) if verdict.action == "Wear" => { ..verdict, orb_tip: Upgrade.improve(item, profile, known.orbs) }
					Err(_) => verdict
				},
		)
	}

	## What to do with one more item, next to the others that were found.
	decide : Item, Known, Verdict.Profile -> Verdict
	decide = |item, known, profile| Upgrade.judge({ ..known, found: known.found.append(item) }, profile).last().ok_or(judge_alone(item, known, profile))

	## The orb to use next on an item that's worn, or is about to be.
	improve : Item, Verdict.Profile, Verdict.Orbs -> Verdict.OrbTip
	improve = |item, profile, orbs| tip_for(next_orb(item, profile, orbs), orbs)

	## Whether an item for sale is worth its price as it is, or to use an orb on. That can go wrong, so
	## one more good stat has to be enough, for less than a quarter of the gold.
	buy : Item, { price : Try(U64, [Unclear]), gold : Try(U64, [Unclear]) }, Known, Verdict.Profile -> Verdict
	buy = |item, { price, gold }, known, profile| {
		{ worn, found, level, can_salvage, orbs } = known
		{ missing_gold, is_cheap } = match (price, gold) {
			(Ok(cost), Ok(owned)) => { missing_gold: cost.minus_saturated(owned), is_cheap: cost * 4 < owned }
			_ => { missing_gold: 0, is_cheap: False }
		}
		as_it_is = Verdict.buy(item, Worn.score_to_beat(worn, item, profile), profile, { player: { level, can_salvage }, missing_gold })
		with_others = { ..known, found: found.append(item) }
		upgrade = choose(with_others, judge_each(with_others, profile), profile).find_first(|{ place, missing_stats, .. }| place == found.len() and missing_stats == 1)
		match upgrade {
			Ok({ orb, .. }) if is_cheap => {
				level_to_check = if (level == Verdict.unknown_level and item.level_needed > 0) " if you're level ${item.level_needed.to_str()}" else ""
				{ ..as_it_is, action: "Buy to upgrade", reason: "One more good stat would beat yours${level_to_check}.", orb_tip: tip_for(orb, orbs) }
			}
			_ => as_it_is
		}
	}

	## Whether to use an orb on an item in the crafting menu.
	craft : Str, Item, Known, Verdict.Profile -> { action : Str, reason : Str }
	craft = |orb, item, known, profile|
		if !(Verdict.suits(item, profile)) {
			{ action: "Save it", reason: "This build doesn't use the item." }
		} else if orb == "Artificer's Orb" and Verdict.is_keeper(item, profile) {
			{ action: "Use it", reason: "It adds a socket for a rune." }
		} else if orb == "Artificer's Orb" {
			{ action: "Save it", reason: "Use it on a yellow item you'll keep for a while." }
		} else if !(Verdict.orb_names.contains(orb)) {
			{ action: "Your call", reason: "I don't know this one yet." }
		} else {
			# The menu only lets an orb be used that's owned, on an item with room for what it adds.
			count = Verdict.count_of(known.orbs, orb)
			orbs = if (count == 0) Verdict.with_count(known.orbs, orb, 2) else known.orbs
			target = if (orb == "Regal Orb") item else { ..item, modifier_lines: 1 }
			fitting_orb = next_orb(target, profile, orbs)
			verdict = Upgrade.decide(target, { ..known, orbs, can_salvage: True }, profile)
			good_stats = Verdict.count_good_stats(item, profile)
			is_worn = Worn.holds(known.worn, item, profile)
			if !(is_worn) and verdict.action == "Upgrade" and verdict.orb_tip.orb == orb {
				{ action: "Use it", reason: verdict.reason }
			} else if fitting_orb.is_empty() {
				{ action: "Save it", reason: if (orb == "Exalted Orb" and count == 1 and good_stats >= 3) "It's your last one." else "The item has too few good stats." }
			} else if fitting_orb != orb {
				{ action: "Save it", reason: "The item still has room for an Augmentation." }
			} else if is_worn or verdict.action == "Wear" {
				{ action: "Use it", reason: what_it_adds(orb, good_stats) }
			} else {
				{ action: "Save it", reason: if (verdict.action == "Upgrade") "What you're wearing needs it more." else verdict.reason }
			}
		}
}

## What to do with each item that was found, without any orbs.
judge_each : Upgrade.Known, Verdict.Profile -> List({ item : Item, verdict : Verdict })
judge_each = |known, profile| known.found.map(|item| { item, verdict: judge_alone(item, known, profile) })

judge_alone : Item, Upgrade.Known, Verdict.Profile -> Verdict
judge_alone = |item, { worn, level, can_salvage, .. }, profile| Verdict.decide(item, Worn.score_to_beat(worn, item, profile), profile, { level, can_salvage })

tip_for : Str, Verdict.Orbs -> Verdict.OrbTip
tip_for = |orb, orbs| { orb, last_count: Verdict.count_of(orbs, orb) }

## With this many of an orb, one can go on something less certain.
several : U64
several = 3

## The orb that can make the most of an item, or nothing. The common ones go on anything with room. The
## others need good stats to add to, and the last Exalted Orb is kept. A flask can't be yellow.
next_orb : Item, Verdict.Profile, Verdict.Orbs -> Str
next_orb = |item, profile, orbs| {
	good_stats = Verdict.count_good_stats(item, profile)
	needed = |usually, count| if (count >= several) usually - 1 else usually
	if item.is_corrupted or !(item.is_identified) or !(Verdict.suits(item, profile)) {
		return ""
	}
	match item.rarity {
		"Normal" if orbs.transmutation > 0 => "Orb of Transmutation"
		"Magic" if Item.has_room(item) and orbs.augmentation > 0 => "Orb of Augmentation"
		"Magic" if good_stats >= needed(2, orbs.regal) and !(Kind.is_flask(item.class)) and orbs.regal > 0 => "Regal Orb"
		"Rare" if good_stats >= needed(3, orbs.exalted) and Item.has_room(item) and orbs.exalted > 1 => "Exalted Orb"
		_ => ""
	}
}

what_it_adds : Str, U64 -> Str
what_it_adds = |orb, good_stats|
	match orb {
		"Orb of Transmutation" => "It adds a first stat."
		"Orb of Augmentation" => "It adds a second stat."
		"Regal Orb" if good_stats == 2 => "Both stats are good, and it adds a third."
		_ => "It has ${good_stats.to_str()} good ${if (good_stats == 1) "stat" else "stats"}, and this adds another."
	}

## The items to upgrade, by their place in the list. Orbs go to what's worn first, or is about to be,
## and then to the closest item for each slot.
choose : Upgrade.Known, List({ item : Item, verdict : Verdict }), Verdict.Profile -> List({ place : U64, orb : Str, missing_stats : U64 })
choose = |{ worn, level, orbs, .. }, judged, profile| {
	closest_first = judged
		.map_with_index(|{ item, verdict }, place| { item, place, is_better: verdict.action == "Wear", gap: verdict.worn_score - verdict.score })
		.sort_by(|found| found.gap)
	rivals = |item, others| others.any(|other| Kind.compete(item.class, other.class))
	better = closest_first.keep_if(|found| found.is_better).fold([], |best, { item, .. }| if (rivals(item, best)) best else best.append(item))
	spare = better
		.fold(worn, |gear, item| Worn.wear(gear, item, profile))
		.fold(orbs, |left, item| Verdict.use_one(left, next_orb(item, profile, left)))
	usual_stat = usual_stat_on(worn, profile)
	closest_first.fold(
		{ chosen: [], served: better, spare },
		|before, { item, place, gap, .. }| {
			orb = next_orb(item, profile, before.spare)
			has_good_stat = [item].concat(Worn.replaced_by(worn, item, profile)).any(|either| Verdict.count_good_stats(either, profile) > 0)

			# A flask is mostly worth what it recovers, which says nothing about its stats.
			can_be_chosen = !(orb.is_empty()) and has_good_stat and item.level_needed <= level and !(Kind.is_flask(item.class)) and !(rivals(item, before.served))
			match missing_stats(gap, usual_stat, { orb, count: Verdict.count_of(before.spare, orb) }) {
				Ok(missing) if can_be_chosen => { chosen: before.chosen.append({ place, orb, missing_stats: missing }), served: before.served.append(item), spare: Verdict.use_one(before.spare, orb) }
				_ => before
			}
		},
	).chosen
}

UsualStat : { worth : Dec, is_common : Bool }

## What a good stat is worth by now, going by the one in the middle of those on the worn gear, and
## whether at least a third of the stats there are good.
usual_stat_on : List(Item), Verdict.Profile -> UsualStat
usual_stat_on = |worn, profile| {
	worths = worn.drop_if(|item| Kind.is_flask(item.class) or item.rarity == "Unique").join_map(|item| item.modifiers.map(|modifier| Verdict.worth_of(modifier, item, profile)))
	good = worths.keep_if(|worth| worth > 0).sort_by(|worth| worth)
	{ worth: good.get(good.len() // 2).ok_or(0), is_common: good.len() * 3 >= worths.len() }
}

## How many more good stats would make up for being worse. An orb adds one, and only the common ones are
## worth using when it takes two.
missing_stats : Dec, UsualStat, { orb : Str, count : U64 } -> Try(U64, [TooFar])
missing_stats = |gap, { worth, is_common }, { orb, count }| {
	is_cheap = orb == "Orb of Transmutation" or orb == "Orb of Augmentation"
	if worth > gap {
		Ok(1)
	} else if is_cheap and count >= several and is_common and worth * 2 > gap {
		Ok(2)
	} else {
		Err(TooFar)
	}
}

test_profile : Verdict.Profile
test_profile = {
	slots: ["Wands", "Boots", "Gloves", "Belts", "Rings", "Life Flasks"].map(|class| { class, needs_energy_shield: False }),
	granted_skills: [],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "+# to maximum Life", weight: 1 }, { stat: "+# to maximum Mana", weight: 1 }, { stat: "+# to Spirit", weight: 1 }],
	skills: [],
}

test_item : Str -> Item
test_item = |text|
	match Item.parse("Item Class: ${text}") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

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

advice : Item, Upgrade.Known -> (Str, Str)
advice = |item, about| {
	verdict = Upgrade.decide(item, about, test_profile)
	(verdict.action, verdict.orb_tip.orb)
}

# Gloves with 5 life are as good as any with 14 after one more stat, but not with 15.
expect [14, 15].map(|amount| advice(blue("Gloves", life(5)), wearing("Gloves", life(amount)))) == [("Upgrade", "Orb of Augmentation"), ("Disenchant", "")]
expect Upgrade.decide(blue("Gloves", life(5)), { ..wearing("Gloves", life(14)), orbs: { ..one_each, augmentation: 2 } }, test_profile).orb_tip.last_count == 2

# With three of a common orb, it can take two more stats.
expect {
	far = |amount, augmentation| Upgrade.decide(blue("Gloves", life(5)), { ..wearing("Gloves", life(amount)), orbs: { ..one_each, augmentation } }, test_profile)
	[far(24, 2).action, far(24, 3).reason, far(25, 3).action, far(14, 3).reason] == ["Disenchant", "Two more good stats would beat yours.", "Disenchant", "One more good stat would beat yours."]
}

# That's too hopeful when less than a third of the worn stats are good: 7 of 21 here, and then of 22.
expect {
	among = |others| {
		poor_gear = [Str.join_with(List.repeat("+1 to Accuracy", others), "\n")].map(|stats| yellow("Belts", stats))
		gloves = yellow("Gloves", "+24 to maximum Life")
		advice(blue("Gloves", life(5)), { ..known, worn: known.worn.concat(poor_gear).append(gloves), orbs: ten_each }).0
	}
	[among(14), among(15)] == ["Upgrade", "Disenchant"]
}

# A Regal Orb takes two good stats, or one with three orbs. It only counts on one more.
expect {
	full = |stats, worn, regal| advice(blue("Gloves", stats), { ..wearing("Gloves", life(worn)), orbs: { ..one_each, augmentation: 0, regal } }).0
	two_good = "+5 to maximum Life\n+5 to maximum Mana"
	one_good = "+10 to maximum Life\n+5 to Accuracy"
	[full(two_good, 19, 1), full(two_good, 20, 10), full(one_good, 19, 2), full(one_good, 19, 3)] == ["Upgrade", "Disenchant", "Disenchant", "Upgrade"]
}

# An Exalted Orb takes three, or two with three orbs, and the last one is kept.
expect {
	worth_it = |stats, exalted| advice(yellow("Gloves", stats), { ..wearing("Gloves", life(19)), orbs: { ..Verdict.no_orbs, exalted } }).0
	two_good = "+5 to maximum Life\n+5 to maximum Mana"
	[worth_it("${two_good}\n+1 to Spirit", 1), worth_it("${two_good}\n+1 to Spirit", 2), worth_it(two_good, 2), worth_it(two_good, 3)] == ["Disenchant", "Upgrade", "Disenchant", "Upgrade"]
}

# An orb is no use on an item that's full, corrupted, for another build or for a higher level.
expect [
	blue("Gloves", "+5 to maximum Life\n+1 to Accuracy"),
	blue("Gloves", "+5 to maximum Life\nCorrupted"),
	blue("Helmets", life(5)),
	blue("Gloves", "Requires: Level 9\n+5 to maximum Life"),
	blue("Life Flasks", life(5)),
].map(|item| advice(item, { ..wearing(item.class, life(5)), orbs: { ..one_each, regal: 0 } }).0) == ["Disenchant", "Disenchant", "Disenchant", "Disenchant", "Disenchant"]

# Nothing is known to be good about either of these.
expect advice(test_item("Gloves\nRarity: Normal\nThing"), { ..known, worn: known.worn.append(blue("Gloves", "+1 to Accuracy\n+1 to Accuracy")) }).0 == "Sell"
expect advice(test_item("Gloves\nRarity: Normal\nThing"), wearing("Gloves", life(5))) == ("Upgrade", "Orb of Transmutation")

## What each of some items would be.
actions : List(Item), Upgrade.Known -> List(Str)
actions = |found, about| Upgrade.judge({ ..about, found }, test_profile).map(|verdict| verdict.action)

well_dressed : Upgrade.Known
well_dressed = { ..known, worn: wearing("Gloves", life(14)).worn.append(yellow("Belts", "+14 to maximum Life\n${Str.join_with(List.repeat("+1 to Accuracy", 5), "\n")}")) }

# The closest one gets the only orb. With more, each slot gets one.
expect {
	found = [blue("Gloves", life(5)), blue("Belts", life(6)), blue("Gloves", life(7)), blue("Gloves", life(7))]
	owning = |augmentation| actions(found, { ..well_dressed, orbs: { ..one_each, augmentation } })
	[owning(0), owning(1), owning(2), owning(9)] == [List.repeat("Disenchant", 4), ["Disenchant", "Disenchant", "Upgrade", "Disenchant"], ["Disenchant", "Upgrade", "Upgrade", "Disenchant"], ["Disenchant", "Upgrade", "Upgrade", "Disenchant"]]
}

# What's worn needs the orb more, and so does what's about to be, which is better to begin with.
expect {
	find = blue("Gloves", life(7))
	with_ring = { ..well_dressed, worn: well_dressed.worn.append(blue("Rings", "+1 to Accuracy")) }
	better_belt = blue("Belts", life(15))
	actions([find], with_ring) == ["Disenchant"] and actions([find, better_belt], well_dressed) == ["Disenchant", "Wear"] and actions([blue("Belts", life(14)), better_belt], { ..well_dressed, orbs: ten_each }) == ["Disenchant", "Wear"]
}
expect advice(blue("Belts", life(15)), well_dressed) == ("Wear", "Orb of Augmentation")

## What the card says about some gloves for sale, with 100 gold.
for_sale : Item, { price : U64, about : Upgrade.Known } -> { action : Str, reason : Str, orb : Str }
for_sale = |item, { price, about }| {
	{ action, reason, orb_tip, .. } = Upgrade.buy(item, { price: Ok(price), gold: Ok(100) }, about, test_profile)
	{ action, reason, orb: orb_tip.orb }
}

no_better = { action: "Don't buy", reason: "It's no better than what you're wearing.", orb: "" }

# Only a cheap item is worth the risk, when one stat is enough and the orb is there to be used.
expect {
	gloves = blue("Gloves", life(5))
	near = wearing("Gloves", life(14))
	[for_sale(gloves, { price: 24, about: near }), for_sale(gloves, { price: 25, about: near }), for_sale(gloves, { price: 24, about: { ..wearing("Gloves", life(24)), orbs: ten_each } }), for_sale(gloves, { price: 24, about: { ..near, orbs: Verdict.no_orbs } }), for_sale(gloves, { price: 24, about: { ..near, found: [blue("Gloves", life(6))] } })] == [{ action: "Buy to upgrade", reason: "One more good stat would beat yours.", orb: "Orb of Augmentation" }, no_better, no_better, no_better, no_better]
}
expect for_sale(blue("Gloves", "Requires: Level 8\n+5 to maximum Life"), { price: 1, about: { ..wearing("Gloves", life(14)), level: Verdict.unknown_level } }).reason == "One more good stat would beat yours if you're level 8."
expect for_sale(blue("Gloves", life(15)), { price: 100, about: wearing("Gloves", life(14)) }).action == "Buy"
expect Upgrade.buy(blue("Gloves", life(5)), { price: Err(Unclear), gold: Ok(100) }, wearing("Gloves", life(14)), test_profile).action == "Don't buy"

suggested_for : Str -> Str
suggested_for = |text| Upgrade.improve(test_item(text), test_profile, { ..one_each, exalted: 2 }).orb

# What's worn gets a common orb whenever there's room, but what its base comes with has to be told apart.
expect suggested_for("Rings\nRarity: Magic\nRing of Skill\n--------\n+1 to Accuracy") == "Orb of Augmentation"
expect ["", " (implicit)"].map(|tag| suggested_for("Rings\nRarity: Magic\nRing of Skill\n--------\n+9 to Strength${tag}\n--------\n+9 to maximum Life")) == ["", "Orb of Augmentation"]
expect ["Rings", "Life Flasks"].map(|class| suggested_for("${class}\nRarity: Magic\nThing of Skill\n--------\n+9 to maximum Life\n+9 to maximum Mana")) == ["Regal Orb", ""]

## What the crafting menu's card says about an orb on some gloves.
crafting : Str, Item, Upgrade.Known -> { action : Str, reason : Str }
crafting = |orb, item, about| Upgrade.craft(orb, item, about, test_profile)

# The menu agrees with the item's own card, even when the orbs haven't been counted.
expect [life(5), "+5 to Accuracy"].map(|stats| crafting("Orb of Augmentation", blue("Gloves", stats), { ..wearing("Gloves", life(14)), orbs: Verdict.no_orbs })) == [
	{ action: "Use it", reason: "One more good stat would beat yours." },
	{ action: "Save it", reason: "It's no better than what you're wearing." },
]
expect {
	worn_gloves = blue("Gloves", "+5 to maximum Life\n+5 to Accuracy")
	about = { ..known, worn: [worn_gloves] }
	[crafting("Regal Orb", worn_gloves, about), crafting("Regal Orb", worn_gloves, { ..about, orbs: ten_each })] == [
		{ action: "Save it", reason: "The item has too few good stats." },
		{ action: "Use it", reason: "It has 1 good stat, and this adds another." },
	]
}
expect {
	worn_gloves = yellow("Gloves", "+5 to maximum Life\n+5 to maximum Mana\n+5 to Spirit")
	[1, 2].map(|exalted| crafting("Exalted Orb", worn_gloves, { ..known, worn: [worn_gloves], orbs: { ..one_each, exalted } }).reason) == ["It's your last one.", "It has 3 good stats, and this adds another."]
}

# More energy shield is a good stat on armour, where it's part of the item's.
expect {
	worn_gloves = blue("Gloves", "Energy Shield: 30\n50% increased Energy Shield\n+5 to maximum Life")
	Upgrade.craft("Regal Orb", worn_gloves, { ..known, worn: [worn_gloves] }, { ..test_profile, energy_shield_weight: 0.5 }).reason == "Both stats are good, and it adds a third."
}

# The menu wouldn't offer an orb for a full item, so two lines must be from one modifier.
expect crafting("Orb of Augmentation", blue("Gloves", "+5 to maximum Life\n+5 to Accuracy"), wearing("Gloves", life(14))).action == "Use it"
