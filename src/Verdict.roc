import Item
import Kind
import Play
import Reach
import Skill

## What to do with an item, given a build profile and what's worn in that slot.
Verdict := {
	action : Action,
	reason : Str,
	score : Dec,
	worn_score : Dec,
	good_stats : List(Str),
	orb_tip : OrbTip,
}.{
	Profile : {
		slots : List({ class : Str, needs_energy_shield : Bool }),

		## The skill some kinds of item have to come with, and the items that do.
		granted_skills : List({ class : Str, skill : Str, bases : List(Str) }),
		energy_shield_weight : Dec,

		## From then on, armour is only worth a look when energy shield is all it has.
		pure_energy_shield_after_level : Try(U64, [NotSet]),
		weights : List({ stat : Str, weight : Dec }),

		## By name, which can be without spaces and punctuation, such as "BoneCage", with the build's
		## note on each, in the order to level them, and the character's level it's used from. A skill
		## that comes from gear, a passive or an ascendancy isn't cut from a gem.
		skills : List({ name : Str, note : Str, from_level : U64, is_cut : Bool }),
		plan : Reach.Plan,
		play : Play.Plan,
	}

	## What to do with an item, or with an orb, a material or the gold it's about. `Cards` words each.
	Action : [
		Wear,
		Keep,
		Identify,
		Use,
		Upgrade,
		Sell,
		Disenchant,
		Salvage,
		Stash,
		QuestItem,
		Buy,
		BuyToUpgrade,
		DontBuy,
		DontBuyYet,
		YourCall,
		UseIt,
		SaveIt,
		CantUseIt,
		PickThis,
		DontPickOne,
		NotForThisBuild,
		WorseThanYours,
		WorthATry,
		TryAnotherFirst,
		LookAgain,
		CantTellYet,
	]

	## The orbs that are counted, and suggested for gear.
	Orb : [Transmutation, Augmentation, Regal, Exalted]

	## An orb to use, and how many there were when its stack was last read. Some can have been used
	## since.
	OrbTip : Try({ orb : Orb, last_count : U64 }, [NoOrb])

	Orbs : { transmutation : U64, augmentation : U64, regal : U64, exalted : U64 }

	no_orbs : Orbs
	no_orbs = { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }

	every_orb : List(Orb)
	every_orb = [Transmutation, Augmentation, Regal, Exalted]

	## What the game calls an orb, on its stack and in the stash.
	orb_name : Orb -> Str
	orb_name = |orb|
		match orb {
			Transmutation => "Orb of Transmutation"
			Augmentation => "Orb of Augmentation"
			Regal => "Regal Orb"
			Exalted => "Exalted Orb"
		}

	orb_named : Str -> Try(Orb, [NotAnOrb])
	orb_named = |name| Verdict.every_orb.find_first(|orb| Verdict.orb_name(orb) == name).map_err(|_| NotAnOrb)

	no_orb_tip : OrbTip
	no_orb_tip = Err(NoOrb)

	## The gear is what's worn besides an item and what that replaces.
	Player : { level : U64, can_salvage : Bool, gear : Reach.Gear }

	## Nothing needs more than level 100, so an unknown level never rules an item out.
	unknown_level : U64
	unknown_level = 100

	## What the character still lacks to wear an item, such as "level 20" and "9 Strength".
	missing_for : Item, U64 -> List(Str)
	missing_for = |item, level| {
		attributes = item.attributes_needed.keep_if(|{ is_unmet, .. }| is_unmet).map(describe_attribute)
		if (item.level_needed > level) ["level ${item.level_needed.to_str()}"].concat(attributes) else attributes
	}

	joined : List(Str) -> Str
	joined = |names|
		match names {
			[.. as others, last] if !(others.is_empty()) => "${others |> Str.join_with(", ")} and ${last}"
			_ => names |> Str.join_with(", ")
		}

	score : Item, Profile -> Dec
	score = |item, profile| {
		# An armour piece's own energy shield already includes this modifier.
		counted = item.stats.drop_if(|stat| item.energy_shield > 0 and Item.is_same_stat(stat.pattern, "+# to maximum Energy Shield"))
		from_stats = counted.map(|stat| stat.value * weight_of(stat.pattern, profile)).sum()
		from_stats + item.energy_shield * profile.energy_shield_weight + item.flask_strength + skill_score(item, profile)
	}

	count_of : Orbs, Orb -> U64
	count_of = |orbs, orb|
		match orb {
			Transmutation => orbs.transmutation
			Augmentation => orbs.augmentation
			Regal => orbs.regal
			Exalted => orbs.exalted
		}

	with_count : Orbs, Orb, U64 -> Orbs
	with_count = |orbs, orb, count|
		match orb {
			Transmutation => { ..orbs, transmutation: count }
			Augmentation => { ..orbs, augmentation: count }
			Regal => { ..orbs, regal: count }
			Exalted => { ..orbs, exalted: count }
		}

	use_one : Orbs, Orb -> Orbs
	use_one = |orbs, orb| Verdict.with_count(orbs, orb, Verdict.count_of(orbs, orb).minus_saturated(1))

	## The orb that turned one of some known items into this one, if any. The last orb of a stack
	## leaves nothing to count, so this is the only sign that it was used.
	spent_orb : { known : List(Item), now : Item } -> Try(Orb, [NoneSpent])
	spent_orb = |{ known, now }| known.keep_oks(|before| orb_between(before, now)).first().map_err(|_| NoneSpent)

	## What to do with an item as it is. `Upgrade` knows whether an orb could change that.
	decide : Item, Dec, Profile, Player -> Verdict
	decide = |item, worn_score, profile, player| {
		item_score = score(item, profile)
		good_stats = item.stats.keep_if(|stat| worth_to(stat, item, profile) > 0)
		{ action, reason } = choose({ item, item_score, worn_score, profile, player })

		{
			action,
			reason,
			score: item_score,
			worn_score,
			good_stats: good_stats.map(|stat| shown_stat(stat, profile)),
			orb_tip: Verdict.no_orb_tip,
		}
	}

	## Whether an item for sale is worth its price. What to do with it otherwise only matters once
	## it's owned, so this doesn't say.
	buy : Item, Dec, Profile, { player : Player, missing_gold : U64 } -> Verdict
	buy = |item, worn_score, profile, { player, missing_gold }| {
		# Being able to salvage leaves what to do until then out of the reason.
		owned = decide(item, worn_score, profile, { ..player, can_salvage: True })
		{ action, reason } = match owned.action {
			Wear if missing_gold > 0 => { action: DontBuyYet, reason: "It's better, but you need ${missing_gold.to_str()} more gold." }
			Wear if player.level == unknown_level and item.level_needed > 0 => { action: Buy, reason: "It's better than what you're wearing if you're level ${item.level_needed.to_str()}." }
			Wear => { action: Buy, reason: owned.reason }
			Stash if Kind.is_gear(item.class) and item.rarity != Unique => { action: DontBuyYet, reason: owned.reason }
			Stash if item.rarity != Unique => { action: DontBuy, reason: owned.reason }
			Stash | Keep | Identify | Use => { action: YourCall, reason: "I can't tell if it's worth the gold." }
			_ => { action: DontBuy, reason: owned.reason }
		}
		{ ..owned, action, reason }
	}

	## How many of its own stats are good. Every item of its base has the rest, so those are no reason to
	## put anything into this one.
	count_good_stats : Item, Profile -> U64
	count_good_stats = |item, profile| item.own_stats.count_if(|stat| worth_to(stat, item, profile) > 0)

	## What its own stats add to its score.
	worth_of_own : Item, Profile -> Dec
	worth_of_own = |item, profile| item.own_stats.map(|stat| worth_to(stat, item, profile)).sum()

	## Whether this build uses the item.
	suits : Item, Profile -> Bool
	suits = |item, profile|
		profile.slots.any(|slot| slot.class == item.class and (!(slot.needs_energy_shield) or item.energy_shield > 0)) and missing_skill(item, profile).is_err()

	## Whether it's worth something that can't be undone. A blue item with two good stats lasts about as
	## long as a yellow one.
	is_keeper : Item, Profile -> Bool
	is_keeper = |item, profile| (item.rarity == Magic or item.rarity == Rare) and Verdict.suits(item, profile) and Verdict.count_good_stats(item, profile) >= 2

	## What one modifier adds to the item's score.
	worth_of : Str, Item, Profile -> Dec
	worth_of = |modifier, item, profile| worth_to(Item.stat_of(modifier), item, profile)

	## The rune that does the most for gear that's being worn. A rune can't be taken back out, so it
	## only goes on gear with two good stats, like the sockets from Artificer's Orbs.
	best_rune : { runes : List(Item), worn : List(Item), level : U64 }, Profile -> Try({ rune : Item, item : Item, stat : Str }, [NoneFits])
	best_rune = |{ runes, worn, level }, profile| {
		keepers = worn.keep_if(|item| (item.socket == Empty or item.socket == Unsure) and !(item.is_corrupted) and Verdict.is_keeper(item, profile))
		var $best = { worth: 0, found: Err(NoneFits) }
		for rune in runes.keep_if(|known| known.level_needed <= level) {
			for { gear, stat } in rune.rune_effects {
				{ pattern, value } = Item.stat_of(stat)

				# A stat that's already there can be from a rune.
				fitting = keepers.keep_if(|item| Kind.is_named(gear, item.class) and (item.socket == Empty or !(item.stats.any(|known| Item.is_same_stat(known.pattern, pattern)))))
				for item in fitting {
					worth = worth_of_adding({ pattern, value }, item, profile)
					if worth > $best.worth {
						$best = { worth, found: Ok({ rune, item, stat }) }
					}
				}
			}
		}
		$best.found
	}
}

