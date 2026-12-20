import Digits
import Flask
import Kind

## An item, read from the text the game puts on the clipboard.
Item := {
	## What it was read from.
	text : Str,
	class : Kind.Class,
	rarity : Rarity,
	name : Str,
	base : Str,
	level_needed : U64,

	## Which of them the character lacks is as it was when the item was read.
	attributes_needed : List(AttributeNeeded),

	## The least its item level can be. The screen doesn't show that, but it's never below the level
	## the item needs.
	lowest_item_level : U64,
	stack_size : U64,
	energy_shield : Dec,
	has_armour_or_evasion : Bool,
	flask : Try(Flask.Facts, [NotAFlask]),
	quality : Dec,
	socket : [NoSocket, Empty, Filled, Unsure],
	is_corrupted : Bool,
	is_identified : Bool,
	granted_skill : Try(Str, [NoSkill]),
	stats : List(Item.Stat),

	## The same without what runes and its base add, as far as the text marks them. Nothing on a
	## white item is its own.
	own_stats : List(Item.Stat),

	## The lines about what it does that could still be changed, without any ranges. Runes and what
	## every item of its base has are left out, as far as the text marks them.
	modifiers : List(Str),

	## How many lines its modifiers take up, with the reforged one.
	modifier_lines : U64,

	## Whether it was reforged, which can't be done twice.
	is_fractured : Bool,
	rune_effects : List({ gear : Str, stat : Str }),
}.{

	## As the game names it after "Rarity:". Anything else is kept as it was written.
	Rarity : [Normal, Magic, Rare, Unique, Currency, Gem, Other(Str)]

	## One of the three attributes.
	Attribute : [Strength, Dexterity, Intelligence]

	## What an item needs of an attribute. Unmet means the character doesn't have that much.
	AttributeNeeded : { name : Item.Attribute, amount : U64, is_unmet : Bool }

	## A line about what an item does, as its text with # for each number and the numbers' average,
	## such as "Adds # to # Physical Damage" and 4.
	Stat : { pattern : Str, value : Dec }

	is_eq : _

	## Reads the text the game copies for an item. Any other text isn't one.
	parse : Str -> Try(Item, [NotAnItem])
	parse = |text| {
		sections = split_sections(text)
		header = sections.first() ? |_| NotAnItem
		class = property(header, "Item Class").map_ok(Kind.Class.named) ? |_| NotAnItem
		rarity = property(header, "Rarity").map_ok(rarity_named) ? |_| NotAnItem
		titles = header.drop_if(|line| is_property(line))
		name = titles.first() ? |_| NotAnItem
		lines = sections.drop_first(1).join()
		level_needed = property(lines, "Requires").map_ok(required_level) ?? 0
		effects = lines.drop_if(|line| is_property(line) or is_note(line))

		# A white item has nothing else than what comes from its base, which the screen doesn't
		# mark.
		from_base = |line|
			[" (implicit)", " (rune)", " (enchant)"].any(|tag| line.ends_with(tag))
				or (Kind.is_flask(class) and Flask.is_base_text(to_stat(line).pattern))
		own_modifiers = if (rarity == Normal) [] else effects.drop_if(from_base)
		own_stats = own_modifiers.map(to_stat)
		is_rune = rarity == Currency and name.contains("Rune")

		Ok({
			text,
			class,
			rarity,
			name,
			base: titles.last() ?? name,
			level_needed,
			attributes_needed: property(lines, "Requires").map_ok(required_attributes) ?? [],
			lowest_item_level: property(lines, "Item Level").map_ok(
				|shown| first_number(shown).to_u64_wrap(),
			) ?? level_needed,
			stack_size: property(lines, "Stack Size").map_ok(stack_count) ?? 1,
			energy_shield: property(lines, "Energy Shield").map_ok(first_number) ?? 0,
			has_armour_or_evasion: ["Armour", "Evasion Rating"].any(
				|defence| property(lines, defence).is_ok(),
			),
			flask: flask_in(lines, own_stats),
			quality: property(lines, "Quality").map_ok(
				|shown| first_number(shown.replace_each(misread_percent, "%")),
			) ?? 0,
			socket: socket_in(lines),
			is_corrupted: lines.contains("Corrupted"),
			is_identified: !lines.contains("Unidentified"),
			granted_skill: lines.keep_oks(granted_skill).first().map_err(|_| NoSkill),
			stats: effects.map(to_stat),
			own_stats,
			modifiers: own_modifiers.drop_if(is_locked).map(Item.without_ranges),
			modifier_lines: own_modifiers.len(),
			is_fractured: own_modifiers.any(is_locked),
			rune_effects: if (is_rune) sections.join_map(rune_effects) else [],
		})
	}

	## Turns "17(10-19)% increased Spell Damage" into "17% increased Spell Damage".
	without_ranges : Str -> Str
	without_ranges = |line|
		match line.split_on("(") {
			[start, .. as rest] =>
				rest.fold(
					start,
					|text, part|
						match part {
							"${_})${after_range}" => "${text}${after_range}"
							_ => text
						},
				)
			_ => line
		}

	## A rarity as the game writes it after "Rarity:".
	rarity_text : Item.Rarity -> Str
	rarity_text = |rarity|
		match rarity {
			Normal => "Normal"
			Magic => "Magic"
			Rare => "Rare"
			Unique => "Unique"
			Currency => "Currency"
			Gem => "Gem"
			Other(name) => name
		}

	## Whether it's only there for a quest, so there's nothing to decide about it.
	is_for_quest : Item -> Bool
	is_for_quest = |item| item.class == QuestItems

	## The same stack with another number of items in it.
	with_stack_size : Item, U64 -> Item
	with_stack_size = |item, count| {
		..item,
		text: item.text.replace_first(
			"Stack Size: ${item.stack_size.to_str()}/",
			"Stack Size: ${count.to_str()}/",
		),
		stack_size: count,
	}

	## Whether an orb can surely add a modifier. A blue item has room for one that adds to the start
	## of its name and one that adds "of" something to the end, and a yellow one for six. A modifier
	## can take up two lines, so an item that may be full is taken to be.
	has_room : Item -> Bool
	has_room = |item|
		match item.rarity {
			Normal => True
			Magic => {
				has_ending = item.name.with_ascii_lowercased().contains(" of ")
				item.modifier_lines == 1 or (item.modifier_lines > 1 and !has_ending)
			}
			Rare => item.modifier_lines > 0 and item.modifier_lines < 6
			Unique | Currency | Gem | Other(_) => False
		}

	## Whether one item is surely what the other was before using orbs on it. Two yellow items
	## hardly ever have the same name, and any other is known by the stats it keeps, or is left
	## with.
	is_before : Item, Item -> Bool
	is_before = |before, now| {
		is_kept = before.keeps_stats(now) or (now.rarity == Magic and now.keeps_stats(before))
		before.can_become(now) and (before.rarity == Rare or is_kept)
	}

	## Whether every stat of one item is on the other too. A stat can change what the rest of a
	## flask's text says.
	keeps_stats : Item, Item -> Bool
	keeps_stats = |before, now| {
		is_compared = |stat| !Kind.is_flask(before.class) or !Flask.is_base_text(stat.pattern)
		before.stats.keep_if(is_compared).all(
			|stat| now.stats.any(
				|other| Item.is_same_stat(
					stat.pattern,
					other.pattern,
				) and stat.value == other.value,
			),
		)
	}

	## Whether an item has every stat it had before, and another one.
	gained_stat : Item, Item -> Bool
	gained_stat = |before, now|
		now.stats.len() > before.stats.len() and before.keeps_stats(now)

	## Text read off the screen has different capitals, and can lose a plus sign or have a letter or
	## two misread, such as "{ysical" under the cursor.
	is_same_stat : Str, Str -> Bool
	is_same_stat = |one, other| {
		first = one.drop_prefix("+").with_ascii_lowercased().to_utf8()
		second = other.drop_prefix("+").with_ascii_lowercased().to_utf8()
		first == second or is_misread(first, second)
	}

	## Splits "#% increased Attack and Cast Speed" into "#% increased Attack Speed" and "#%
	## increased Cast Speed". Resistances keep their "s", which [Item.is_same_stat] allows for.
	halves_of : Str -> List(Str)
	halves_of = |pattern|
		match pattern.split_first(" and ") {
			Ok({ before, after }) => {
				start = before.split_last(" ").map_ok(|parts| parts.before) ?? ""
				end = after.split_first(" ").map_ok(|parts| parts.after) ?? ""
				["${before} ${end}".trim(), "${start} ${after}".trim()]
			}
			Err(_) => []
		}

	## Whether using orbs on one item can have made it the other, going by their names. A stat adds
	## to a blue item's name, and taking it away does the opposite. A yellow one gets its own name,
	## and keeps it, so nothing is known without that.
	can_become : Item, Item -> Bool
	can_become = |before, now| {
		contains = |longer, shorter|
			longer.with_ascii_lowercased().contains(shorter.with_ascii_lowercased())
		is_same = |one, other| one.caseless_ascii_equals(other)
		fits = match (before.rarity, now.rarity) {
			(Normal, _) => contains(now.base, before.name.drop_prefix("Superior "))
			(Magic, Magic) => contains(now.name, before.name) or contains(before.name, now.name)
			(Magic, Rare) => contains(before.name, now.base)
			(Rare, Rare) if before.is_unnamed() or now.is_unnamed() => False
			_ => before.rarity == now.rarity and is_same(before.name, now.name) and is_same(
				before.base,
				now.base,
			)
		}
		before.class == now.class and fits
	}

	## Whether it's a yellow item whose own name couldn't be read, so it goes by that of its base.
	is_unnamed : Item -> Bool
	is_unnamed = |item| item.rarity == Rare and item.is_identified and item.name == item.base

	## Whether two items have the same name, as far as their names could be read.
	shares_name : Item, Item -> Bool
	shares_name = |one, other|
		if one.is_unnamed() or other.is_unnamed() {
			one.rarity == other.rarity and one.base.caseless_ascii_equals(other.base)
		} else {
			one.name.caseless_ascii_equals(other.name)
		}

	## Whether an item has anything that tells it from others of its base.
	has_own_stats : Item -> Bool
	has_own_stats = |item| !item.own_stats.is_empty()

	## Splits a line such as "+12% to Fire Resistance" into its pattern and number.
	stat_of : Str -> Item.Stat
	stat_of = |line| to_stat(line)

	## How much wearing it adds to an attribute. A stat can be for two or all of them.
	given : Item, Item.Attribute -> U64
	given = |item, attribute|
		item.stats
			.keep_if(
				|stat| {
					named = stat.pattern.with_ascii_lowercased()
						.drop_prefix("+")
						.drop_prefix("# to ")
					named == "all attributes" or named.split_on(" and ").contains(
						Item.attribute_name(attribute).with_ascii_lowercased(),
					)
				},
			)
			.map(|stat| stat.value.to_u64_wrap())
			.sum()

	## An attribute as the game names it.
	attribute_name : Item.Attribute -> Str
	attribute_name = |attribute|
		match attribute {
			Strength => "Strength"
			Dexterity => "Dexterity"
			Intelligence => "Intelligence"
		}
}

