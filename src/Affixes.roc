## What the game's modifiers roll, and which of them flasks and charms can have.
##
## From Path of Building Community's data for Path of Exile 2, which it generates from the game's
## own files: `src/Data/ModItem.lua`, `ModFlask.lua` and `ModCharm.lua` at commit cce19dd of
## [PathOfBuilding-PoE2](https://github.com/PathOfBuildingCommunity/PathOfBuilding-PoE2), under
## the MIT License. Item data (c) Grinding Gear Games.
##
## A stat's typical roll is the median, over the tiers of the modifier that gives only that stat on
## gear, of the middle of each tier's range. Where several modifiers give it, the one with the most
## tiers counts. A range of damage counts as its average, as [Item.stat_of] reads it. The modifier
## is what the data calls a `group`, and tiers that only the `genesis_tree_*`, `soul` and
## `marksman` tags allow are left out.
import Item
import Kind

Affixes :: [].{

	## What a modifier usually gives of a stat, for the stats listed here.
	typical_roll : Str -> Try(Dec, [NotFound])
	typical_roll = |stat|
		rolls.find_first(|entry| Item.is_same_stat(entry.stat, stat)).map_ok(|entry| entry.roll)

	## Whether a flask or charm of this class can have a modifier with this stat. Gear can't have
	## any of those listed here, so it's never true of it.
	can_be_on : Str, Kind.Class -> Bool
	can_be_on = |stat, class| {
		listed = if class == LifeFlasks {
			any_flask_or_charm.concat(any_flask).concat(life_flask)
		} else if class == ManaFlasks {
			any_flask_or_charm.concat(any_flask).concat(mana_flask)
		} else if class == Charms {
			any_flask_or_charm.concat(charm)
		} else {
			[]
		}
		listed.any(|known| Item.is_same_stat(known, stat))
	}
}