## What a stat adds to the item's score. One about the item's own energy shield is already in that
## number.
worth_to : { pattern : Str, value : Dec }, Item, Verdict.Profile -> Dec
worth_to = |{ pattern, value }, item, profile|
	if item.energy_shield > 0 and pattern.with_ascii_lowercased().ends_with("energy shield") {
		added = if (pattern.contains("%")) item.energy_shield * value / (100 + value) else value
		added * profile.energy_shield_weight
	} else {
		value * weight_of(pattern, profile)
	}

## What a stat would add to the score of an item that doesn't have it yet. More of the item's own
## energy shield adds to the increases that are in that number already.
worth_of_adding : { pattern : Str, value : Dec }, Item, Verdict.Profile -> Dec
worth_of_adding = |{ pattern, value }, item, profile|
	if increases_energy_shield(pattern) {
		increases = item.stats.keep_if(|stat| increases_energy_shield(stat.pattern)).map(|stat| stat.value).sum()
		item.energy_shield * value / (100 + increases) * profile.energy_shield_weight
	} else {
		worth_to({ pattern, value }, item, profile)
	}

## Whether a stat is about the energy shield of the item it's on, which has no weight of its own.
increases_energy_shield : Str -> Bool
increases_energy_shield = |pattern|
	["Energy Shield", "Armour and Energy Shield", "Evasion and Energy Shield", "Armour, Evasion and Energy Shield"].any(|defences| Item.is_same_stat(pattern, "#% increased ${defences}"))

## The stat as the build spells it, because a word read off the screen can be wrong.
shown_stat : { pattern : Str, value : Dec }, Verdict.Profile -> Str
shown_stat = |{ pattern, value }, profile| {
	spelled = profile.weights.find_first(|entry| Item.is_same_stat(entry.stat, pattern)).map_ok(|entry| entry.stat).ok_or(pattern)
	spelled.replace_first("#", value.to_str().drop_suffix(".0"))
}

## A stat that does two things at once is worth as much as both, unless it has a weight of its own.
weight_of : Str, Verdict.Profile -> Dec
weight_of = |pattern, profile| {
	own_weight = |stat| profile.weights.find_first(|entry| Item.is_same_stat(entry.stat, stat)).map_ok(|entry| entry.weight)
	own_weight(pattern).ok_or(halves_of(pattern).map(|half| own_weight(half).ok_or(0)).sum())
}

