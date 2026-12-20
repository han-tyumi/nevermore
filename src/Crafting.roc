import pf.Overlay

import Color
import Fixture
import Forgemark
import Gear
import Squares
import Tooltip
import Verdict

## Reads the crafting menu: the item it's working on, the orb that's picked, and the screen for
## picking one of the item's modifiers.
##
## The game draws a bright blue frame around the item's gear slot, or around its squares in the bag,
## and the frame's glow reaches past both sides of its line.
Crafting :: [].{

	## Whether the menu is open, going by what it adds to the item's tooltip.
	is_open : List({ text : Str, .. }) -> Bool
	is_open = |lines| lines.any(|line| line.text.starts_with("CRAFTING TARGET"))

	## Where the left and right sides of the frame around a gear slot are.
	sides_of :
		{ area : Overlay.ScreenArea, frame : Overlay.ScreenArea, .. } -> List(Overlay.ScreenArea)
	sides_of = |{ area, frame, .. }| [
		{ ..area, left: frame.left.minus_saturated(12), right: frame.left + 18 },
		{ ..area, left: frame.right.minus_saturated(18), right: frame.right + 12 },
	]

	## How many cells of colour are read from each side of a frame, across and down.
	side_grid : { columns : U32, rows : U32 }
	side_grid = { columns: 1, rows: 4 }

	## The lines between the columns of the bag and at its ends, with room for the glow.
	lines_in_bag : U32 -> List(Overlay.ScreenArea)
	lines_in_bag = |panel_side| {
		{ left, top, right, bottom } = Squares.area(panel_side)
		width = (right - left) // Squares.bag_columns.to_u32_wrap()
		var $areas = []
		for column in 0..<(Squares.bag_columns + 1) {
			middle = left + column.to_u32_wrap() * width
			$areas = $areas.append({
				left: middle.minus_saturated(10),
				top,
				right: middle + 10,
				bottom,
			})
		}
		$areas
	}

	## One cell for each square beside a line. The glow reaches too little of the ones above and
	## below the frame to count there.
	line_grid : { columns : U32, rows : U32 }
	line_grid = { columns: 1, rows: Squares.bag_rows.to_u32_wrap() }

	## Where the item being crafted is: worn, in the bag, or in neither place that's in sight.
	Target : [Worn, InBag(Squares.Place), Unseen]

	## Where the frame is, going by the colours of those sides and lines.
	target : { sides : List(Gear.SlotPicture), lines_in_bag : List(U32) } -> Target
	target = |{ sides, lines_in_bag: lines }| {
		framed = sides.keep_if(|{ picture, .. }| !picture.is_empty() and picture.all(is_frame))
		match (framed, framed_place(lines)) {
			([_], Err(NotFramed)) => Worn
			([], Ok(place)) => InBag(place)
			_ => Unseen
		}
	}

	## The orb picked in the crafting menu, if it can be used on the item.
	usable_orb : List(Tooltip.Line) -> Try(Str, [NoOrb])
	usable_orb = |lines|
		match picked_orb(lines) {
			Ok({ name, is_refused: False }) => Ok(name)
			_ => Err(NoOrb)
		}

	## The orbs that the game says can't be used on the item in the crafting menu: the picked one,
	## or all of them when there's nothing to pick.
	refused_orbs : List(Tooltip.Line) -> List(Verdict.Orb)
	refused_orbs = |lines| {
		has_none_usable = lines.any(|line| line.text.caseless_ascii_equals("No Usable Items"))
		match picked_orb(lines) {
			_ if has_none_usable => Verdict.every_orb
			Ok({ name, is_refused: True }) => [name].keep_oks(Verdict.orb_named)
			_ => []
		}
	}

	## The item on the screen for picking one of its modifiers, what happens to the one that's
	## picked, and the ones the game lets you pick. It dims the rest.
	picking : List(Tooltip.Line) -> Try(
		{ effect : Forgemark.PickEffect, item : Try(Str, Tooltip.Problem), choices : List(Str) },
		[NotPicking],
	)
	picking = |lines| {
		title = lines.find_first(Tooltip.is_picking_title) ? |_| NotPicking
		after = title.text.with_ascii_lowercased()
		{ text, modifiers } = Tooltip.first_item(lines)
		effect =
			if after.contains("upgrade") {
				Upgrades
			} else if after.contains("replace") {
				Swaps
			} else {
				Unknown
			}
		Ok({
			effect,
			item: text,
			choices: modifiers.keep_if(|row| Color.channels(row.color).blue > 160)
				.map(|row| Tooltip.tidy(row.text)),
		})
	}
}

