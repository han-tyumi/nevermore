import Item

## What to do with an item, given a build profile and what's worn in that slot.
Verdict := {
	action : Str,
	reason : Str,
	score : Dec,
	worn_score : Dec,
	good_stats : List(Str),
	orb_tip : Str,
}.{
	Profile : {
		name : Str,
		slots : List({ class : Str, needs_energy_shield : Bool }),
		energy_shield_weight : Dec,
		weights : List({ stat : Str, weight : Dec }),
	}

	Orbs : { transmutation : U64, augmentation : U64, regal : U64, exalted : U64 }

	Player : { level : U64, can_salvage : Bool, orbs : Orbs }

	score : Item, Profile -> Dec
	score = |item, profile| {
		# An armour piece's own energy shield already includes this modifier.
		counted = item.stats.drop_if(|stat| item.energy_shield > 0 and stat.pattern == "+# to maximum Energy Shield")
		from_stats = counted.map(|stat| stat.value * weight_of(stat.pattern, profile)).sum()
		from_stats + item.energy_shield * profile.energy_shield_weight + item.flask_strength
	}

	## Updates the counts when the item is a stack of orbs.
	count_orbs : Orbs, Item -> Orbs
	count_orbs = |orbs, item|
		match item.name {
			"Orb of Transmutation" => { ..orbs, transmutation: item.stack_size }
			"Orb of Augmentation" => { ..orbs, augmentation: item.stack_size }
			"Regal Orb" => { ..orbs, regal: item.stack_size }
			"Exalted Orb" => { ..orbs, exalted: item.stack_size }
			_ => orbs
		}

	decide : Item, Dec, Profile, Player -> Verdict
	decide = |item, worn_score, profile, player| {
		item_score = score(item, profile)
		good_stats = item.stats.keep_if(|stat| weight_of(stat.pattern, profile) > 0)
		{ action, reason } = choose({ item, item_score, worn_score, profile, player })

		{
			action,
			reason,
			score: item_score,
			worn_score,
			good_stats: good_stats.map(|stat| stat.pattern.replace_first("#", stat.value.to_str().drop_suffix(".0"))),
			orb_tip: if action == "Wear" {
				orb_tip(item, good_stats.len(), player.orbs)
			} else {
				""
			},
		}
	}
}

weight_of : Str, Verdict.Profile -> Dec
weight_of = |pattern, profile|
	profile.weights.find_first(|entry| entry.stat == pattern).map_ok(|entry| entry.weight).ok_or(0)

choose : { item : Item, item_score : Dec, worn_score : Dec, profile : Verdict.Profile, player : Verdict.Player } -> { action : Str, reason : Str }
choose = |{ item, item_score, worn_score, profile, player }|
	if item.rarity == "Unique" {
		{ action: "Keep", reason: "Uniques are worth reading yourself." }
	} else if item.rarity == "Currency" {
		{ action: "Keep", reason: "You have ${item.stack_size.to_str()} in this stack." }
	} else if !(gear_classes.contains(item.class)) {
		{ action: "Keep", reason: "I can't judge this kind of item yet." }
	} else if !(suits(item, profile)) {
		recycle(item, player, "This build doesn't use it.")
	} else if !(item.is_identified) {
		{ action: "Identify", reason: "It could suit this build." }
	} else if item_score <= worn_score {
		recycle(item, player, "It's no better than what you're wearing.")
	} else if item.level_needed > player.level {
		{ action: "Stash", reason: "It's better, but needs level ${item.level_needed.to_str()}." }
	} else {
		{ action: "Wear", reason: "It's better than what you're wearing." }
	}

## Only these are ever recommended for recycling, so a jewel or a quest item is safe.
gear_classes : List(Str)
gear_classes = [
	"Amulets",
	"Belts",
	"Body Armours",
	"Boots",
	"Bows",
	"Bucklers",
	"Claws",
	"Crossbows",
	"Daggers",
	"Flails",
	"Foci",
	"Gloves",
	"Helmets",
	"Life Flasks",
	"Mana Flasks",
	"One Hand Axes",
	"One Hand Maces",
	"One Hand Swords",
	"Quarterstaves",
	"Quivers",
	"Rings",
	"Sceptres",
	"Shields",
	"Spears",
	"Staves",
	"Two Hand Axes",
	"Two Hand Maces",
	"Two Hand Swords",
	"Wands",
]