## Splits "#% increased Attack and Cast Speed" into "#% increased Attack Speed" and "#% increased Cast
## Speed". Resistances keep their "s", which `Item.is_same_stat` allows for.
halves_of : Str -> List(Str)
halves_of = |pattern|
	match pattern.split_first(" and ") {
		Ok({ before, after }) => {
			start = before.split_last(" ").map_ok(|parts| parts.before).ok_or("")
			end = after.split_first(" ").map_ok(|parts| parts.after).ok_or("")
			["${before} ${end}".trim(), "${start} ${after}".trim()]
		}
		Err(_) => []
	}

choose : { item : Item, item_score : Dec, worn_score : Dec, profile : Verdict.Profile, player : Verdict.Player } -> { action : Verdict.Action, reason : Str }
choose = |{ item, item_score, worn_score, profile, player }| {
	unmet = item.attributes_needed.keep_if(|{ is_unmet, .. }| is_unmet)
	wanted = Reach.attribute_names.keep_if(|name| weight_of("+# to ${name}", profile) > 0 or weight_of("+# to all Attributes", profile) > 0)
	reach = Reach.judge(unmet, { gear: player.gear, level: player.level, wanted }, profile.plan)
	if item.rarity == Unique {
		unique_advice(item, profile)
	} else if item.rarity == Currency {
		currency_advice(item, profile)
	} else if item.class == "Skill Gems" {
		if uses_skill(item.name, profile) {
			{ action: Keep, reason: "This build uses it." }
		} else {
			{ action: Stash, reason: "This build doesn't use it." }
		}
	} else if Item.is_for_quest(item) {
		{ action: QuestItem, reason: "Keep it until its quest is done." }
	} else if !(Kind.is_gear(item.class)) {
		# Nothing else is ever recommended for recycling, so a jewel is safe.
		{ action: Keep, reason: "I can't judge this kind of item yet." }
	} else if !(Verdict.suits(item, profile)) {
		recycle(item, player, missing_skill(item, profile).map_ok(|skill| "This build wants one with ${skill}.").ok_or("This build doesn't use it."))
	} else if unreachable(reach) != "" {
		recycle(item, player, "This build won't reach ${unreachable(reach)}.")
	} else if !(item.is_identified) and is_outgrown(item, profile, player.level) {
		recycle(item, player, "This build only wants pure energy shield armour by now.")
	} else if !(item.is_identified) and is_beaten_for_its_skill(item, worn_score, profile) {
		recycle(item, player, "This build doesn't use its skill, and its stats are unlikely to beat yours.")
	} else if !(item.is_identified) {
		{ action: Identify, reason: "It could suit this build." }
	} else if item_score <= worn_score {
		recycle(item, player, "It's no better than what you're wearing.")
	} else if !(Verdict.missing_for(item, player.level).is_empty()) {
		{ action: Stash, reason: "It's better, but needs ${Verdict.joined(Verdict.missing_for(item, player.level))}.${easiest_way(reach)}" }
	} else {
		{ action: Wear, reason: better_reason(item, player.gear) }
	}
}

## Says so when what an item replaces adds to an attribute it needs, because the game only tells
## whether there's enough with that still on. Gems and other gear can need it too. How much they need
## isn't known, so the player has to check.
better_reason : Item, Reach.Gear -> Str
better_reason = |item, { kept, replaced }| {
	given_by_replaced = |name| replaced.map(|other| Item.given(other, name)).sum()
	at_risk = item.attributes_needed.keep_if(|{ name, .. }| given_by_replaced(name) > 0)
	lost = Reach.attribute_names.map(|name| { name, amount: given_by_replaced(name).minus_saturated(Item.given(item, name)), is_unmet: False }).keep_if(|{ amount, .. }| amount >= needed_by_support_gem)
	is_needed_by_gear = kept.any(|other| other.attributes_needed.any(|{ name, .. }| lost.any(|attribute| attribute.name == name)))
	if !(at_risk.is_empty()) {
		"It's better, if you still have ${Verdict.joined(at_risk.map(describe_attribute))} without yours."
	} else if !(lost.is_empty()) {
		"It's better, but you'd lose ${Verdict.joined(lost.map(describe_attribute))}. Check that your gems ${if (is_needed_by_gear) "and other gear " else ""}still work."
	} else {
		"It's better than what you're wearing."
	}
}

## Each support gem takes this much of its colour's attribute, and stops working without it.
needed_by_support_gem : U64
needed_by_support_gem = 5

## The attributes this build won't have enough of, or nothing.
unreachable : [Never(List(Item.AttributeNeeded)), ..] -> Str
unreachable = |reach|
	match reach {
		Never(attributes) => Verdict.joined(attributes.map(describe_attribute))
		_ => ""
	}

## What would be enough when that's a passive or two, worded after the game's "+5 to any Attribute".
## Whether it's worth it is up to the player, since the build may want another attribute there.
easiest_way : [Near(List({ name : Str, passives : U64 })), ..] -> Str
easiest_way = |reach|
	match reach {
		Near([{ name, passives: 1 }]) => " Picking ${name} on one more Attribute passive is enough."
		Near([{ name, .. }]) => " Picking ${name} on two more Attribute passives is enough."
		Near([first, second]) => " Picking ${first.name} on one more Attribute passive and ${second.name} on another is enough."
		_ => ""
	}

describe_attribute : Item.AttributeNeeded -> Str
describe_attribute = |{ name, amount, .. }| "${amount.to_str()} ${name}"

## Whether the build has the skill as a gem, or wants it from the gear that grants it.
uses_skill : Str, Verdict.Profile -> Bool
uses_skill = |name, profile| {
	has_gem = profile.skills.any(|skill| Skill.is_same(skill.name, name))
	has_gem or profile.granted_skills.any(|wanted| contains_name(name, wanted.skill)) or weight_of("Level # ${name}", profile) > 0
}