split_sections : Str -> List(List(Str))
split_sections = |text|
	text
		.replace_each("\r\n", "\n")
		.split_on("--------")
		.map(
			|section| section.split_on("\n")
				.map(|line| line.trim())
				.drop_if(|line| line.is_empty()),
		)
		.drop_if(|section| section.is_empty())

rarity_named : Str -> Item.Rarity
rarity_named = |name|
	match name {
		"Normal" => Normal
		"Magic" => Magic
		"Rare" => Rare
		"Unique" => Unique
		"Currency" => Currency
		"Gem" => Gem
		_ => Other(name)
	}

is_property : Str -> Bool
is_property = |line| line.contains(": ") or line.ends_with(":")

## Finds 5 in "Level 5, 11 Int". Items without a level requirement leave that part out.
required_level : Str -> U64
required_level = |requirements|
	requirements
		.split_on(", ")
		.find_first(|requirement| requirement.starts_with("Level "))
		.map_ok(|requirement| first_number(requirement).to_u64_wrap())
		?? 0

## Detailed copies describe each modifier in braces on the line above it. A flask says how full it
## is.
is_note : Str -> Bool
is_note = |line| {
	is_fullness = line.with_ascii_lowercased().starts_with("currently has ")
	line.starts_with("{") or line == "Unidentified" or line == "Corrupted" or is_fullness
}

