import Color
import Kind
import Window

## The item a tooltip on screen describes, written the way the game would copy it.
Tooltip := [].{

	## A line of text and where it was. Measured on a picture 3200 pixels tall.
	Line : { text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32 }

	## Part of that picture.
	Area : { left : U32, top : U32, right : U32, bottom : U32 }

	Problem : [NoTooltip, ShowsRanges, Unclear]

	## Marks what the character lacks in a line such as "REQUIRES: 9 STRENGTH, 8 INT" the way copied text
	## does. The game shows just those numbers in red.
	mark_unmet : { text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32, word_colors : List(U32) } -> Line
	mark_unmet = |{ text, left, top, right, bottom, color, word_colors }| {
		texts = text.split_on(" ")
		words = List.map2(texts, word_colors, |word, word_color| { word, color: word_color })
		marked = words.map_with_index(
			|{ word, color: word_color }, index|
				match words.get(index + 1) {
					Ok(next) if is_number(word) and is_attribute(next.word) and is_unmet_red(word_color) and !(is_unmet_red(next.color)) => "${word} (UNMET)"
					_ => word
				},
		)
		{ text: if (texts.len() == word_colors.len()) Str.join_with(marked, " ") else text, left, top, right, bottom, color }
	}

	## Finds the item being pointed at, and the worn one, which can be the same. Comparing shows
	## the worn item next to the one being pointed at.
	read : List(Line) -> { pointed_at : Try(Str, Problem), worn : Try(Str, Problem) }
	read = |lines| {
		rows = rows_in(lines)
		tooltips = find_tooltips(rows)
		worn = tooltips.keep_if(|tooltip| tooltip.is_worn)
		others = tooltips.drop_if(|tooltip| tooltip.is_worn)
		sockets = if (rows.any(|row| row.text.contains("Manage Sockets"))) ["Sockets: S"] else []
		{
			pointed_at: first_item_text(others.concat(worn), sockets),
			worn: first_item_text(worn, if (others.is_empty()) sockets else []),
		}
	}

	## The item on the screen for picking one of its modifiers, what happens to the one that's picked,
	## and the ones the game lets you pick. It dims the rest.
	picking : List(Line) -> Try({ effect : [Upgrades, Swaps, Unknown], item : Try(Str, Problem), choices : List(Str) }, [NotPicking])
	picking = |lines| {
		title = lines.find_first(is_picking_title) ? |_| NotPicking
		after = title.text.with_ascii_lowercased()
		tooltips = find_tooltips(rows_in(lines))
		details = tooltips.first().map_ok(|tooltip| tooltip.details).ok_or([])
		Ok({
			effect: if (after.contains("upgrade")) Upgrades else if (after.contains("replace")) Swaps else Unknown,
			item: first_item_text(tooltips, []),
			choices: details.keep_if(|row| is_modifier(row) and Color.channels(row.color).blue > 160).map(|row| tidy(row.text)),
		})
	}

	## What the item being pointed at costs. Its price is above the button that buys it.
	price : List(Line) -> [NotForSale, Unclear, Gold(U64)]
	price = |lines| {
		rows = join_rows(lines)
		match rows.find_first(|row| Window.is_button(row.text, "Buy Item")) {
			Err(_) => NotForSale
			Ok(button) => {
				above = rows.keep_if(|row| row.bottom <= button.top and row.left < button.right and row.right > button.left).last()
				match above {
					Ok(row) if is_number(row.text) => U64.from_str(row.text.replace_each(",", "")).map_ok(|gold| Gold(gold)).ok_or(Unclear)
					_ => Unclear
				}
			}
		}
	}

	## A random item for sale. Armour and shields don't say how good their defences are, but do say which
	## ones they have.
	Random : { name : Str, class : Try(Str, [UnknownKind]), defences : List(Str) }

	## The random item being pointed at, if that's for sale. Its name can be read with a space too many.
	random_item : List(Line) -> Try(Random, [NotRandom])
	random_item = |lines| {
		without_spaces = |text| text.with_ascii_uppercased().replace_each(" ", "")
		title = lines.find_first(|line| without_spaces(line.text).starts_with("RANDOM")) ? |_| NotRandom
		kind = without_spaces(title.text).drop_prefix("RANDOM")
		defences = ["ARMOUR", "EVASION RATING", "ENERGY SHIELD"].keep_if(|defence| lines.any(|line| line.text.with_ascii_uppercased().starts_with("${defence}:") and line.top > title.top and is_below(line, title)))
		class = match (kind, defences) {
			("SHIELD", ["ARMOUR"]) => Ok("Tower Shields")
			("SHIELD", ["ARMOUR", "EVASION RATING"]) => Ok("Targes")
			("SHIELD", ["ARMOUR", "ENERGY SHIELD"]) => Ok("Crest Shields")
			_ => Kind.find_shown(|shown| without_spaces(shown) == kind).map_err(|_| UnknownKind)
		}
		is_random = Tooltip.price(lines) != NotForSale and (class.is_ok() or Window.sells_random(lines))
		if (is_random) Ok({ name: class.map_ok(|known| "Random ${if (kind == "SHIELD") "Shield" else tidy(Kind.called(known))}").ok_or(tidy(title.text)), class, defences }) else Err(NotRandom)
	}

	## Where text is missing from the tooltips, and worth reading again.
	unclear_areas : List(Line) -> List(Area)
	unclear_areas = |lines|
		find_tooltips(rows_in(lines)).join_map(
			|tooltip| {
				center = tooltip.center
				reach = reach_of(tooltip.titles.concat(tooltip.details), center) + 60
				sides = { left: center.minus_saturated(reach), right: center + reach }
				unclear = tooltip.details.drop_if(|row| is_whole(row, tooltip))
				if lines.any(is_picking_title) {
					unclear.map(before_row).concat(areas_between([tooltip.class_row].concat(tooltip.details), sides, { more_than: 106 }))
				} else {
					unclear_names = tooltip.titles.drop_if(|row| is_name(row.text))
					unclear_names.concat(unclear).map(|row| { left: sides.left, top: row.top.minus_saturated(16), right: sides.right, bottom: row.bottom + 16 }).concat(missing_rows(tooltip))
				}
			},
		)

	## The parts of the screen hidden by tooltips and other boxes of text, with room for their
	## edges. Very short lines are usually symbols.
	covered_areas : List(Line) -> List(Area)
	covered_areas = |lines| {
		rows = join_rows(lines)
		around_text = lines
			.keep_if(|line| line.text.count_utf8_bytes() > 3)
			.map(|line| { left: line.left.minus_saturated(text_margin), top: line.top.minus_saturated(text_margin), right: line.right + text_margin, bottom: line.bottom + text_margin })
		boxes = find_tooltips(rows).map(|{ titles, details, center, .. }| { titles, details, center }).concat(find_other_boxes(rows))
		boxes.map(|box| covered_by(box, rows)).concat(around_text)
	}

	## Swaps the lines in an area for the ones found by reading it again.
	replace_area : List(Line), Area, List(Line) -> List(Line)
	replace_area = |lines, area, found| {
		is_replaced = |line| line.top >= area.top and line.bottom <= area.bottom and line.left >= area.left and line.right <= area.right
		if (found.is_empty()) lines else lines.drop_if(is_replaced).concat(found)
	}

	## The skill gem being pointed at, with its level and whether it reserves Spirit, which tell the
	## uncut gem that makes it. Spirit is all that skills reserve.
	gem : List(Line) -> Try({ name : Str, level : U64, reserves_spirit : Bool }, [NoGem])
	gem = |lines| {
		rows = join_rows(lines)
		name_row = find_tooltips(rows).find_first(|tooltip| tooltip.class == "Skill Gems").map_ok(|tooltip| tooltip.class_row) ? |_| NoGem
		below = rows.keep_if(|row| row.top > name_row.bottom and row.top < name_row.bottom + 400 and apart(row.left, name_row.left) < 250)
		level_row = below.find_first(|row| row.text.starts_with("LEVEL:")) ? |_| NoGem
		level = U64.from_str(level_row.text.drop_prefix("LEVEL:").trim()) ? |_| NoGem
		Ok({ name: tidy(name_row.text), level, reserves_spirit: below.any(|row| row.text.starts_with("RESERVATION:")) })
	}

	## The orb picked in the crafting menu, and the game's reason if it can't be used. Its tooltip is under
	## the item's, or to the left of it when another window is open.
	picked_orb : List(Line) -> Try({ name : Str, refusal : Str }, [NotCrafting])
	picked_orb = |lines| {
		rows = join_rows(lines)
		target = rows.find_first(|row| row.text.starts_with("CRAFTING TARGET")) ? |_| NotCrafting
		name_row = rows.find_first(|row| row.top > target.bottom and row.top < target.bottom + 150 and is_currency_name(row.color)) ? |_| NotCrafting
		below = rows.keep_if(|row| row.top > name_row.bottom and row.top < name_row.bottom + 350 and row.left < name_row.right and row.right > name_row.left)
		refusal = below.find_first(|row| rarity_of(row.color) == "Unique").map_ok(|row| row.text).ok_or("")
		Ok({ name: tidy(name_row.text), refusal })
	}
}