## The orb picked in the crafting menu, and whether the game says in red that it can't be used.
## Often it can't be used twice. Its tooltip is under the item's, or to the left of it when another
## window is open.
picked_orb : List(Tooltip.Line) -> Try({ name : Str, is_refused : Bool }, [NoOrb])
picked_orb = |lines| {
	rows = Tooltip.join_rows(lines)
	target_row = rows.find_first(|row| row.text.starts_with("CRAFTING TARGET")) ? |_| NoOrb
	is_name_row = |row| {
		is_just_below = row.top > target_row.bottom and row.top < target_row.bottom + 150
		is_just_below and is_currency_name(row.color)
	}
	name_row = rows.find_first(is_name_row) ? |_| NoOrb
	is_below = |row| {
		is_close_below = row.top > name_row.bottom and row.top < name_row.bottom + 350
		is_close_below and row.left < name_row.right and row.right > name_row.left
	}
	below = rows.keep_if(is_below)
	Ok({
		name: Tooltip.tidy(name_row.text),
		is_refused: below.any(|row| Tooltip.rarity_of(row.color) == Unique),
	})
}

## The squares between the only two framed lines, if they're framed along the same rows.
framed_place : List(U32) -> Try(Squares.Place, [NotFramed])
framed_place = |colors| {
	is_framed = |line, row| colors.get(line * Squares.bag_rows + row).map_ok(is_frame) ?? False
	framed_rows = |line| (0..<Squares.bag_rows).iter().keep_if(|row| is_framed(line, row))
	framed = (0..<(Squares.bag_columns + 1)).iter()
		.map(|line| { line, rows: framed_rows(line) |> List.from_iter })
		.keep_if(|{ rows, .. }| !rows.is_empty())
		|> List.from_iter
	match framed {
		[left, right] => {
			first = left.rows.first() ? |_| NotFramed
			last = left.rows.last() ? |_| NotFramed
			is_same_rows = left.rows == right.rows and left.rows.len() == last + 1 - first
			if is_same_rows {
				Ok({
					column: left.line,
					row: first,
					columns: right.line - left.line,
					rows: left.rows.len(),
				})
			} else {
				Err(NotFramed)
			}
		}
		_ => Err(NotFramed)
	}
}

## The frame and its glow are far greener than they're red, even averaged with what's beside them.
## The blue behind an item in the bag isn't, and neither are the orbs in the menu.
is_frame : U32 -> Bool
is_frame = |color| {
	{ red, green, blue } = Color.channels(color)
	green > red + 25 and blue > green
}

## Whether something is named in the colour the game has for orbs and other currency.
is_currency_name : U32 -> Bool
is_currency_name = |color| {
	{ red, green, blue } = Color.channels(color)
	[(red, 172), (green, 160), (blue, 130)].all(|(part, expected)| part.abs_diff(expected) < 10)
}

target_of : { gloves : List(U32), weapon : List(U32), lines_in_bag : List(U32) } -> Crafting.Target
target_of = |{ gloves, weapon, lines_in_bag }|
	Crafting.target({
		sides: [{ slot: Gloves, picture: gloves }, { slot: Weapon, picture: weapon }],
		lines_in_bag,
	})