suits : Item, Verdict.Profile -> Bool
suits = |item, profile|
	profile.slots.any(|slot| slot.class == item.class and (!(slot.needs_energy_shield) or item.energy_shield > 0))

recycle : Item, Verdict.Player, Str -> { action : Str, reason : Str }
recycle = |item, player, reason|
	if item.has_socket or item.quality > 0 {
		if player.can_salvage {
			{ action: "Salvage", reason }
		} else {
			{ action: "Stash", reason: "${reason} Salvage it once that's unlocked." }
		}
	} else if item.rarity == "Magic" or item.rarity == "Rare" {
		{ action: "Disenchant", reason }
	} else {
		{ action: "Sell", reason }
	}

orb_tip : Item, U64, Verdict.Orbs -> Str
orb_tip = |item, good_stat_count, orbs|
	match item.rarity {
		"Normal" if orbs.transmutation > 0 => "Use a Transmutation. You have ${orbs.transmutation.to_str()}."
		"Magic" if item.stats.len() < 2 and good_stat_count > 0 and orbs.augmentation > 0 => "Use an Augmentation. You have ${orbs.augmentation.to_str()}."
		"Magic" if good_stat_count >= 2 and orbs.regal > 0 => "Use a Regal. You have ${orbs.regal.to_str()}."
		"Rare" if good_stat_count >= 3 and item.stats.len() < 6 and orbs.exalted > 1 => "Use an Exalted. You have ${orbs.exalted.to_str()}."
		_ => ""
	}

test_profile : Verdict.Profile
test_profile = {
	name: "Test",
	slots: [{ class: "Wands", needs_energy_shield: False }, { class: "Gloves", needs_energy_shield: True }],
	energy_shield_weight: 0.5,
	weights: [{ stat: "#% increased Spell Damage", weight: 1 }],
}

test_player : Verdict.Player
test_player = { level: 8, can_salvage: False, orbs: { transmutation: 0, augmentation: 6, regal: 0, exalted: 0 } }

verdict_for : Str -> Verdict
verdict_for = |text|
	match Item.parse(text) {
		Ok(item) => Verdict.decide(item, 0, test_profile, test_player)
		Err(_) => {
			crash "The test item should parse."
		}
	}

expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\n20% increased Spell Damage").action == "Wear"
expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\n20% increased Spell Damage").orb_tip == "Use an Augmentation. You have 6."
expect verdict_for("Item Class: Wands\nRarity: Rare\nBone Wand\n--------\nUnidentified").action == "Identify"
expect verdict_for("Item Class: Wands\nRarity: Magic\nBone Wand\n--------\nRequires: Level 20, 30 Int\n--------\n20% increased Spell Damage").action == "Stash"
expect verdict_for("Item Class: Gloves\nRarity: Rare\nIron Gloves\n--------\nArmour: 20").action == "Disenchant"
expect verdict_for("Item Class: Gloves\nRarity: Normal\nIron Gloves\n--------\nSockets: S").action == "Stash"
expect verdict_for("Item Class: Bows\nRarity: Normal\nCrude Bow").action == "Sell"

no_orbs : Verdict.Orbs
no_orbs = { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }

expect {
	stack = Item.parse("Item Class: Stackable Currency\nRarity: Currency\nRegal Orb\n--------\nStack Size: 3/20")
	stack.map_ok(|item| Verdict.count_orbs(no_orbs, item)) == Ok({ ..no_orbs, regal: 3 })
}
expect {
	robe = Item.parse("Item Class: Body Armours\nRarity: Magic\nRobe\n--------\nEnergy Shield: 26\n--------\n+5 to maximum Energy Shield")
	profile = { ..test_profile, weights: [{ stat: "+# to maximum Energy Shield", weight: 1 }] }
	robe.map_ok(|item| Verdict.score(item, profile)) == Ok(13)
}
expect verdict_for("Item Class: Jewels\nRarity: Magic\nEmerald").action == "Keep"