## Whether something is named in the colour the game has for orbs and other currency.
is_currency_name : U32 -> Bool
is_currency_name = |color| {
	{ red, green, blue } = Color.channels(color)
	[(red, 172), (green, 160), (blue, 130)].all(|(part, expected)| apart(part, expected) < 10)
}

text_margin : U32
text_margin = 120

is_picking_title : Tooltip.Line -> Bool
is_picking_title = |line| line.text.with_ascii_lowercased().contains("modifier you wish to")

## The rows of text, without what's beside the modifiers on the screen for picking one.
rows_in : List(Tooltip.Line) -> List(Tooltip.Line)
rows_in = |lines|
	if lines.any(is_picking_title) {
		rows = join_rows(lines.drop_if(|line| line.text == "PREFIX" or line.text == "SUFFIX"))
		rows.map(|row| mend_number(row, rows)).keep_if(has_letters)
	} else {
		join_rows(lines)
	}

## Puts back a number such as "17(10-19)%" that was read by itself. What follows it here is always a
## percentage.
mend_number : Tooltip.Line, List(Tooltip.Line) -> Tooltip.Line
mend_number = |row, rows| {
	is_before = |other| apart(other.top, row.top) < 16 and other.right <= row.left and row.left - other.right < 200
	leading_digits = |text| text.drop_prefix("+").split_first("(").map_ok(|parts| parts.before).ok_or("")
	match rows.find_first(|other| is_before(other) and U64.from_str(leading_digits(other.text)).is_ok()) {
		Ok(number) if follows_percentage(row.text) => { ..row, left: number.left, text: "${leading_digits(number.text)}% ${row.text}" }
		_ => row
	}
}

has_letters : Tooltip.Line -> Bool
has_letters = |row| row.text.to_utf8().any(is_letter)

follows_percentage : Str -> Bool
follows_percentage = |text| ["INCREASED ", "REDUCED ", "MORE ", "LESS "].any(|word| text.starts_with(word))

## Where the number missing from the start of a row is. It's only found without the row, and is
## surest without its own end.
before_row : Tooltip.Line -> Tooltip.Area
before_row = |row| { left: row.left.minus_saturated(428), top: row.top.minus_saturated(14), right: row.left.minus_saturated(128), bottom: row.bottom + 18 }

## Where there's room for rows that weren't found, such as a skill the item grants that's dimmed.
areas_between : List(Tooltip.Line), { left : U32, right : U32 }, { more_than : U32 } -> List(Tooltip.Area)
areas_between = |rows, { left, right }, { more_than }|
	List.map2(rows, rows.drop_first(1), |above, below| { above, below })
		.keep_if(|{ above, below }| below.top > above.bottom + more_than)
		.map(|{ above, below }| { left, top: above.bottom + 8, right, bottom: below.top.minus_saturated(8) })

## Where gear has room for a row that wasn't found. Its rows are never this far apart, even with a
## divider between them.
missing_rows = |{ class, center, class_row, titles, details, next_row, .. }| {
	reach = reach_of(titles.concat(details), center) + 60
	rows = [class_row].concat(details).concat(next_row)
	if (is_gear(class)) areas_between(rows, { left: center.minus_saturated(reach), right: center + reach }, { more_than: 75 }) else []
}

## Gems, currency and quest items say what they are by their name alone.
is_gear : Str -> Bool
is_gear = |class| !(["Stackable Currency", "Uncut Gems", "Skill Gems", "Quest Items"].contains(class))

## A line about what an item does, and not one such as "QUALITY: +5%" or the skill it grants.
is_modifier : Tooltip.Line -> Bool
is_modifier = |row| !(row.text.contains(":")) and (rarity_of(row.color) == "Magic" or is_fractured(row))

## A reforged modifier is gold instead of blue.
is_fractured : Tooltip.Line -> Bool
is_fractured = |row| rarity_of(row.color) == "Rare" and Color.channels(row.color).green > 100

find_tooltips = |rows| rows.map(|row| tooltip_at(row, rows)).concat(rows.map(|row| gem_at(row, rows))).keep_oks(|tooltip| tooltip)

first_item_text = |tooltips, sockets| {
	tooltip = tooltips.first() ? |_| NoTooltip
	if !(is_clear(tooltip)) {
		Err(if (tooltip.shows_ranges) ShowsRanges else Unclear)
	} else {
		Ok(
			["Item Class: ${tooltip.class}", "Rarity: ${tooltip.rarity}"]
				.concat(tooltip.titles.map(|row| tidy(row.text)))
				.append("--------")
				.concat(tooltip.details.map(|row| "${tidy(row.text)}${tag_of(row, tooltip)}"))
				.concat(sockets)
				|> Str.join_with("\n"),
		)
	}
}

## Whether everything the advice goes by was read. A lost line or name would make it a different item.
is_clear = |tooltip| {
	{ class, rarity, titles, details, .. } = tooltip
	has_own_name = titles.len() > 1 or !(["Rare", "Unique"].contains(rarity)) or details.any(|row| row.text == "UNIDENTIFIED")
	is_complete = !(is_gear(class)) or (has_own_name and !(details.is_empty()) and titles.all(|row| is_name(row.text)))
	is_complete and details.all(|row| is_whole(row, tooltip)) and missing_rows(tooltip).is_empty()
}

## Names of gear have no digits or symbols in them, so those are letters that were misread.
is_name : Str -> Bool
is_name = |text| text.to_utf8().all(|byte| is_letter(byte) or byte >= 128 or [' ', '\'', '-'].contains(byte))

## Marks what can't be changed the way copied text does, going by the colour and by the divider that
## keeps an item's own modifiers below the rest.
tag_of = |row, { rarity, details, .. }| {
	modifiers = details.keep_if(is_modifier)
	has_divider_below = List.map2(modifiers, modifiers.drop_first(1), |above, below| above.top >= row.top and below.top > above.bottom + 36).any(|found| found)
	if !(["Magic", "Rare"].contains(rarity)) or !(is_modifier(row)) {
		""
	} else if is_fractured(row) {
		" (fractured)"
	} else if has_divider_below {
		" (implicit)"
	} else {
		""
	}
}

## Tooltips can be far wider than the text in them.
widest_plain_reach : U32
widest_plain_reach = 815