## The sides of the gloves and the weapon, where only the gloves were framed, and the lines in a bag
## where nothing was.
framed_side : List(U32)
framed_side = List.repeat(0x1f4958, 4).concat(List.repeat(0x345a67, 4))

plain_side : List(U32)
plain_side = [0x181b2a, 0x030302, 0x020202, 0x161520, 0x1a1e2e, 0x242321, 0x242325, 0x242335]

plain_lines : List(U32)
plain_lines = List.repeat(0x0a0811, 13 * 5)

expect target_of({ gloves: framed_side, weapon: plain_side, lines_in_bag: plain_lines }) == Worn

## The bag's lines with a frame around some squares, and its glow on the ones above and below.
lines_around : Squares.Place -> List(U32)
lines_around = |{ column, row, columns, rows }|
	plain_lines.map_with_index(
		|color, index| {
			is_side = index // 5 == column or index // 5 == column + columns
			is_inside = index % 5 >= row and index % 5 < row + rows
			if !is_side {
				color
			} else if is_inside {
				0x1f4958
			} else {
				0x0c0f18
			}
		},
	)

expect {
	is_found = |place| {
		lines_in_bag = lines_around(place)
		target_of({ gloves: plain_side, weapon: plain_side, lines_in_bag }) == InBag(place)
	}
	[{ column: 0, row: 0, columns: 2, rows: 1 }, { column: 11, row: 2, columns: 1, rows: 3 }]
		.all(is_found)
}