## Finds both in "Level 5, 9 (unmet) Str, 8 Int". The first one can be written in full on screen.
required_attributes : Str -> List(Item.AttributeNeeded)
required_attributes = |requirements|
	requirements
		.split_on(", ")
		.keep_oks(
			|requirement| {
				shown_name = (requirement.split_on(" ").last() ?? "").with_ascii_lowercased()
				known = [("str", Strength), ("dex", Dexterity), ("int", Intelligence)].find_first(
					|(start, _)| shown_name.starts_with(start),
				)
				known.map_ok(
					|(_, name)| {
						name,
						amount: first_number(requirement).to_u64_wrap(),
						is_unmet: requirement.contains("(unmet)"),
					},
				)
			},
		)

## Finds 3 in "3/40".
stack_count : Str -> U64
stack_count = |stack|
	match stack {
		"${count}/${_}" => U64.from_str(count) ?? 1
		_ => 1
	}

## Reads lines such as "Recovers 90 Life over 5 Seconds" and "Consumes 10 of 65 Charges on use".
flask_in : List(Str), List(Item.Stat) -> Try(Flask.Facts, [NotAFlask])
flask_in = |lines, own_stats| {
	recovers = lines.find_first(|line| line.starts_with("Recovers ")) ? |_| NotAFlask
	{ amount, seconds } = match recovers {
		"${recovered} over ${duration}" => {
			amount: first_number(recovered),
			seconds: first_number(duration),
		}
		_ => { amount: first_number(recovers), seconds: 0 }
	}
	charges = lines.keep_oks(charges_in).first().map_err(|_| Unread)
	Ok({ amount, seconds, charges, refill: Flask.refill_from(own_stats) })
}