## Tooltips that aren't about a known kind of item, such as a quest item's. Three rows centred under
## each other are taken to be one.
find_other_boxes = |rows|
	rows
		.map(
			|row| {
				center = center_of(row)
				below = rows.keep_if(|lower| lower.top > row.bottom and lower.top < row.bottom + 300 and apart(center_of(lower), center) <= off_center_limit)
				{ titles: [row], details: below, center }
			},
		)
		.keep_if(|box| box.details.len() >= 2)

covered_by = |tooltip, rows| {
	reach = U32.max(reach_of(tooltip.titles.concat(tooltip.details), tooltip.center) + 150, widest_plain_reach)
	top = tooltip.titles.map(|row| row.top).min().ok_or(0)
	bottom = rows
		.keep_if(|row| row.top >= top and row.left < tooltip.center + reach and row.right + reach > tooltip.center)
		.fold(top, |lowest, row| if (row.top < lowest + 240) U32.max(lowest, row.bottom) else lowest)
	{ left: tooltip.center.minus_saturated(reach), top: top.minus_saturated(80), right: tooltip.center + reach, bottom: bottom + 130 }
}

## Text with gaps in it, such as "Recovers 90 Life", can be found as several lines.
join_rows : List(Tooltip.Line) -> List(Tooltip.Line)
join_rows = |lines| {
	var $rows = []
	for line in lines.sort_by(|unsorted| unsorted.left) {
		continues_row = |row| apart(row.top, line.top) < 16 and line.left < row.right + 60
		match $rows.find_first(continues_row) {
			Ok(row) => {
				joined = {
					..row,
					text: "${row.text} ${line.text}",
					right: U32.max(row.right, line.right),
					bottom: U32.max(row.bottom, line.bottom),
				}
				$rows = $rows.map(|other| if (other == row) joined else other)
			}
			Err(_) => {
				$rows = $rows.append(line)
			}
		}
	}
	$rows.sort_by(|row| row.top)
}

## Gems don't show a class, so they're known by their name or its colour.
gem_at = |name_row, rows| {
	has_level = rows.any(|row| row.text.starts_with("LEVEL:") and row.top > name_row.bottom and row.top < name_row.bottom + 300 and apart(row.left, name_row.left) < 250)
	gem = if name_row.text.starts_with("UNCUT") and name_row.text.contains(" GEM") {
		{ class: "Uncut Gems", rarity: "Currency" }
	} else if rarity_of(name_row.color) == "Gem" and has_level {
		{ class: "Skill Gems", rarity: "Gem" }
	} else {
		return Err(NotFound)
	}
	Ok({
		class: gem.class,
		rarity: gem.rarity,
		center: center_of(name_row),
		class_row: name_row,
		titles: [name_row],
		details: [],
		next_row: [],
		is_worn: False,
		shows_ranges: False,
	})
}

## A tooltip has the item's name above its class, and everything is centred.
tooltip_at = |class_row, rows| {
	center = center_of(class_row)
	above = rows.keep_if(|row| row.bottom <= class_row.top + 8 and apart(center_of(row), center) <= off_center_limit)
	name_row = above.last()?
	if class_row.top > name_row.bottom + 110 {
		return Err(NotFound)
	}
	is_forgemark = class_row.text == "QUEST ITEM" and rows.any(|row| row.top > class_row.bottom and row.top < class_row.bottom + 300 and apart(center_of(row), center) <= off_center_limit and row.text.contains("FORGEMARK"))
	class = if (is_forgemark) "Stackable Currency" else class_named(class_row, name_row.text)?
	rarity = if (class == "Stackable Currency") "Currency" else rarity_of(name_row.color)

	# Rare and unique items show their own name above the name of their base.
	given_name = if rarity == "Rare" or rarity == "Unique" {
		above.drop_last(1).keep_if(|row| row.bottom + 40 > name_row.top and rarity_of(row.color) == rarity)
	} else {
		[]
	}

	titles = given_name.append(name_row)
	title_reach = reach_of(titles, center)
	is_inside = |row| (row.left < center and row.right > center) or reach_of([row], center) <= title_reach

	is_story = |row| rarity == "Unique" and rarity_of(row.color) == "Unique"

	var $details = if (class == "Stackable Currency" and !(is_forgemark)) [class_row] else []
	var $bottom = class_row.bottom
	var $is_worn = False
	var $next_row = []
	below_class = rows.keep_if(|lower| lower.top > class_row.top + 16 and is_inside(lower))
	inside = below_class.drop_if(|row| is_price_of_worn(row, below_class))
	longest_gap = if (rows.any(is_picking_title)) 400 else 110
	for row in inside {
		$is_worn = $is_worn or row.text.starts_with("EQUIPPED")
		is_after = row.text.starts_with("EQUIPPED") or row.text.starts_with("CRAFTING TARGET") or is_button_hint(row.text) or is_story(row) or is_worth(row, inside)
		if is_after {
			break
		}
		if row.top > $bottom + longest_gap {
			is_below_missing_row = row.top < $bottom + 180 and apart(center_of(row), center) <= off_center_limit
			$next_row = if (is_below_missing_row) [row] else []
			break
		}

		# Besides what it does, currency explains how to use it. A quest item only has a story.
		if !(["Stackable Currency", "Quest Items"].contains(class)) or rarity_of(row.color) == "Magic" or ["MAXIMUM ITEM LEVEL", "REQUIRES"].any(|start| row.text.starts_with(start)) {
			$details = $details.append(row)
		}
		$bottom = row.bottom
	}

	Ok({
		class,
		rarity,
		center,
		class_row,
		titles,
		details: $details.map(mend_property),
		next_row: $next_row,
		is_worn: $is_worn,
		shows_ranges: class_row.text.contains("ITEM LEVEL"),
	})
}

## Whether a row starts what the item can be turned into: a price, or what's left of it. A price is
## the number right above the button that pays it.
is_worth : Tooltip.Line, List(Tooltip.Line) -> Bool
is_worth = |row, inside| row.text.ends_with("S FOR:") or (is_number(row.text) and next_below(row, inside).map_ok(|lower| is_button_hint(lower.text)).ok_or(False))

## Beside a seller, what's worn shows what they'd pay for it.
is_price_of_worn : Tooltip.Line, List(Tooltip.Line) -> Bool
is_price_of_worn = |row, inside| is_number(row.text) and next_below(row, inside).map_ok(|lower| lower.text.starts_with("EQUIPPED")).ok_or(False)

next_below : Tooltip.Line, List(Tooltip.Line) -> Try(Tooltip.Line, [NotFound])
next_below = |row, others| others.find_first(|lower| lower.top > row.bottom)

is_attribute : Str -> Bool
is_attribute = |word| ["STR", "DEX", "INT", "STRENGTH", "DEXTERITY", "INTELLIGENCE"].contains(word.drop_suffix(",").with_ascii_uppercased())

## Whether a word is surely in the red of a requirement that isn't met. Anything dimmed, or with
## something else showing through, isn't.
is_unmet_red : U32 -> Bool
is_unmet_red = |color| {
	{ red, green, blue } = Color.channels(color)
	red > 200 and green < 30 and blue < 30
}

is_number : Str -> Bool
is_number = |text| text.to_utf8().all(|byte| is_digit(byte) or byte == ',')

## Whether a line is centred under another one, which the rest of a tooltip is.
is_below : Tooltip.Line, Tooltip.Line -> Bool
is_below = |line, title| apart(center_of(line), center_of(title)) <= 30

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

is_letter : U8 -> Bool
is_letter = |byte| (byte >= 'A' and byte <= 'Z') or (byte >= 'a' and byte <= 'z')

off_center_limit : U32
off_center_limit = 14