# Nothing is framed, half of it is covered, it's in two places, or there's something green beside
# it.
expect target_of({ gloves: plain_side, weapon: plain_side, lines_in_bag: plain_lines }) == Unseen
expect target_of({
	gloves: framed_side.take_first(4).concat(plain_side.drop_first(4)),
	weapon: plain_side,
	lines_in_bag: plain_lines,
}) == Unseen
expect target_of({ gloves: framed_side, weapon: framed_side, lines_in_bag: plain_lines }) == Unseen
expect target_of({
	gloves: framed_side,
	weapon: plain_side,
	lines_in_bag: lines_around({ column: 0, row: 0, columns: 2, rows: 1 }),
}) == Unseen
expect {
	covered = |cell|
		lines_around({ column: 3, row: 0, columns: 1, rows: 2 }).map_with_index(
			|color, index| if (index // 5 == 4 and index % 5 >= cell) 0x0a0811 else color,
		)
	target_with = |cell|
		target_of({ gloves: plain_side, weapon: plain_side, lines_in_bag: covered(cell) })
	[0, 1, 2].map(target_with) == [
		Unseen,
		Unseen,
		InBag({ column: 3, row: 0, columns: 1, rows: 2 }),
	]
}
expect {
	green = List.repeat(0x2c4a33, 8)
	target_of({ gloves: green, weapon: plain_side, lines_in_bag: plain_lines }) == Unseen
}

# The lines around a framed belt, with the menu over some of the others.
expect {
	covered_lines = [
		[0x0d0a06, 0x090703, 0x110f13, 0x0a0a0a, 0x000000],
		[0x010100, 0x010100, 0x060507, 0x0b0a0a, 0x0a0a0a],
		[0x030000, 0x030000, 0x080606, 0x131110, 0x0e0c0c],
		[0x120e0b, 0x070503, 0x090606, 0x292622, 0x242f44],
		[0x030000, 0x21202f, 0x0a0706, 0x2f2c25, 0x1d2d46],
		[0x010100, 0x1e1d2b, 0x130f0d, 0x2d221b, 0x1b140f],
		[0x030205, 0x181722, 0x171412, 0x1e1914, 0x271b13],
		[0x201f2b, 0x212031, 0x0f0d0e, 0x161513, 0x161512],
		[0x111019, 0x242336, 0x0b1013, 0x194f69, 0x090f13],
		[0x010100, 0x1d1c2a, 0x070d0e, 0x302a2b, 0x0f1313],
		[0x010000, 0x121119, 0x070c0d, 0x1b5a77, 0x0d111c],
		[0x010000, 0x010000, 0x060502, 0x2b272c, 0x383331],
		[0x010100, 0x010000, 0x050402, 0x0a0811, 0x0a0811],
	]
	target_of(
		{ gloves: plain_side, weapon: plain_side, lines_in_bag: covered_lines.join() },
	) == InBag({ column: 8, row: 3, columns: 2, rows: 1 })
}

# A recording from before the frame was looked for has no colours.
expect Crafting.target({ sides: [], lines_in_bag: [] }) == Unseen

expect Crafting.lines_in_bag(5120).len() * 5 == plain_lines.len()

expect Crafting.usable_orb(Fixture.lines(Fixture.augmenting_lines)) == Err(NoOrb)
expect Crafting.usable_orb(Fixture.lines(Fixture.regal_lines)) == Err(NoOrb)

# With the stash open, only the menu's buttons are right under the item. One of them is red too.
expect {
	usable =
		\\4109|1965|4213|2004|164|164|164|BELT
		\\3970|2306|4350|2341|223|198|129|CRAFTING TARGET
		\\1575|2354|1709|2400|228|206|151|5 / 500
		\\2071|2402|2776|2449|172|160|130|ORB OF TRANSMUTATION
		\\3468|2452|3726|2494|242|231|174|USABLE ON
		\\4096|2459|4121|2482|208|184|120|RI
		\\1784|2514|3062|2556|162|162|242|UPGRADES A NORMAL ITEM TO A MAGIC ITEM WITH 1
		\\2313|2588|2542|2622|163|163|243|MODIFIER
		\\4062|2640|4262|2681|231|80|30|B Cancel
	refused =
		\\${usable}
		\\2064|2666|2786|2726|212|92|92|Target is not Normal Rarity.
	[usable, refused].map(|lines| Crafting.usable_orb(Fixture.lines(lines))) == [
		Ok("Orb of Transmutation"),
		Err(NoOrb),
	]
}

# The orb that's refused in red is the picked one. With nothing to pick, all of them are.
expect {
	none_usable =
		\\2868|932|3063|973|163|163|163|AMULET
		\\2776|1538|3156|1573|222|197|128|CRAFTING TARGET
		\\4292|978|4550|1020|242|231|174|USABLE ON
		\\4262|1104|4730|1158|221|218|208|No Usable Items
	usable = Fixture.augmenting_lines.split_on("\n").drop_last(1)
	[Fixture.augmenting_lines, Str.join_with(usable, "\n"), none_usable].map(
		|lines| Crafting.refused_orbs(Fixture.lines(lines)),
	) == [[Augmentation], [], Verdict.every_orb]
}

# What's missing is the number before a row, and the skill that's dimmed because it can't be picked.
expect Crafting.picking(Fixture.lines(Fixture.picking_lines))
	.map_ok(|{ item, .. }| item) == Ok(Err(ShowsRanges))
expect Crafting.picking(
	Fixture.lines(
		\\${Fixture.picking_lines}
		\\2588|1948|2735|1996|163|163|242|17(10-
		\\2770|1778|3612|1824|62|62|104|GRANTS SKILL: LEVEL 3 BONE BLAST
	),
) == Ok({
	effect: Upgrades,
	item: Ok(
		\\Item Class: Wands
		\\Rarity: Rare
		\\Pain Cry
		\\Bone Wand
		\\--------
		\\Requires: Level 6
		\\Grants Skill: Level 3 Bone Blast
		\\+1 to Level of All Physical Spell Skills
		\\17% Increased Mana Regeneration Rate
		\\8(8-12)% Increased Mana Regeneration Rate
	),
	choices: [
		"+1 to Level of All Physical Spell Skills",
		"17% Increased Mana Regeneration Rate",
		"8(8-12)% Increased Mana Regeneration Rate",
	],
})
expect Crafting.picking(Fixture.lines(Fixture.augmenting_lines)) == Err(NotPicking)