rolls : List({ stat : Str, roll : Dec })
rolls = [
	{ stat: "+# to maximum Life", roll: 109.5 },
	{ stat: "#% increased maximum Life", roll: 5.5 },
	{ stat: "# Life Regeneration per second", roll: 11.05 },
	{ stat: "+# to maximum Mana", roll: 105.75 },
	{ stat: "#% increased maximum Mana", roll: 5.5 },
	{ stat: "#% increased Mana Regeneration Rate", roll: 48.25 },
	{ stat: "+# to maximum Energy Shield", roll: 44.5 },
	{ stat: "#% increased maximum Energy Shield", roll: 29.5 },
	{ stat: "#% increased Energy Shield", roll: 67.5 },
	{ stat: "#% increased Energy Shield Recharge Rate", roll: 21.5 },
	{ stat: "+# to Armour", roll: 143.5 },
	{ stat: "#% increased Armour", roll: 67.5 },
	{ stat: "+# to Evasion Rating", roll: 131.5 },
	{ stat: "#% increased Evasion Rating", roll: 67.5 },
	{ stat: "#% increased Armour and Evasion", roll: 67.5 },
	{ stat: "#% increased Armour and Energy Shield", roll: 67.5 },
	{ stat: "#% increased Evasion and Energy Shield", roll: 67.5 },
	{ stat: "#% increased Armour, Evasion and Energy Shield", roll: 67.5 },
	{ stat: "+# to Stun Threshold", roll: 111 },
	{ stat: "#% of Damage taken Recouped as Life", roll: 17 },
	{ stat: "#% reduced Attribute Requirements", roll: 25 },
	{ stat: "+#% to Fire Resistance", roll: 25.5 },
	{ stat: "+#% to Cold Resistance", roll: 25.5 },
	{ stat: "+#% to Lightning Resistance", roll: 25.5 },
	{ stat: "+#% to Chaos Resistance", roll: 15.5 },
	{ stat: "+#% to Maximum Chaos Resistance", roll: 2 },
	{ stat: "+#% to all Elemental Resistances", roll: 11.5 },
	{ stat: "+#% to Maximum Fire Resistance", roll: 2 },
	{ stat: "+#% to Maximum Cold Resistance", roll: 2 },
	{ stat: "+#% to Maximum Lightning Resistance", roll: 2 },
	{ stat: "+# to Strength", roll: 22.5 },
	{ stat: "+# to Dexterity", roll: 22.5 },
	{ stat: "+# to Intelligence", roll: 22.5 },
	{ stat: "+# to all Attributes", roll: 15 },
	{ stat: "+# to Spirit", roll: 46.5 },
	{ stat: "+# to Level of all Spell Skills", roll: 2 },
	{ stat: "+# to Level of all Fire Spell Skills", roll: 3 },
	{ stat: "+# to Level of all Cold Spell Skills", roll: 3 },
	{ stat: "+# to Level of all Lightning Spell Skills", roll: 3 },
	{ stat: "+# to Level of all Chaos Spell Skills", roll: 3 },
	{ stat: "+# to Level of all Physical Spell Skills", roll: 3 },
	{ stat: "+# to Level of all Minion Skills", roll: 2.5 },
	{ stat: "+# to Level of all Melee Skills", roll: 2 },
	{ stat: "+# to Level of all Projectile Skills", roll: 3 },
	{ stat: "+# to Level of all Trap Skills", roll: 3.5 },
	{ stat: "#% increased Spell Damage", roll: 28.75 },
	{ stat: "#% more Spell Damage", roll: 36.5 },
	{ stat: "#% increased Fire Damage", roll: 23.5 },
	{ stat: "#% increased Cold Damage", roll: 23.5 },
	{ stat: "#% increased Lightning Damage", roll: 23.5 },
	{ stat: "#% increased Chaos Damage", roll: 23.5 },
	{ stat: "#% increased Physical Damage", roll: 109.5 },
	{ stat: "#% increased Elemental Damage with Attacks", roll: 73 },
	{ stat: "Gain #% of Damage as Extra Fire Damage", roll: 28.5 },
	{ stat: "Gain #% of Damage as Extra Cold Damage", roll: 28.5 },
	{ stat: "Gain #% of Damage as Extra Lightning Damage", roll: 28.5 },
	{ stat: "Adds # to # Physical Damage", roll: 20.25 },
	{ stat: "Adds # to # Fire Damage", roll: 38 },
	{ stat: "Adds # to # Cold Damage", roll: 32.25 },
	{ stat: "Adds # to # Lightning Damage", roll: 38.625 },
	{ stat: "Adds # to # Physical Damage to Attacks", roll: 8.5 },
	{ stat: "Adds # to # Fire damage to Attacks", roll: 15.75 },
	{ stat: "Adds # to # Cold damage to Attacks", roll: 12.75 },
	{ stat: "Adds # to # Lightning damage to Attacks", roll: 15.5 },
	{ stat: "+# to Accuracy Rating", roll: 173.75 },
	{ stat: "#% increased Attack Speed", roll: 16.5 },
	{ stat: "#% increased Cast Speed", roll: 20.5 },
	{ stat: "#% increased Critical Hit Chance", roll: 24.5 },
	{ stat: "#% increased Critical Hit Chance for Spells", roll: 55.5 },
	{ stat: "#% increased Critical Damage Bonus", roll: 24.5 },
	{ stat: "#% increased Critical Spell Damage Bonus", roll: 29.5 },
	{ stat: "#% increased Projectile Speed", roll: 28 },
	{ stat: "#% increased Movement Speed", roll: 22.5 },
	{ stat: "#% increased Rarity of Items found", roll: 12.5 },
	{ stat: "#% increased Flask Life Recovery rate", roll: 22.5 },
	{ stat: "#% increased Flask Mana Recovery rate", roll: 22.5 },
	{ stat: "#% increased Flask Charges gained", roll: 22.5 },
	{ stat: "#% increased Charm Charges gained", roll: 22.5 },
	{ stat: "#% increased Charm Effect Duration", roll: 18.5 },
]

any_flask_or_charm : List(Str)
any_flask_or_charm = [
	"#% increased Charges gained",
	"#% increased maximum Charges",
	"#% reduced Charges per use",
	"#% Chance to gain a charge when you kill an enemy",
	"Gains # Charges per Second",
]

any_flask : List(Str)
any_flask = [
	"#% increased Recovery rate",
	"#% increased Amount Recovered",
	"#% reduced Amount Recovered",
	"#% of Recovery applied Instantly",
	"Instant Recovery",
]

life_flask : List(Str)
life_flask = [
	"#% increased Life Recovered",
	"#% more Recovery if used while on Low Life",
	"Removes #% of Life Recovered from Mana when used",
	"Grants #% of Life Recovery to Minions",
]

mana_flask : List(Str)
mana_flask = [
	"#% increased Mana Recovered",
	"#% more Recovery if used while on Low Mana",
	"Removes #% of Mana Recovered from Life when used",
]

charm : List(Str)
charm = [
	"#% increased Duration",
	"Recover # Life when Used",
	"Recover # Mana when Used",
	"Also grants # Guard",
]

expect Affixes.typical_roll("+# to maximum life") == Ok(109.5)

expect Affixes.typical_roll("#% increased Light Radius") == Err(NotFound)

expect {
	classes = [LifeFlasks, ManaFlasks, Charms, Belts]
	on = |stat| classes.keep_if(|class| Affixes.can_be_on(stat, class))
	[
		"#% increased Charges gained",
		"#% increased Amount Recovered",
		"#% increased Life Recovered",
		"Also grants # Guard",
		"+# to maximum Life",
	].map(on) == [
		[LifeFlasks, ManaFlasks, Charms],
		[LifeFlasks, ManaFlasks],
		[LifeFlasks],
		[Charms],
		[],
	]
}