## A unique's special effects can't be scored, so this never says to wear or recycle one.
unique_advice : Item, Verdict.Profile -> { action : Verdict.Action, reason : Str }
unique_advice = |item, profile|
	if !(item.is_identified) {
		{ action: Identify, reason: "Uniques are always worth a look." }
	} else if item.stats.any(|stat| worth_to(stat, item, profile) > 0) {
		{ action: Keep, reason: "It's unique and has stats this build wants. Read its other effects before you wear it." }
	} else {
		{ action: Stash, reason: "It's unique, but has no stats this build wants. Keep it for another character." }
	}

currency_advice : Item, Verdict.Profile -> { action : Verdict.Action, reason : Str }
currency_advice = |item, profile| {
	count = "You have ${item.stack_size.to_str()}."
	is_wanted = |pattern| weight_of(pattern, profile) > 0 or (profile.energy_shield_weight > 0 and increases_energy_shield(pattern))
	useful = item.rune_effects.keep_if(|effect| profile.slots.any(|slot| Kind.is_named(effect.gear, slot.class)) and is_wanted(Item.stat_of(effect.stat).pattern))
	if contains_name(item.name, "Uncut Support Gem") {
		{ action: Use, reason: "Make a support gem from your build." }
	} else if item.class == "Uncut Gems" {
		{ action: Use, reason: "Make or level up a skill from your build." }
	} else if item.name.ends_with(" Shard") {
		{ action: Keep, reason: "${count} A full stack turns into an orb." }
	} else if item.rune_effects.is_empty() {
		use = currency_uses.find_first(|known| known.name == item.name).map_ok(|known| known.use).ok_or("")
		{ action: Keep, reason: "${count} ${use}".trim() }
	} else if useful.is_empty() {
		{ action: Stash, reason: "It has no stats this build wants." }
	} else {
		effects = useful.map(|effect| "${effect.gear}: ${effect.stat}.") |> Str.join_with(" ")
		{ action: Keep, reason: "${effects} It can't be taken back out, so use it on gear you'll keep." }
	}
}

currency_uses : List({ name : Str, use : Str })
currency_uses = [
	{ name: "Orb of Transmutation", use: "Use them on white gear you'd wear." },
	{ name: "Orb of Augmentation", use: "Use them on blue gear with room for another stat." },
	{ name: "Regal Orb", use: "Use them on blue gear with two good stats." },
	{ name: "Exalted Orb", use: "Save them for yellow gear with three good stats." },
	{ name: "Artificer's Orb", use: "Save them for gear with two good stats." },
	{ name: "Blacksmith's Whetstone", use: "They only improve martial weapons." },
	{ name: "Armourer's Scrap", use: "They improve armour." },
	{ name: "Arcanist's Etcher", use: "They improve a wand, staff or sceptre." },
	{ name: "Scroll of Wisdom", use: "They identify items." },
]

## Whether it's a kind of armour that has stopped being worth a look. The filter goes by the area's
## level and this by the player's, which are close.
is_outgrown : Item, Verdict.Profile, U64 -> Bool
is_outgrown = |item, profile, level| {
	is_pure = item.energy_shield > 0 and !(item.has_armour_or_evasion)
	Kind.is_armour(item.class) and !(is_pure) and profile.pure_energy_shield_after_level.map_ok(|last_level| level > last_level and level != Verdict.unknown_level).ok_or(False)
}

## Whether an unidentified blue item grants a skill that's worth nothing to this build, and two great
## stats wouldn't make up for it. A yellow one has room for more, so that's always worth a look.
is_beaten_for_its_skill : Item, Dec, Verdict.Profile -> Bool
is_beaten_for_its_skill = |item, worn_score, profile| {
	level_weights = profile.weights.keep_if(|entry| entry.stat.starts_with("+# to Level of ")).map(|entry| entry.weight)
	great_stat = 2 * level_weights.fold(0, |highest, weight| if (weight > highest) weight else highest)
	item.rarity == Magic and !(item.granted_skill.is_empty()) and skill_score(item, profile) == 0 and great_stat > 0 and Verdict.score(item, profile) + 2 * great_stat <= worn_score
}

## What the level of a granted skill is worth. Without a weight, each level of a skill this build
## wants counts as one point, so it decides between items that are alike otherwise.
skill_score : Item, Verdict.Profile -> Dec
skill_score = |item, profile| {
	{ pattern, value } = Item.stat_of(item.granted_skill)
	granted = item.granted_skill.with_ascii_lowercased()
	is_wanted = profile.granted_skills.any(|wanted| wanted.class == item.class and granted.contains(wanted.skill.with_ascii_lowercased()))
	value * profile.weights.find_first(|entry| Item.is_same_stat(entry.stat, pattern)).map_ok(|entry| entry.weight).ok_or(if (is_wanted) 1 else 0)
}

## The skill this build wants from this kind of item, when the item grants a different one.
missing_skill : Item, Verdict.Profile -> Try(Str, [NoneMissing])
missing_skill = |item, profile| {
	granted = item.granted_skill.with_ascii_lowercased()
	profile.granted_skills
		.find_first(|wanted| wanted.class == item.class and !(granted.is_empty()) and !(granted.contains(wanted.skill.with_ascii_lowercased())))
		.map_ok(|wanted| wanted.skill)
		.map_err(|_| NoneMissing)
}

recycle : Item, Verdict.Player, Str -> { action : Verdict.Action, reason : Str }
recycle = |item, player, reason|
	if item.socket != NoSocket or item.quality > 0 {
		if player.can_salvage {
			{ action: Salvage, reason }
		} else {
			{ action: Stash, reason: "${reason} Salvage it once that's unlocked." }
		}
	} else if item.rarity == Magic or item.rarity == Rare {
		{ action: Disenchant, reason }
	} else {
		{ action: Sell, reason }
	}