charges_in : Str -> Try({ per_drink : Dec, most : Dec }, [NotCharges])
charges_in = |line|
	match line {
		"Consumes ${used} of ${held}" => {
			per_drink = first_number(used)
			most = first_number(held)
			if (per_drink > 0 and most >= per_drink) Ok({ per_drink, most }) else Err(NotCharges)
		}
		_ => Err(NotCharges)
	}

## What a percent sign can be read as.
misread_percent : Str
misread_percent = "0/0"

first_number : Str -> Dec
first_number = |text| to_stat(text).value

## Copied text marks what a rune added. A tooltip doesn't, or say whether a socket is empty. Copied
## text always has an item level, and a tooltip's is left out.
socket_in : List(Str) -> [NoSocket, Empty, Filled, Unsure]
socket_in = |lines|
	if property(lines, "Sockets").is_err() {
		NoSocket
	} else if lines.any(|line| line.ends_with(" (rune)")) {
		Filled
	} else if property(lines, "Item Level").is_ok() {
		Empty
	} else {
		Unsure
	}

property : List(Str), Str -> Try(Str, [NotFound])
property = |lines, key| {
	prefix = "${key}: "
	line = lines.find_first(|candidate| candidate.starts_with(prefix))?
	Ok(line.drop_prefix(prefix).trim())
}

## Finds "Level 2 Bone Blast" in "Grants Skill: Level 2 Bone Blast". On screen there's a symbol
## before it, which can be read as letters, or as part of the first word. That gives the word a
## small "g".
granted_skill : Str -> Try(Str, [NoSkill])
granted_skill = |line|
	match line {
		"${_}rants Skill: ${skill}" => Ok(skill)
		_ => Err(NoSkill)
	}

## Reforging locks a modifier.
is_locked : Str -> Bool
is_locked = |line| line.ends_with(" (fractured)")

## Finds what a rune does to each kind of gear, such as "Armour: +10% to Fire Resistance".
## A long effect carries on over the next line.
rune_effects : List(Str) -> List({ gear : Str, stat : Str })
rune_effects = |lines|
	lines.fold(
		[],
		|effects, line|
			match line {
				"${gear}: ${stat}" if Kind.is_gear_name(gear) => effects.append({ gear, stat })
				_ =>
					match effects.last() {
						Ok(effect) => effects.drop_last(1).append({
							..effect,
							stat: "${effect.stat} ${line}",
						})
						Err(_) => effects
					}
			},
	)

## Whether two long texts differ in one place, by two letters at most. A number or percent sign
## there makes them different stats.
is_misread : List(U8), List(U8) -> Bool
is_misread = |one, other| {
	if one.len().abs_diff(other.len()) > 2 or one.len().min(other.len()) < 12 {
		return False
	}
	before = count_shared_at_start(one, other)
	after = count_shared_at_start(one.drop_first(before).rev(), other.drop_first(before).rev())
	changed = |text| text.sublist({ start: before, len: text.len() - before - after })
	has_no_sign = |letters| !letters.any(|letter| letter == '#' or letter == '%')
	[changed(one), changed(other)].all(|letters| letters.len() <= 2 and has_no_sign(letters))
}

## How many letters two texts have in common at the start.
count_shared_at_start : List(U8), List(U8) -> U64
count_shared_at_start = |one, other| {
	var $count = 0
	for same in one.map2(other, |first, second| first == second) {
		if !same {
			break
		}
		$count = $count + 1
	}
	$count
}

## Splits "35(25-40)% increased Spell Damage" into "#% increased Spell Damage" and 35.
## Lines with two numbers, such as "Adds 1 to 4", use their average.
to_stat : Str -> Item.Stat
to_stat = |line| {
	var $pattern = []
	var $digits = []
	var $numbers = []
	var $in_range = False
	without_tag =
		match line {
			"${stat} (${_}" => stat
			_ => line
		}

	for byte in without_tag.to_utf8().append(0) {
		if $in_range {
			$in_range = byte != ')'
		} else if Digits.is_digit(byte) or (byte == '.' and !$digits.is_empty()) {
			$digits = $digits.append(byte)
		} else {
			if !$digits.is_empty() {
				number = Str.from_utf8($digits) ?? "0"
				$numbers = $numbers.append(Dec.from_str(number) ?? 0)
				$pattern = $pattern.append('#')
				$digits = []
			}
			if byte == '(' {
				$in_range = True
			} else if byte != 0 {
				$pattern = $pattern.append(byte)
			}
		}
	}

	count = $numbers.len().to_dec()
	{
		pattern: Str.from_utf8($pattern) ?? line,
		value: if count == 0 {
			0
		} else {
			$numbers.sum() / count
		},
	}
}