## A row that isn't centred has lost some of its text. Skills are shown next to an icon, and
## stats aren't centred when their ranges are showing.
is_whole = |row, { class, center, shows_ranges, .. }|
	if !(has_clear_value(row, { is_gear: is_gear(class) })) {
		False
	} else if row.text.contains("GRANTS SKILL") {
		True
	} else if shows_ranges {
		row.text.to_utf8().any(is_digit) or row.text == "UNIDENTIFIED"
	} else {
		apart(center_of(row), center) <= off_center_limit
	}

## Whether a row that names a property the advice goes by also has a value for it that makes sense.
has_clear_value : Tooltip.Line, { is_gear : Bool } -> Bool
has_clear_value = |row, gear|
	match property_in(row) {
		Ok({ name, value }) if gear.is_gear =>
			match name {
				"ENERGY SHIELD" => !(value.is_empty()) and is_number(value)
				"QUALITY" => value.to_utf8().any(is_digit)
				"REQUIRES" => value.split_on(",").all(is_requirement)
				_ => True
			}
		Ok({ name: "STACK SIZE", value }) =>
			match value.split_on("/") {
				[count, most] => ![count, most].any(|number| number.is_empty() or !(is_number(number)))
				_ => False
			}
		Ok(_) => True
		Err(NotAProperty) => !(gear.is_gear) or !(is_garbled(row.text))
	}

## Every line about gear has a few letters, and never a small one right before a capital.
is_garbled : Str -> Bool
is_garbled = |text| {
	bytes = text.to_utf8()
	has_stray_capital = List.map2(bytes, bytes.drop_first(1), |letter, next| is_letter(letter) and letter >= 'a' and is_letter(next) and next <= 'Z').contains(True)
	has_stray_capital or bytes.count_if(is_letter) < 4
}

is_requirement : Str -> Bool
is_requirement = |text|
	match text.replace_first(" (UNMET)", "").trim().split_on(" ") {
		["LEVEL", number] => !(number.is_empty()) and is_number(number)
		[number, attribute] => !(number.is_empty()) and is_number(number) and is_attribute(attribute)
		_ => False
	}

## How far some rows spread from the middle of the tooltip.
reach_of : List(Tooltip.Line), U32 -> U32
reach_of = |rows, center| rows.fold(0, |reach, row| U32.max(reach, U32.max(apart(row.left, center), apart(row.right, center))))

center_of : Tooltip.Line -> U32
center_of = |row| (row.left + row.right) // 2

apart : U32, U32 -> U32
apart = |one, other| U32.abs_diff(one, other)

## Tooltips are in capitals, unlike the buttons below them.
is_button_hint : Str -> Bool
is_button_hint = |text| {
	bytes = text.to_utf8()
	bytes.count_if(|byte| byte >= 'a' and byte <= 'z') > bytes.count_if(|byte| byte >= 'A' and byte <= 'Z')
}

rarity_of : U32 -> Str
rarity_of = |color| {
	{ red, green, blue } = Color.channels(color)
	if blue > red + 40 and green > red + 60 {
		"Gem"
	} else if blue > red + 40 {
		"Magic"
	} else if red > green + 40 and green > 60 {
		"Unique"
	} else if red > blue + 60 {
		"Rare"
	} else {
		"Normal"
	}
}

## Tooltips name the class of one item, and don't say what a flask is for. Their small capitals
## are sometimes read as lowercase letters.
class_named : Tooltip.Line, Str -> Try(Str, [NotFound])
class_named = |row, name| {
	class = row.text.split_first(":").map_ok(|parts| parts.before).ok_or(row.text).with_ascii_uppercased()
	if class == "STACK SIZE" {
		Ok("Stackable Currency")
	} else if class == "QUEST ITEM" {
		Ok("Quest Items")
	} else if class == "FLASK" {
		Ok(if (name.contains("MANA")) "Mana Flasks" else "Life Flasks")
	} else {
		# Some gear names its makers too, as in "Ezomyte Gloves". Item names end the same way, but
		# only a plain one is grey, and that has no other name above it.
		is_class = |shown| shown == class or (class.ends_with(" ${shown}") and !(is_button_hint(row.text)) and rarity_of(row.color) == "Normal")
		Kind.find_shown(is_class)
	}
}

## Writes the name of a property the way it should be. Inspecting an item draws a box around one term,
## which can hide its first and last letters.
mend_property : Tooltip.Line -> Tooltip.Line
mend_property = |row| { ..row, text: property_in(row).map_ok(|{ name, value }| "${name}: ${value}").ok_or(row.text) }

## The property a row gives the value of, if most letters of its name were read. The colon can be
## missing. A modifier can end with a row that's only such a name.
property_in : Tooltip.Line -> Try({ name : Str, value : Str }, [NotAProperty])
property_in = |row| {
	bytes = row.text.with_ascii_uppercased().to_utf8()
	name_length = bytes.find_first_index(|byte| is_digit(byte) or byte == ':' or byte == '+').ok_or(bytes.len())
	letters = bytes.take_first(name_length).keep_if(is_letter)
	is_meant = |known| {
		known_letters = known.to_utf8().keep_if(is_letter)
		count_shared(letters, known_letters) * 2 > U64.max(letters.len(), known_letters.len())
	}
	name = properties.find_first(is_meant) ? |_| NotAProperty
	value = Str.from_utf8_lossy(bytes.drop_first(name_length)).drop_prefix(":").trim()
	if (value.is_empty() and is_modifier(row)) Err(NotAProperty) else Ok({ name, value })
}

## How many letters two names have in common, in the same order.
count_shared : List(U8), List(U8) -> U64
count_shared = |one, other| {
	var $counts = List.repeat(0, other.len() + 1)
	for letter in one {
		before = $counts
		var $row = [0]
		for (index, (candidate, diagonal)) in List.map2(other, before, |candidate, diagonal| (candidate, diagonal)).map_with_index(|pair, index| (index, pair)) {
			beside = $row.last().ok_or(0)
			above = before.get(index + 1).ok_or(0)
			$row = $row.append(if (candidate == letter) diagonal + 1 else U64.max(beside, above))
		}
		$counts = $row
	}
	$counts.last().ok_or(0)
}

properties : List(Str)
properties = ["ARMOUR", "ENERGY SHIELD", "EVASION RATING", "QUALITY", "REQUIRES", "SPIRIT", "STACK SIZE"]

## Turns "+I TO LEVEL OF ALL SPELL SKILLS" into "+1 to Level of All Spell Skills".
tidy : Str -> Str
tidy = |text|
	text
		.split_on(" ")
		.map_with_index(
			|word, index|
				match word {
					"I" => "1"
					"+I" => "+1"
					_ => {
						lowercase = word.with_ascii_lowercased()
						if (index > 0 and small_words.contains(lowercase)) lowercase else capitalized(lowercase)
					}
				},
		)
		|> Str.join_with(" ")

small_words : List(Str)
small_words = ["a", "and", "as", "by", "for", "from", "in", "of", "on", "or", "over", "per", "the", "to", "with"]

capitalized : Str -> Str
capitalized = |word|
	match word.to_utf8() {
		[first, .. as rest] if first >= 'a' and first <= 'z' => Str.from_utf8([first - 32].concat(rest)).ok_or(word)
		_ => word
	}

## Each test line is its left, top, right and bottom edges, its colour and its text.
test_line : Str -> Try(Tooltip.Line, [BadTestLine])
test_line = |text|
	match text.split_on("|") {
		[left, top, right, bottom, red, green, blue, words] => {
			number = |digits| U32.from_str(digits).ok_or(0)
			color = number(red) * 0x10000 + number(green) * 0x100 + number(blue)
			Ok({ text: words, left: number(left), top: number(top), right: number(right), bottom: number(bottom), color })
		}
		_ => Err(BadTestLine)
	}