## The orb that makes one item into another, if any. Orbs keep every stat and add one or more. A
## rune adds a stat too, so an item with a socket could have had either.
orb_between : Item, Item -> Try(Verdict.Orb, [NoOrb])
orb_between = |before, now| {
	has_more = now.stats.len() > before.stats.len() and before.socket == NoSocket
	if !(Item.can_become(before, now)) or !(Item.keeps_stats(before, now)) or !(before.is_identified and now.is_identified) {
		return Err(NoOrb)
	}
	match (before.rarity, now.rarity) {
		(Normal, Magic) => Ok(Transmutation)
		(Magic, Magic) if has_more => Ok(Augmentation)
		(Magic, Rare) => Ok(Regal)
		(Rare, Rare) if has_more => Ok(Exalted)
		_ => Err(NoOrb)
	}
}

contains_name : Str, Str -> Bool
contains_name = |longer, name| longer.with_ascii_lowercased().contains(name.with_ascii_lowercased())

test_profile : Verdict.Profile
test_profile = {
	slots: [{ class: "Wands", needs_energy_shield: False }, { class: "Gloves", needs_energy_shield: True }, { class: "Sceptres", needs_energy_shield: False }],
	granted_skills: [{ class: "Sceptres", skill: "Skeletal Warrior", bases: ["Rattling Sceptre"] }],
	energy_shield_weight: 0.5,
	pure_energy_shield_after_level: Ok(16),
	weights: [{ stat: "#% increased Spell Damage", weight: 1 }, { stat: "+#% to Fire Resistance", weight: 1 }],
	skills: ["Contagion", "BoneCage", "AlchemistsBoon"].map(|name| { name, note: "", from_level: 1, is_cut: True }),
	plan: Reach.no_plan,
	play: { sources: [], stages: [] },
}

test_player : Verdict.Player
test_player = { level: 8, can_salvage: False, gear: Reach.nothing_worn }

test_item : Str -> Item
test_item = |text|
	match Item.parse(text) {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

verdict_for : Str -> Verdict
verdict_for = |text| Verdict.decide(test_item(text), 0, test_profile, test_player)

expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\n20% increased Spell Damage").action == Wear
expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\n20% Increased Spell Damage").action == Wear
expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\n20% Increased {ell Damage").good_stats == ["20% increased Spell Damage"]
expect verdict_for("Item Class: Wands\nRarity: Rare\nBone Wand\n--------\nUnidentified").action == Identify

expect halves_of("#% increased Life and Mana Recovery from Flasks") == ["#% increased Life Recovery from Flasks", "#% increased Mana Recovery from Flasks"]
expect halves_of("+# to Strength and Dexterity") == ["+# to Strength", "+# to Dexterity"]

# A ring can have two resistances in one stat. A weight for the whole stat comes before those for its
# halves.
expect {
	ring = Item.parse("Item Class: Rings\nRarity: Normal\nTwo-Stone Ring\n--------\n+12% to Fire and Cold Resistances")
	score_with = |weights| ring.map_ok(|item| Verdict.score(item, { ..test_profile, weights }))
	fire = { stat: "+#% to Fire Resistance", weight: 1 }
	cold = { stat: "+#% to Cold Resistance", weight: 0.5 }
	both = { stat: "+#% to Fire and Cold Resistances", weight: 2 }
	[score_with([fire]), score_with([fire, cold]), score_with([fire, cold, both])] == [Ok(12), Ok(18), Ok(24)]
}
expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\nRequires: Level 20, 30 Int\n--------\n20% increased Spell Damage").action == Stash

## What a wand's card says when it needs this.
wand_needing : Str, Dec -> (Verdict.Action, Str)
wand_needing = |requirements, worn_score| {
	{ action, reason, .. } = Verdict.decide(test_item("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\nRequires: ${requirements}\n--------\n20% increased Spell Damage"), worn_score, test_profile, test_player)
	(action, reason)
}

# Only what's missing is named, and only for an item that's worth keeping.
expect [wand_needing("Level 8, 9 Str, 30 Int", 0), wand_needing("Level 8, 9 (unmet) Str, 30 Int", 0), wand_needing("9 (unmet) Strength, 8 (unmet) Dex", 0), wand_needing("Level 20, 9 (unmet) Str, 30 Int", 0), wand_needing("16 (unmet) Str", 0), wand_needing("30 (unmet) Str", 0), wand_needing("Level 8, 9 (unmet) Str", 20)] == [
	(Wear, "It's better than what you're wearing."),
	(Stash, "It's better, but needs 9 Strength. Picking Strength on one more Attribute passive is enough."),
	(Stash, "It's better, but needs 9 Strength and 8 Dexterity. Picking Strength on one more Attribute passive and Dexterity on another is enough."),
	(Stash, "It's better, but needs level 20 and 9 Strength. Picking Strength on one more Attribute passive is enough."),
	(Stash, "It's better, but needs 16 Strength. Picking Strength on two more Attribute passives is enough."),
	(Stash, "It's better, but needs 30 Strength."),
	(Disenchant, "It's no better than what you're wearing."),
]

# An item that gives some of the attribute back loses less of it, and other gear can need it too.
expect {
	gloves = |requirements, stats|
		match Item.parse("Item Class: Gloves\nRarity: Rare\nThing\n--------\nRequires: ${requirements}\n--------\n${stats}") {
			Ok(item) => item
			Err(NotAnItem) => crash "This should be an item"
		}
	reason = |stats, kept| better_reason(gloves("Level 5", stats), { kept, replaced: [gloves("Level 5", "+12 to all Attributes")] })
	[reason("+9 to Strength\n+12 to Dexterity", []), reason("+9 to Strength\n+7 to Dexterity", []), reason("+12 to all Attributes", []), reason("+12 to Strength\n+12 to Dexterity", [gloves("Level 5, 20 Int", "")]), reason("+12 to Strength\n+12 to Dexterity", [gloves("Level 5, 20 Str", "")])] == [
		"It's better, but you'd lose 12 Intelligence. Check that your gems still work.",
		"It's better, but you'd lose 5 Dexterity and 12 Intelligence. Check that your gems still work.",
		"It's better than what you're wearing.",
		"It's better, but you'd lose 12 Intelligence. Check that your gems and other gear still work.",
		"It's better, but you'd lose 12 Intelligence. Check that your gems still work.",
	]
}

# One that's out of reach goes, whether it's identified, for sale or only dropped, unless the build
# wants the attribute.
expect {
	planned = { ..test_profile, plan: { ascendancy: "", attribute_passives: ["intelligence15"], length: 60 } }
	wanting = { ..planned, weights: planned.weights.append({ stat: "+# to Strength", weight: 1 }) }
	wand = |last_line| Item.parse("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\nRequires: 60 (unmet) Str\n--------\n${last_line}")
	owned = |last_line, profile| wand(last_line).map_ok(|item| Verdict.decide(item, 0, profile, test_player)).map_ok(|{ action, reason, .. }| (action, reason))
	for_sale = wand("20% increased Spell Damage").map_ok(|item| Verdict.buy(item, 0, planned, { player: test_player, missing_gold: 0 })).map_ok(|{ action, reason, .. }| (action, reason))
	gone = "This build won't reach 60 Strength."
	[owned("20% increased Spell Damage", planned), owned("Unidentified", planned), for_sale, owned("20% increased Spell Damage", wanting)] == [
		Ok((Disenchant, gone)),
		Ok((Disenchant, gone)),
		Ok((DontBuy, gone)),
		Ok((Stash, "It's better, but needs 60 Strength.")),
	]
}

expect verdict_for("Item Class: Gloves\nRarity: Rare\nIron Gloves\n--------\nArmour: 20").action == Disenchant
expect verdict_for("Item Class: Gloves\nRarity: Normal\nIron Gloves\n--------\nSockets: S").action == Stash
expect verdict_for("Item Class: Bows\nRarity: Normal\nCrude Bow").action == Sell

buying : Str, { worn_score : Dec, missing_gold : U64, level : U64 } -> { action : Verdict.Action, reason : Str }
buying = |text, { worn_score, missing_gold, level }| {
	{ action, reason, .. } = Verdict.buy(test_item(text), worn_score, test_profile, { player: { ..test_player, level }, missing_gold })
	{ action, reason }
}

wand_for_sale = "Item Class: Wands\nRarity: Magic\nBone Wand\n--------\nRequires: Level 8\n20% increased Spell Damage\nSockets: S"

expect buying(wand_for_sale, { worn_score: 0, missing_gold: 0, level: 8 }) == { action: Buy, reason: "It's better than what you're wearing." }
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 0, level: Verdict.unknown_level }) == { action: Buy, reason: "It's better than what you're wearing if you're level 8." }
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 340, level: 8 }) == { action: DontBuyYet, reason: "It's better, but you need 340 more gold." }
expect buying(wand_for_sale, { worn_score: 0, missing_gold: 340, level: 7 }) == { action: DontBuyYet, reason: "It's better, but needs level 8." }
expect buying(wand_for_sale.replace_first("Level 8", "Level 8, 9 (unmet) Str"), { worn_score: 0, missing_gold: 0, level: 8 }) == { action: DontBuyYet, reason: "It's better, but needs 9 Strength. Picking Strength on one more Attribute passive is enough." }

