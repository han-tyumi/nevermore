import Item
import Level

## Whether a character can get to the attributes an item needs, going by the build's planned
## passives and what's worn. How much the character has isn't on screen, so this knows only the
## least it can be.
Reach :: [].{

	## What the build file says about attributes. Its passives are the ones that add to them, and
	## its length is how many it plans in all.
	Plan : { ascendancy : Try(Str, [NoAscendancy]), attribute_passives : List(Str), length : U64 }

	## For a build file without a plan for attributes.
	no_plan : Plan
	no_plan = { ascendancy: Err(NoAscendancy), attribute_passives: [], length: 0 }

	## The gear that stays on next to an item, and what the item replaces.
	Gear : { kept : List(Item), replaced : List(Item) }

	## When nothing is worn, and nothing is replaced.
	nothing_worn : Gear
	nothing_worn = { kept: [], replaced: [] }

	## Near says how many more attribute passives are enough for each attribute. Never is for what
	## can't be undone, so anything that isn't clear is Unsure.
	judge :
		List(Item.AttributeNeeded),
		Plan,
		{ gear : Gear, level : Level.Known, wanted : List(Item.Attribute) } -> [
			Near(List({ name : Item.Attribute, passives : U64 })),
			Never(List(Item.AttributeNeeded)),
			Unsure,
		]
	judge = |unmet, plan, { gear, level, wanted }| {
		out_of_reach = unmet.keep_if(
			|{ name, amount, .. }| !wanted.contains(name) and is_out_of_reach(
				amount,
				plan,
				{ name, owned: least_owned(name, { gear, plan }), level },
			),
		)
		gaps = unmet.map(
			|{ name, amount, .. }| {
				name,
				gap: amount.minus_saturated(least_owned(name, { gear, plan })),
			},
		)
		passives = gaps.map(
			|{ name, gap }| { name, passives: (gap + per_passive - 1) // per_passive },
		)
		total_passives = passives.map(|needed| needed.passives).sum()
		if !out_of_reach.is_empty() {
			Never(out_of_reach)
		} else if passives.all(|needed| needed.passives > 0) and total_passives <= few_passives {
			Near(passives)
		} else {
			Unsure
		}
	}

	## The three attributes.
	attributes : List(Item.Attribute)
	attributes = [Strength, Dexterity, Intelligence]

	## Whether a passive adds to an attribute or lowers what gear needs of it.
	is_attribute_passive : Str -> Bool
	is_attribute_passive = |id|
		is_free_choice(id) or Reach.attributes.any(|name| leans_to(id, name))
}

## Each attribute passive is "+5 to any Attribute", and the player picks which.
per_passive : U64
per_passive = 5

## As many as anyone would spend on one item.
few_passives : U64
few_passives = 2

## The highest level a character can reach.
highest_level : U64
highest_level = 100

## The passives that quests give, on top of one for each level.
from_quests : U64
from_quests = 24

## The limit is what the character surely has, with every planned passive that isn't near another
## attribute's put into this one, and a few more to be on the safe side. A plan that already leans
## to the attribute, has no attribute passives or ends before this level gives no limit. At an
## unknown level, it has to go on to the highest one.
is_out_of_reach :
	U64, Reach.Plan, { name : Item.Attribute, owned : U64, level : Level.Known } -> Bool
is_out_of_reach = |amount, { attribute_passives, length, .. }, { name, owned, level }| {
	free_choices = attribute_passives.count_if(is_free_choice)
	last_passive = (level ?? highest_level) + from_quests
	is_planned = !attribute_passives.is_empty() and length >= last_passive
	is_telling = is_planned and !attribute_passives.any(|id| leans_to(id, name))
	is_telling and amount > owned + (free_choices + few_passives) * per_passive
}

## What the class starts with and the gear that stays on adds, or what worn gear needs, since that
## could be put on. Part of that can have come from what's replaced.
least_owned : Item.Attribute, { gear : Reach.Gear, plan : Reach.Plan } -> U64
least_owned = |name, { gear: { kept, replaced }, plan: { ascendancy, .. } }| {
	given_by = |items| items.map(|item| item.given(name)).sum()
	met = kept.concat(replaced)
		.join_map(|item| item.attributes_needed)
		.keep_if(|needed| needed.name == name and !needed.is_unmet)
		.map(|needed| needed.amount)
	(met.max() ?? 0)
		.minus_saturated(given_by(replaced))
		.max(start_with(name, ascendancy) + given_by(kept))
}

## The classes start with 15 of their own attribute or 11 of each of two, and 7 of the others. An
## ascendancy is named after its class, such as "Witch2".
start_with : Item.Attribute, Try(Str, [NoAscendancy]) -> U64
start_with = |name, ascendancy| {
	is_named_after = |class| ascendancy.map_ok(|planned| planned.starts_with(class)) ?? False
	own = class_attributes.find_first(|{ class, .. }| is_named_after(class)).map_ok(
		|{ attributes, .. }| attributes,
	) ?? []
	if (!own.contains(name)) 7 else if (own.len() == 1) 15 else 11
}

class_attributes : List({ class : Str, attributes : List(Item.Attribute) })
class_attributes = [
	{ class: "Warrior", attributes: [Strength] },
	{ class: "Marauder", attributes: [Strength] },
	{ class: "Ranger", attributes: [Dexterity] },
	{ class: "Huntress", attributes: [Dexterity] },
	{ class: "Witch", attributes: [Intelligence] },
	{ class: "Sorceress", attributes: [Intelligence] },
	{ class: "Mercenary", attributes: [Strength, Dexterity] },
	{ class: "Duelist", attributes: [Strength, Dexterity] },
	{ class: "Druid", attributes: [Strength, Intelligence] },
	{ class: "Templar", attributes: [Strength, Intelligence] },
	{ class: "Monk", attributes: [Dexterity, Intelligence] },
	{ class: "Shadow", attributes: [Dexterity, Intelligence] },
]

## An attribute passive that's between the parts of the tree for each attribute, such as
## "attributes33".
is_free_choice : Str -> Bool
is_free_choice = |id| is_numbered(id, "attributes")

## Whether a plan with this passive can be after the attribute. The attribute passives in its part
## of the tree are named after it, such as "strength89".
leans_to : Str, Item.Attribute -> Bool
leans_to = |id, name| {
	others = match name {
		Strength => strength_passives
		Dexterity => dexterity_passives
		Intelligence => intelligence_passives
	}
	listed = |ids|
		ids.split_on("\n").any(|line| line.split_on(" ").contains(without_underscores(id)))
	is_numbered(id, Item.attribute_name(name).with_ascii_lowercased()) or is_numbered(
		id,
		"all_attributes",
	) or listed(others) or listed(every_attribute_passives)
}

is_numbered : Str, Str -> Bool
is_numbered = |id, start|
	id.starts_with(start) and U64.from_str(without_underscores(id.drop_prefix(start))).is_ok()

## Some ids end in one or two underscores, which mean nothing.
without_underscores : Str -> Str
without_underscores = |id| if (id.ends_with("_")) without_underscores(id.drop_suffix("_")) else id

# The other passives in the game's published tree that add to an attribute, or lower what gear needs
# of it.

every_attribute_passives : Str
every_attribute_passives =
	\\AscendancyDuelist1Style3Choice1Notable1 AscendancyDuelist1ThreeWeaponSetsNode
	\\AscendancyHuntress3Small2 AscendancyMercenary3Small3 AscendancyMercenary3Small5
	\\AscendancyMercenary3Small6 AscendancyMercenary3Small7 AscendancyMercenary3Small8
	\\AscendancyMonk1Notable8 AscendancyMonk1Small7 DeliriumAnoint_Paragon chaos32

strength_passives : Str
strength_passives =
	\\AscendancyDuelist1Style3Choice2Notable1 AscendancyWarrior1Small5
	\\AscendancyWarrior1Small6 AscendancyWarrior3Notable6_4 AscendancyWarrior3Small2
	\\area_attacks40 armour32 attack_speed30 attributes101 attributes103 attributes109
	\\attributes112 azmerianimals30 azmerianimals31 azmerianimals34 azmerianimals35
	\\azmerianimals36 azmerianimals4 azmerianimals5 azmerianimals6 chaos35 criticals73
	\\criticals74 druid_class_start20 druid_class_start7 duelist_class_start5
	\\duelist_class_start6 duelist_mercenary_notable1 duelist_mercenary_notable2
	\\duelist_minions11 fire_penetration23 fire_penetration28 generic_attribute_strength
	\\ignite5 life_flasks12 marauder_brute_notable1 marauder_brute_notable2
	\\marauder_class_start31 marauder_class_start32 melee37 mercenary_class_start22
	\\mercenary_class_start23 one_handed10 oracle_strength_spell1 oracle_strength_spell2
	\\oracle_strength_spell3 physical36 stun13 stun14 stun_threshold14 stun_threshold22
	\\stun_threshold25 stun_threshold27 templar_druid_notable1 templar_druid_notable2
	\\two_handed14 warrior_class_start31 warrior_class_start32

dexterity_passives : Str
dexterity_passives =
	\\accuracy48 accuracy54 attack_speed18 attack_speed19 attack_speed21 attack_speed32
	\\attributes105 attributes106 attributes113 attributes114 azmerianimals15 azmerianimals16
	\\azmerianimals17 azmerianimals18 azmerianimals4 azmerianimals42 azmerianimals47
	\\azmerianimals48 azmerianimals5 duelist_class_start5 duelist_class_start6
	\\duelist_mercenary_notable1 duelist_mercenary_notable2 evasion32
	\\generic_attribute_dexterity huntress_class_start7 lightning33 lightning_penetration25
	\\lightning_penetration26 melee34 mercenary_class_start22 mercenary_class_start23
	\\monk_class_start34 monk_class_start35 one_handed10 quarterstaff18
	\\ranger_huntress_notable1 ranger_huntress_notable2 shadow_class_start14
	\\shadow_class_start7 shadow_monk_notable1 shadow_monk_notable2 spells34 two_handed15

intelligence_passives : Str
intelligence_passives =
	\\attributes102 attributes104 attributes110 attributes111 azmerianimals53 azmerianimals54
	\\azmerianimals59 azmerianimals60 azmerianimals66 cast_speed38 cold_penetration24
	\\cold_penetration25 companions51 damage_from_mana10 druid_class_start20
	\\druid_class_start7 energy_shield26 energy_shield28 energy_shield34
	\\energy_shield_recovery16 generic_attribute_intelligence life_on_kill13 mana19
	\\mana_flasks12 monk_class_start34 monk_class_start35 shadow_class_start14
	\\shadow_class_start7 shadow_monk_notable1 shadow_monk_notable2 spells20 spells24
	\\templar_druid_notable1 templar_druid_notable2 witch_notable1 witch_sorceress_notable1
	\\witch_sorceress_notable2

# The ids are from the published tree.
expect {
	attribute_ids = [
		"attributes33",
		"intelligence35_",
		"intelligence41__",
		"strength78_",
		"fire_penetration23_",
		"AscendancyMonk1Small7",
		"all_attributes6",
	]
	attribute_ids.all(Reach.is_attribute_passive)
}
expect {
	other_ids = [
		"spells18",
		"cast_speed28__",
		"energy_shield9",
		"AscendancyWitch2Notable3",
		"intelligence",
		"attributes",
		"",
	]
	!other_ids.any(Reach.is_attribute_passive)
}
expect ["intelligence35_", "witch_sorceress_notable1", "attributes33", "azmerianimals16"]
	.all(|id| !leans_to(id, Strength))

# Each attribute has passives of its own in the tree.
expect [Strength, Dexterity, Intelligence].map(|attribute| leans_to("accuracy48", attribute)) == [
	False,
	True,
	False,
]
expect [Strength, Dexterity, Intelligence].map(|attribute| leans_to("cast_speed38", attribute)) == [
	False,
	False,
	True,
]
expect [Strength, Dexterity, Intelligence].map(|attribute| leans_to("armour32", attribute)) == [
	True,
	False,
	False,
]

## A plan of 90 passives for a class that starts with 7 Strength, with two that can go either way.
caster : Reach.Plan
caster = {
	ascendancy: Ok("Witch2"),
	attribute_passives: ["intelligence15", "attributes33", "intelligence16", "attributes78"],
	length: 90,
}

strength : U64 -> Item.AttributeNeeded
strength = |amount| { name: Strength, amount, is_unmet: True }

at_level_50 : { gear : Reach.Gear, level : Level.Known, wanted : List(Item.Attribute) }
at_level_50 = { gear: Reach.nothing_worn, level: Ok(50), wanted: [] }

# One passive is enough up to 12 and two up to 17. The limit is 27: 7, two passives that can go
# either way and two more.
expect [12, 13, 17, 18, 27, 28].map(
	|amount| Reach.judge([strength(amount)], caster, at_level_50),
) == [
	Near([{ name: Strength, passives: 1 }]),
	Near([{ name: Strength, passives: 2 }]),
	Near([{ name: Strength, passives: 2 }]),
	Unsure,
	Unsure,
	Never([strength(28)]),
]

# Two attributes share the few passives, and one that's out of reach is enough.
expect {
	dexterity = |amount| { ..strength(amount), name: Dexterity }
	judge = |first, second| Reach.judge([strength(first), dexterity(second)], caster, at_level_50)
	[judge(9, 8), judge(9, 13), judge(9, 60)] == [
		Near([{ name: Strength, passives: 1 }, { name: Dexterity, passives: 1 }]),
		Unsure,
		Never([dexterity(60)]),
	]
}

# It's never out of reach when the plan leans to the attribute, says nothing about attributes or
# ends before this level, or when the build wants the attribute.
expect {
	with_passive = |id| { ..caster, attribute_passives: caster.attribute_passives.append(id) }
	plans = [
		with_passive("strength89"),
		with_passive("stun13"),
		with_passive("all_attributes3"),
		{ ..caster, attribute_passives: [] },
		Reach.no_plan,
		{ ..caster, length: 73 },
	]
	plans.all(|plan| Reach.judge([strength(200)], plan, at_level_50) == Unsure)
}
expect Reach.judge([strength(200)], caster, { ..at_level_50, wanted: [Strength] }) == Unsure
expect Reach.judge([strength(200)], { ..caster, length: 74 }, at_level_50) == Never([strength(200)])

# At an unknown level, only a plan that goes on to the highest one is sure.
expect {
	judge = |length|
		Reach.judge(
			[strength(200)],
			{ ..caster, length },
			{ ..at_level_50, level: Err(UnknownLevel) },
		)
	[judge(123), judge(124)] == [Unsure, Never([strength(200)])]
}

# It's the same for another class, which starts with more of its own attributes.
expect {
	fighter = {
		ascendancy: Ok("Mercenary1"),
		attribute_passives: ["strength89", "dexterity3"],
		length: 90,
	}
	judge = |name, amount| Reach.judge([{ ..strength(amount), name }], fighter, at_level_50)
	[
		judge(Intelligence, 60),
		judge(Dexterity, 60),
		judge(Dexterity, 16),
		judge(Intelligence, 16),
	] == [
		Never([{ ..strength(60), name: Intelligence }]),
		Unsure,
		Near([{ name: Dexterity, passives: 1 }]),
		Near([{ name: Intelligence, passives: 2 }]),
	]
}

expect {
	starts = [
		(Strength, Ok("Warrior2")),
		(Strength, Ok("Druid1")),
		(Strength, Ok("Witch2")),
		(Strength, Err(NoAscendancy)),
		(Intelligence, Ok("Witch2")),
	]
	starts.map(|(name, ascendancy)| start_with(name, ascendancy)) == [15, 11, 7, 7, 15]
}

## Something worn, with what it needs and gives.
worn : Str, Str -> Try(List(Item), [NotAnItem])
worn = |requirements, stats|
	Item.parse(
		\\Item Class: Rings
		\\Rarity: Rare
		\\Thing
		\\--------
		\\Requires: ${requirements}
		\\--------
		\\${stats}
	).map_ok(|item| [item])

# Gear that stays on counts for what it gives and what it needs, whichever proves more. What comes
# off no longer gives anything.
expect {
	judge = |gear| Reach.judge([strength(45)], caster, { ..at_level_50, gear })
	giving = worn("Level 5", "+20 to Strength\n+9 to Intelligence")?
	needing = worn("Level 5, 35 Str", "+9 to Mana")?
	[
		judge({ kept: giving, replaced: [] }),
		judge({ kept: [], replaced: giving }),
		judge({ kept: needing, replaced: [] }),
		judge({ kept: [], replaced: needing }),
		judge({ kept: [], replaced: needing.concat(giving) }),
		judge({ kept: worn("35 (unmet) Str", "")?, replaced: [] }),
		judge({ kept: worn("35 Dex", "")?, replaced: [] }),
	] == [
		Unsure,
		Never([strength(45)]),
		Near([{ name: Strength, passives: 2 }]),
		Near([{ name: Strength, passives: 2 }]),
		Never([strength(45)]),
		Never([strength(45)]),
		Never([strength(45)]),
	]
}

# The game says it's unmet, so what's known to be there must be out of date.
expect Reach.judge([strength(7)], caster, at_level_50) == Unsure