read_test : Str -> Try(Str, Tooltip.Problem)
read_test = |text| Tooltip.read(test_lines(text)).pointed_at

test_lines : Str -> List(Tooltip.Line)
test_lines = |text| text.split_on("\n").keep_oks(test_line)

gloves =
	\\2404|262|2720|310|235|235|192|INVENTORY
	\\3188|572|4146|620|120|149|243|HALE SUEDE BRACERS OF THE SEAL
	\\3577|685|3752|725|162|162|162|GLOVES
	\\3423|751|3910|792|221|218|208|EVASION RATING: 10
	\\3392|842|3933|884|162|162|242|+10 TO MAXIMUM LIFE
	\\3352|908|3973|950|162|162|241|+8% TO COLD RESISTANCE
	\\3566|1000|3764|1042|223|198|129|EQUIPPED
	\\3537|1106|3832|1160|66|114|224|X Unequip

flask =
	\\3310|648|3863|696|203|203|203|MEDIUM LIFE FLASK
	\\3521|761|3652|801|163|163|163|FLASK
	\\3167|827|3400|867|163|163|163|RECOVERS
	\\3495|827|4004|872|217|215|205|LIFE OVER 5 SECONDS
	\\3420|832|3472|872|221|218|208|90
	\\3127|893|4038|938|220|218|207|CONSUMES 10 OF 65 CHARGES ON USE

helmet =
	\\1868|1008|2318|1056|203|203|203|BRIMMED HELM
	\\1999|1121|2189|1161|164|164|164|HELMET
	\\1942|1186|2167|1227|163|163|163|ARMOUR:
	\\2189|1187|2240|1227|223|220|209|26
	\\1813|1454|2408|1512|134|156|147|X Equip Y Unstash
	\\1618|3106|2069|3157|169|181|131|A Manage Sockets

wand_with_ranges =
	\\1758|558|2980|612|120|149|243|APPRENTICE'S BONE WAND OF EXCITEMENT
	\\2119|676|2622|722|223|220|209|WAND: ITEM LEVEL 4
	\\1998|776|2840|818|163|163|242|GRANTS SKILL: LEVEL 2 BONE BLAST
	\\2315|874|2817|916|162|162|242|MORE SPELL DAMAGE

crown =
	\\2553|520|3586|567|120|149|243|BLESSED IRON CROWN OF THE NEWT
	\\2975|632|3164|672|163|163|163|HELMET
	\\2918|698|3142|738|163|163|163|ARMOUR:
	\\2845|765|3291|804|163|163|163|ENERGY SHIELD: 19

armour_area = { left: 2492, top: 682, right: 3646, bottom: 754 }

reread_crown = Tooltip.replace_area(
	crown.split_on("\n").keep_oks(test_line),
	armour_area,
	["2918|698|3210|738|163|163|163|ARMOUR: 41"].keep_oks(test_line),
)

bow =
	\\558|626|1164|674|203|203|203|SUPERIOR SHORTBOW
	\\809|739|918|779|161|161|161|Bow
	\\928|804|1026|846|160|161|236|+8%
	\\697|805|907|856|163|163|163|QUALITY:
	\\737|1204|1020|1250|226|212|51|Y Unstash

ring =
	\\2300|500|2500|548|255|255|119|HAVOC LOOP
	\\2310|560|2490|608|255|255|119|IRON RING
	\\2350|673|2450|713|163|163|163|RING
	\\2200|764|2600|806|162|162|242|+I TO MAXIMUM LIFE

orbs =
	\\2000|500|2500|548|170|158|130|ORB OF TRANSMUTATION
	\\2050|613|2450|653|163|163|163|STACK SIZE: 3/40

expect read_test(gloves) == Ok("Item Class: Gloves\nRarity: Magic\nHale Suede Bracers of the Seal\n--------\nEvasion Rating: 10\n+10 to Maximum Life\n+8% to Cold Resistance")
expect read_test(flask) == Ok("Item Class: Life Flasks\nRarity: Normal\nMedium Life Flask\n--------\nRecovers 90 Life over 5 Seconds\nConsumes 10 of 65 Charges on Use")
expect read_test(helmet) == Ok("Item Class: Helmets\nRarity: Normal\nBrimmed Helm\n--------\nArmour: 26\nSockets: S")
expect read_test("${gloves}\n${helmet}") == read_test(helmet)
expect Tooltip.read(test_lines("${gloves}\n${helmet}")).worn == read_test(gloves)
expect Tooltip.read(test_lines(helmet)).worn == Err(NoTooltip)
expect Tooltip.covered_areas(test_lines(helmet)).first() == Ok({ left: 1279, top: 928, right: 2909, bottom: 1642 })
expect Tooltip.covered_areas(test_lines("2901|1418|3405|1466|70|230|70|CRIMSON COPPER\n3009|1531|3290|1582|150|150|150|RELIC\n2842|1597|3464|1642|150|150|150|MAXIMUM ITEM LEVEL: 35")).first() == Ok({ left: 2338, top: 1338, right: 3968, bottom: 1772 })
regal =
	\\1610|1008|1910|1055|172|160|131|REGAL ORB
	\\1860|1120|1954|1174|223|220|210|1/20
	\\1565|1121|1837|1161|163|163|163|STACK SIZE:
	\\1002|1212|2518|1260|162|162|242|UPGRADES A MAGIC ITEM TO A RARE ITEM, ADDING 1 MODIFIER
	\\1106|1305|2525|1351|160|163|159|TO USE, THEN A ONA MAGIC ITEM TO APPLY/T. CURRENT
	\\1505|1480|2050|1526|126|150|145|X Use Y Unstash

uncut_gem =
	\\2283|575|2463|608|230|224|159|UNCUT
	\\1306|798|2090|862|173|160|131|UNCUT SKILL GEM (LEVEL 2)
	\\968|910|2424|952|163|163|242|CREATES A SKILL GEM OR LEVEL AN EXISTING GEM TO LEVEL 2

skill_gem =
	\\788|710|922|744|235|225|190|LEVEL 2
	\\1129|1034|1563|1080|117|206|194|SKELETAL SNIPER
	\\1131|1103|1276|1137|113|159|156|Minion
	\\971|1287|1113|1327|113|159|156|LEVEL:

greaves_to_disenchant =
	\\2798|1770|3672|1818|120|149|243|ROUGH GREAVES OF THE NEWT
	\\3159|1883|3308|1923|161|161|161|BOOTS
	\\3082|1948|3380|1989|225|223|212|ARMOUR: 22
	\\2798|2040|3664|2082|163|163|242|1.2 LIFE REGENERATION PER SECOND
	\\3005|2133|3461|2173|164|165|165|DISENCHANTS FOR:
	\\3019|2216|3614|2258|203|189|154|TRANSMUTATION SHARD
	\\3069|2342|3435|2388|221|210|74|Y Disenchant

staff_to_buy =
	\\349|452|1128|514|120|149|244|CONJUROR'S VOLTAIC STAFF
	\\673|571|802|611|163|163|163|STAFF
	\\523|636|957|685|223|220|210|REQUIRES: LEVEL 8
	\\204|716|1270|796|157|160|241|A] GRANTS SKILL: LEVEL 4 LIGHTNING BOLT
	\\426|834|1047|880|162|162|241|17% MORE SPELL DAMAGE
	\\438|900|1038|946|162|162|241|+46 TO MAXIMUM MANA
	\\770|1023|850|1066|198|184|150|597
	\\601|1160|910|1216|223|211|63|Y Buy Item