# It never says to salvage something that isn't owned.
expect buying(wand_for_sale, { worn_score: 20, missing_gold: 340, level: 8 }) == { action: DontBuy, reason: "It's no better than what you're wearing." }
expect ["Bows\nRarity: Normal\nCrude Bow", "Skill Gems\nRarity: Gem\nSkeletal Sniper", "Stackable Currency\nRarity: Currency\nRegal Orb", "Belts\nRarity: Unique\nThing\nBelt"].map(|text| buying("Item Class: ${text}", { worn_score: 0, missing_gold: 0, level: 8 }).action) == [DontBuy, DontBuy, YourCall, YourCall]

action_at_level : U64, Str -> Verdict.Action
action_at_level = |level, text| Verdict.decide(test_item(text), 0, test_profile, { ..test_player, level }).action

# Mixed armour is worth a look until the build outgrows it, unless it's known to be better. It isn't
# thrown away when the level isn't known.
expect [16, 17, Verdict.unknown_level].map(|level| action_at_level(level, "Item Class: Gloves\nRarity: Rare\nThing\n--------\nEvasion Rating: 20\nEnergy Shield: 9\nUnidentified")) == [Identify, Disenchant, Identify]
expect action_at_level(17, "Item Class: Gloves\nRarity: Rare\nThing\n--------\nArmour: 20\nEnergy Shield: 9\nUnidentified") == Disenchant
expect action_at_level(17, "Item Class: Gloves\nRarity: Rare\nThing\n--------\nArmour: 20\nEnergy Shield: 9\n+10% to Fire Resistance") == Wear
expect action_at_level(17, "Item Class: Gloves\nRarity: Rare\nThing\n--------\nEnergy Shield: 18\nUnidentified") == Identify
expect action_at_level(17, "Item Class: Wands\nRarity: Rare\nBone Wand\n--------\nUnidentified") == Identify

expect verdict_for("Item Class: Sceptres\nRarity: Magic\nSuperior Stoic Sceptre\n--------\nQuality: +5%\nSpirit: 100\n[O Grants Skill: Level 3 Discipline\nUnidentified").reason == "This build wants one with Skeletal Warrior. Salvage it once that's unlocked."
expect verdict_for("Item Class: Sceptres\nRarity: Magic\nRattling Sceptre\n--------\nGrants Skill: Level 2 Skeletal Warrior Minion\nUnidentified").action == Identify
expect verdict_for("Item Class: Sceptres\nRarity: Normal\nRattling Sceptre\n--------\nGrants Skill: Level 3 Skeletal Warrior Minion").score == 3
expect verdict_for("Item Class: Sceptres\nRarity: Normal\nStoic Sceptre\n--------\nGrants Skill: Level 3 Discipline").score == 0
expect {
	weighted = { ..test_profile, weights: [{ stat: "Level # Skeletal Warrior Minion", weight: 20 }] }
	sceptre = Item.parse("Item Class: Sceptres\nRarity: Normal\nRattling Sceptre\n--------\nGrants Skill: LEVEL 3 SKELETAL WARRIOR MINION")
	sceptre.map_ok(|item| Verdict.score(item, weighted)) == Ok(60)
}
expect verdict_for("Item Class: Sceptres\nRarity: Magic\nRattling Sceptre\n--------\nUnidentified").action == Identify