wand : Str
wand =
	\\Item Class: Wands
	\\Rarity: Rare
	\\Foe Song
	\\Bone Wand
	\\--------
	\\Quality: +8% (augmented)
	\\--------
	\\Requires: Level 12, 20 Int
	\\--------
	\\Sockets: S
	\\--------
	\\Item Level: 14
	\\--------
	\\{ Prefix Modifier "Apprentice's" (Tier: 7) }
	\\35(25-40)% increased Spell Damage
	\\+1 to Level of all Physical Spell Skills
	\\Adds 2 to 6 Physical Damage

expect Item.parse(wand).map_ok(|item| item.base) == Ok("Bone Wand")
expect Item.parse(wand).map_ok(|item| item.level_needed) == Ok(12)
expect Item.parse(wand).map_ok(|item| item.quality) == Ok(8)

# A percent sign can be read as "0/0".
expect ["+6%", "+60/0", "+200/0"].map(
	|shown| Item.parse("Item Class: Boots\nRarity: Normal\nBoots\n--------\nQuality: ${shown}")
		.map_ok(|item| item.quality),
) == [Ok(6), Ok(6), Ok(20)]
expect Item.parse(wand).map_ok(|item| item.socket) == Ok(Empty)
expect {
	runed = Item.parse("${wand}\n+10% to Fire Resistance (rune)")
	runed.map_ok(|item| item.socket) == Ok(Filled)
}
expect {
	socket_with = |sockets| {
		boots = Item.parse(
			\\Item Class: Boots
			\\Rarity: Normal
			\\Rough Greaves
			\\--------
			\\Armour: 22${sockets}
		)
		boots.map_ok(|item| item.socket)
	}
	["", "\nSockets: S"].map(socket_with) == [Ok(NoSocket), Ok(Unsure)]
}
expect Item.parse("hello").is_err()
expect rune_effects([
	"Stack Size: 2/10",
	"Wand Or Staff: Gain 12% of Damage As Extra Lightning",
	"Damage",
	"All Equipment: +6 to Strength",
]) == [
	{ gear: "Wand Or Staff", stat: "Gain 12% of Damage As Extra Lightning Damage" },
	{ gear: "All Equipment", stat: "+6 to Strength" },
]
expect {
	rune = Item.parse(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Rune of Vitality
		\\--------
		\\Stack Size: 1/10
		\\Requires: Level 15
		\\Weapon: +80 to maximum Life
		\\Shields: Recover 15 Life when you Block
	)
	rune.map_ok(|item| item.rune_effects) == Ok([
		{ gear: "Weapon", stat: "+80 to maximum Life" },
		{ gear: "Shields", stat: "Recover 15 Life when you Block" },
	])
}
expect {
	armour = Item.parse(
		\\Item Class: Body Armours
		\\Rarity: Normal
		\\Runeforged Rusted Cuirass
		\\--------
		\\Armour: 45
	)
	armour.map_ok(|item| item.rune_effects) == Ok([])
}
expect to_stat("35(25-40)% increased Spell Damage") == {
	pattern: "#% increased Spell Damage",
	value: 35,
}
expect to_stat("Adds 2 to 6 Physical Damage") == {
	pattern: "Adds # to # Physical Damage",
	value: 4,
}
expect to_stat("+12.5% to Fire Resistance (implicit)") == {
	pattern: "+#% to Fire Resistance",
	value: 12.5,
}

expect Item.is_same_stat(
	"+# to Level of all Physical Spell Skills",
	"+# TO LEVEL OF ALL {YSICAL SPELL SKILLS",
)
expect Item.is_same_stat(
	"#% increased Mana Regeneration Rate",
	"#% Increased Manqregeneration Rate",
)
expect Item.halves_of("#% increased Life and Mana Recovery from Flasks") == [
	"#% increased Life Recovery from Flasks",
	"#% increased Mana Recovery from Flasks",
]
expect Item.halves_of("+# to Strength and Dexterity") == ["+# to Strength", "+# to Dexterity"]
expect !Item.is_same_stat("+# to maximum Life", "+#% to maximum Life")
expect !Item.is_same_stat("+#% to Fire Resistance", "+#% to Cold Resistance")
expect !Item.is_same_stat("# to maximum Life", "# to maximum Mana")

