import pf.Overlay

import Color
import Fixture

## Where the squares of the bag are on screen, and what can be seen in them.
Squares :: [].{

	## Average colours from a grid, going along each row in turn.
	Picture : List(U32)

	## The squares an item covers.
	Place : { column : U64, row : U64, columns : U64, rows : U64 }

	## The whole bag, and both edges of every column, where the game draws the cursor. They're empty
	## if the bag wasn't showing. The stacks are the squares with a number on them.
	Seen : { squares : Picture, edges : Picture, stacks : List(Place) }

	## A bag that isn't on screen.
	hidden : Seen
	hidden = { squares: [], edges: [], stacks: [] }

	## How many cells of colour are read from the bag, across and down.
	grid : { columns : U32, rows : U32 }
	grid = { columns: 96, rows: 40 }

	## The left and right edge of each column. Each square is split into four from top to bottom,
	## because the cursor fades out towards its top.
	edge_areas : U32 -> List(Overlay.ScreenArea)
	edge_areas = |panel_side| {
		var $areas = []
		for column in 0..<bag_columns {
			strip = frame({ column, row: 0, columns: 1, rows: bag_rows }, panel_side)
			$areas = $areas.append({ ..strip, right: strip.left + cursor_thickness }).append({
				..strip,
				left: strip.right.minus_saturated(cursor_thickness),
			})
		}
		$areas
	}

	## How many cells of colour are read from each edge of a column, across and down.
	edge_grid : { columns : U32, rows : U32 }
	edge_grid = { columns: 1, rows: 20 }

	## How many squares of the bag are empty.
	count_free : Seen -> U64
	count_free = |{ squares, .. }| Squares.all_squares.count_if(|place| is_empty(squares, place))

	## Leaves out what the game greys out while disenchanting or selling, as if a tooltip were over
	## it: what can't be disenchanted or sold, and what's already in the offer. It looks different
	## from when it was checked, but it's still there. A checked item that looks the same isn't
	## greyed out.
	without_greyed_out : Seen, List({ place : Place, picture : Picture, .. }) -> Seen
	without_greyed_out = |seen, checked| {
		{ squares, edges, .. } = seen
		is_grey = |place| Squares.picture_of(squares, place).all(is_colorless)
		under_cursor = Squares.pointed_at(seen).map_ok(|place| [place]) ?? []
		in_color = checked.keep_if(|entry| is_in_place(squares, entry))
			.map(|entry| entry.place)
			.concat(under_cursor.drop_if(is_grey))
		greyed_out = Squares.all_squares.keep_if(
			|square| Squares.is_filled(squares, square) and is_grey(square) and !in_color.any(
				|place| Squares.overlap(place, square),
			),
		)
		{
			..seen,
			squares: cover(squares, greyed_out),
			edges: if (under_cursor.any(is_grey)) [] else edges,
		}
	}

	## Leaves out the squares under a tooltip's text, which can be bright enough to look like an
	## item. The number on a stack is too short to be from a tooltip.
	without_text :
		Seen,
		{
			lines : List({ text : Str, left : U32, top : U32, right : U32, bottom : U32, .. }),
			panel_side : U32,
		} -> Seen
	without_text = |seen, { lines, panel_side }| {
		under_cursor = Squares.pointed_at(seen).map_ok(|place| [place]) ?? []
		texts = lines.keep_if(|line| line.text.count_utf8_bytes() > 3)

		# Text beside an item can touch its edge.
		margin = square_size // 4
		is_under_text = |place| {
			{ left, top, right, bottom } = frame(place, panel_side)
			is_across = |line| line.left + margin < right and left + margin < line.right
			is_down = |line| line.top + margin < bottom and top + margin < line.bottom
			texts.any(|line| is_across(line) and is_down(line))
		}
		is_under_cursor = |square| under_cursor.any(|place| Squares.overlap(place, square))
		covered = Squares.all_squares.keep_if(
			|square| is_under_text(square) and !is_under_cursor(square),
		)
		{ ..seen, squares: cover(seen.squares, covered) }
	}

	## The squares the cursor is around, if it's in the bag.
	pointed_at : Seen -> Try(Place, [NotInBag])
	pointed_at = |{ edges, .. }| match resting_around(edges) {
		Ok(place) => Ok(place)
		Err(NotInBag) => sliding_to(edges)
	}

	## How green each colour is. The blue or red background that shows around an item doesn't differ
	## in that, so an item looks the same on either.
	without_background : Picture -> Picture
	without_background = |picture|
		picture.map(|color| if (color == unseen) unseen else Color.channels(color).green)

	## Leaves out the middle of an item's picture, where a single socket is drawn over it. Only
	## weapons and armour can have one, and those take up at least three squares.
	without_socket : Picture, { columns : U64, rows : U64 } -> Picture
	without_socket = |picture, { columns, rows }| {
		width = columns * cells - 4
		is_near = |cell, middle| cell + 3 >= middle and cell < middle + 3
		picture.map_with_index(
			|color, index| if columns * rows >= 3 and is_near(
				index % width + 2,
				columns * cells // 2,
			) and is_near(
				index // width + 1,
				rows * cells // 2,
			) {
				unseen
			} else {
				color
			},
		)
	}

	## Whether an empty socket can be seen in the middle of an item, when the game shows sockets.
	## It's drawn the same over any item, around a hole as dark as an empty square. Anything else
	## there, or anything over it, doesn't count.
	has_empty_socket : Picture, Place -> Bool
	has_empty_socket = |squares, { column, row, columns, rows }| {
		left = column * cells + columns * cells // 2 - 2
		top = row * cells + rows * cells // 2 - 2
		var $middle = []
		for down in top..<(top + 4) {
			$middle = $middle.concat(
				squares.sublist({ start: down * bag_columns * cells + left, len: 4 }),
			)
		}
		apart = $middle.map2(Squares.empty_socket, color_apart)
		$middle.len() == Squares.empty_socket.len() and apart.all(|distance| distance <= 6)
	}

	## The four by four cells around the middle of an item with one empty socket.
	empty_socket : Picture
	empty_socket = [
		0x2b2621,
		0x0c0b09,
		0x0c0a09,
		0x2e2924,
		0x0a0807,
		0x0a0808,
		0x090807,
		0x0d0b0a,
		0x0a0808,
		0x0a0808,
		0x0a0808,
		0x151210,
		0x1b1714,
		0x141110,
		0x1e1a18,
		0x2f2924,
	]

	## Leaves out what's under the hint that hangs below a tooltip, such as "Compare". It can cover
	## the top of the item the tooltip is about, and always reaches past its right side.
	without_hint : Picture, { squares : Picture, place : Place } -> Picture
	without_hint = |picture, { squares, place: { column, row, columns, .. } }| {
		across = columns * cells
		top = squares.sublist({ start: (row * cells * bag_columns + column) * cells, len: across })
		covered = top.fold(0, |count, color| if (is_dark(color)) count + 1 else 0)
		if covered == 0 {
			picture
		} else {
			# Part of the cell next to the dark ones can be covered too.
			is_covered = |index|
				index // (across - 4) < 4 and index % (across - 4) + 2 + covered + 1 >= across
			picture.map_with_index(|color, index| if (is_covered(index)) unseen else color)
		}
	}

	## Leaves out the number on a stack, in the top left, so the stack is still known after using
	## some.
	without_number : Picture -> Picture
	without_number = |picture| picture.map_with_index(
		|color, index| if (index // (cells - 4) < 2 and index % (cells - 4) < 2) unseen else color,
	)

	## Leaves out every cell that a tooltip could be over, and those beside them. One can go further
	## than where it seems to end, where it dims or darkens what's under it.
	without_covered_or_beside :
		Picture,
		{
			areas : List(Overlay.ScreenArea),
			panel_side : Try(U32, [UnknownShape]),
		} -> Picture
	without_covered_or_beside = |squares, { areas, panel_side }| {
		widened = areas.map(
			|box| {
				..box,
				left: box.left.minus_saturated(furthest_past_end),
				right: box.right + furthest_past_end,
			},
		)
		Squares.without_covered(squares, { areas: widened, panel_side })
	}

	## Leaves out every cell that a tooltip could be over.
	without_covered :
		Picture,
		{
			areas : List(Overlay.ScreenArea),
			panel_side : Try(U32, [UnknownShape]),
		} -> Picture
	without_covered = |squares, { areas, panel_side: panel }| {
		panel_side = match panel {
			Ok(side) => side
			Err(UnknownShape) => return squares
		}
		{ left, top, .. } = Squares.area(panel_side)
		size = square_size.to_u64() // cells
		squares.map_with_index(
			|color, index| {
				cell_left = left.to_u64() + index % (bag_columns * cells) * size
				cell_top = top.to_u64() + index // (bag_columns * cells) * size
				is_across = |box|
					box.left.to_u64() < cell_left + size and cell_left < box.right.to_u64()
				is_down = |box|
					box.top.to_u64() < cell_top + size and cell_top < box.bottom.to_u64()
				is_covered = areas.any(|box| is_across(box) and is_down(box))
				if (is_covered) unseen else color
			},
		)
	}

	## Whether any of these areas is over the bag.
	is_under : List(Overlay.ScreenArea), U32 -> Bool
	is_under = |areas, panel_side| {
		{ left, top, right, bottom } = Squares.area(panel_side)
		areas.any(
			|over| over.left < right and left < over.right and over.top < bottom and top
				< over.bottom,
		)
	}

	## Where the bag is, measured on a picture 3200 pixels tall.
	area : U32 -> Overlay.ScreenArea
	area = |panel_side|
		frame({ column: 0, row: 0, columns: bag_columns, rows: bag_rows }, panel_side)

	## The edges of some squares on screen.
	frame : Place, U32 -> Overlay.ScreenArea
	frame = |{ column, row, columns, rows }, panel_side| {
		left = panel_side.minus_saturated(from_side) + column.to_u32_wrap() * square_size
		top = from_top + row.to_u32_wrap() * square_size
		{
			left,
			top,
			right: left + columns.to_u32_wrap() * square_size,
			bottom: top + rows.to_u32_wrap() * square_size,
		}
	}

	## Whether something else, or nothing, can be seen where an item was. Something else only counts
	## where no tooltip could be. Right beside one, where it could still go on, only what's much
	## brighter than the item was counts.
	has_left :
		Place,
		{
			picture : Picture,
			squares : Picture,
			uncovered : Picture,
			clear_of_tooltips : Picture,
		} -> Bool
	has_left = |place, { picture, squares, uncovered, clear_of_tooltips }| {
		under = Squares.all_squares.keep_if(|square| Squares.overlap(square, place))
		is_something_else = || {
			before = Squares.without_blue(picture)
			clear = Squares.without_blue(Squares.picture_of(clear_of_tooltips, place))
			shown = Squares.without_blue(Squares.picture_of(uncovered, place))
			!agree(clear, before, { tolerance: 6 }) or is_anywhere_brighter(shown, before)
		}
		under.any(
			|square| is_empty(squares, square),
		) or (under.all(|square| Squares.is_filled(uncovered, square)) and is_something_else())
	}

	## Every square of the bag, one by one.
	all_squares : List(Place)
	all_squares = Squares.places_like({ columns: 1, rows: 1 })

	## Everywhere an item of some size could be.
	places_like : { columns : U64, rows : U64 } -> List(Place)
	places_like = |{ columns, rows }| {
		var $places = []
		for row in 0..<(bag_rows + 1 - rows) {
			for column in 0..<(bag_columns + 1 - columns) {
				$places = $places.append({ column, row, columns, rows })
			}
		}
		$places
	}

	## How many squares go down the bag.
	bag_rows : U64
	bag_rows = 5

	## Whether two places share a square.
	overlap : Place, Place -> Bool
	overlap = |one, other| {
		is_across =
			one.column < other.column + other.columns and other.column < one.column + one.columns
		is_down = one.row < other.row + other.rows and other.row < one.row + one.rows
		is_across and is_down
	}

	## Whether an item can be seen in a square. The coloured background shows nearly everywhere the
	## item doesn't, unless a tooltip is over it.
	is_filled : Picture, Place -> Bool
	is_filled = |squares, { column, row, .. }| {
		var $bright = 0
		for down in 0..<cells {
			cells_across = squares.sublist({
				start: ((row * cells + down) * bag_columns + column) * cells,
				len: cells,
			})
			$bright = $bright + cells_across.count_if(|color| !is_dark(color))
		}
		$bright >= 52
	}

	## An item glows blue for a while after an orb was used on it. Another item differs in red or
	## green too.
	without_blue : Picture -> Picture
	without_blue = |picture|
		picture.map(|color| if (color == unseen) unseen else color - Color.channels(color).blue)

	## Leaves out the sides and bottom, where the cursor glows, and the top, which a tooltip can
	## touch.
	picture_of : Picture, Place -> Picture
	picture_of = |squares, { column, row, columns, rows }| {
		var $picture = []
		for down in (row * cells + 1)..<((row + rows) * cells - 2) {
			$picture = $picture.concat(
				squares.sublist({
					start: (down * bag_columns + column) * cells + 2,
					len: columns * cells - 4,
				}),
			)
		}
		$picture
	}

	## How many cells of the grid go across a square, and down it.
	cells : U64
	cells = 8

	## How many squares go across the bag.
	bag_columns : U64
	bag_columns = 12

	## Generous, because mistaking two items for one is worse than the other way around.
	is_alike : Picture, Picture -> Bool
	is_alike = |one, other| Squares.matches(one, other, { tolerance: 24 })

	## Whether two pictures agree wherever both were seen, as long as that's most of them.
	matches : Picture, Picture, { tolerance : U32 } -> Bool
	matches = |one, other, { tolerance }| {
		seen = one.map2(other, |first, second| first != unseen and second != unseen)
			.count_if(|is_seen| is_seen)
		one.len() == other.len() and seen * 2 > one.len() and agree(
			one,
			other,
			{ tolerance: tolerance },
		)
	}
}

cursor_thickness : U32
cursor_thickness = 6

## How far past where it seems to end a wide tooltip can go.
furthest_past_end : U32
furthest_past_end = 160

## Whether a colour could be grey over the blue or red background of an item. Either background is
## the same in two of red, green and blue.
is_colorless : U32 -> Bool
is_colorless = |color| {
	{ red, green, blue } = Color.channels(color)
	red.abs_diff(green).min(green.abs_diff(blue)) <= 2
}

is_in_place : Squares.Picture, { place : Squares.Place, picture : Squares.Picture, .. } -> Bool
is_in_place = |squares, { place, picture, .. }|
	Squares.matches(Squares.picture_of(squares, place), picture, { tolerance: 6 })

## Makes some squares as dark as nothing in the game is, so they're neither empty nor filled.
cover : Squares.Picture, List(Squares.Place) -> Squares.Picture
cover = |squares, places| {
	across = Squares.bag_columns * Squares.cells
	is_in = |index, { column, row, .. }|
		index % across // Squares.cells == column and index // across // Squares.cells == row
	squares.map_with_index(|color, index| if (places.any(|place| is_in(index, place))) 0 else color)
}

## The squares that both sides of the cursor are drawn on the edges of.
resting_around : Squares.Picture -> Try(Squares.Place, [NotInBag])
resting_around = |edges| {
	gold_rows = |edge|
		(0..<Squares.bag_rows)
			.iter()
			.keep_if(
				|row| edges.get((edge * Squares.bag_rows + row) * 4 + 3).map_ok(is_cursor) ?? False,
			)
			|> List.from_iter
	gold_columns = |side|
		(0..<Squares.bag_columns).iter().keep_if(|column| !gold_rows(column * 2 + side).is_empty())
			|> List.from_iter
	match (gold_columns(0), gold_columns(1)) {
		([first], [last]) if first <= last => {
			rows = gold_rows(first * 2)
			row = rows.first() ? |_| NotInBag
			bottom = rows.last() ? |_| NotInBag
			if (rows == gold_rows(last * 2 + 1) and rows.len() == bottom + 1 - row) Ok(
				{ column: first, row, columns: last + 1 - first, rows: rows.len() },
			) else Err(NotInBag)
		}
		_ => Err(NotInBag)
	}
}

## The squares the cursor has nearly slid to. They have to be the only ones it could be around.
sliding_to : Squares.Picture -> Try(Squares.Place, [NotInBag])
sliding_to = |edges| {
	# No item is wider than two squares.
	slid_to = [1, 2].join_map(|columns| Squares.places_like({ columns, rows: 1 }))
		.keep_if(|place| is_sliding_to(sides_at(edges, place)))
	top = slid_to.first() ? |_| NotInBag
	bottom = slid_to.last() ? |_| NotInBag
	cursor = sides_at(edges, top)

	# A hint can be over one side of the cursor, and then the other shows that it goes on.
	with_either_side = (0..<Squares.bag_rows).iter().map(|row| { ..top, row })
		.keep_if(
			|place| {
				{ left, right } = sides_at(edges, place)
				is_same_side(left, cursor.left) or is_same_side(right, cursor.right)
			},
		)
		|> List.from_iter
	if (slid_to == with_either_side and slid_to.len() == bottom.row + 1 - top.row) Ok(
		{ ..top, rows: slid_to.len() },
	) else Err(NotInBag)
}

## Whether the cursor is drawn a few pixels to one side of a place one row tall. Both of its sides
## are then equally far off: as much of one shows inside the place as of the other, and the rest
## shows outside it on only one side. An item's own edges don't do all of that.
is_sliding_to : { left : Side, right : Side } -> Bool
is_sliding_to = |{ left, right }| {
	outside = left.outside.max(right.outside)
	[
		is_as_bright(left.inside, right.inside),
		left.outside.min(right.outside) <= 36,
		is_as_bright(left.inside + outside, 250),
		left.inside.min(outside) >= 60,
	].all(|is_so| is_so)
}

## How green the edge of a place is, and the edge of the square beside it.
Side : { inside : U32, outside : U32 }

sides_at : Squares.Picture, Squares.Place -> { left : Side, right : Side }
sides_at = |edges, { column, row, columns, .. }| {
	# The bottom of the cursor is in the last quarter of a square.
	green_at = |edge|
		edges.get((edge * Squares.bag_rows + row) * 4 + 2)
			.map_ok(|color| Color.channels(color).green) ?? 0
	next = (column + columns) * 2
	{
		left: {
			inside: green_at(column * 2),
			outside: if (column == 0) 0 else green_at(column * 2 - 1),
		},
		right: { inside: green_at(next - 1), outside: green_at(next) },
	}
}

is_same_side : Side, Side -> Bool
is_same_side = |one, other|
	is_as_bright(one.inside, other.inside) and is_as_bright(one.outside, other.outside)

is_as_bright : U32, U32 -> Bool
is_as_bright = |one, other| one.abs_diff(other) <= 24

## The cursor is only two pixels wide at 1080p, so it can blend with what's beside it.
is_cursor : U32 -> Bool
is_cursor = |color| color_apart(color, 0xebd37f) < 56

## How far the left of the bag is from the panel's right side.
from_side : U32
from_side = 2050

square_size : U32
square_size = 160

from_top : U32
from_top = 1956

## Whether an empty square can be seen. They all look the same. A tooltip over one makes it darker,
## and over an item some of its red or blue background shines through.
is_empty : Squares.Picture, Squares.Place -> Bool
is_empty = |squares, place|
	Squares.matches(Squares.picture_of(squares, place), empty_picture, { tolerance: 4 })

empty_picture : Squares.Picture
empty_picture = [5, 4, 4, 5, 8, 5, 4, 8, 5, 7, 7, 5, 5, 7, 8, 5, 7, 5, 5, 8]
	.map(|grey| grey * 0x10101)

## The background of an item is never this dark, unless something is over it.
is_dark : U32 -> Bool
is_dark = |color| Color.brightness(color) < 24

## Whether two pictures agree wherever both were seen.
agree : Squares.Picture, Squares.Picture, { tolerance : U32 } -> Bool
agree = |one, other, { tolerance }| {
	is_close = |first, second|
		first == unseen or second == unseen or color_apart(first, second) <= tolerance
	one.map2(other, is_close).all(|agrees| agrees)
}

## Whether the first picture is much brighter than the second anywhere both were seen.
is_anywhere_brighter : Squares.Picture, Squares.Picture -> Bool
is_anywhere_brighter = |shown, before| {
	is_brighter = |now, old| {
		first = Color.channels(now)
		second = Color.channels(old)
		is_seen = now != unseen and old != unseen
		most_red = second.red + most_tooltip_light
		most_green = second.green + most_tooltip_light
		is_seen and (first.red > most_red or first.green > most_green)
	}
	shown.map2(before, is_brighter).any(|is_so| is_so)
}

## How much of its own light a tooltip can add to what's under it, near its corners.
most_tooltip_light : U32
most_tooltip_light = 32

## Takes the place of a colour that was covered.
unseen : U32
unseen = 0xffffffff

## The difference in whichever of red, green and blue differs most.
color_apart : U32, U32 -> U32
color_apart = |one, other| {
	first = Color.channels(one)
	second = Color.channels(other)
	first.red.abs_diff(second.red).max(
		first.green.abs_diff(second.green).max(first.blue.abs_diff(second.blue)),
	)
}

belt_bag : Squares.Seen
belt_bag = Fixture.bag_in(Fixture.linen_belt)

expect Squares.pointed_at(belt_bag) == Ok({ column: 0, row: 3, columns: 2, rows: 1 })

pointed_at_in : List((Squares.Place, (U32, U32, U32, U32))) -> Try(Squares.Place, [NotInBag])
pointed_at_in = |rows| Squares.pointed_at({ ..Squares.hidden, edges: edges_with(rows) })

## The edges of the bag's columns with these greens at the edges of one row or more: outside a
## place's left, inside its left, inside its right and outside its right.
edges_with : List((Squares.Place, (U32, U32, U32, U32))) -> Squares.Picture
edges_with = |rows| {
	var $edges = List.repeat(0x110d06, Squares.bag_columns * 2 * Squares.bag_rows * 4)
	for ({ column, row, columns, .. }, (before, left, right, after)) in rows {
		next = (column + columns) * 2
		for (edge, green) in [
			(column * 2 - 1, before),
			(column * 2, left),
			(next - 1, right),
			(next, after),
		] {
			index = (edge * Squares.bag_rows + row) * 4 + 2
			$edges = $edges.set(index, green * 0x100) ?? $edges
		}
	}
	$edges
}

## Two squares side by side, in the second row from the top.
two_wide : Squares.Place
two_wide = { column: 4, row: 1, columns: 2, rows: 1 }

# The cursor is found while it's still a few pixels off to the left or to the right.
expect [(153, 103, 93, 6), (79, 160, 157, 10), (13, 83, 102, 153), (13, 154, 159, 79)].all(
	|greens|
		pointed_at_in([(two_wide, greens), ({ ..two_wide, row: 2 }, greens)]) == Ok(
			{ ..two_wide, rows: 2 },
		),
)
expect {
	last_column = { column: 11, row: 0, columns: 1, rows: 1 }
	pointed_at_in([(last_column, (153, 103, 93, 0))]) == Ok(last_column)
}

# Both sides have to be equally far off, with the rest of them outside on one side only. What's too
# dim or too bright together is an item's own edge.
expect [
	(153, 103, 60, 6),
	(153, 103, 93, 60),
	(110, 103, 93, 6),
	(190, 103, 93, 6),
	(220, 40, 35, 6),
	(40, 200, 200, 6),
].all(|greens| pointed_at_in([(two_wide, greens)]) == Err(NotInBag))

# Two places it could be around, or one that goes on under a hint, don't tell which squares it is.
expect {
	greens = (153, 103, 93, 6)
	pointed_at_in([(two_wide, greens), ({ ..two_wide, column: 8 }, greens)]) == Err(NotInBag)
}
expect {
	greens = (153, 103, 93, 6)
	pointed_at_in([(two_wide, greens), ({ ..two_wide, row: 3 }, greens)]) == Err(NotInBag)
}
expect [(40, 22, 93, 6), (153, 103, 13, 40)].all(
	|below|
		pointed_at_in(
			[(two_wide, (153, 103, 93, 6)), ({ ..two_wide, row: 2 }, below)],
		) == Err(NotInBag),
)

# What the edges look like in the row below doesn't matter if it isn't the cursor.
expect pointed_at_in(
	[(two_wide, (153, 103, 93, 6)), ({ ..two_wide, row: 2 }, (92, 92, 60, 66))],
) == Ok(two_wide)

full_bag : Squares.Seen
full_bag = Fixture.bag_in(Fixture.full_bag)

expect Squares.pointed_at(full_bag) == Err(NotInBag)
expect Squares.frame({ column: 0, row: 3, columns: 2, rows: 1 }, 5120) == {
	left: 3070,
	top: 2436,
	right: 3390,
	bottom: 2596,
}
expect Squares.count_free(full_bag) == 27

# Pictures only match if both were seen in more than half of their squares.
expect {
	grey = 0x808080
	whole = [grey, grey, grey, grey]
	Squares.matches([grey, grey, grey, unseen], whole, { tolerance: 0 })
}
expect {
	grey = 0x808080
	whole = [grey, grey, grey, grey]
	!Squares.matches([grey, grey, unseen, unseen], whole, { tolerance: 0 })
}

## A bag with one item in it, and what's drawn over the cells around its middle.
bag_with_middle : Squares.Place, Squares.Picture -> Squares.Picture
bag_with_middle = |{ column, row, columns, rows }, middle| {
	across = Squares.bag_columns * Squares.cells
	left = column * Squares.cells + columns * Squares.cells // 2 - 2
	top = row * Squares.cells + rows * Squares.cells // 2 - 2
	List.repeat(0x050505, across * Squares.bag_rows * Squares.cells).map_with_index(
		|empty, index| {
			{ cell_column, cell_row } = { cell_column: index % across, cell_row: index // across }
			is_middle_across = cell_column >= left and cell_column < left + 4
			is_middle_down = cell_row >= top and cell_row < top + 4
			cell = {
				column: cell_column // Squares.cells,
				row: cell_row // Squares.cells,
				columns: 1,
				rows: 1,
			}
			if is_middle_across and is_middle_down {
				middle.get((cell_row - top) * 4 + cell_column - left) ?? empty
			} else if Squares.overlap(cell, { column, row, columns, rows }) {
				0x3a322b
			} else {
				empty
			}
		},
	)
}

# A socket is seen on an item of any width.
expect [{ column: 6, row: 0, columns: 2, rows: 3 }, { column: 3, row: 1, columns: 1, rows: 4 }].all(
	|place| Squares.has_empty_socket(bag_with_middle(place, Squares.empty_socket), place),
)

# Something in the hole, a tooltip over it, or a socket away from the middle isn't an empty socket.
expect {
	sword = { column: 6, row: 0, columns: 2, rows: 3 }
	with_rune = Squares.empty_socket.map_with_index(
		|color, index| if index == 5 or index == 6 or index == 9 or index == 10 {
			0x6a4a9c
		} else {
			color
		},
	)
	!Squares.has_empty_socket(bag_with_middle(sword, with_rune), sword)
}
expect {
	sword = { column: 6, row: 0, columns: 2, rows: 3 }
	covered = Squares.empty_socket.map_with_index(|color, index| if (index == 0) unseen else color)
	!Squares.has_empty_socket(bag_with_middle(sword, covered), sword)
}
expect {
	sword = { column: 6, row: 0, columns: 2, rows: 3 }
	!Squares.has_empty_socket(bag_with_middle(sword, Squares.empty_socket), { ..sword, rows: 2 })
}

# A tooltip can go further past its sides than it seems to, so the cells beside it are left out, and
# nothing further away, or above or below it.
expect {
	unseen_across = |row| {
		bag = List.repeat(0xc8c8c8, Squares.bag_columns * Squares.cells * Squares.bag_rows * 8)
		over = { left: 3550, top: 2116, right: 3710, bottom: 2276 }
		seen = Squares.without_covered_or_beside(bag, { areas: [over], panel_side: Ok(5120) })
		cells_across = seen.sublist({ start: row * 96, len: 96 })
		{
			before: cells_across.find_first_index(|cell| cell == unseen) ?? 0,
			unseen: cells_across.count_if(|cell| cell == unseen),
		}
	}
	[unseen_across(8), unseen_across(7), unseen_across(16)] == [
		{ before: 16, unseen: 24 },
		{ before: 0, unseen: 0 },
		{ before: 0, unseen: 0 },
	]
}

## Whether an item has left the first square, with everything there this colour now.
has_left_for : U32, { is_beside_tooltip : Bool } -> Bool
has_left_for = |color, { is_beside_tooltip }| {
	place = { column: 0, row: 0, columns: 1, rows: 1 }
	bag_of = |shade| List.repeat(shade, Squares.bag_columns * Squares.cells * Squares.bag_rows * 8)
	picture = Squares.picture_of(bag_of(0x3a322b), place)
	squares = bag_of(color)
	clear_of_tooltips = if (is_beside_tooltip) bag_of(unseen) else squares
	Squares.has_left(place, { picture, squares, uncovered: squares, clear_of_tooltips })
}

# Beside a tooltip, only what's much brighter than the item was, in red or in green, is something
# else. The item dimmed by the tooltip isn't.
expect [0x5b322b, 0x3a532b, 0x5a522b, 0x302924].map(
	|color| has_left_for(color, { is_beside_tooltip: True }),
) == [True, True, False, False]

# Away from any tooltip, the same dimmed colour is something else.
expect has_left_for(0x302924, { is_beside_tooltip: False })