# A wand with another skill is only worth a scroll while its stats could still beat what's worn. Without
# a weight for the levels of skills, there's no telling how good those can be.
expect {
	levels = { stat: "+# to Level of all Spell Skills", weight: 20 }
	weights = [{ stat: "Level # Bone Blast", weight: 15 }, levels, { stat: "#% increased Spell Damage", weight: 0.5 }]
	action_for = |{ rarity, skill, worn_score, known_weights }|
		Verdict.decide(test_item("Item Class: Wands\nRarity: ${rarity}\nWand\n--------\n${skill}\nUnidentified"), worn_score, { ..test_profile, weights: known_weights }, test_player).action
	other = { rarity: "Magic", skill: "Grants Skill: Level 3 Mana Drain", worn_score: 80, known_weights: weights }
	wands = [
		other,
		{ ..other, worn_score: 79 },
		{ ..other, rarity: "Rare" },
		{ ..other, skill: "Grants Skill: Level 3 Bone Blast", worn_score: 125 },
		{ ..other, skill: "Requires: Level 2" },
		{ ..other, known_weights: weights.drop_if(|entry| entry == levels) },
	]
	wands.map(action_for) == [Disenchant, Identify, Identify, Identify, Identify, Identify]
}

# Each orb's count is its own.
expect Verdict.every_orb.map(|orb| Verdict.every_orb.map(|other| Verdict.count_of(Verdict.with_count(Verdict.no_orbs, orb, 3), other))) == [[3, 0, 0, 0], [0, 3, 0, 0], [0, 0, 3, 0], [0, 0, 0, 3]]

# Only the orbs that are counted are known by name.
expect ["Regal Orb", "Orb of Transmutation", "Chaos Orb"].map(Verdict.orb_named) == [Ok(Regal), Ok(Transmutation), Err(NotAnOrb)]

expect {
	robe = Item.parse("Item Class: Body Armours\nRarity: Magic\nRobe\n--------\nEnergy Shield: 26\n--------\n+5 to maximum Energy Shield")
	profile = { ..test_profile, weights: [{ stat: "+# to maximum Energy Shield", weight: 1 }] }
	robe.map_ok(|item| Verdict.score(item, profile)) == Ok(13)
}

# Energy shield has no weight of its own on armour, where it's part of the item's.
expect {
	gloves = verdict_for("Item Class: Gloves\nRarity: Magic\nThing\n--------\nEnergy Shield: 30\n50% increased Energy Shield\n+5 to Strength")
	gloves.good_stats == ["50% increased Energy Shield"]
}
expect verdict_for("Item Class: Gloves\nRarity: Unique\nFacebreaker\nStocky Mitts\n--------\n50% increased Stun Buildup").action == Stash
expect verdict_for("Item Class: Wands\nRarity: Unique\nThing\nBone Wand\n--------\n20% increased Spell Damage").action == Keep
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nContagion").action == Keep
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nBone Cage").action == Keep
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nSkeletal Sniper").action == Stash
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nAlchemist's Boon").action == Keep

# The skills panel also shows the skills that come from gear.
expect verdict_for("Item Class: Skill Gems\nRarity: Gem\nSkeletal Warrior Minion").action == Keep
expect {
	weighted = { ..test_profile, weights: [{ stat: "Level # Bone Blast", weight: 15 }] }
	skills = ["Bone Blast", "Bone Storm"].map(|name| Item.parse("Item Class: Skill Gems\nRarity: Gem\n${name}"))
	skills.keep_oks(|skill| skill).map(|skill| Verdict.decide(skill, 0, weighted, test_player).action) == [Keep, Stash]
}
expect verdict_for("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)").action == Use
expect verdict_for("Item Class: Uncut Gems\nRarity: Currency\nUNCUT SUPPORT GEM (LEVEL 1)").reason == "Make a support gem from your build."
expect verdict_for("Item Class: Stackable Currency\nRarity: Currency\nOrb of Transmutation\n--------\nStack Size: 10/40").reason == "You have 10. Use them on white gear you'd wear."
expect verdict_for("Item Class: Stackable Currency\nRarity: Currency\nLesser Desert Rune\n--------\nMartial Weapon: Adds 4 to 6 Fire Damage\nArmour: +10% to Fire Resistance").reason == "Armour: +10% to Fire Resistance. It can't be taken back out, so use it on gear you'll keep."
expect verdict_for("Item Class: Stackable Currency\nRarity: Currency\nLesser Robust Rune\n--------\nAll Equipment: +6 to Strength").action == Stash
expect ["Jewels", "Quest Items"].map(|class| verdict_for("Item Class: ${class}\nRarity: Magic\nEmerald").action) == [Keep, QuestItem]

storm_rune = "Item Class: Stackable Currency\nRarity: Currency\nStorm Rune\n--------\nMartial Weapon: Adds 1 to 10 Lightning Damage\nWand or Staff: 25% increased Spell Damage\nArmour: +10% to Fire Resistance"

rare_wand = "Item Class: Wands\nRarity: Rare\nThing\nBone Wand\n--------\nSockets: S\n30% increased Spell Damage\n+10% to Fire Resistance"

rare_gloves = "Item Class: Gloves\nRarity: Rare\nThing\nGloves\n--------\nEnergy Shield: 9\nSockets: S\n5% increased Spell Damage\n6% increased Spell Damage"