robe : Str
robe =
	\\Item Class: Body Armours
	\\Rarity: Magic
	\\Thorny Feathered Robe
	\\--------
	\\Energy Shield: 35
	\\--------
	\\Requires: Level 5, 11 Int
	\\--------
	\\Sockets: S 
	\\--------
	\\Item Level: 5
	\\--------
	\\{ Prefix Modifier "Thorny" (Tier: 7) — Damage, Physical }
	\\1(1-2) to 3(3-4) Physical Thorns damage

expect Item.parse(robe).map_ok(|item| item.level_needed) == Ok(5)
expect Item.parse(robe).map_ok(|item| item.energy_shield) == Ok(35)
expect Item.parse(robe).map_ok(|item| item.stats) == Ok([
	{ pattern: "# to # Physical Thorns damage", value: 2 },
])
expect ["Grants", "[O Grants", "@grants"].map(
	|start| granted_skill("${start} Skill: Level 3 Discipline"),
) == [
	Ok("Level 3 Discipline"),
	Ok("Level 3 Discipline"),
	Ok("Level 3 Discipline"),
]
expect granted_skill("Spirit: 100") == Err(NoSkill)
expect required_level("11 Int") == 0
expect required_level("Level 60 (unmet), 9 (unmet) Str") == 60
expect required_attributes("Level 5") == []
expect [
	required_attributes("Level 5, 9 (unmet) Str, 80 (augmented) Int"),
	required_attributes("9 (unmet) Strength, 80 Int"),
] == List.repeat(
	[
		{ name: Strength, amount: 9, is_unmet: True },
		{ name: Intelligence, amount: 80, is_unmet: False },
	],
	2,
)
expect {
	given = |stat|
		Item.parse("Item Class: Rings\nRarity: Rare\nThing\n--------\n${stat}")
			.map_ok(|item| item.given(Strength))
	stats = [
		"+6 TO STRENGTH",
		"+6 to Strength and Dexterity",
		"+6 to all Attributes\n+9 to Strength",
		"+6 to Dexterity",
		"+1 to Armour per Strength",
	]
	stats.map(given) == [Ok(6), Ok(6), Ok(15), Ok(0), Ok(0)]
}
expect stack_count("3/40") == 3
expect stack_count("40") == 1
expect stack_count("x/40") == 1

# The text has to agree, because that's what is saved.
expect {
	stack = |count| Item.parse(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Regal Orb
		\\--------
		\\Stack Size: ${count}/20
	)
	stack("3").map_ok(|item| item.with_stack_size(12)) == stack("12")
}

# A white flask says what it does, and a blue one's stats are in that already.
expect {
	constant =
		\\Item Class: Mana Flasks
		\\Rarity: Magic
		\\Medium Mana Flask of the Constant
		\\--------
		\\Recovers 70 Mana over 2.50 (augmented) Seconds
		\\Consumes 10 of 65 Charges on Use
		\\Currently Has 65 Charges
		\\30% increased Charges gained
		\\Refill at Wells
	flask = |text| Item.parse(text).map_ok(|item| item.flask)
	facts = {
		amount: 70,
		seconds: 2.5,
		charges: Ok({ per_drink: 10, most: 65 }),
		refill: 30,
	}
	[
		flask(constant),
		flask(constant.replace_first("Magic", "Normal")),
		flask(constant.replace_first("10 of 65", "O of 65")),
		flask(constant.replace_first("10 of 65", "10 of 6")),
		flask(constant.replace_first("Recovers 70 Mana over 2.50 (augmented) Seconds\n", "")),
	] == [
		Ok(Ok(facts)),
		Ok(Ok({ ..facts, refill: 0 })),
		Ok(Ok({ ..facts, charges: Err(Unread) })),
		Ok(Ok({ ..facts, charges: Err(Unread) })),
		Ok(Err(NotAFlask)),
	]
}

# On other gear, a line without a number is a modifier too.
expect {
	belt = "Item Class: Belts\nRarity: Magic\nBelt\n--------\nCannot be Frozen"
	Item.parse(belt).map_ok(|item| item.modifiers) == Ok(["Cannot be Frozen"])
}

# Only the last of its lines is a modifier, so there's room for another.
expect {
	medic =
		\\Item Class: Life Flasks
		\\Rarity: Magic
		\\Greater Life Flask of the Medic
		\\--------
		\\Recovers 150 Life over 4 Seconds
		\\Consumes 10 of 70 Charges on Use
		\\Refill at Wells
		\\22% Chance to gain a Charge when you kill an enemy
	Item.parse(medic).map_ok(|item| (item.modifiers, item.has_room())) == Ok((
		["22% Chance to gain a Charge when you kill an enemy"],
		True,
	))
}
expect {
	thorns = "1(1-2) to 3(3-4) Physical Thorns damage"
	Item.without_ranges(thorns) == "1 to 3 Physical Thorns damage"
}