trap =
	\\3565|1472|3856|1520|120|149|244|CLAY TRAP
	\\3650|1585|3768|1624|161|161|161|TRAP
	\\3425|1651|4000|1696|220|218|207|PHYSICAL DAMAGE: 8-14
	\\3390|1974|4126|2016|162|162|241|GRANTS SKILL: SHRAPNEL TRAP
	\\3540|2072|3880|2114|232|0|0|UNIDENTIFIED

crafting =
	\\1758|558|2980|612|120|149|243|APPRENTICE'S BONE WAND OF EXCITEMENT
	\\2291|677|2446|717|165|165|165|WAND
	\\1998|776|2840|818|163|163|242|GRANTS SKILL: LEVEL 2 BONE BLAST
	\\2058|874|2681|916|162|162|241|21% MORE SPELL DAMAGE
	\\2180|1032|2560|1067|223|198|129|CRAFTING TARGET
	\\2179|1128|2858|1175|172|160|130|ORB OF AUGMENTATION
	\\1800|1240|3238|1282|163|163|242|AUGMENTS A MAGIC ITEM WITH A NEW RANDOM MODIFIER
	\\2083|1326|2958|1384|213|93|93|Item has no space for more Mods.

robe_with_ranges =
	\\814|1052|1545|1100|120|149|243|THORNY FEATHERED ROBE
	\\835|1164|1530|1210|223|220|210|BODY ARMOUR: ITEM LEVEL 5
	\\960|1231|1388|1270|165|165|165|NERGY SHIEL : 35
	\\873|1322|1494|1371|223|220|210|REQUIRES: LEVEL 5, 11 INT
	\\710|1414|1757|1468|164|165|243|1(1-2) TO 3(3-4) PHYSICAL THORNS DAMAGE

unique =
	\\2916|1306|3282|1354|237|104|21|FACEBREAKER
	\\2900|1374|3296|1422|237|104|21|STOCKY MITTS
	\\2893|1485|3302|1525|163|163|163|EZOMYTE GLOVES
	\\2946|1550|3242|1596|219|216|206|ARMOUR: 15
	\\2724|1640|3468|1686|162|162|241|50% INCREASED STUN BUILDUP
	\\2476|1770|3736|1821|200|113|34|"YOU THINK US SAVAGES?" MUSED THE RED WOLF, AS

expect read_test(unique) == Ok("Item Class: Gloves\nRarity: Unique\nFacebreaker\nStocky Mitts\n--------\nArmour: 15\n50% Increased Stun Buildup")
expect read_test(greaves_to_disenchant) == Ok("Item Class: Boots\nRarity: Magic\nRough Greaves of the Newt\n--------\nArmour: 22\n1.2 Life Regeneration per Second")
expect read_test(staff_to_buy).map_ok(|text| text.ends_with("\n17% More Spell Damage\n+46 to Maximum Mana")) == Ok(True)
expect [staff_to_buy, staff_to_buy.replace_first("|597", "|1,597"), staff_to_buy.replace_first("|597", "|S97"), greaves_to_disenchant].map(|text| Tooltip.price(test_lines(text))) == [Gold(597), Gold(1597), Unclear, NotForSale]

# A number is only a price right above a button. Anywhere else, the rest of its line is missing.
expect read_test(staff_to_buy.replace_first("426|834|1047|880|162|162|241|17% MORE SPELL DAMAGE", "426|834|500|880|162|162|241|17")) == Err(Unclear)
expect read_test(trap).map_ok(|text| text.split_on("\n").first()) == Ok(Ok("Item Class: Traps"))
expect read_test(regal) == Ok("Item Class: Stackable Currency\nRarity: Currency\nRegal Orb\n--------\nStack Size: 1/20\nUpgrades a Magic Item to a Rare Item, Adding 1 Modifier")

# The level that a rune needs is kept, unlike how to use it. Only the row with the level is made up.
expect {
	rune =
		\\1186|1214|1777|1261|173|160|131|LESSER ROBUST RUNE
		\\1582|1326|1676|1380|221|219|208|1/10
		\\1287|1327|1559|1367|163|163|163|STACK SIZE:
		\\1417|1393|1544|1433|165|165|165|RUNE
		\\1290|1440|1671|1480|223|220|210|REQUIRES: LEVEL 15
		\\1070|1484|1886|1534|162|162|241|ALL EQUIPMENT: +6 TO STRENGTH
		\\894|1576|2082|1617|163|163|163|PLACE INTO AN EMPTY AUGMENT SOCKET IN ANY
	read_test(rune) == Ok("Item Class: Stackable Currency\nRarity: Currency\nLesser Robust Rune\n--------\nStack Size: 1/10\nRequires: Level 15\nAll Equipment: +6 to Strength")
}

expect read_test(uncut_gem) == Ok("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)\n--------")
expect read_test(skill_gem) == Ok("Item Class: Skill Gems\nRarity: Gem\nSkeletal Sniper\n--------")

## A skill in the build plan. Its level and what it reserves are each read in two parts.
planned_gem =
	\\1577|968|2064|1014|117|205|193|RAVENOUS SWARM
	\\1576|1034|1662|1070|110|154|152|Buff
	\\1417|1221|1559|1261|113|159|156|LEVEL:
	\\1578|1226|1606|1266|219|216|206|4
	\\1769|1296|1988|1342|222|219|208|30 SPIRIT
	\\1417|1297|1747|1337|113|158|155|RESERVATION:
	\\1417|1378|2066|1427|224|222|210|REQUIRES: LEVEL 10, 21 INT

expect Tooltip.gem(test_lines(planned_gem)) == Ok({ name: "Ravenous Swarm", level: 4, reserves_spirit: True })
expect Tooltip.gem(test_lines(planned_gem.replace_each("30 SPIRIT", "").replace_each("RESERVATION:", ""))).map_ok(|gem| gem.reserves_spirit) == Ok(False)
expect Tooltip.gem(test_lines(skill_gem)) == Err(NoGem)
expect Tooltip.gem(test_lines(crafting)) == Err(NoGem)
expect read_test(crafting) == Ok("Item Class: Wands\nRarity: Magic\nApprentice's Bone Wand of Excitement\n--------\nGrants Skill: Level 2 Bone Blast\n21% More Spell Damage")
expect Tooltip.picked_orb(crafting.split_on("\n").keep_oks(test_line)) == Ok({ name: "Orb of Augmentation", refusal: "Item has no space for more Mods." })
expect Tooltip.picked_orb(regal.split_on("\n").keep_oks(test_line)) == Err(NotCrafting)

# With the stash open, only the menu's buttons are right under the item. One of them is red too.
expect {
	beside_stash =
		\\4109|1965|4213|2004|164|164|164|BELT
		\\3970|2306|4350|2341|223|198|129|CRAFTING TARGET
		\\1575|2354|1709|2400|228|206|151|5 / 500
		\\2071|2402|2776|2449|172|160|130|ORB OF TRANSMUTATION
		\\3468|2452|3726|2494|242|231|174|USABLE ON
		\\4096|2459|4121|2482|208|184|120|RI
		\\1784|2514|3062|2556|162|162|242|UPGRADES A NORMAL ITEM TO A MAGIC ITEM WITH 1
		\\2313|2588|2542|2622|163|163|243|MODIFIER
		\\4062|2640|4262|2681|231|80|30|B Cancel
		\\2064|2666|2786|2726|212|92|92|Target is not Normal Rarity.
	Tooltip.picked_orb(test_lines(beside_stash)) == Ok({ name: "Orb of Transmutation", refusal: "Target is not Normal Rarity." })
}

