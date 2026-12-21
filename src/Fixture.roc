import Item
import Reach
import Resisted
import Support
import Verdict
import "screens/boots_in_bag.json" as boots_in_bag_text : Str
import "screens/character.json" as character_text : Str
import "screens/forgemark_material.json" as forgemark_material_text : Str
import "screens/full_bag.json" as full_bag_text : Str
import "screens/linen_belt.json" as linen_belt_text : Str
import "screens/picking_modifier.json" as picking_modifier_text : Str
import "screens/regal_orb.json" as regal_orb_text : Str
import "screens/stash_tabs.json" as stash_tabs_text : Str
import "screens/worn_wand.json" as worn_wand_text : Str

## What the tests of several modules share: what was read from screens the game showed, as
## `mise run replay --save` keeps it, and builds to judge by. Only tests use it.
Fixture :: [].{

	## A saved screen with the character's resistances in sight.
	character : Str
	character = character_text

	## A forgemark material pointed at in the bag.
	forgemark_material : Str
	forgemark_material = forgemark_material_text

	## The bag with nothing pointed at.
	full_bag : Str
	full_bag = full_bag_text

	## The cursor is on the belt, with a tooltip over the top of the bag.
	linen_belt : Str
	linen_belt = linen_belt_text

	## The crafting menu while a modifier is being picked.
	picking_modifier : Str
	picking_modifier = picking_modifier_text

	## The crafting menu with an orb picked, over the worn wand.
	regal_orb : Str
	regal_orb = regal_orb_text

	## The worn wand pointed at.
	worn_wand : Str
	worn_wand = worn_wand_text

	## A magic belt, as the game copies it.
	copied_belt : Str
	copied_belt =
		\\Item Class: Belts
		\\Rarity: Magic
		\\Thing
		\\--------
		\\40% increased Mana Recovery from Flasks

	## A plain belt, as the game copies it.
	worn_linen_belt : Str
	worn_linen_belt =
		\\Item Class: Belts
		\\Rarity: Normal
		\\Linen Belt
		\\--------
		\\31% increased Mana Recovery from Flasks

	## Reads an item from the text the game copies. Text that isn't one stops the tests.
	item : Str -> Item
	item = |text|
		match Item.parse(text) {
			Ok(parsed) => parsed
			Err(NotAnItem) => crash "A test item doesn't parse: ${text}"
		}

	## The bag on a saved screen.
	bag_in : Str -> seen where [seen.Json.Parseable([InvalidJson(Str)])]
	bag_in = |text| {
		screen : { bag : seen }
		screen = read(text)
		screen.bag
	}

	## The same boots on a red background and a blue one, as the colours of two by two squares.
	boots : { unusable : List(U32), usable : List(U32) }
	boots = read(boots_in_bag_text)

	## The currency tab has 11 Transmutation, 12 Augmentation, an Orb of Alchemy and some of each
	## quality material for gear. The other tab has runes.
	stash_tabs : { currency : List(List(U32)), runes : List(List(U32)) }
	stash_tabs = read(stash_tabs_text)

	## The stash's gem tab with gems of three levels, and nothing pointed at.
	gem_tab_lines : Str
	gem_tab_lines =
		\\976|575|1102|608|231|226|160|SKILL
		\\1378|574|1592|608|230|224|159|SUPPORT
		\\1831|575|2026|608|231|225|160|RESERVE
		\\2283|575|2463|608|230|224|159|UNCUT
		\\788|710|922|746|236|225|190|LEVEL 3
		\\788|948|922|982|235|225|190|LEVEL 2
		\\788|1186|918|1219|237|225|191|LEVEL 1
		\\1575|2354|1709|2400|228|206|151|5 / 500
		\\1388|2862|1947|2921|130|118|99|Enter keywords here...

	## The gem tab with the first gem pointed at. Its tooltip covers the numbers below.
	pointed_in_gem_tab : Str
	pointed_in_gem_tab =
		\\1831|575|2026|608|231|225|160|RESERVE
		\\2283|575|2463|608|230|224|159|UNCUT
		\\788|710|924|746|236|225|190|LEVEL 4
		\\788|948|890|982|236|225|190|LEVEL
		\\788|1186|890|1219|236|225|190|LEVEL
		\\788|1424|918|1458|237|225|191|LEVEL 1
		\\1306|798|2090|861|172|160|130|UNCUT SKILL GEM (LEVEL 4)
		\\968|910|2426|956|163|163|242|CREATES A SKILL GEM OR LEVEL AN EXISTING GEM TO LEVEL 4
		\\1342|1003|2060|1043|163|163|163|USE TO ENGRAVE A SKILL GEM.
		\\1889|1112|2172|1158|224|211|57|Y Unstash
		\\1574|2354|1709|2400|228|206|151|6/ 500
		\\1388|2862|1947|2921|130|118|99|Enter keywords here...

	## Reads what a test needs from a saved screen. One that doesn't parse stops the tests.
	read : Str -> parsed where [parsed.Json.Parseable([InvalidJson(Str)])]
	read = |text|
		match Json.parse(text) {
			Ok(parsed) => parsed
			Err(InvalidJson(problem)) => crash "A saved screen doesn't parse: ${problem}"
		}

	## Lines of text on screen, one to a row: the left, top, right and bottom edges, the red, green
	## and blue of the colour, and the text, split by `|`. An empty row is left out, so a test can
	## take a line away. A row that doesn't parse stops the tests.
	lines : Str -> List(
		{
			text : Str,
			left : U32,
			top : U32,
			right : U32,
			bottom : U32,
			color : U32,
		},
	)
	lines = |text|
		text.split_on("\n").drop_if(Str.is_empty).map(
			|row|
				match row.split_on("|") {
					[left, top, right, bottom, red, green, blue, words] => {
						number = |digits|
							match U32.from_str(digits) {
								Ok(parsed) => parsed
								Err(_) => crash "A test line has \"${digits}\" for a number: ${row}"
							}
						color = number(red) * 0x10000 + number(green) * 0x100 + number(blue)
						{
							text: words,
							left: number(left),
							top: number(top),
							right: number(right),
							bottom: number(bottom),
							color,
						}
					}
					_ => crash "A test line doesn't have eight parts: ${row}"
				},
		)

	## The crafting menu with an Orb of Augmentation picked for a magic wand.
	augmenting_lines : Str
	augmenting_lines =
		\\1758|558|2980|612|120|149|243|APPRENTICE'S BONE WAND OF EXCITEMENT
		\\2291|677|2446|717|165|165|165|WAND
		\\1998|776|2840|818|163|163|242|GRANTS SKILL: LEVEL 2 BONE BLAST
		\\2058|874|2681|916|162|162|241|21% MORE SPELL DAMAGE
		\\2180|1032|2560|1067|223|198|129|CRAFTING TARGET
		\\2179|1128|2858|1175|172|160|130|ORB OF AUGMENTATION
		\\1800|1240|3238|1282|163|163|242|AUGMENTS A MAGIC ITEM WITH A NEW RANDOM MODIFIER
		\\2083|1326|2958|1384|213|93|93|Item has no space for more Mods.

	## A magic wand pointed at while the game shows the ranges of its numbers.
	wand_with_ranges : Str
	wand_with_ranges =
		\\1758|558|2980|612|120|149|243|APPRENTICE'S BONE WAND OF EXCITEMENT
		\\2119|676|2622|722|223|220|209|WAND: ITEM LEVEL 4
		\\1998|776|2840|818|163|163|242|GRANTS SKILL: LEVEL 2 BONE BLAST
		\\2315|874|2817|916|162|162|242|MORE SPELL DAMAGE

	## A Regal Orb in the stash, pointed at.
	regal_lines : Str
	regal_lines =
		\\1610|1008|1910|1055|172|160|131|REGAL ORB
		\\1860|1120|1954|1174|223|220|210|1/20
		\\1565|1121|1837|1161|163|163|163|STACK SIZE:
		\\1002|1212|2518|1260|162|162|242|UPGRADES A MAGIC ITEM TO A RARE ITEM, ADDING 1 MODIFIER
		\\1106|1305|2525|1351|160|163|159|TO USE, THEN A ONA MAGIC ITEM TO APPLY/T. CURRENT
		\\1505|1480|2050|1526|126|150|145|X Use Y Unstash

	## Picking a modifier of a rare wand to upgrade.
	picking_lines : Str
	picking_lines =
		\\2660|1330|3622|1389|236|221|149|Select the modifier you wish to upgrade
		\\3012|1432|3274|1480|243|221|83|PAIN CRY
		\\2966|1500|3320|1548|243|221|83|BONE WAND
		\\2891|1610|3393|1652|223|220|210|WAND: ITEM LEVEL 8
		\\2927|1676|3360|1725|223|221|210|REQUIRES: LEVEL 6
		\\2230|1877|2359|1910|172|173|173|PREFIX
		\\2690|1880|3694|1921|152|150|232|+1 TO LEVEL OF ALL PHYSICAL SPELL SKILLS
		\\2228|1946|2357|1981|171|171|172|SUFFIX
		\\2868|1950|3807|1992|163|163|242|INCREASED MANA REGENERATION RATE
		\\2606|2020|3779|2074|163|163|242|8(8-12)% INCREASED MANA REGENERATION RATE

	## The rows of text while a support is picked for a skill, with one pointed at.
	picking_support : Str
	picking_support =
		\\3916|283|4206|323|234|234|191|BONESTORM
		\\3690|704|3958|743|231|209|154|BRUTALITY I
		\\4184|704|4432|743|229|207|152|BURGEON I
		\\3925|1044|4210|1083|171|171|171|BRUTALITY II
		\\1437|1204|1720|1250|117|205|193|BURGEON I
		\\1434|1274|1603|1319|113|159|156|Support
		\\1414|1368|1669|1413|221|219|208|Channelling
		\\1415|1457|1916|1497|222|219|209|CATEGORY: BURGEON
		\\1415|1532|1994|1574|221|219|208|COST MULTIPLIER: 120%
		\\2046|1614|2310|1668|222|220|209|+5 INT (25)
		\\1415|1615|2025|1663|165|163|161|SUPPORT REQUIREMENTS:
		\\1307|3106|1506|3145|154|182|111|A Select
		\\1677|3106|2143|3145|181|181|147|Show Recommended
		\\2599|3106|3018|3156|183|183|149|Search/Select Build

	## A build that uses the wand and the belt on the saved screens.
	wand_and_belt_profile : Verdict.Profile
	wand_and_belt_profile = {
		..profile,
		slots: [
			{ class: Wands, needs_energy_shield: False },
			{ class: Belts, needs_energy_shield: False },
		],
		weights: [
			{ stat: "#% more Spell Damage", weight: 1 },
			{ stat: "#% increased Mana Regeneration Rate", weight: 0.5 },
			{ stat: "#% increased Mana Recovery from Flasks", weight: 0.1 },
		],
	}

	## A build with two skills and the supports for them, most of them made at any level.
	supported_profile : Verdict.Profile
	supported_profile = {
		planned = |id, attribute, gem_level| {
			id,
			name: if (id == "BrutalityTwo") Support.name_from(id) else "${id} I",
			from_level: 1,
			to_level: 100,
			gem_level: Ok(gem_level),
			attribute: Ok(attribute),
		}
		{
			..profile,
			skills: ["BoneCage", "Bonestorm"].map(
				|name| { name, note: Err(NoNote), from_level: 1, is_cut: True },
			),
			supports: [
				{ skill: "BoneCage", wanted: [planned("Tempo", Intelligence, 1)] },
				{
					skill: "Bonestorm",
					wanted: [
						planned("Brutality", Strength, 1),
						planned("BrutalityTwo", Strength, 2),
						planned("Burgeon", Intelligence, 1),
					],
				},
			],
		}
	}

	## A build that wants nothing, for a test to add to.
	profile : Verdict.Profile
	profile = {
		slots: [],
		later_slots: [],
		granted_skills: [],
		energy_shield_weight: 0,
		pure_energy_shield_after_level: Err(NotSet),
		weights: [],
		resisted: Resisted.unknown,
		search: Err(NotSet),
		skills: [],
		level_order: [],
		support_order: [],
		supports: [],
		plan: Reach.no_plan,
		play: { sources: [], stages: [] },
	}
}