# A range that isn't closed takes the rest of the line with it.
expect Item.without_ranges("17(10-19% increased Spell Damage") == "17"

expect {
	ring = Item.parse(
		\\Item Class: Rings
		\\Rarity: Rare
		\\Thing
		\\Iron Ring
		\\--------
		\\Item Level: 12
		\\--------
		\\+8% to Cold Resistance (implicit)
		\\--------
		\\+2 to Strength (fractured)
		\\+6(5-9) to maximum Life
	)
	ring.map_ok(
		|item| {
			modifiers: item.modifiers,
			is_fractured: item.is_fractured,
			lowest_item_level: item.lowest_item_level,
		},
	) == Ok({ modifiers: ["+6 to maximum Life"], is_fractured: True, lowest_item_level: 12 })
}

fire_ring : Str
fire_ring =
	\\Magic
	\\Ruby Ring of Skill
	\\--------
	\\Item Level: 12
	\\--------
	\\+25% to Fire Resistance (implicit)
	\\--------
	\\9% increased Cast Speed

room_in : Str -> Try(Bool, [NotAnItem])
room_in = |text| Item.parse("Item Class: Rings\nRarity: ${text}").map_ok(Item.has_room)

# What every item of a base has takes no room, and nor does a rune.
expect {
	rings = [
		fire_ring,
		"${fire_ring}\n+9 to maximum Life",
		fire_ring.replace_first(" (implicit)", ""),
		fire_ring.replace_first("(implicit)", "(rune)"),
	]
	rings.map(room_in) == [Ok(True), Ok(False), Ok(False), Ok(True)]
}

# Without "of" in its name, both lines are from one modifier.
expect room_in(
	\\Magic
	\\Beetle's Gloves
	\\--------
	\\10% increased Armour
	\\+9 to maximum Life
) == Ok(True)
expect room_in("Magic\nGloves\n--------\nUnidentified") == Ok(False)

# A stat from its base is still shown and scored, and a reforged one is its own.
expect {
	ring = Item.parse("Item Class: Rings\nRarity: ${fire_ring}\n+2 to Strength (fractured)")
	ring.map_ok(|item| { all: item.stats.len(), own: item.own_stats }) == Ok({
		all: 3,
		own: [
			{ pattern: "#% increased Cast Speed", value: 9 },
			{ pattern: "+# to Strength", value: 2 },
		],
	})
}

expect {
	belt = Item.parse("Item Class: Belts\nRarity: Normal\nLinen Belt\n--------\nHas 1 Charm Slot")
	belt.map_ok(|item| item.modifiers) == Ok([])
}

# A reforged modifier takes room too.
expect {
	yellow = |count| {
		lives = Str.join_with(List.repeat("+9 to maximum Life", count), "\n")
		room_in(
			\\Rare
			\\Thing
			\\Ruby Ring
			\\--------
			\\+25% to Fire Resistance (implicit)
			\\--------
			\\+2 to Strength (fractured)
			\\${lives}
		)
	}
	[yellow(4), yellow(5)] == [Ok(True), Ok(False)]
}

## Whether each of some items can have become the next one, and surely did.
became : List(Str) -> Try(List({ can_become : Bool, is_before : Bool }), [NotAnItem])
became = |texts| {
	items = texts.map_try(|text| Item.parse("Item Class: ${text}"))?
	Ok(
		items.map2(
			items.drop_first(1),
			|before, now| { can_become: before.can_become(now), is_before: before.is_before(now) },
		),
	)
}

# Orbs turned a white ring blue, gave it a second stat, turned it yellow, swapped a stat, took two
# away and changed the last number. It's read in other capitals now and then.
expect {
	ring = |text| "Rings\nRarity: ${text}"
	yellow =
		\\Rare
		\\Doom Loop
		\\IRON RING
		\\--------
		\\+9 to maximum Life
		\\9% increased Cast Speed
		\\+5 to Strength
	swapped =
		\\Rare
		\\DOOM LOOP
		\\Iron Ring
		\\--------
		\\+9 to maximum Life
		\\+8 to maximum Mana
		\\+5 to Strength
	rings = [
		"Normal\nSuperior Iron Ring",
		"Magic\nIron Ring of Skill\n--------\n9% increased Cast Speed",
		"Magic\nHale Iron Ring of Skill\n--------\n+9 to maximum Life\n9% increased Cast Speed",
		yellow,
		swapped,
		"Rare\nDoom Loop\nIron Ring\n--------\n+5 to Strength",
		"Rare\nDoom Loop\nIron Ring\n--------\n+6 to Strength",
	]
	became(rings.map(ring))? == List.repeat({ can_become: True, is_before: True }, 6)
}

