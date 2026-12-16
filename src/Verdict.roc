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
		from_stats = item.stats.map(|stat| stat.value * weight_of(stat.pattern, profile)).sum()
		from_stats + item.energy_shield * profile.energy_shield_weight
	}

	decide : Item, Try(Item, [NothingWorn]), Profile, Player -> Verdict
	decide = |item, worn, profile, player| {
		item_score = score(item, profile)
		worn_score = worn.map_ok(|worn_item| score(worn_item, profile)).ok_or(0)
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
		Ok(item) => Verdict.decide(item, Err(NothingWorn), test_profile, test_player)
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
