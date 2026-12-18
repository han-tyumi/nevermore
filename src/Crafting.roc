import Color
import Gear
import Squares

## Finds the item that the crafting menu is working on. The game draws a bright blue frame around its
## gear slot, or around its squares in the bag, and the frame's glow reaches past both sides of its line.
Crafting := [].{
	Target : [Worn, InBag(Squares.Place), Unseen]

	## Whether the menu is open, going by what it adds to the item's tooltip.
	is_open : List({ text : Str, .. }) -> Bool
	is_open = |lines| lines.any(|line| line.text.starts_with("CRAFTING TARGET"))

	## Where the left and right sides of the frame around a gear slot are.
	sides_of : { area : Gear.Area, frame : Gear.Area, .. } -> List(Gear.Area)
	sides_of = |{ area, frame, .. }| [
		{ ..area, left: frame.left.minus_saturated(12), right: frame.left + 18 },
		{ ..area, left: frame.right.minus_saturated(18), right: frame.right + 12 },
	]

	side_grid : { columns : U32, rows : U32 }
	side_grid = { columns: 1, rows: 4 }

	## The lines between the columns of the bag and at its ends, with room for the glow.
	lines_in_bag : U32 -> List(Gear.Area)
	lines_in_bag = |panel_side| {
		{ left, top, right, bottom } = Squares.area(panel_side)
		width = (right - left) // bag_columns
		var $areas = []
		for column in 0..<(bag_columns + 1) {
			middle = left + column * width
			$areas = $areas.append({ left: middle.minus_saturated(10), top, right: middle + 10, bottom })
		}
		$areas
	}

	## One cell for each square beside a line. The glow reaches too little of the ones above and below the
	## frame to count there.
	line_grid : { columns : U32, rows : U32 }
	line_grid = { columns: 1, rows: 5 }

	## Where the frame is, going by the colours of those sides and lines.
	target : { sides : List(Gear.SlotPicture), lines_in_bag : List(U32) } -> Target
	target = |{ sides, lines_in_bag: lines }| {
		framed = sides.keep_if(|{ picture, .. }| !(picture.is_empty()) and picture.all(is_frame))
		match (framed, framed_place(lines)) {
			([_], Err(NotFramed)) => Worn
			([], Ok(place)) => InBag(place)
			_ => Unseen
		}
	}
}

bag_columns : U32
bag_columns = 12

bag_rows : U64
bag_rows = Crafting.line_grid.rows.to_u64()

## The squares between the only two framed lines, if they're framed along the same rows.
framed_place : List(U32) -> Try(Squares.Place, [NotFramed])
framed_place = |colors| {
	is_framed = |line, row| colors.get(line * bag_rows + row).map_ok(is_frame).ok_or(False)
	framed = (0..<(bag_columns.to_u64() + 1)).iter()
		.map(|line| { line, rows: (0..<bag_rows).iter().keep_if(|row| is_framed(line, row)) |> List.from_iter })
		.keep_if(|{ rows, .. }| !(rows.is_empty()))
		|> List.from_iter
	match framed {
		[left, right] => {
			first = left.rows.first() ? |_| NotFramed
			last = left.rows.last() ? |_| NotFramed
			if (left.rows == right.rows and left.rows.len() == last + 1 - first) Ok({ column: left.line, row: first, columns: right.line - left.line, rows: left.rows.len() }) else Err(NotFramed)
		}
		_ => Err(NotFramed)
	}
}

## The frame and its glow are far greener than they're red, even averaged with what's beside them. The
## blue behind an item in the bag isn't, and neither are the orbs in the menu.
is_frame : U32 -> Bool
is_frame = |color| {
	{ red, green, blue } = Color.channels(color)
	green > red + 25 and blue > green
}

## The sides of the gloves and the weapon, where only the gloves were framed, and the lines in a bag where
## nothing was.
framed_side = List.repeat(0x1f4958, 4).concat(List.repeat(0x345a67, 4))

plain_side = [0x181b2a, 0x030302, 0x020202, 0x161520, 0x1a1e2e, 0x242321, 0x242325, 0x242335]

plain_lines = List.repeat(0x0a0811, 13 * 5)

## The bag's lines with a frame around some squares, and its glow on the ones above and below.
lines_around : Squares.Place -> List(U32)
lines_around = |{ column, row, columns, rows }|
	plain_lines.map_with_index(
		|color, index| {
			is_side = index // 5 == column or index // 5 == column + columns
			is_inside = index % 5 >= row and index % 5 < row + rows
			if !(is_side) {
				color
			} else if is_inside {
				0x1f4958
			} else {
				0x0c0f18
			}
		},
	)

target_of : List(U32), List(U32), List(U32) -> Crafting.Target
target_of = |gloves, weapon, lines_in_bag| Crafting.target({ sides: [{ slot: "gloves", picture: gloves }, { slot: "weapon", picture: weapon }], lines_in_bag })

expect target_of(framed_side, plain_side, plain_lines) == Worn
expect [{ column: 0, row: 0, columns: 2, rows: 1 }, { column: 11, row: 2, columns: 1, rows: 3 }].all(|place| target_of(plain_side, plain_side, lines_around(place)) == InBag(place))

# Nothing is framed, half of it is covered, it's in two places, or there's something green beside it.
expect target_of(plain_side, plain_side, plain_lines) == Unseen
expect target_of(framed_side.take_first(4).concat(plain_side.drop_first(4)), plain_side, plain_lines) == Unseen
expect target_of(framed_side, framed_side, plain_lines) == Unseen
expect target_of(framed_side, plain_side, lines_around({ column: 0, row: 0, columns: 2, rows: 1 })) == Unseen
expect {
	covered = |cell| lines_around({ column: 3, row: 0, columns: 1, rows: 2 }).map_with_index(|color, index| if (index // 5 == 4 and index % 5 >= cell) 0x0a0811 else color)
	[0, 1, 2].map(|cell| target_of(plain_side, plain_side, covered(cell))) == [Unseen, Unseen, InBag({ column: 3, row: 0, columns: 1, rows: 2 })]
}
expect target_of(List.repeat(0x2c4a33, 8), plain_side, plain_lines) == Unseen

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
	target_of(plain_side, plain_side, covered_lines.join_map(|line| line)) == InBag({ column: 8, row: 3, columns: 2, rows: 1 })
}

# A recording from before the frame was looked for has no colours.
expect Crafting.target({ sides: [], lines_in_bag: [] }) == Unseen

expect Crafting.lines_in_bag(5120).len() * 5 == plain_lines.len()