expect {
	worn_beside_seller =
		\\3614|344|4980|392|120|149|243|DENSE MEDIUM MANA FLASK OF THE CONSTANT
		\\4231|457|4362|497|163|163|163|FLASK
		\\3910|523|4673|568|162|162|241|41% INCREASED RECOVERY RATE
		\\4329|660|4374|694|202|174|88|21
		\\4196|772|4394|814|223|198|128|EQUIPPED
	read = Tooltip.read(test_lines(worn_beside_seller))
	read.worn == Ok("Item Class: Mana Flasks\nRarity: Magic\nDense Medium Mana Flask of the Constant\n--------\n41% Increased Recovery Rate") and read.pointed_at == read.worn
}
expect read_test(robe_with_ranges) == Ok("Item Class: Body Armours\nRarity: Magic\nThorny Feathered Robe\n--------\nEnergy Shield: 35\nRequires: Level 5, 11 Int\n1(1-2) to 3(3-4) Physical Thorns Damage")
expect read_test(wand_with_ranges) == Err(ShowsRanges)

## The line of a requirement, with the colours of its words written like "228,0,0".
requirement : Str, List(Str) -> Tooltip.Line
requirement = |text, colors| {
	color_of = |shown|
		match shown.split_on(",").keep_oks(U32.from_str) {
			[red, green, blue] => red * 0x10000 + green * 0x100 + blue
			_ => 0
		}
	Tooltip.mark_unmet({ text, left: 487, top: 1734, right: 1238, bottom: 1783, color: 0xdfc6bc, word_colors: colors.map(color_of) })
}

grey = "163,163,163"

white = "220,217,207"

# These are the colours the game showed, with one requirement lacking, then both, and then none.
expect [
	requirement("REQUIRES: LEVEL 5, 9 STR, 8 INT", [grey, "224,222,211", "218,215,205", "228,0,0", white, "220,218,207", "223,220,210"]),
	requirement("REQUIRES: 9 STRENGTH, 8 DEX", ["163,164,164", "228,0,0", "222,220,209", "229,0,0", "222,219,209"]),
	requirement("REQUIRES: LEVEL 5, 11 INT", [grey, "224,221,211", "218,215,205", "220,218,207", "223,221,210"]),
].map(|line| line.text) == ["REQUIRES: LEVEL 5, 9 (UNMET) STR, 8 INT", "REQUIRES: 9 (UNMET) STRENGTH, 8 (UNMET) DEX", "REQUIRES: LEVEL 5, 11 INT"]

# These are the colours of a refusal, of a unique item's name and of red mixed with white, and the red
# dimmed as much as a skill that can't be picked. With any of them, or all of it red, it isn't clear.
expect ["210,91,91", "237,104,21", "224,136,129", "87,0,0"].all(|color| requirement("REQUIRES: 9 STR", [grey, color, white]).text == "REQUIRES: 9 STR")
expect requirement("REQUIRES: 9 STR", List.repeat("228,0,0", 3)).text == "REQUIRES: 9 STR"

# Other red text isn't about an attribute, and one colour too few says nothing.
expect requirement("STR (2/1), DEX", [white, "229,0,0", white]).text == "STR (2/1), DEX"
expect requirement("9 CHARGES", ["228,0,0", white]).text == "9 CHARGES"
expect requirement("REQUIRES: 9 STR", [grey, "228,0,0"]).text == "REQUIRES: 9 STR"

# It's read the way copied text is written.
expect read_test(robe_with_ranges.replace_first("LEVEL 5, 11 INT", "LEVEL 5, 11 (UNMET) INT")).map_ok(|text| text.contains("\nRequires: Level 5, 11 (unmet) Int\n")) == Ok(True)
expect read_test(crown) == Err(Unclear)

robe =
	\\814|1052|1545|1100|120|149|243|THORNY FEATHERED ROBE
	\\1050|1164|1309|1204|162|162|162|BODY ARMOUR
	\\960|1231|1399|1270|165|165|165|ENERGY SHIELD: 35
	\\873|1322|1486|1371|223|220|210|REQUIRES: LEVEL 5, 11 INT
	\\860|1414|1499|1456|164|165|243|+12 TO MAXIMUM MANA

# A property is known by most of its name, because losing it would change what the item is worth.
expect ["NERGY SHIEL : 35", "ENERGY SHIELD 35", "ERC,Y SHIELD: 35"].map(|text| read_test(robe.replace_first("ENERGY SHIELD: 35", text))) == List.repeat(read_test(robe), 3)
expect read_test(robe).map_ok(|text| text.contains("\nEnergy Shield: 35\nRequires: Level 5, 11 Int\n+12 to Maximum Mana")) == Ok(True)
expect read_test(robe.replace_first("165|165|165|ENERGY SHIELD: 35", "163|163|242|QUAI +8%")).map_ok(|text| text.contains("\nQuality: +8%\n")) == Ok(True)
expect read_test("${robe}\n1020|1480|1339|1522|164|165|243|ENERGY SHIELD").map_ok(|text| text.ends_with("\nEnergy Shield")) == Ok(True)

# Nothing is said about an item when what its verdict goes by can't be made out.
expect [
	("ENERGY SHIELD: 35", "ENERGY SHIELD: 3S"),
	("ENERGY SHIELD: 35", "ENERGY SHIELD:"),
	("ENERGY SHIELD: 35", "QUALITY: +B%"),
	("ENERGY SHIELD: 35", "CÄ3 35"),
	("LEVEL 5, 11 INT", "LEVEI 5, 11 INT"),
	("LEVEL 5, 11 INT", "LEVEL 5, I 1 INT"),
	("THORNY FEATHERED ROBE", "T110RNY FEATHERED ROBE"),
	("+12 TO MAXIMUM MANA", "+12 TO MAXlMUM MANA"),
	("BODY ARMOUR\n960|1231|1399|1270|165|165|165|ENERGY SHIELD: 35", "BODY ARMOUR"),
].all(|(read_right, misread)| read_test(robe.replace_first(read_right, misread)) == Err(Unclear))

# The same goes for a last line that's too far down for nothing to be missing, a yellow item without its own
# name, and gear with nothing about it.
expect [
	robe.replace_first("1414|1499|1456", "1520|1499|1562"),
	robe.replace_first("120|149|243", "255|255|119"),
	robe.split_on("\n").take_first(2) |> Str.join_with("\n"),
].map(read_test) == List.repeat(Err(Unclear), 3)

# The place of a missing line is read again first.
expect Tooltip.unclear_areas(test_lines(robe.replace_first("960|1231|1399|1270|165|165|165|ENERGY SHIELD: 35", ""))) == [{ left: 753, top: 1212, right: 1605, bottom: 1314 }]
expect Tooltip.unclear_areas(crown.split_on("\n").keep_oks(test_line)) == [armour_area]
expect Tooltip.read(reread_crown).pointed_at == Ok("Item Class: Helmets\nRarity: Magic\nBlessed Iron Crown of the Newt\n--------\nArmour: 41\nEnergy Shield: 19")
expect read_test(bow) == Ok("Item Class: Bows\nRarity: Normal\nSuperior Shortbow\n--------\nQuality: +8%")
expect read_test(ring) == Ok("Item Class: Rings\nRarity: Rare\nHavoc Loop\nIron Ring\n--------\n+1 to Maximum Life")
expect read_test(orbs.replace_first("3/40", "B/40")) == Err(Unclear)
expect read_test(orbs) == Ok("Item Class: Stackable Currency\nRarity: Currency\nOrb of Transmutation\n--------\nStack Size: 3/40")
expect read_test("2404|262|2720|310|235|235|192|INVENTORY") == Err(NoTooltip)