# A blue item can lose a stat too. With other numbers, it can be another one of its base.
expect {
	blue = |name, stats| "Rings\nRarity: Magic\n${name}\n--------\n${stats}"
	hale = blue("Hale Iron Ring of Skill", "+9 to maximum Life\n9% increased Cast Speed")
	became([
		hale,
		blue("Iron Ring of Skill", "9% increased Cast Speed"),
		blue(
			"Hale Iron Ring of Skill",
			"+9 to maximum Life\n8% increased Cast Speed",
		),
	])? == [{ can_become: True, is_before: True }, { can_become: True, is_before: False }]
}

# None of these can be the same item.
expect {
	yellow = "Rings\nRarity: Rare\nDoom Loop\nIron Ring"
	[
		[yellow, "Rings\nRarity: Rare\nFoe Loop\nIron Ring"],
		[yellow, "Rings\nRarity: Rare\nDoom Loop\nRuby Ring"],
		[yellow, "Rings\nRarity: Magic\nIron Ring"],
		["Rings\nRarity: Magic\nRuby Ring of Skill", yellow],
		["Rings\nRarity: Normal\nRuby Ring", yellow],
		["Amulets\nRarity: Normal\nIron Ring", yellow],
	].all(|texts| became(texts) == Ok([{ can_become: False, is_before: False }]))
}

# More charges change how many a flask uses, and the text below can be another one.
expect {
	flask =
		\\Life Flasks
		\\Rarity: Normal
		\\Medium Life Flask
		\\--------
		\\Recovers 90 Life over 5 Seconds
		\\Consumes 10 of 65 Charges on Use
		\\Refill At Wells
	wide =
		\\Life Flasks
		\\Rarity: Magic
		\\Medium Life Flask of the Wide
		\\--------
		\\Recovers 90 Life over 5 Seconds
		\\Consumes 10 of 81 Charges on Use
		\\25% increased Maximum Charges
		\\Refill in Town
	became([flask, wide])? == [{ can_become: True, is_before: True }]
}
expect {
	wide =
		\\Life Flasks
		\\Rarity: Magic
		\\Medium Life Flask of the Wide
		\\--------
		\\Recovers 90 Life over 5 Seconds
		\\Consumes 10 of 81 Charges on Use
		\\25% increased Maximum Charges
		\\Refill in Town
	became([wide, wide.replace_first("25%", "20%")])? == [{ can_become: True, is_before: False }]
}

# More stats aren't a gain when one of those from before is gone.
expect {
	ring = |stats| Item.parse("Item Class: Rings\nRarity: Rare\nDoom Loop\n--------\n${stats}")
	before = ring("+5 to maximum Life")?
	kept = ring("+5 to maximum Life\n+7 to Strength")?
	lost = ring("+9 to maximum Mana\n+7 to Strength")?
	[kept, lost].map(|now| before.gained_stat(now)) == [True, False]
}

# A rarity the game hasn't shown before is kept as it's written, so it matches none of the others.
expect ["Rare", "Relic"].map(
	|rarity| Item.parse("Item Class: Rings\nRarity: ${rarity}\nRing").map_ok(|item| item.rarity),
) == [
	Ok(Rare),
	Ok(Other("Relic")),
]

expect [Normal, Magic, Rare, Unique, Currency, Gem, Other("Relic")].map(
	|rarity| rarity_named(Item.rarity_text(rarity)),
) == [
	Normal,
	Magic,
	Rare,
	Unique,
	Currency,
	Gem,
	Other("Relic"),
]

# A yellow item without its own name can be any of its base, but says nothing of what it was before.
expect {
	ring = |text|
		match Item.parse("Item Class: Rings\nRarity: ${text}\n--------\n+5 to Strength") {
			Ok(item) => item
			Err(NotAnItem) => crash "This should be an item"
		}
	named = ring("Rare\nDoom Loop\nIron Ring")
	unnamed = ring("Rare\nIRON RING")
	others = [
		named,
		unnamed,
		ring("Rare\nFoe Loop\nIron Ring"),
		ring("Rare\nDoom Loop\nRuby Ring"),
		ring("Magic\nIron Ring"),
	]
	[named, unnamed].map(|item| others.map(|other| item.shares_name(other))) == [
		[True, True, False, True, False],
		[True, True, True, False, False],
	] and !unnamed.can_become(named) and !unnamed.can_become(unnamed)
}

expect {
	unidentified = "Item Class: Rings\nRarity: Rare\nIron Ring\n--------\nUnidentified"
	Item.parse(unidentified).map_ok(Item.is_unnamed) == Ok(False)
}
