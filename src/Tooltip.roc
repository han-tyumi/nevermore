import pf.Overlay

import Color
import Digits
import Fixture
import Item
import Kind
import Skill
import Support
import Window

## The item a tooltip on screen describes, written the way the game would copy it.
Tooltip :: [].{

	## A line of text and where it was. Measured on a picture 3200 pixels tall.
	Line : { text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32 }

	## Why no item could be read: there's no tooltip, it shows the ranges of its numbers, or it
	## isn't clear.
	Problem : [NoTooltip, ShowsRanges, Unclear]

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

	## Marks what the character lacks in a line such as "REQUIRES: 9 STRENGTH, 8 INT" the way copied
	## text does. The game shows just those numbers in red.
	mark_unmet : Overlay.ScreenLine -> Line
	mark_unmet = |{ text, left, top, right, bottom, color, word_colors }| {
		texts = text.split_on(" ")
		words = texts.map2(word_colors, |word, word_color| { word, color: word_color })
		marked = words.map_with_index(
			|{ word, color: word_color }, index| {
				is_red_number = is_number(word) and is_unmet_red(word_color)
				is_plain_attribute = |next| is_attribute(next.word) and !is_unmet_red(next.color)
				match words.get(index + 1) {
					Ok(next) if is_red_number and is_plain_attribute(next) => "${word} (UNMET)"
					_ => word
				}
			},
		)
		{
			text: if (texts.len() == word_colors.len()) Str.join_with(marked, " ") else text,
			left,
			top,
			right,
			bottom,
			color,
		}
	}

	## A random item for sale. Armour and shields don't say how good their defences are, but do say
	## which ones they have.
	Random : { name : Str, class : Try(Kind.Class, [UnknownKind]), defences : List(Str) }

	## The random item being pointed at, if that's for sale. Its name can be read with a space too
	## many.
	random_item : List(Line) -> Try(Random, [NotRandom])
	random_item = |lines| {
		without_spaces = |text| text.with_ascii_uppercased().replace_each(" ", "")
		title =
			lines.find_first(|line| without_spaces(line.text).starts_with("RANDOM")) ? |_| NotRandom
		kind = without_spaces(title.text).drop_prefix("RANDOM")
		defences = ["ARMOUR", "EVASION RATING", "ENERGY SHIELD"].keep_if(
			|defence| lines.any(
				|line| line.text.with_ascii_uppercased()
					.starts_with("${defence}:") and line.top > title.top and is_below(
					line,
					title,
				),
			),
		)
		class = match (kind, defences) {
			("SHIELD", ["ARMOUR"]) => Ok(TowerShields)
			("SHIELD", ["ARMOUR", "EVASION RATING"]) => Ok(Targes)
			("SHIELD", ["ARMOUR", "ENERGY SHIELD"]) => Ok(CrestShields)
			_ => Kind.find_shown(|shown| without_spaces(shown) == kind).map_err(|_| UnknownKind)
		}
		is_random =
			Tooltip.price(lines) != NotForSale and (class.is_ok() or Window.sells_random(lines))
		if (is_random) Ok({
			name: class.map_ok(
				|known| "Random ${if (kind == "SHIELD") "Shield" else tidy(Kind.called(known))}",
			) ?? tidy(title.text),
			class,
			defences,
		}) else Err(NotRandom)
	}

	## What the item being pointed at costs. Its price is above the button that buys it.
	price : List(Line) -> [NotForSale, Unclear, Gold(U64)]
	price = |lines| {
		rows = join_rows(lines)
		match rows.find_first(|row| Window.is_button(row.text, "Buy Item")) {
			Err(_) => NotForSale
			Ok(button) => {
				is_over = |row| row.left < button.right and row.right > button.left
				above = rows.find_last(|row| row.bottom <= button.top and is_over(row))
				match above {
					Ok(row) if is_number(row.text) => U64.from_str(row.text.replace_each(",", ""))
						.map_ok(|gold| Gold(gold)) ?? Unclear
					_ => Unclear
				}
			}
		}
	}

	## Where text is missing from the tooltips, and worth reading again.
	unclear_areas : List(Line) -> List(Overlay.ScreenArea)
	unclear_areas = |lines|
		find_tooltips(rows_in(lines)).join_map(
			|tooltip| {
				center = tooltip.center
				reach = reach_of(tooltip.titles.concat(tooltip.details), center) + 60
				sides = { left: center.minus_saturated(reach), right: center + reach }
				unclear = tooltip.details.drop_if(|row| is_whole(row, tooltip))
				if lines.any(is_picking_title) {
					unclear.map(before_row).concat(
						areas_between(
							[tooltip.class_row].concat(tooltip.details),
							{ sides, more_than: 106 },
						),
					)
				} else {
					unclear_names = tooltip.titles.drop_if(|row| is_name(row.text))
					unclear_names.concat(unclear)
						.map(
							|row| {
								left: sides.left,
								top: row.top.minus_saturated(16),
								right: sides.right,
								bottom: row.bottom + 16,
							},
						)
						.concat(missing_name(tooltip))
						.concat(missing_rows(tooltip))
				}
			},
		)

	## Whether a line is the title of the screen for picking a modifier.
	is_picking_title : Line -> Bool
	is_picking_title = |line| line.text.with_ascii_lowercased().contains("modifier you wish to")

	## The parts of the screen hidden by tooltips and other boxes of text, with room for their
	## edges. Very short lines are usually symbols.
	covered_areas : List(Line) -> List(Overlay.ScreenArea)
	covered_areas = |lines| {
		around_text = lines
			.keep_if(|line| line.text.count_utf8_bytes() > 3)
			.map(
				|line| {
					left: line.left.minus_saturated(text_margin),
					top: line.top.minus_saturated(text_margin),
					right: line.right + text_margin,
					bottom: line.bottom + text_margin,
				},
			)
		Tooltip.boxes(lines).concat(around_text)
	}

	## Where tooltips and other boxes of text are, without any text outside them.
	boxes : List(Line) -> List(Overlay.ScreenArea)
	boxes = |lines| {
		rows = join_rows(lines)
		find_tooltips(rows)
			.map(|{ titles, details, center, .. }| { titles, details, center })
			.concat(find_other_boxes(rows))
			.map(|box| covered_by(box, rows))
	}

	## Swaps the lines in an area for the ones found by reading it again.
	replace_area : List(Line), { area : Overlay.ScreenArea, found : List(Line) } -> List(Line)
	replace_area = |lines, { area, found }| {
		is_across = |line| line.left >= area.left and line.right <= area.right
		is_replaced = |line| line.top >= area.top and line.bottom <= area.bottom and is_across(line)
		if (found.is_empty()) lines else lines.drop_if(is_replaced).concat(found)
	}

	## A skill gem with its level and whether it reserves Spirit, which tell the uncut gem that
	## makes it. Spirit is all that skills reserve. Where an uncut gem is spent, a skill it can
	## level shows both the level it has and the one it gets, which is the one here.
	SkillGem : { name : Str, level : U64, can_level : Bool, reserves_spirit : Bool }

	## The skill gem being pointed at.
	gem : List(Line) -> Try(SkillGem, [NoGem])
	gem = |lines| {
		rows = join_rows(lines)
		name_row = find_tooltips(rows)
			.find_first(|tooltip| tooltip.class == SkillGems)
			.map_ok(|tooltip| tooltip.class_row) ? |_| NoGem
		below = rows.keep_if(
			|row| row.top > name_row.bottom and row.top < name_row.bottom + 400 and apart(
				row.left,
				name_row.left,
			) < 250,
		)
		level_row = below.find_first(|row| row.text.starts_with("LEVEL:")) ? |_| NoGem
		levels = level_row.text.drop_prefix("LEVEL:").split_on(">")
		level = Tooltip.level_in(levels.last() ?? "") ? |_| NoGem
		Ok({
			name: Skill.titled(tidy(name_row.text)),
			level,
			can_level: levels.len() > 1,
			reserves_spirit: below.any(|row| row.text.starts_with("RESERVATION:")),
		})
	}

	## A skill's level as it was read. The digits 1 and 0 can be read as letters.
	level_in : Str -> Try(U64, [NotALevel])
	level_in = |text| {
		digits = text.trim().replace_each("I", "1").replace_each("l", "1").replace_each("O", "0")
		U64.from_str(digits).map_err(|_| NotALevel)
	}

	## Text with gaps in it, such as "Recovers 90 Life", can be found as several lines.
	join_rows : List(Line) -> List(Line)
	join_rows = |lines| {
		var $rows = []
		for line in lines.sort_by(|unsorted| unsorted.left) {
			continues_row = |row|
				apart(row.top, line.top) < 16 and line.left < row.right + widest_gap(row)
			match $rows.find_first(continues_row) {
				Ok(row) => {
					joined = {
						..row,
						text: "${row.text} ${line.text}",
						right: row.right.max(line.right),
						bottom: row.bottom.max(line.bottom),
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
							if index > 0 and small_words.contains(lowercase) {
								lowercase
							} else {
								capitalized(lowercase)
							}
						}
					},
			)
			|> Str.join_with(" ")

	## The item of the first tooltip found, and the rows of its modifiers.
	first_item : List(Line) -> { text : Try(Str, Problem), modifiers : List(Line) }
	first_item = |lines| {
		tooltips = find_tooltips(rows_in(lines))
		{
			text: first_item_text(tooltips, []),
			modifiers: tooltips.first().map_ok(
				|tooltip| tooltip.details.keep_if(is_modifier),
			) ?? [],
		}
	}

	## The rarity of an item whose name is in this colour.
	rarity_of : U32 -> Item.Rarity
	rarity_of = |color| {
		{ red, green, blue } = Color.channels(color)
		if blue > red + 40 and green > red + 60 {
			Gem
		} else if blue > red + 40 {
			Magic
		} else if red > green + 40 and green > 60 {
			Unique
		} else if red > blue + 60 {
			Rare
		} else {
			Normal
		}
	}
}

## The widest gap there can be before the next word of a row. The end of a property's name can be
## missed, as in "ENERGY SHIEL", which leaves its value further off.
widest_gap : Tooltip.Line -> U32
widest_gap = |row| if (property_in(row).is_ok()) 100 else 60

## Whether a word is surely in the red of a requirement that isn't met. Anything dimmed, or with
## something else showing through, isn't.
is_unmet_red : U32 -> Bool
is_unmet_red = |color| {
	{ red, green, blue } = Color.channels(color)
	red > 200 and green < 30 and blue < 30
}

## Whether a line is centred under another one, which the rest of a tooltip is.
is_below : Tooltip.Line, Tooltip.Line -> Bool
is_below = |line, title| apart(center_of(line), center_of(title)) <= 30

## Where the number missing from the start of a row is. It's only found without the row, and is
## surest without its own end.
before_row : Tooltip.Line -> Overlay.ScreenArea
before_row = |row| {
	left: row.left.minus_saturated(428),
	top: row.top.minus_saturated(14),
	right: row.left.minus_saturated(128),
	bottom: row.bottom + 18,
}

text_margin : U32
text_margin = 120

## Rows centred on the same place, as a tooltip's are.
Rows : { titles : List(Tooltip.Line), details : List(Tooltip.Line), center : U32 }

## Tooltips that aren't about a known kind of item, such as a quest item's. Three rows centred under
## each other are taken to be one.
find_other_boxes : List(Tooltip.Line) -> List(Rows)
find_other_boxes = |rows|
	rows
		.map(
			|row| {
				center = center_of(row)
				below = rows.keep_if(
					|lower| lower.top > row.bottom and lower.top < row.bottom + 300 and apart(
						center_of(lower),
						center,
					) <= off_center_limit,
				)
				{ titles: [row], details: below, center }
			},
		)
		.keep_if(|box| box.details.len() >= 2)

covered_by : Rows, List(Tooltip.Line) -> Overlay.ScreenArea
covered_by = |tooltip, rows| {
	own_reach = reach_of(tooltip.titles.concat(tooltip.details), tooltip.center) + 150
	reach = own_reach.max(widest_plain_reach)
	top = tooltip.titles.map(|row| row.top).min() ?? 0
	is_near = |row| row.left < tooltip.center + reach and row.right + reach > tooltip.center
	bottom = rows
		.keep_if(|row| row.top >= top and is_near(row))
		.fold(top, |lowest, row| if (row.top < lowest + 240) lowest.max(row.bottom) else lowest)
	{
		left: tooltip.center.minus_saturated(reach),
		top: top.minus_saturated(80),
		right: tooltip.center + reach,
		bottom: bottom + 130,
	}
}

## Tooltips can be far wider than the text in them.
widest_plain_reach : U32
widest_plain_reach = 815

small_words : List(Str)
small_words = [
	"a",
	"and",
	"as",
	"by",
	"for",
	"from",
	"in",
	"of",
	"on",
	"or",
	"over",
	"per",
	"the",
	"to",
	"with",
]

capitalized : Str -> Str
capitalized = |word|
	match word.to_utf8() {
		[first, .. as rest] if first >= 'a' and first <= 'z' =>
			Str.from_utf8([first - 32].concat(rest)) ?? word
		_ => word
	}

## A tooltip that was found, and its rows. The next row is the first one below a gap where rows may
## not have been read.
Found : {
	class : Kind.Class,
	rarity : Item.Rarity,
	center : U32,
	class_row : Tooltip.Line,
	titles : List(Tooltip.Line),
	details : List(Tooltip.Line),
	next_row : List(Tooltip.Line),
	is_worn : Bool,
	shows_ranges : Bool,
}

find_tooltips : List(Tooltip.Line) -> List(Found)
find_tooltips = |rows|
	rows.keep_oks(|row| tooltip_at(row, rows)).concat(rows.keep_oks(|row| gem_at(row, rows)))

## A tooltip has the item's name above its class, and everything is centred.
tooltip_at : Tooltip.Line, List(Tooltip.Line) -> Try(Found, [NotFound, ListWasEmpty])
tooltip_at = |class_row, rows| {
	center = center_of(class_row)
	above = rows.keep_if(
		|row| row.bottom <= class_row.top + 8 and apart(center_of(row), center) <= off_center_limit,
	)
	name_row = above.last()?
	if class_row.top > name_row.bottom + 110 {
		return Err(NotFound)
	}
	is_forgemark = class_row.text == "QUEST ITEM" and rows.any(
		|row| row.top > class_row.bottom and row.top < class_row.bottom + 300 and apart(
			center_of(row),
			center,
		) <= off_center_limit and row.text.contains("FORGEMARK"),
	)
	class = if (is_forgemark) StackableCurrency else class_named(class_row, name_row.text)?
	rarity = if (class == StackableCurrency) Currency else Tooltip.rarity_of(name_row.color)

	# Rare and unique items show their own name above the name of their base.
	given_name = if rarity == Rare or rarity == Unique {
		above.drop_last(1).keep_if(
			|row| row.bottom + 40 > name_row.top and Tooltip.rarity_of(row.color) == rarity,
		)
	} else {
		[]
	}

	titles = given_name.append(name_row)
	title_reach = reach_of(titles, center)
	is_inside = |row|
		(row.left < center and row.right > center) or reach_of([row], center) <= title_reach

	is_story = |row| rarity == Unique and Tooltip.rarity_of(row.color) == Unique

	var $details = if (class == StackableCurrency and !is_forgemark) [class_row] else []
	var $bottom = class_row.bottom
	var $is_worn = False
	var $next_row = []
	lower_rows = rows.keep_if(|lower| lower.top > class_row.top + 16)
	below_class = lower_rows.keep_if(is_inside)

	# Two buttons stand on both sides of the middle, where a short name doesn't reach them.
	near = lower_rows.keep_if(
		|row| row.left < center + button_gap and row.right + button_gap > center,
	)
	inside = below_class.drop_if(|row| is_price_of_worn(row, below_class))
	longest_gap = if (rows.any(Tooltip.is_picking_title)) 400 else 110
	for row in inside {
		$is_worn = $is_worn or row.text.starts_with("EQUIPPED")
		is_label = ["EQUIPPED", "CRAFTING TARGET"].any(|start| row.text.starts_with(start))
		is_after = is_label or is_button_hint(row.text) or is_story(row) or is_worth(row, near)
		if is_after {
			break
		}
		if row.top > $bottom + longest_gap {
			is_centered = apart(center_of(row), center) <= off_center_limit
			is_below_missing_row = row.top < $bottom + 180 and is_centered
			$next_row = if (is_below_missing_row) [row] else []
			break
		}

		# Besides what it does, currency explains how to use it. A quest item only has a story.
		is_explained = [StackableCurrency, QuestItems].contains(class)
		is_requirement = ["MAXIMUM ITEM LEVEL", "REQUIRES"].any(|start| row.text.starts_with(start))
		if !is_explained or Tooltip.rarity_of(row.color) == Magic or is_requirement {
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

## Tooltips name the class of one item, and don't say what a flask is for. Their small capitals
## are sometimes read as lowercase letters.
class_named : Tooltip.Line, Str -> Try(Kind.Class, [NotFound])
class_named = |row, name| {
	shown_class =
		match row.text {
			"${label}:${_}" => label
			_ => row.text
		}
	class = shown_class.with_ascii_uppercased()
	match class {
		"STACK SIZE" => Ok(StackableCurrency)
		"QUEST ITEM" => Ok(QuestItems)
		"FLASK" => Ok(if (name.contains("MANA")) ManaFlasks else LifeFlasks)
		_ => {
			# Some gear names its makers too, as in "Ezomyte Gloves". Item names end the same way,
			# but only a plain one is grey, and that has no other name above it.
			is_plain_maker = !is_button_hint(row.text) and Tooltip.rarity_of(row.color) == Normal
			is_class = |shown| shown == class or (class.ends_with(" ${shown}") and is_plain_maker)
			Kind.find_shown(is_class)
		}
	}
}

## Beside a seller, what's worn shows what they'd pay for it.
is_price_of_worn : Tooltip.Line, List(Tooltip.Line) -> Bool
is_price_of_worn = |row, inside|
	is_number(row.text) and next_below(row, inside).map_ok(
		|lower| lower.text.starts_with("EQUIPPED"),
	) ?? False

## Whether a row starts what the item can be turned into: a price, or what's left of it. A price is
## the number right above the button that pays it.
is_worth : Tooltip.Line, List(Tooltip.Line) -> Bool
is_worth = |row, near|
	row.text.ends_with("S FOR:") or (
		is_number(row.text) and next_below(row, near).map_ok(
			|lower| is_button_hint(lower.text),
		) ?? False
	)

## How far from the middle of a tooltip the nearest button can start.
button_gap : U32
button_gap = 110

next_below : Tooltip.Line, List(Tooltip.Line) -> Try(Tooltip.Line, [NotFound])
next_below = |row, others| others.find_first(|lower| lower.top > row.bottom)

## Tooltips are in capitals, unlike the buttons below them.
is_button_hint : Str -> Bool
is_button_hint = |text| {
	bytes = text.to_utf8()
	bytes.count_if(|byte| byte >= 'a' and byte <= 'z') > bytes.count_if(
		|byte| byte >= 'A' and byte <= 'Z',
	)
}

## Writes the name of a property the way it should be. Inspecting an item draws a box around one
## term, which can hide its first and last letters.
mend_property : Tooltip.Line -> Tooltip.Line
mend_property = |row|
	{ ..row, text: property_in(row).map_ok(|{ name, value }| "${name}: ${value}") ?? row.text }

## Gems don't show a class, so they're known by their name or its colour. A support says that it's
## one right below its name.
gem_at : Tooltip.Line, List(Tooltip.Line) -> Try(Found, [NotFound])
gem_at = |name_row, rows| {
	is_below_name = |row| row.top > name_row.bottom and row.top < name_row.bottom + 300
	is_level_row = |row| row.text.starts_with("LEVEL:") and apart(row.left, name_row.left) < 250
	has_level = rows.any(|row| is_level_row(row) and is_below_name(row))
	is_support_row = |row| {
		is_beside = row.top < name_row.bottom + 60 and apart(row.left, name_row.left) < 60
		is_beside and row.text.caseless_ascii_equals("Support")
	}
	is_support = rows.any(|row| is_support_row(row) and is_below_name(row))
	is_gem_name = Tooltip.rarity_of(name_row.color) == Gem
	gem = if name_row.text.starts_with("UNCUT") and name_row.text.contains(" GEM") {
		{ class: UncutGems, rarity: Currency }
	} else if is_gem_name and is_support {
		{ class: SupportGems, rarity: Gem }
	} else if is_gem_name and has_level {
		{ class: SkillGems, rarity: Gem }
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

## The rows of text, without what's beside the modifiers on the screen for picking one.
rows_in : List(Tooltip.Line) -> List(Tooltip.Line)
rows_in = |lines|
	if lines.any(Tooltip.is_picking_title) {
		rows = Tooltip.join_rows(
			lines.drop_if(|line| line.text == "PREFIX" or line.text == "SUFFIX"),
		)
		rows.map(|row| mend_number(row, rows)).keep_if(has_letters)
	} else {
		Tooltip.join_rows(lines)
	}

## Puts back a number such as "17(10-19)%" that was read by itself. What follows it here is always a
## percentage.
mend_number : Tooltip.Line, List(Tooltip.Line) -> Tooltip.Line
mend_number = |row, rows| {
	is_before = |other|
		apart(other.top, row.top) < 16 and other.right <= row.left and row.left - other.right < 200
	number_before = rows.keep_oks(
		|other| if (is_before(other)) number_with_range(other) else Err(NotANumber),
	)
		.first()
	match number_before {
		Ok({ left, digits }) if follows_percentage(row.text) => {
			..row,
			left,
			text: "${digits}% ${row.text}",
		}
		_ => row
	}
}

## Finds "17" in a row such as "+17(10-19)".
number_with_range : Tooltip.Line -> Try({ left : U32, digits : Str }, [NotANumber])
number_with_range = |row|
	match row.text.drop_prefix("+") {
		"${digits}(${_}" if U64.from_str(digits).is_ok() => Ok({ left: row.left, digits })
		_ => Err(NotANumber)
	}

follows_percentage : Str -> Bool
follows_percentage = |text|
	["INCREASED ", "REDUCED ", "MORE ", "LESS "].any(|word| text.starts_with(word))

has_letters : Tooltip.Line -> Bool
has_letters = |row| row.text.to_utf8().any(is_letter)

first_item_text : List(Found), List(Str) -> Try(Str, Tooltip.Problem)
first_item_text = |tooltips, sockets| {
	tooltip = tooltips.first() ? |_| NoTooltip
	named = |row| {
		name = Tooltip.tidy(row.text)
		match tooltip.class {
			SkillGems => Skill.titled(name)
			SupportGems => Support.titled(name)
			_ => name
		}
	}
	if !is_clear(tooltip) {
		Err(if (tooltip.shows_ranges) ShowsRanges else Unclear)
	} else {
		Ok(
			["Item Class: ${tooltip.class.name()}", "Rarity: ${Item.rarity_text(tooltip.rarity)}"]
				.concat(tooltip.titles.map(named))
				.append("--------")
				.concat(
					tooltip.details.map(|row| "${Tooltip.tidy(row.text)}${tag_of(row, tooltip)}"),
				)
				.concat(sockets)
				|> Str.join_with("\n"),
		)
	}
}

## Whether everything the advice goes by was read. A lost line or name would make it a different
## item, but a yellow one can be told from others by its stats.
is_clear : Found -> Bool
is_clear = |tooltip| {
	{ class, rarity, titles, details, .. } = tooltip
	can_be_named = rarity == Rare or has_own_name(tooltip)
	is_named = titles.all(|row| is_name(row.text))
	is_complete = !is_gear(class) or (can_be_named and !details.is_empty() and is_named)
	is_complete and details.all(|row| is_whole(row, tooltip)) and missing_rows(tooltip).is_empty()
}

## Names of gear have no digits or symbols in them, so those are letters that were misread.
is_name : Str -> Bool
is_name = |text|
	text.to_utf8().all(|byte| is_letter(byte) or byte >= 128 or [' ', '\'', '-'].contains(byte))

## A row that isn't centred has lost some of its text. Skills are shown next to an icon, and
## stats aren't centred when their ranges are showing.
is_whole : Tooltip.Line, Found -> Bool
is_whole = |row, { class, center, shows_ranges, .. }|
	if !has_clear_value(row, { is_gear: is_gear(class) }) {
		False
	} else if row.text.contains("GRANTS SKILL") {
		True
	} else if shows_ranges {
		row.text.to_utf8().any(Digits.is_digit) or row.text == "UNIDENTIFIED"
	} else {
		apart(center_of(row), center) <= off_center_limit
	}

## Whether a row that names a property the advice goes by also has a value for it that makes sense.
has_clear_value : Tooltip.Line, { is_gear : Bool } -> Bool
has_clear_value = |row, gear|
	match property_in(row) {
		Ok({ name, value }) if gear.is_gear =>
			match name {
				"ENERGY SHIELD" => !value.is_empty() and is_number(value)
				"QUALITY" => value.to_utf8().any(Digits.is_digit)
				"REQUIRES" => value.split_on(",").all(is_requirement)
				_ => True
			}
		Ok({ name: "STACK SIZE", value }) =>
			match value.split_on("/") {
				[count, most] => ![count, most].any(
					|number| number.is_empty() or !is_number(number),
				)
				_ => False
			}
		Ok(_) => True
		Err(NotAProperty) => !gear.is_gear or !is_garbled(row.text)
	}

## The property a row gives the value of, if most letters of its name were read. The colon can be
## missing. A modifier can end with a row that's only such a name.
property_in : Tooltip.Line -> Try({ name : Str, value : Str }, [NotAProperty])
property_in = |row| {
	bytes = row.text.with_ascii_uppercased().to_utf8()
	name_length = bytes.find_first_index(
		|byte| Digits.is_digit(byte) or byte == ':' or byte == '+',
	) ?? bytes.len()
	letters = bytes.take_first(name_length).keep_if(is_letter)
	is_meant = |known| {
		known_letters = known.to_utf8().keep_if(is_letter)
		count_shared_in_order(letters, known_letters) * 2 > letters.len().max(known_letters.len())
	}
	name = properties.find_first(is_meant) ? |_| NotAProperty
	value = Str.from_utf8_lossy(bytes.drop_first(name_length)).drop_prefix(":").trim()
	if (value.is_empty() and is_modifier(row)) Err(NotAProperty) else Ok({ name, value })
}

## How many letters two names have in common, in the same order.
count_shared_in_order : List(U8), List(U8) -> U64
count_shared_in_order = |one, other| {
	var $counts = List.repeat(0, other.len() + 1)
	for letter in one {
		before = $counts
		var $row = [0]
		for (index, (candidate, diagonal)) in other.map2(
			before,
			|candidate, diagonal| (candidate, diagonal),
		)
			.map_with_index(
				|pair, index| (
					index,
					pair,
				),
			) {
			beside = $row.last() ?? 0
			above = before.get(index + 1) ?? 0
			$row = $row.append(if (candidate == letter) diagonal + 1 else beside.max(above))
		}
		$counts = $row
	}
	$counts.last() ?? 0
}

properties : List(Str)
properties = [
	"ARMOUR",
	"ENERGY SHIELD",
	"EVASION RATING",
	"QUALITY",
	"REQUIRES",
	"SPIRIT",
	"STACK SIZE",
]

is_requirement : Str -> Bool
is_requirement = |text|
	match text.replace_first(" (UNMET)", "").trim().split_on(" ") {
		["LEVEL", number] => !number.is_empty() and is_number(number)
		[number, attribute] => !number.is_empty() and is_number(number) and is_attribute(attribute)
		_ => False
	}

is_number : Str -> Bool
is_number = |text| text.to_utf8().all(|byte| Digits.is_digit(byte) or byte == ',')

is_attribute : Str -> Bool
is_attribute = |word|
	["STR", "DEX", "INT", "STRENGTH", "DEXTERITY", "INTELLIGENCE"].contains(
		word.drop_suffix(",").with_ascii_uppercased(),
	)

## Every line about gear has a few letters, and never a small one right before a capital.
is_garbled : Str -> Bool
is_garbled = |text| {
	bytes = text.to_utf8()
	has_stray_capital = bytes.map2(
		bytes.drop_first(1),
		|letter, next| is_letter(letter) and letter >= 'a' and is_letter(next) and next <= 'Z',
	)
		.contains(True)
	has_stray_capital or bytes.count_if(is_letter) < 4
}

is_letter : U8 -> Bool
is_letter = |byte| (byte >= 'A' and byte <= 'Z') or (byte >= 'a' and byte <= 'z')

center_of : Tooltip.Line -> U32
center_of = |row| (row.left + row.right) // 2

off_center_limit : U32
off_center_limit = 14

## Where gear has room for a row that wasn't found. Its rows are never this far apart, even with a
## divider between them.
missing_rows : Found -> List(Overlay.ScreenArea)
missing_rows = |{ class, center, class_row, titles, details, next_row, .. }| {
	reach = reach_of(titles.concat(details), center) + 60
	rows = [class_row].concat(details).concat(next_row)
	if (is_gear(class)) areas_between(
		rows,
		{ sides: { left: center.minus_saturated(reach), right: center + reach }, more_than: 75 },
	) else []
}

## How far some rows spread from the middle of the tooltip.
reach_of : List(Tooltip.Line), U32 -> U32
reach_of = |rows, center|
	rows.fold(0, |reach, row| reach.max(apart(row.left, center).max(apart(row.right, center))))

apart : U32, U32 -> U32
apart = |one, other| one.abs_diff(other)

## Where a yellow or unique item's own name is, when only the name of its base was found. It's as
## tall as that, and right above it.
missing_name : Found -> List(Overlay.ScreenArea)
missing_name = |{ center, titles, .. } as tooltip|
	match titles {
		[base] if !has_own_name(tooltip) => [
			{
				left: center.minus_saturated(widest_name),
				top: base.top.minus_saturated(84),
				right: center + widest_name,
				bottom: base.top.minus_saturated(4),
			},
		]
		_ => []
	}

## How far an item's own name reaches from the middle at most.
widest_name : U32
widest_name = 500

## Whether an item that has a name of its own shows it. One that isn't identified doesn't.
has_own_name : Found -> Bool
has_own_name = |{ rarity, titles, details, .. }| {
	is_unidentified = details.any(|row| row.text == "UNIDENTIFIED")
	titles.len() > 1 or ![Rare, Unique].contains(rarity) or is_unidentified
}

## Gems, currency and quest items say what they are by their name alone.
is_gear : Kind.Class -> Bool
is_gear = |class| ![
	StackableCurrency,
	UncutGems,
	SkillGems,
	SupportGems,
	QuestItems,
].contains(class)

## Where there's room for rows that weren't found, such as a skill the item grants that's dimmed.
areas_between :
	List(Tooltip.Line),
	{
		sides : { left : U32, right : U32 },
		more_than : U32,
	} -> List(Overlay.ScreenArea)
areas_between = |rows, { sides: { left, right }, more_than }|
	rows.map2(rows.drop_first(1), |above, below| { above, below })
		.keep_if(|{ above, below }| below.top > above.bottom + more_than)
		.map(
			|{ above, below }| {
				left,
				top: above.bottom + 8,
				right,
				bottom: below.top.minus_saturated(8),
			},
		)

## Marks what can't be changed the way copied text does, going by the colour and by the divider that
## keeps an item's own modifiers below the rest.
tag_of : Tooltip.Line, Found -> Str
tag_of = |row, { rarity, details, .. }| {
	modifiers = details.keep_if(is_modifier)
	has_divider_below = modifiers.map2(
		modifiers.drop_first(1),
		|above, below| above.top >= row.top and below.top > above.bottom + 36,
	)
		.any(|found| found)
	if ![Magic, Rare].contains(rarity) or !is_modifier(row) {
		""
	} else if is_fractured(row) {
		" (fractured)"
	} else if has_divider_below {
		" (implicit)"
	} else {
		""
	}
}

## A line about what an item does, and not one such as "QUALITY: +5%" or the skill it grants.
is_modifier : Tooltip.Line -> Bool
is_modifier = |row|
	!row.text.contains(":") and (Tooltip.rarity_of(row.color) == Magic or is_fractured(row))

## A reforged modifier is gold instead of blue.
is_fractured : Tooltip.Line -> Bool
is_fractured = |row| Tooltip.rarity_of(row.color) == Rare and Color.channels(row.color).green > 100

read_test : Str -> Try(Str, Tooltip.Problem)
read_test = |text| Tooltip.read(Fixture.lines(text)).pointed_at

gloves : Str
gloves =
	\\2404|262|2720|310|235|235|192|INVENTORY
	\\3188|572|4146|620|120|149|243|HALE SUEDE BRACERS OF THE SEAL
	\\3577|685|3752|725|162|162|162|GLOVES
	\\3423|751|3910|792|221|218|208|EVASION RATING: 10
	\\3392|842|3933|884|162|162|242|+10 TO MAXIMUM LIFE
	\\3352|908|3973|950|162|162|241|+8% TO COLD RESISTANCE
	\\3566|1000|3764|1042|223|198|129|EQUIPPED
	\\3537|1106|3832|1160|66|114|224|X Unequip

expect read_test(gloves) == Ok(
	\\Item Class: Gloves
	\\Rarity: Magic
	\\Hale Suede Bracers of the Seal
	\\--------
	\\Evasion Rating: 10
	\\+10 to Maximum Life
	\\+8% to Cold Resistance
)

flask : Str
flask =
	\\3310|648|3863|696|203|203|203|MEDIUM LIFE FLASK
	\\3521|761|3652|801|163|163|163|FLASK
	\\3167|827|3400|867|163|163|163|RECOVERS
	\\3495|827|4004|872|217|215|205|LIFE OVER 5 SECONDS
	\\3420|832|3472|872|221|218|208|90
	\\3127|893|4038|938|220|218|207|CONSUMES 10 OF 65 CHARGES ON USE

expect read_test(flask) == Ok(
	\\Item Class: Life Flasks
	\\Rarity: Normal
	\\Medium Life Flask
	\\--------
	\\Recovers 90 Life over 5 Seconds
	\\Consumes 10 of 65 Charges on Use
)

helmet : Str
helmet =
	\\1868|1008|2318|1056|203|203|203|BRIMMED HELM
	\\1999|1121|2189|1161|164|164|164|HELMET
	\\1942|1186|2167|1227|163|163|163|ARMOUR:
	\\2189|1187|2240|1227|223|220|209|26
	\\1813|1454|2408|1512|134|156|147|X Equip Y Unstash
	\\1618|3106|2069|3157|169|181|131|A Manage Sockets

expect read_test(helmet) == Ok(
	\\Item Class: Helmets
	\\Rarity: Normal
	\\Brimmed Helm
	\\--------
	\\Armour: 26
	\\Sockets: S
)
expect read_test("${gloves}\n${helmet}") == read_test(helmet)
expect Tooltip.read(Fixture.lines("${gloves}\n${helmet}")).worn == read_test(gloves)
expect Tooltip.read(Fixture.lines(helmet)).worn == Err(NoTooltip)
expect Tooltip.covered_areas(Fixture.lines(helmet)).first() == Ok({
	left: 1279,
	top: 928,
	right: 2909,
	bottom: 1642,
})
expect {
	covered = Tooltip.covered_areas(
		Fixture.lines(
			\\2901|1418|3405|1466|70|230|70|CRIMSON COPPER
			\\3009|1531|3290|1582|150|150|150|RELIC
			\\2842|1597|3464|1642|150|150|150|MAXIMUM ITEM LEVEL: 35
		),
	)
	covered.first() == Ok({ left: 2338, top: 1338, right: 3968, bottom: 1772 })
}

unique : Str
unique =
	\\2916|1306|3282|1354|237|104|21|FACEBREAKER
	\\2900|1374|3296|1422|237|104|21|STOCKY MITTS
	\\2893|1485|3302|1525|163|163|163|EZOMYTE GLOVES
	\\2946|1550|3242|1596|219|216|206|ARMOUR: 15
	\\2724|1640|3468|1686|162|162|241|50% INCREASED STUN BUILDUP
	\\2476|1770|3736|1821|200|113|34|"YOU THINK US SAVAGES?" MUSED THE RED WOLF, AS

expect read_test(unique) == Ok(
	\\Item Class: Gloves
	\\Rarity: Unique
	\\Facebreaker
	\\Stocky Mitts
	\\--------
	\\Armour: 15
	\\50% Increased Stun Buildup
)

greaves_to_disenchant : Str
greaves_to_disenchant =
	\\2798|1770|3672|1818|120|149|243|ROUGH GREAVES OF THE NEWT
	\\3159|1883|3308|1923|161|161|161|BOOTS
	\\3082|1948|3380|1989|225|223|212|ARMOUR: 22
	\\2798|2040|3664|2082|163|163|242|1.2 LIFE REGENERATION PER SECOND
	\\3005|2133|3461|2173|164|165|165|DISENCHANTS FOR:
	\\3019|2216|3614|2258|203|189|154|TRANSMUTATION SHARD
	\\3069|2342|3435|2388|221|210|74|Y Disenchant

expect read_test(greaves_to_disenchant) == Ok(
	\\Item Class: Boots
	\\Rarity: Magic
	\\Rough Greaves of the Newt
	\\--------
	\\Armour: 22
	\\1.2 Life Regeneration per Second
)

staff_to_buy : Str
staff_to_buy =
	\\349|452|1128|514|120|149|244|CONJUROR'S VOLTAIC STAFF
	\\673|571|802|611|163|163|163|STAFF
	\\523|636|957|685|223|220|210|REQUIRES: LEVEL 8
	\\204|716|1270|796|157|160|241|A] GRANTS SKILL: LEVEL 4 LIGHTNING BOLT
	\\426|834|1047|880|162|162|241|17% MORE SPELL DAMAGE
	\\438|900|1038|946|162|162|241|+46 TO MAXIMUM MANA
	\\770|1023|850|1066|198|184|150|597
	\\601|1160|910|1216|223|211|63|Y Buy Item

expect {
	ending = "\n17% More Spell Damage\n+46 to Maximum Mana"
	read_test(staff_to_buy).map_ok(|text| text.ends_with(ending)) == Ok(True)
}
expect {
	texts = [
		staff_to_buy,
		staff_to_buy.replace_first("|597", "|1,597"),
		staff_to_buy.replace_first("|597", "|S97"),
		greaves_to_disenchant,
	]
	prices = texts.map(|text| Tooltip.price(Fixture.lines(text)))
	prices == [Gold(597), Gold(1597), Unclear, NotForSale]
}

# A number is only a price right above a button. Anywhere else, the rest of its line is missing.
expect read_test(
	staff_to_buy.replace_first(
		"426|834|1047|880|162|162|241|17% MORE SPELL DAMAGE",
		"426|834|500|880|162|162|241|17",
	),
) == Err(Unclear)

# Two buttons can both be too far from the middle for a short name to reach.
expect {
	belt_to_sell =
		\\3958|1976|4368|2024|202|202|202|RAWHIDE BELT
		\\4111|2089|4215|2128|164|164|164|BELT
		\\3928|2180|4396|2222|162|162|242|HAS 1 CHARM SLOT
		\\3624|2246|4698|2292|163|163|242|37% INCREASED LIFE RECOVERY FROM FLASKS
		\\4196|2359|4251|2404|199|172|88|88
		\\3873|2506|4094|2560|62|112|225|X Equip
		\\4185|2502|4487|2548|222|211|71|Y Sell Item
		\\3988|2832|4100|2874|201|174|89|4,197
	read_test(belt_to_sell).map_ok(
		|text| text.ends_with("\nHas 1 Charm Slot\n37% Increased Life Recovery from Flasks"),
	) == Ok(True)
}

trap : Str
trap =
	\\3565|1472|3856|1520|120|149|244|CLAY TRAP
	\\3650|1585|3768|1624|161|161|161|TRAP
	\\3425|1651|4000|1696|220|218|207|PHYSICAL DAMAGE: 8-14
	\\3390|1974|4126|2016|162|162|241|GRANTS SKILL: SHRAPNEL TRAP
	\\3540|2072|3880|2114|232|0|0|UNIDENTIFIED

expect read_test(trap).map_ok(|text| text.split_on("\n").first()) == Ok(Ok("Item Class: Traps"))
expect read_test(Fixture.regal_lines) == Ok(
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Regal Orb
	\\--------
	\\Stack Size: 1/20
	\\Upgrades a Magic Item to a Rare Item, Adding 1 Modifier
)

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
	read_test(rune) == Ok(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Lesser Robust Rune
		\\--------
		\\Stack Size: 1/10
		\\Requires: Level 15
		\\All Equipment: +6 to Strength
	)
}

uncut_gem : Str
uncut_gem =
	\\2283|575|2463|608|230|224|159|UNCUT
	\\1306|798|2090|862|173|160|131|UNCUT SKILL GEM (LEVEL 2)
	\\968|910|2424|952|163|163|242|CREATES A SKILL GEM OR LEVEL AN EXISTING GEM TO LEVEL 2

expect read_test(uncut_gem) == Ok(
	\\Item Class: Uncut Gems
	\\Rarity: Currency
	\\Uncut Skill Gem (level 2)
	\\--------
)

skill_gem : Str
skill_gem =
	\\788|710|922|744|235|225|190|LEVEL 2
	\\1129|1034|1563|1080|117|206|194|SKELETAL SNIPER
	\\1131|1103|1276|1137|113|159|156|Minion
	\\971|1287|1113|1327|113|159|156|LEVEL:

expect read_test(skill_gem) == Ok("Item Class: Skill Gems\nRarity: Gem\nSkeletal Sniper\n--------")

# A support says that it's one below its name, whose numeral is written as it is in the game.
expect ["I", "II", "1"].map(
	|numeral| {
		named = Fixture.picking_support.replace_each("193|BURGEON I", "193|BURGEON ${numeral}")
		read_test(named)
	},
) == ["I", "II", "I"].map(
	|numeral| Ok("Item Class: Support Gems\nRarity: Gem\nBurgeon ${numeral}\n--------"),
)

# The icon beside a skill's name can be read as a letter, and the name in pieces.
expect ["i CONTAGION", "BON E CAGE"]
	.map(|title| read_test(skill_gem.replace_each("SKELETAL SNIPER", title))) == [
	Ok("Item Class: Skill Gems\nRarity: Gem\nContagion\n--------"),
	Ok("Item Class: Skill Gems\nRarity: Gem\nBone Cage\n--------"),
]

## A skill in the build plan. Its level and what it reserves are each read in two parts.
planned_gem : Str
planned_gem =
	\\1577|968|2064|1014|117|205|193|RAVENOUS SWARM
	\\1576|1034|1662|1070|110|154|152|Buff
	\\1417|1221|1559|1261|113|159|156|LEVEL:
	\\1578|1226|1606|1266|219|216|206|4
	\\1769|1296|1988|1342|222|219|208|30 SPIRIT
	\\1417|1297|1747|1337|113|158|155|RESERVATION:
	\\1417|1378|2066|1427|224|222|210|REQUIRES: LEVEL 10, 21 INT

expect Tooltip.gem(Fixture.lines(planned_gem)) == Ok({
	name: "Ravenous Swarm",
	level: 4,
	can_level: False,
	reserves_spirit: True,
})

# A skill that can be levelled shows the level it has and the one it gets.
expect ["3>4", "3 > 4", "O>I", "3>?"].map(
	|levels| Tooltip.gem(Fixture.lines(planned_gem.replace_each("206|4", "206|${levels}")))
		.map_ok(|gem| (gem.can_level, gem.level)),
) == [Ok((True, 4)), Ok((True, 4)), Ok((True, 1)), Err(NoGem)]
expect {
	unreserved = planned_gem.replace_each("30 SPIRIT", "").replace_each("RESERVATION:", "")
	Tooltip.gem(Fixture.lines(unreserved)).map_ok(|gem| gem.reserves_spirit) == Ok(False)
}
expect {
	misread = planned_gem.replace_each("RAVENOUS SWARM", "i RAVE NOUS SWARM")
	Tooltip.gem(Fixture.lines(misread)).map_ok(|gem| gem.name) == Ok("Ravenous Swarm")
}
expect Tooltip.gem(Fixture.lines(skill_gem)) == Err(NoGem)
expect Tooltip.gem(Fixture.lines(Fixture.augmenting_lines)) == Err(NoGem)
expect read_test(Fixture.augmenting_lines) == Ok(
	\\Item Class: Wands
	\\Rarity: Magic
	\\Apprentice's Bone Wand of Excitement
	\\--------
	\\Grants Skill: Level 2 Bone Blast
	\\21% More Spell Damage
)
expect {
	worn_beside_seller =
		\\3614|344|4980|392|120|149|243|DENSE MEDIUM MANA FLASK OF THE CONSTANT
		\\4231|457|4362|497|163|163|163|FLASK
		\\3910|523|4673|568|162|162|241|41% INCREASED RECOVERY RATE
		\\4329|660|4374|694|202|174|88|21
		\\4196|772|4394|814|223|198|128|EQUIPPED
	read = Tooltip.read(Fixture.lines(worn_beside_seller))
	read.worn == Ok(
		\\Item Class: Mana Flasks
		\\Rarity: Magic
		\\Dense Medium Mana Flask of the Constant
		\\--------
		\\41% Increased Recovery Rate
	)
}
expect {
	worn_beside_seller =
		\\3614|344|4980|392|120|149|243|DENSE MEDIUM MANA FLASK OF THE CONSTANT
		\\4231|457|4362|497|163|163|163|FLASK
		\\3910|523|4673|568|162|162|241|41% INCREASED RECOVERY RATE
		\\4329|660|4374|694|202|174|88|21
		\\4196|772|4394|814|223|198|128|EQUIPPED
	read = Tooltip.read(Fixture.lines(worn_beside_seller))
	read.pointed_at == read.worn
}

robe_with_ranges : Str
robe_with_ranges =
	\\814|1052|1545|1100|120|149|243|THORNY FEATHERED ROBE
	\\835|1164|1530|1210|223|220|210|BODY ARMOUR: ITEM LEVEL 5
	\\960|1231|1388|1270|165|165|165|NERGY SHIEL : 35
	\\873|1322|1494|1371|223|220|210|REQUIRES: LEVEL 5, 11 INT
	\\710|1414|1757|1468|164|165|243|1(1-2) TO 3(3-4) PHYSICAL THORNS DAMAGE

expect read_test(robe_with_ranges) == Ok(
	\\Item Class: Body Armours
	\\Rarity: Magic
	\\Thorny Feathered Robe
	\\--------
	\\Energy Shield: 35
	\\Requires: Level 5, 11 Int
	\\1(1-2) to 3(3-4) Physical Thorns Damage
)
expect read_test(Fixture.wand_with_ranges) == Err(ShowsRanges)

## The line of a requirement, with the colours of its words written like "228,0,0".
requirement : Str, List(Str) -> Tooltip.Line
requirement = |text, colors| {
	color_of = |shown|
		match shown.split_on(",").keep_oks(U32.from_str) {
			[red, green, blue] => red * 0x10000 + green * 0x100 + blue
			_ => 0
		}
	Tooltip.mark_unmet({
		text,
		left: 487,
		top: 1734,
		right: 1238,
		bottom: 1783,
		color: 0xdfc6bc,
		word_colors: colors.map(color_of),
	})
}

grey : Str
grey = "163,163,163"

white : Str
white = "220,217,207"

# These are the colours the game showed, with one requirement lacking, then both, and then none.
expect [
	requirement(
		"REQUIRES: LEVEL 5, 9 STR, 8 INT",
		[grey, "224,222,211", "218,215,205", "228,0,0", white, "220,218,207", "223,220,210"],
	),
	requirement(
		"REQUIRES: 9 STRENGTH, 8 DEX",
		["163,164,164", "228,0,0", "222,220,209", "229,0,0", "222,219,209"],
	),
	requirement(
		"REQUIRES: LEVEL 5, 11 INT",
		[grey, "224,221,211", "218,215,205", "220,218,207", "223,221,210"],
	),
].map(|line| line.text) == [
	"REQUIRES: LEVEL 5, 9 (UNMET) STR, 8 INT",
	"REQUIRES: 9 (UNMET) STRENGTH, 8 (UNMET) DEX",
	"REQUIRES: LEVEL 5, 11 INT",
]

# These are the colours of a refusal, of a unique item's name and of red mixed with white, and the
# red dimmed as much as a skill that can't be picked. With any of them, or all of it red, it isn't
# clear.
expect ["210,91,91", "237,104,21", "224,136,129", "87,0,0"].all(
	|color| requirement("REQUIRES: 9 STR", [grey, color, white]).text == "REQUIRES: 9 STR",
)
expect requirement("REQUIRES: 9 STR", List.repeat("228,0,0", 3)).text == "REQUIRES: 9 STR"

# Other red text isn't about an attribute, and one colour too few says nothing.
expect requirement("STR (2/1), DEX", [white, "229,0,0", white]).text == "STR (2/1), DEX"
expect requirement("9 CHARGES", ["228,0,0", white]).text == "9 CHARGES"
expect requirement("REQUIRES: 9 STR", [grey, "228,0,0"]).text == "REQUIRES: 9 STR"

# It's read the way copied text is written.
expect {
	unmet = robe_with_ranges.replace_first("LEVEL 5, 11 INT", "LEVEL 5, 11 (UNMET) INT")
	requirement_line = "\nRequires: Level 5, 11 (unmet) Int\n"
	read_test(unmet).map_ok(|text| text.contains(requirement_line)) == Ok(True)
}

crown : Str
crown =
	\\2553|520|3586|567|120|149|243|BLESSED IRON CROWN OF THE NEWT
	\\2975|632|3164|672|163|163|163|HELMET
	\\2918|698|3142|738|163|163|163|ARMOUR:
	\\2845|765|3291|804|163|163|163|ENERGY SHIELD: 19

expect read_test(crown) == Err(Unclear)

robe : Str
robe =
	\\814|1052|1545|1100|120|149|243|THORNY FEATHERED ROBE
	\\1050|1164|1309|1204|162|162|162|BODY ARMOUR
	\\960|1231|1399|1270|165|165|165|ENERGY SHIELD: 35
	\\873|1322|1486|1371|223|220|210|REQUIRES: LEVEL 5, 11 INT
	\\860|1414|1499|1456|164|165|243|+12 TO MAXIMUM MANA

# A property is known by most of its name, because losing it would change what the item is worth.
expect ["NERGY SHIEL : 35", "ENERGY SHIELD 35", "ERC,Y SHIELD: 35"].map(
	|text| read_test(robe.replace_first("ENERGY SHIELD: 35", text)),
) == List.repeat(read_test(robe), 3)
expect {
	shown = "\nEnergy Shield: 35\nRequires: Level 5, 11 Int\n+12 to Maximum Mana"
	read_test(robe).map_ok(|text| text.contains(shown)) == Ok(True)
}
expect {
	misread = robe.replace_first("165|165|165|ENERGY SHIELD: 35", "163|163|242|QUAI +8%")
	read_test(misread).map_ok(|text| text.contains("\nQuality: +8%\n")) == Ok(True)
}
expect {
	more = "${robe}\n1020|1480|1339|1522|164|165|243|ENERGY SHIELD"
	read_test(more).map_ok(|text| text.ends_with("\nEnergy Shield")) == Ok(True)
}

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

# The same goes for a last line that's too far down for nothing to be missing, a unique without its
# own name, and gear with nothing about it.
expect [
	robe.replace_first("1414|1499|1456", "1520|1499|1562"),
	robe.replace_first("120|149|243", "237|104|21"),
	robe.split_on("\n").take_first(2) |> Str.join_with("\n"),
].map(read_test) == List.repeat(Err(Unclear), 3)

# The place of a missing line is read again first.
expect Tooltip.unclear_areas(
	Fixture.lines(robe.replace_first("960|1231|1399|1270|165|165|165|ENERGY SHIELD: 35", "")),
) == [
	{
		left: 753,
		top: 1212,
		right: 1605,
		bottom: 1314,
	},
]

armour_area : Overlay.ScreenArea
armour_area = { left: 2492, top: 682, right: 3646, bottom: 754 }

expect Tooltip.unclear_areas(Fixture.lines(crown)) == [armour_area]

reread_crown : List(Tooltip.Line)
reread_crown = Tooltip.replace_area(
	Fixture.lines(crown),
	{ area: armour_area, found: Fixture.lines("2918|698|3210|738|163|163|163|ARMOUR: 41") },
)

expect Tooltip.read(reread_crown).pointed_at == Ok(
	\\Item Class: Helmets
	\\Rarity: Magic
	\\Blessed Iron Crown of the Newt
	\\--------
	\\Armour: 41
	\\Energy Shield: 19
)

bow : Str
bow =
	\\558|626|1164|674|203|203|203|SUPERIOR SHORTBOW
	\\809|739|918|779|161|161|161|Bow
	\\928|804|1026|846|160|161|236|+8%
	\\697|805|907|856|163|163|163|QUALITY:
	\\737|1204|1020|1250|226|212|51|Y Unstash

expect read_test(bow) == Ok(
	\\Item Class: Bows
	\\Rarity: Normal
	\\Superior Shortbow
	\\--------
	\\Quality: +8%
)

ring : Str
ring =
	\\2300|500|2500|548|255|255|119|HAVOC LOOP
	\\2310|560|2490|608|255|255|119|IRON RING
	\\2350|673|2450|713|163|163|163|RING
	\\2200|764|2600|806|162|162|242|+I TO MAXIMUM LIFE

expect read_test(ring) == Ok(
	\\Item Class: Rings
	\\Rarity: Rare
	\\Havoc Loop
	\\Iron Ring
	\\--------
	\\+1 to Maximum Life
)

orbs : Str
orbs =
	\\2000|500|2500|548|170|158|130|ORB OF TRANSMUTATION
	\\2050|613|2450|653|163|163|163|STACK SIZE: 3/40

expect read_test(orbs.replace_first("3/40", "B/40")) == Err(Unclear)
expect read_test(orbs) == Ok(
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Orb of Transmutation
	\\--------
	\\Stack Size: 3/40
)
expect read_test("2404|262|2720|310|235|235|192|INVENTORY") == Err(NoTooltip)

reforged_wand : Str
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
expect read_test(reforged_wand).map_ok(|text| text.split_on("\n").take_last(2)) == Ok([
	"+2 to Level of All Physical Spell Skills (fractured)",
	"Gain 6 Life per Enemy Killed",
])
expect {
	stats =
		\\2200|764|2600|806|162|162|242|+9% TO FIRE RESISTANCE
		\\2200|855|2600|897|162|162|242|+5 TO MAXIMUM LIFE
		\\2200|921|2600|963|162|162|242|+6 TO STRENGTH
	yellow_ring = ring.replace_each("2200|764|2600|806|162|162|242|+I TO MAXIMUM LIFE", stats)
	blue_ring = yellow_ring.replace_each("255|255|119", "120|149|243")
	last_three = |shown| read_test(shown).map_ok(|text| text.split_on("\n").take_last(3))
	read = Ok(["+9% to Fire Resistance (implicit)", "+5 to Maximum Life", "+6 to Strength"])
	[yellow_ring, blue_ring].map(last_three) == [read, read]
}

copper : Str
copper =
	\\2901|1418|3405|1466|70|231|52|CRIMSON COPPER
	\\3009|1531|3290|1582|163|163|163|QUEST ITEM
	\\2842|1597|3464|1642|219|216|206|MAXIMUM ITEM LEVEL: 35
	\\2334|1688|3963|1730|162|162|242|APPLY AN UPGRADING FORGEMARK TO A MODIFIER OF YOUR CHOICE
	\\2332|1754|3970|1803|162|162|241|ON A WEAPON OR QUIVER, ALLOWING YOU TO UPGRADE THE TIER OF
	\\2650|1820|3646|1862|163|163|242|THE MODIFIER AT THE REFORGING BENCH
	\\2600|1917|3806|1959|163|169|158|TO USE, THEN A ONA RARE WEAPON TO APPLY/T.

expect read_test(copper) == Ok(
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Crimson Copper
	\\--------
	\\Maximum Item Level: 35
	\\Apply An Upgrading Forgemark to a Modifier of Your Choice
	\\On a Weapon or Quiver, Allowing You to Upgrade the Tier of
	\\The Modifier At the Reforging Bench
)

# Any other quest item is known by its name. Its story is left out, however it was read.
expect {
	old_key =
		\\2786|1568|3677|1622|70|231|52|OLD KEY
		\\3089|1687|3370|1738|163|163|163|QUEST ITEM
		\\2520|1760|3786|1794|199|113|34|/T OPENS A DOOR.
		\\3057|1862|3445|1918|61|111|226|X Show Quest
	read_test(old_key) == Ok("Item Class: Quest Items\nRarity: Normal\nOld Key\n--------")
}

# What's missing is the number before a row, and the skill that's dimmed because it can't be picked.
expect Tooltip.unclear_areas(Fixture.lines(Fixture.picking_lines)) == [
	{ left: 2440, top: 1936, right: 2740, bottom: 2010 },
	{ left: 2417, top: 1733, right: 3867, bottom: 1872 },
]

## A seller's random item, with its price above the button.
random_tooltip : Str -> List(Tooltip.Line)
random_tooltip = |name| [
	{ text: "Jewellery", left: 1468, top: 694, right: 1702, bottom: 754, color: 0xe1cb96 },
	{ text: name, left: 1434, top: 800, right: 1935, bottom: 847, color: 0xaca082 },
	{ text: "3,914", left: 1712, top: 941, right: 1790, bottom: 986, color: 0xe40000 },
	{ text: "Y Buy Item", left: 1547, top: 1080, right: 1856, bottom: 1136, color: 0xdfd33f },
]

expect ["RANDOM SCEPTRE", "RANDOM CROSSBOW", "RAN DOM BODY ARMOUR", "RANDOM HAT"].map(
	|name| Tooltip.random_item(random_tooltip(name)).map_ok(|random| random.class),
) == [Ok(Ok(Sceptres)), Ok(Ok(Crossbows)), Ok(Ok(BodyArmours)), Err(NotRandom)]

# An unknown kind has to be in the window for random items, because an orb can be about random
# modifiers.
expect {
	window = { text: "OBSCURITIES", left: 917, top: 592, right: 1265, bottom: 642, color: 0xedd58f }
	Tooltip.random_item(random_tooltip("RANDOM HAT").append(window)) == Ok({
		name: "Random Hat",
		class: Err(UnknownKind),
		defences: [],
	})
}

# Only the defences in its own tooltip count. The "?" isn't always read.
expect {
	defence = |text, left| { text, left, top: 870, right: left + 413, bottom: 911, color: 0xdddad0 }
	read = |name, defences|
		Tooltip.random_item(random_tooltip(name).concat(defences)).map_ok(
			|random| (random.name, random.class, random.defences),
		)
	energy_shield = defence("ENERGY SHIELD: ?", 1478)
	[
		read("RANDOM HELMET", [energy_shield, defence("ARMOUR: 20", 2600)]),
		read("RANDOM HELMET", [defence("EVASION RATING:", 1478), energy_shield]),
		read("RANDOM SHIELD", [defence("ARMOUR: ?", 1478)]),
		read("RANDOM SHIELD", [defence("ARMOUR: ?", 1478), energy_shield]),
		read("RANDOM SHIELD", [defence("ARMOUR: ?", 1478), defence("EVASION RATING: ?", 1478)]),
	] == [
		Ok(("Random Helmet", Ok(Helmets), ["ENERGY SHIELD"])),
		Ok(("Random Helmet", Ok(Helmets), ["EVASION RATING", "ENERGY SHIELD"])),
		Ok(("Random Shield", Ok(TowerShields), ["ARMOUR"])),
		Ok(("Random Shield", Ok(CrestShields), ["ARMOUR", "ENERGY SHIELD"])),
		Ok(("Random Shield", Ok(Targes), ["ARMOUR", "EVASION RATING"])),
	]
}
expect Tooltip.random_item(random_tooltip("RANDOM AMULET"))
	.map_ok(|random| random.name) == Ok("Random Amulet")
expect Tooltip.price(random_tooltip("RANDOM AMULET")) == Gold(3914)

# Anything else that starts this way isn't for sale.
expect Tooltip.random_item(random_tooltip("RANDOM SCEPTRE").drop_last(1)) == Err(NotRandom)

## The rows of the screen for picking a modifier, where a number was read apart from the rest.
picked_rows : Str -> List({ text : Str, left : U32 })
picked_rows = |number| {
	lines = Fixture.lines(
		\\2660|1330|3622|1389|236|221|149|Select the modifier you wish to upgrade
		\\2480|2020|2600|2074|163|163|242|${number}
		\\2720|2020|3779|2074|163|163|242|INCREASED SPELL DAMAGE
	)
	rows_in(lines).map(|row| { text: row.text, left: row.left })
}

picking_title_row : { text : Str, left : U32 }
picking_title_row = { text: "Select the modifier you wish to upgrade", left: 2660 }

expect picked_rows("+17(10-19)") == [
	picking_title_row,
	{ text: "17% INCREASED SPELL DAMAGE", left: 2480 },
]
expect picked_rows("17") == [picking_title_row, { text: "INCREASED SPELL DAMAGE", left: 2720 }]
expect picked_rows("1.5(1-2)") == [
	picking_title_row,
	{ text: "INCREASED SPELL DAMAGE", left: 2720 },
]

yellow_boots : Str
yellow_boots =
	\\4018|216|4530|264|243|222|83|PADDED LEGGINGS
	\\4199|327|4348|367|161|161|161|BOOTS
	\\4048|393|4378|436|164|164|164|ENERGY SHIEL
	\\4445|399|4491|435|164|164|249|11
	\\4057|486|4491|535|223|220|210|REQUIRES: LEVEL 8
	\\4000|578|4541|620|162|162|242|+22 TO MAXIMUM LIFE

# A yellow item's own name is looked for again above its base's. A unique has one too, and one
# that's blue or not identified hasn't.
expect {
	name_area = { left: 3773, top: 132, right: 4773, bottom: 212 }
	[
		yellow_boots,
		yellow_boots.replace_first("243|222|83", "237|104|21"),
		yellow_boots.replace_first("243|222|83", "120|149|243"),
		yellow_boots.replace_first("+22 TO MAXIMUM LIFE", "UNIDENTIFIED"),
		"4062|148|4484|196|243|221|83|DRAGON HOOF\n${yellow_boots}",
	].map(|text| Tooltip.unclear_areas(Fixture.lines(text))) == [
		[name_area],
		[name_area],
		[],
		[],
		[],
	]
}

# Without that name, it goes by its base's. The end of a property's name can be missed too, so its
# number is further off.
expect read_test(yellow_boots) == Ok(
	\\Item Class: Boots
	\\Rarity: Rare
	\\Padded Leggings
	\\--------
	\\Energy Shield: 11
	\\Requires: Level 8
	\\+22 to Maximum Life
)

# A number even further off belongs to something else, and so does one that's this far from a line
# that isn't a property.
expect {
	row = { text: "+22 TO MAXIMUM", left: 0, top: 0, right: 400, bottom: 42, color: 0xa2a2f2 }
	property = { ..row, text: "ENERGY SHIEL", color: 0xa4a4a4 }
	beside = { ..row, text: "11", left: 480, right: 520 }
	further = { ..beside, left: 510, right: 550 }
	pairs = [[row, beside], [property, beside], [property, further]]
	pairs.map(|pair| Tooltip.join_rows(pair).len()) == [2, 1, 2]
}