reforged_wand =
	\\2240|564|2502|612|243|221|83|PAIN CRY
	\\2194|632|2548|680|243|221|83|BONE WAND
	\\2291|743|2446|783|165|165|165|WAND
	\\2155|808|2588|857|224|221|210|REQUIRES: LEVEL 9
	\\1998|908|2840|954|163|163|242|GRANTS SKILL: LEVEL 3 BONE BLAST
	\\1869|1007|2872|1047|166|148|98|+2 TO LEVEL OF ALL PHYSICAL SPELL SKILLS
	\\2004|1072|2736|1114|164|164|243|GAIN 6 LIFE PER ENEMY KILLED
	\\2080|1204|2576|1246|223|198|128|EQUIPPED: WEAPON SET

# A modifier that's locked is told by its colour, and one of the base by the divider below it.
expect read_test(reforged_wand).map_ok(|text| text.split_on("\n").take_last(2)) == Ok(["+2 to Level of All Physical Spell Skills (fractured)", "Gain 6 Life per Enemy Killed"])
expect {
	yellow_ring = ring.replace_each("2200|764|2600|806|162|162|242|+I TO MAXIMUM LIFE", "2200|764|2600|806|162|162|242|+9% TO FIRE RESISTANCE\n2200|855|2600|897|162|162|242|+5 TO MAXIMUM LIFE\n2200|921|2600|963|162|162|242|+6 TO STRENGTH")
	blue_ring = yellow_ring.replace_each("255|255|119", "120|149|243")
	[yellow_ring, blue_ring].map(|shown| read_test(shown).map_ok(|text| text.split_on("\n").take_last(3))) == List.repeat(Ok(["+9% to Fire Resistance (implicit)", "+5 to Maximum Life", "+6 to Strength"]), 2)
}

copper =
	\\2901|1418|3405|1466|70|231|52|CRIMSON COPPER
	\\3009|1531|3290|1582|163|163|163|QUEST ITEM
	\\2842|1597|3464|1642|219|216|206|MAXIMUM ITEM LEVEL: 35
	\\2334|1688|3963|1730|162|162|242|APPLY AN UPGRADING FORGEMARK TO A MODIFIER OF YOUR CHOICE
	\\2332|1754|3970|1803|162|162|241|ON A WEAPON OR QUIVER, ALLOWING YOU TO UPGRADE THE TIER OF
	\\2650|1820|3646|1862|163|163|242|THE MODIFIER AT THE REFORGING BENCH
	\\2600|1917|3806|1959|163|169|158|TO USE, THEN A ONA RARE WEAPON TO APPLY/T.

expect read_test(copper) == Ok("Item Class: Stackable Currency\nRarity: Currency\nCrimson Copper\n--------\nMaximum Item Level: 35\nApply An Upgrading Forgemark to a Modifier of Your Choice\nOn a Weapon or Quiver, Allowing You to Upgrade the Tier of\nThe Modifier At the Reforging Bench")

# Any other quest item is known by its name. Its story is left out, however it was read.
expect {
	old_key = "2786|1568|3677|1622|70|231|52|OLD KEY\n3089|1687|3370|1738|163|163|163|QUEST ITEM\n2520|1760|3786|1794|199|113|34|/T OPENS A DOOR.\n3057|1862|3445|1918|61|111|226|X Show Quest"
	read_test(old_key) == Ok("Item Class: Quest Items\nRarity: Normal\nOld Key\n--------")
}

picking_screen =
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

# What's missing is the number before a row, and the skill that's dimmed because it can't be picked.
expect Tooltip.unclear_areas(test_lines(picking_screen)) == [{ left: 2440, top: 1936, right: 2740, bottom: 2010 }, { left: 2417, top: 1733, right: 3867, bottom: 1872 }]
expect Tooltip.picking(test_lines(picking_screen)).map_ok(|{ item, .. }| item) == Ok(Err(ShowsRanges))
expect Tooltip.picking(test_lines("${picking_screen}\n2588|1948|2735|1996|163|163|242|17(10-\n2770|1778|3612|1824|62|62|104|GRANTS SKILL: LEVEL 3 BONE BLAST")) == Ok({
	effect: Upgrades,
	item: Ok("Item Class: Wands\nRarity: Rare\nPain Cry\nBone Wand\n--------\nRequires: Level 6\nGrants Skill: Level 3 Bone Blast\n+1 to Level of All Physical Spell Skills\n17% Increased Mana Regeneration Rate\n8(8-12)% Increased Mana Regeneration Rate"),
	choices: ["+1 to Level of All Physical Spell Skills", "17% Increased Mana Regeneration Rate", "8(8-12)% Increased Mana Regeneration Rate"],
})
expect Tooltip.picking(test_lines(crafting)) == Err(NotPicking)

## A seller's random item, with its price above the button.
random_tooltip : Str -> List(Tooltip.Line)
random_tooltip = |name| [
	{ text: "Jewellery", left: 1468, top: 694, right: 1702, bottom: 754, color: 0xe1cb96 },
	{ text: name, left: 1434, top: 800, right: 1935, bottom: 847, color: 0xaca082 },
	{ text: "3,914", left: 1712, top: 941, right: 1790, bottom: 986, color: 0xe40000 },
	{ text: "Y Buy Item", left: 1547, top: 1080, right: 1856, bottom: 1136, color: 0xdfd33f },
]

expect ["RANDOM SCEPTRE", "RANDOM CROSSBOW", "RAN DOM BODY ARMOUR", "RANDOM HAT"].map(|name| Tooltip.random_item(random_tooltip(name)).map_ok(|random| random.class)) == [Ok(Ok("Sceptres")), Ok(Ok("Crossbows")), Ok(Ok("Body Armours")), Err(NotRandom)]

# An unknown kind has to be in the window for random items, because an orb can be about random modifiers.
expect {
	window = { text: "OBSCURITIES", left: 917, top: 592, right: 1265, bottom: 642, color: 0xedd58f }
	Tooltip.random_item(random_tooltip("RANDOM HAT").append(window)) == Ok({ name: "Random Hat", class: Err(UnknownKind), defences: [] })
}

# Only the defences in its own tooltip count. The "?" isn't always read.
expect {
	defence = |text, left| { text, left, top: 870, right: left + 413, bottom: 911, color: 0xdddad0 }
	read = |name, defences| Tooltip.random_item(random_tooltip(name).concat(defences)).map_ok(|random| (random.name, random.class, random.defences))
	energy_shield = defence("ENERGY SHIELD: ?", 1478)
	[
		read("RANDOM HELMET", [energy_shield, defence("ARMOUR: 20", 2600)]),
		read("RANDOM HELMET", [defence("EVASION RATING:", 1478), energy_shield]),
		read("RANDOM SHIELD", [defence("ARMOUR: ?", 1478)]),
		read("RANDOM SHIELD", [defence("ARMOUR: ?", 1478), energy_shield]),
		read("RANDOM SHIELD", [defence("ARMOUR: ?", 1478), defence("EVASION RATING: ?", 1478)]),
	] == [
		Ok(("Random Helmet", Ok("Helmets"), ["ENERGY SHIELD"])),
		Ok(("Random Helmet", Ok("Helmets"), ["EVASION RATING", "ENERGY SHIELD"])),
		Ok(("Random Shield", Ok("Tower Shields"), ["ARMOUR"])),
		Ok(("Random Shield", Ok("Crest Shields"), ["ARMOUR", "ENERGY SHIELD"])),
		Ok(("Random Shield", Ok("Targes"), ["ARMOUR", "EVASION RATING"])),
	]
}
expect Tooltip.random_item(random_tooltip("RANDOM AMULET")).map_ok(|random| random.name) == Ok("Random Amulet") and Tooltip.price(random_tooltip("RANDOM AMULET")) == Gold(3914)

# Anything else that starts this way isn't for sale.
expect Tooltip.random_item(random_tooltip("RANDOM SCEPTRE").drop_last(1)) == Err(NotRandom)