rune_for : List(Str) -> Try(Str, [NoneFits])
rune_for = |worn| Verdict.best_rune({ runes: [storm_rune].keep_oks(Item.parse), worn: worn.keep_oks(Item.parse), level: 8 }, test_profile).map_ok(|{ item, stat, .. }| "${item.class}: ${stat}")

# A wand gets more out of it than gloves, but only copied text says that its socket is empty. Read off
# the screen, the stat it has already could be from the same rune.
expect rune_for([rare_gloves, "${rare_wand}\nItem Level: 5"]) == Ok("Wands: 25% increased Spell Damage")
expect rune_for([rare_gloves, rare_wand]) == Ok("Gloves: +10% to Fire Resistance")
expect rune_for([rare_gloves.replace_first("\nSockets: S", "")]) == Err(NoneFits)
expect rune_for(["${rare_gloves}\n+10% to Cold Resistance (rune)"]) == Err(NoneFits)
expect rune_for([rare_gloves.replace_first("Rare", "Magic")]) == Ok("Gloves: +10% to Fire Resistance")
expect rune_for([rare_gloves.replace_first("6% increased Spell Damage", "6% increased Spell Damage (implicit)")]) == Err(NoneFits)
expect rune_for([rare_gloves.replace_first("\n6% increased Spell Damage", "")]) == Err(NoneFits)

iron_rune = "Item Class: Stackable Currency\nRarity: Currency\nLesser Iron Rune\n--------\nMartial Weapon: 14% Increased Physical Damage\nWand or Staff: 25% Increased Spell Damage\nArmour: 14% Increased Armour, Evasion and Energy Shield"

# More of all three defences is only worth something to a build that wants energy shield.
expect {
	reason = |energy_shield_weight| Item.parse(iron_rune).map_ok(|item| Verdict.decide(item, 0, { ..test_profile, energy_shield_weight }, test_player).reason.split_on(". It can't").first())
	[0.5, 0].map(reason) == [Ok(Ok("Wand or Staff: 25% Increased Spell Damage. Armour: 14% Increased Armour, Evasion and Energy Shield")), Ok(Ok("Wand or Staff: 25% Increased Spell Damage"))]
}

# A rune can be for one kind of armour, or for something that this build doesn't use.
expect ["Gloves", "Body Armours", "Weapon", "Shields"].map(|gear| verdict_for("Item Class: Stackable Currency\nRarity: Currency\nRune of Testing\n--------\n${gear}: +10% to Fire Resistance").action) == [Keep, Stash, Keep, Stash]

# What it adds goes by the energy shield from before any increases: 10.5 to the plain gloves, and half
# of 10.15 to the others. The other rune adds 10.
expect {
	gloves = |name, stats| "Item Class: Gloves\nRarity: Rare\n${name}\nGloves\n--------\nSockets: S\n${stats}\n5% increased Spell Damage\n6% increased Spell Damage"
	increased = gloves("Increased", "Energy Shield: 145\n60% increased Evasion and Energy Shield\n40% increased Energy Shield")
	plain = gloves("Plain", "Energy Shield: 150")
	best = |worn| Verdict.best_rune({ runes: [storm_rune, iron_rune].keep_oks(Item.parse), worn: worn.keep_oks(Item.parse), level: 8 }, test_profile).map_ok(|{ rune, item, .. }| "${rune.name} in ${item.name}")
	[best([increased, plain]), best([increased])] == [Ok("Lesser Iron Rune in Plain"), Ok("Storm Rune in Increased")]
}

spent_between : Str, Str -> Try(Verdict.Orb, [NoOrb])
spent_between = |before, now| orb_between(test_item("Item Class: ${before}"), test_item("Item Class: ${now}"))

# Each orb leaves its own mark. The name changes with the rarity, and can be read in other capitals.
expect spent_between("Belts\nRarity: Normal\nSuperior Rawhide Belt\n--------\n+5 to Life", "Belts\nRarity: Magic\nStout Rawhide Belt\n--------\n+5 to Life\n+3 to Strength") == Ok(Transmutation)
expect spent_between("Wands\nRarity: Magic\nBone Wand of Skill\n--------\n9% increased Cast Speed", "Wands\nRarity: Magic\nHexing Bone Wand of Skill\n--------\n20% Increased Spell Damage\n9% Increased Cast Speed") == Ok(Augmentation)
expect spent_between("Wands\nRarity: Magic\nHexing Bone Wand of Skill\n--------\n20% increased Spell Damage", "Wands\nRarity: Rare\nDoom Song\nBONE WAND\n--------\n20% increased Spell Damage\n+9 to maximum Mana") == Ok(Regal)
expect spent_between("Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n+9 to maximum Mana", "Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n+9 to maximum Mana\n+5 to Strength") == Ok(Exalted)
expect spent_between("Life Flasks\nRarity: Normal\nMedium Life Flask\n--------\nConsumes 10 of 65 Charges on Use", "Life Flasks\nRarity: Magic\nMedium Life Flask of the Wide\n--------\nConsumes 10 of 81 Charges on Use\n25% increased Maximum Charges") == Ok(Transmutation)

# Another item, the same one again, or one that may have had a rune put in, says nothing.
expect spent_between("Wands\nRarity: Normal\nBone Wand", "Wands\nRarity: Magic\nAshen Wand of Skill\n--------\n9% increased Cast Speed") == Err(NoOrb)
expect spent_between("Wands\nRarity: Magic\nBone Wand of Skill\n--------\n9% increased Cast Speed", "Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n8% increased Cast Speed\n+9 to maximum Mana") == Err(NoOrb)
expect spent_between("Wands\nRarity: Magic\nBone Wand of Skill\n--------\n9% increased Cast Speed", "Wands\nRarity: Magic\nBone Wand of Skill\n--------\n9% increased Cast Speed") == Err(NoOrb)
expect spent_between("Boots\nRarity: Rare\nDoom Pace\nBoots\n--------\nSockets: S\n--------\n+9 to maximum Life", "Boots\nRarity: Rare\nDoom Pace\nBoots\n--------\nSockets: S\n--------\n+9 to maximum Life\n+6 to Strength") == Err(NoOrb)
