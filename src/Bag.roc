import Item
import Trip
import "screens/boots_in_bag.json" as boots_in_bag_text : Str
import "screens/full_bag.json" as full_bag_text : Str
import "screens/linen_belt.json" as linen_belt_text : Str

## Remembers which items in the bag have been checked.
##
## An item is known by its squares and what they look like. The game draws an item exactly the same
## each time, so anything else there looks different, except another item with the same picture.
## Whenever it could be that one, the item counts as unchecked.
Bag := [].{

	## Average colours from a grid, going along each row in turn.
	Picture : List(U32)

	## The squares an item covers.
	Place : { column : U64, row : U64, columns : U64, rows : U64 }

	Area : { left : U32, top : U32, right : U32, bottom : U32 }

	## The whole bag, and both edges of every column, where the game draws the cursor. They're empty
	## if the bag wasn't showing. The stacks are the squares with a number on them.
	Seen : { squares : Picture, edges : Picture, stacks : List(Place) }

	## An item that was read, and the most items that were seen to look like it, counting itself.
	Checked : { item : Item, place : Place, picture : Picture, lookalikes : U64 }

	## When the bag was seen: how much gold there was, and which trip it was, which is empty if
	## there's no telling.
	Moment : { gold : Str, trip : Str }

	## The checked items, and when they were last seen.
	Remembered : { gold : Str, trip : Str, checked : List(Checked) }

	nothing : Remembered
	nothing = { gold: "", trip: "", checked: [] }

	hidden : Seen
	hidden = { squares: [], edges: [], stacks: [] }

	## Where the bag is, measured on a picture 3200 pixels tall.
	area : U32 -> Area
	area = |panel_side| frame({ column: 0, row: 0, columns: bag_columns, rows: bag_rows }, panel_side)

	grid : { columns : U32, rows : U32 }
	grid = { columns: 96, rows: 40 }

	## The left and right edge of each column. Each square is split into four from top to bottom,
	## because the cursor fades out towards its top.
	edge_areas : U32 -> List(Area)
	edge_areas = |panel_side| {
		var $areas = []
		for column in 0..<bag_columns {
			strip = frame({ column, row: 0, columns: 1, rows: bag_rows }, panel_side)
			$areas = $areas.append({ ..strip, right: strip.left + cursor_thickness }).append({ ..strip, left: strip.right.minus_saturated(cursor_thickness) })
		}
		$areas
	}

	edge_grid : { columns : U32, rows : U32 }
	edge_grid = { columns: 1, rows: 20 }

	## The edges of some squares on screen.
	frame : Place, U32 -> Area
	frame = |{ column, row, columns, rows }, panel_side| {
		left = panel_side.minus_saturated(from_side) + column.to_u32_wrap() * square_size
		top = from_top + row.to_u32_wrap() * square_size
		{ left, top, right: left + columns.to_u32_wrap() * square_size, bottom: top + rows.to_u32_wrap() * square_size }
	}

	all_squares : List(Place)
	all_squares = Bag.places_like({ columns: 1, rows: 1 })

	count_free : Seen -> U64
	count_free = |{ squares, .. }| Bag.all_squares.count_if(|place| is_empty(squares, place))

	## The squares the cursor is around, if it's in the bag.
	pointed_at : Seen -> Try(Place, [NotInBag])
	pointed_at = |{ edges, .. }| {
		gold_rows = |edge| (0..<bag_rows).iter().keep_if(|row| edges.get((edge * bag_rows + row) * 4 + 3).map_ok(is_cursor).ok_or(False)) |> List.from_iter
		gold_columns = |side| (0..<bag_columns).iter().keep_if(|column| !(gold_rows(column * 2 + side).is_empty())) |> List.from_iter
		match (gold_columns(0), gold_columns(1)) {
			([first], [last]) if first <= last => {
				rows = gold_rows(first * 2)
				row = rows.first() ? |_| NotInBag
				bottom = rows.last() ? |_| NotInBag
				if (rows == gold_rows(last * 2 + 1) and rows.len() == bottom + 1 - row) Ok({ column: first, row, columns: last + 1 - first, rows: rows.len() }) else Err(NotInBag)
			}
			_ => Err(NotInBag)
		}
	}

	## Leaves out what the game greys out while disenchanting or selling, as if a tooltip were over it:
	## what can't be disenchanted or sold, and what's already in the offer. It looks different from when
	## it was checked, but it's still there. A checked item that looks the same isn't greyed out.
	without_greyed_out : Seen, Remembered -> Seen
	without_greyed_out = |seen, { checked, .. }| {
		{ squares, edges, .. } = seen
		is_grey = |place| Bag.picture_of(squares, place).all(is_colorless)
		under_cursor = Bag.pointed_at(seen).map_ok(|place| [place]).ok_or([])
		in_color = checked.keep_if(|entry| is_in_place(squares, entry)).map(|entry| entry.place).concat(under_cursor.drop_if(is_grey))
		greyed_out = Bag.all_squares.keep_if(|square| is_filled(squares, square) and is_grey(square) and !(in_color.any(|place| overlap(place, square))))
		{
			..seen,
			squares: cover(squares, greyed_out),
			edges: if (under_cursor.any(is_grey)) [] else edges,
		}
	}

	## Leaves out the squares under a tooltip's text, which can be bright enough to look like an item.
	## The number on a stack is too short to be from a tooltip.
	without_text : Seen, List({ text : Str, left : U32, top : U32, right : U32, bottom : U32, .. }), U32 -> Seen
	without_text = |seen, lines, panel_side| {
		under_cursor = Bag.pointed_at(seen).map_ok(|place| [place]).ok_or([])
		texts = lines.keep_if(|line| line.text.count_utf8_bytes() > 3)

		# Text beside an item can touch its edge.
		margin = square_size // 4
		is_under_text = |place| {
			{ left, top, right, bottom } = frame(place, panel_side)
			texts.any(|line| line.left + margin < right and left + margin < line.right and line.top + margin < bottom and top + margin < line.bottom)
		}
		covered = Bag.all_squares.keep_if(|square| is_under_text(square) and !(under_cursor.any(|place| Bag.overlap(place, square))))
		{ ..seen, squares: cover(seen.squares, covered) }
	}

	## Brings what's remembered up to date with the bag on screen, and the item that was just read
	## if there is one. Returns the checked items that should still be there, the ones of those that
	## can be seen, the ones that left their place, and the squares where unchecked ones can be seen that
	## could matter. A stack can't be better than what's worn, so it doesn't.
	##
	## The covered areas are where tooltips could be, which can be more than they cover.
	sync : Remembered, { seen : Seen, covered : { areas : List(Area), panel_side : U32 }, moment : Moment, read : Try(Item, [NothingRead]) } -> { remembered : Remembered, still_there : List(Checked), in_sight : List(Checked), gone : List(Checked), unchecked : List(Place) }
	sync = |before, { seen, covered, moment, read }| {
		{ squares, stacks, .. } = seen
		if squares.is_empty() {
			# The bag is emptied between trips.
			return { remembered: before, still_there: if (before.trip == moment.trip) before.checked.keep_if(|entry| is_sure(before.checked, entry)) else [], in_sight: [], gone: [], unchecked: [] }
		}

		# New items go in the squares that old ones left, and can look the same. Nothing looks like a quest
		# item, which can stay in the bag for many trips, so that's remembered until something else is read
		# in its place.
		known = if (is_same_trip(before, moment)) before.checked else before.checked.keep_if(|entry| Item.is_for_quest(entry.item))
		in_view = { squares, uncovered: without_covered(squares, covered) }

		now_read = match (read, Bag.pointed_at(seen)) {
			(Ok(item), Ok(place)) => {
				picture = without_hint(Bag.picture_of(squares, place), squares, place)
				[{ item, place, picture: if (item.class == "Stackable Currency") without_number(picture) else picture, lookalikes: 0 }]
			}
			_ => []
		}
		is_replaced = |old| now_read.any(|new| Bag.overlap(old.place, new.place) and (old.place != new.place or old.item != new.item))
		gone = known.keep_if(|old| is_replaced(old) or (!(Item.is_for_quest(old.item)) and has_left(in_view, old)))

		# When one of two items that look the same is gone, there's no telling which is left.
		checked = known
			.drop_if(|old| gone.any(|other| Bag.is_alike(other.picture, old.picture)) or now_read.any(|new| new.place == old.place))
			.concat(now_read)
			.map(|entry| { ..entry, lookalikes: U64.max(entry.lookalikes, count_alike(squares, entry)) })

		still_there = checked.keep_if(|entry| is_sure(checked, entry) and !(has_left(in_view, entry)))
		in_sight = still_there.keep_if(|{ place, picture, .. }| Bag.matches(without_blue(Bag.picture_of(squares, place)), without_blue(picture), 6))
		{
			remembered: { gold: moment.gold, trip: moment.trip, checked },
			still_there,
			in_sight,
			gone,
			unchecked: Bag.all_squares.keep_if(|place| is_filled(squares, place) and !(stacks.contains(place)) and !(still_there.any(|entry| Bag.overlap(entry.place, place)))),
		}
	}

	## Where the stacks of some kinds were when they were checked.
	stacks_of : Remembered, List(Str) -> List(Place)
	stacks_of = |{ checked, .. }, names| checked.keep_if(|{ item, .. }| names.contains(item.name)).map(|entry| entry.place)

	## Brings the sizes of checked stacks up to date with the numbers on them.
	recount : Remembered, List({ place : Place, count : U64 }) -> Remembered
	recount = |remembered, counts| {
		recounted = |entry| counts.find_first(|{ place, .. }| place == entry.place).map_ok(|{ count, .. }| { ..entry, item: Item.with_stack_size(entry.item, count) }).ok_or(entry)
		{ ..remembered, checked: remembered.checked.map(recounted) }
	}

	overlap : Place, Place -> Bool
	overlap = |one, other| one.column < other.column + other.columns and other.column < one.column + one.columns and one.row < other.row + other.rows and other.row < one.row + one.rows

	## Leaves out the sides and bottom, where the cursor glows, and the top, which a tooltip can touch.
	picture_of : Picture, Place -> Picture
	picture_of = |squares, { column, row, columns, rows }| {
		var $picture = []
		for down in (row * cells + 1)..<((row + rows) * cells - 2) {
			$picture = $picture.concat(squares.sublist({ start: (down * bag_columns + column) * cells + 2, len: columns * cells - 4 }))
		}
		$picture
	}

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

	## How green each colour is. The blue or red background that shows around an item doesn't differ in
	## that, so an item looks the same on either.
	without_background : Picture -> Picture
	without_background = |picture| picture.map(|color| if (color == unseen) unseen else color // 0x100 % 0x100)

	## Leaves out the middle of an item's picture, where a single socket is drawn over it. Only weapons and
	## armour can have one, and those take up at least three squares.
	without_socket : Picture, { columns : U64, rows : U64 } -> Picture
	without_socket = |picture, { columns, rows }| {
		width = columns * cells - 4
		is_near = |cell, middle| cell + 3 >= middle and cell < middle + 3
		picture.map_with_index(|color, index| if (columns * rows >= 3 and is_near(index % width + 2, columns * cells // 2) and is_near(index // width + 1, rows * cells // 2)) unseen else color)
	}

	## Generous, because mistaking two items for one is worse than the other way around.
	is_alike : Picture, Picture -> Bool
	is_alike = |one, other| Bag.matches(one, other, 24)

	## Whether two pictures agree wherever both were seen, as long as that's most of them.
	matches : Picture, Picture, U32 -> Bool
	matches = |one, other, tolerance| {
		seen = List.map2(one, other, |first, second| first != unseen and second != unseen).count_if(|is_seen| is_seen)
		one.len() == other.len() and seen * 2 > one.len() and agree(one, other, tolerance)
	}
}

## Whether two pictures agree wherever both were seen.
agree : Bag.Picture, Bag.Picture, U32 -> Bool
agree = |one, other, tolerance| List.map2(one, other, |first, second| first == unseen or second == unseen or color_apart(first, second) <= tolerance).all(|agrees| agrees)

## Whether this is the same trip, with nothing bought. Squares are mostly emptied by selling and
## stashing, and filled again by buying something or on the next trip. More gold was found, or came
## from a sale. Without knowing the trip, any change in gold could mean another one.
is_same_trip : Bag.Remembered, Bag.Moment -> Bool
is_same_trip = |before, now| {
	has_more = match (U64.from_str(before.gold), U64.from_str(now.gold)) {
		(Ok(old), Ok(new)) => new > old
		_ => False
	}
	now.trip == before.trip and (now.gold == before.gold or (has_more and !(now.trip.is_empty())))
}

bag_columns : U64
bag_columns = 12

bag_rows : U64
bag_rows = 5

## How far the left of the bag is from the panel's right side.
from_side : U32
from_side = 2050

from_top : U32
from_top = 1956

square_size : U32
square_size = 160

cursor_thickness : U32
cursor_thickness = 6

## Takes the place of a colour that was covered.
unseen : U32
unseen = 0xffffffff

## How many cells of the grid go across a square, and down it.
cells : U64
cells = 8

## The cursor is only two pixels wide at 1080p, so it can blend with what's beside it.
is_cursor : U32 -> Bool
is_cursor = |color| color_apart(color, 0xebd37f) < 56

## Leaves out what's under the hint that hangs below a tooltip, such as "Compare". It can cover the
## top of the item the tooltip is about, and always reaches past its right side.
without_hint : Bag.Picture, Bag.Picture, Bag.Place -> Bag.Picture
without_hint = |picture, squares, { column, row, columns, .. }| {
	across = columns * cells
	top = squares.sublist({ start: (row * cells * bag_columns + column) * cells, len: across })
	covered = top.fold(0, |count, color| if (is_dark(color)) count + 1 else 0)
	if covered == 0 {
		picture
	} else {
		# Part of the cell next to the dark ones can be covered too.
		is_covered = |index| index // (across - 4) < 4 and index % (across - 4) + 2 + covered + 1 >= across
		picture.map_with_index(|color, index| if (is_covered(index)) unseen else color)
	}
}

## Leaves out the number on a stack, in the top left, so the stack is still known after using some.
without_number : Bag.Picture -> Bag.Picture
without_number = |picture| picture.map_with_index(|color, index| if (index // (cells - 4) < 2 and index % (cells - 4) < 2) unseen else color)

## Makes some squares as dark as nothing in the game is, so they're neither empty nor filled.
cover : Bag.Picture, List(Bag.Place) -> Bag.Picture
cover = |squares, places| squares.map_with_index(|color, index| if (places.any(|{ column, row, .. }| index % (bag_columns * cells) // cells == column and index // (bag_columns * cells) // cells == row)) 0 else color)

## Whether an empty square can be seen. They all look the same. A tooltip over one makes it darker, and
## over an item some of its red or blue background shines through.
is_empty : Bag.Picture, Bag.Place -> Bool
is_empty = |squares, place| Bag.matches(Bag.picture_of(squares, place), empty_picture, 4)

empty_picture : Bag.Picture
empty_picture = [5, 4, 4, 5, 8, 5, 4, 8, 5, 7, 7, 5, 5, 7, 8, 5, 7, 5, 5, 8].map(|grey| grey * 0x10101)

## Whether an item can be seen in a square. The coloured background shows nearly everywhere the item
## doesn't, unless a tooltip is over it.
is_filled : Bag.Picture, Bag.Place -> Bool
is_filled = |squares, { column, row, .. }| {
	var $bright = 0
	for down in 0..<cells {
		$bright = $bright + squares.sublist({ start: ((row * cells + down) * bag_columns + column) * cells, len: cells }).count_if(|color| !(is_dark(color)))
	}
	$bright >= 52
}

## An item glows blue for a while after an orb was used on it. Another item differs in red or green too.
without_blue : Bag.Picture -> Bag.Picture
without_blue = |picture| picture.map(|color| if (color == unseen) unseen else color - color % 0x100)

## Leaves out every cell that a tooltip could be over.
without_covered : Bag.Picture, { areas : List(Bag.Area), panel_side : U32 } -> Bag.Picture
without_covered = |squares, { areas, panel_side }| {
	{ left, top, .. } = Bag.area(panel_side)
	size = square_size.to_u64() // cells
	squares.map_with_index(
		|color, index| {
			cell_left = left.to_u64() + index % (bag_columns * cells) * size
			cell_top = top.to_u64() + index // (bag_columns * cells) * size
			is_covered = areas.any(|area| area.left.to_u64() < cell_left + size and cell_left < area.right.to_u64() and area.top.to_u64() < cell_top + size and cell_top < area.bottom.to_u64())
			if (is_covered) unseen else color
		},
	)
}

is_in_place : Bag.Picture, Bag.Checked -> Bool
is_in_place = |squares, { place, picture, .. }| Bag.matches(Bag.picture_of(squares, place), picture, 6)

## Whether something else, or nothing, can be seen where an item was. Something else only counts where
## no tooltip could be.
has_left : { squares : Bag.Picture, uncovered : Bag.Picture }, Bag.Checked -> Bool
has_left = |{ squares, uncovered }, { place, picture, .. }| {
	under = Bag.all_squares.keep_if(|square| Bag.overlap(square, place))
	under.any(|square| is_empty(squares, square)) or (under.all(|square| is_filled(uncovered, square)) and !(agree(without_blue(Bag.picture_of(uncovered, place)), without_blue(picture), 6)))
}

## Whether everything that looks like a checked item is checked too. Otherwise an unchecked one could
## have taken its place.
is_sure : List(Bag.Checked), Bag.Checked -> Bool
is_sure = |checked, entry| checked.count_if(|other| Bag.is_alike(other.picture, entry.picture)) >= entry.lookalikes

count_alike : Bag.Picture, Bag.Checked -> U64
count_alike = |squares, { place, picture, .. }|
	Bag.places_like({ columns: place.columns, rows: place.rows }).count_if(|other| Bag.is_alike(Bag.picture_of(squares, other), picture))

## The difference in whichever of red, green and blue differs most.
color_apart : U32, U32 -> U32
color_apart = |one, other| brightness(U32.abs_diff(one // 0x10000, other // 0x10000) * 0x10000 + U32.abs_diff(one // 0x100 % 0x100, other // 0x100 % 0x100) * 0x100 + U32.abs_diff(one % 0x100, other % 0x100))

## The background of an item is never this dark, unless something is over it.
is_dark : U32 -> Bool
is_dark = |color| brightness(color) < 24

## Whether a colour could be grey over the blue or red background of an item. Either background is
## the same in two of red, green and blue.
is_colorless : U32 -> Bool
is_colorless = |color| {
	green = color // 0x100 % 0x100
	U32.min(U32.abs_diff(color // 0x10000, green), U32.abs_diff(green, color % 0x100)) <= 2
}

brightness : U32 -> U32
brightness = |color| U32.max(color // 0x10000, U32.max(color // 0x100 % 0x100, color % 0x100))

seen_in : Str -> Bag.Seen
seen_in = |text| {
	screen : Try({ bag : Bag.Seen }, [InvalidJson(Str)])
	screen = Json.parse(text)
	screen.map_ok(|{ bag }| bag).ok_or(Bag.hidden)
}

full_bag = seen_in(full_bag_text)

## The cursor was on the belt here, with a tooltip over the top of the bag.
belt_bag = seen_in(linen_belt_text)

belt_place = { column: 0, row: 3, columns: 2, rows: 1 }

## These two squares of the full bag have the same picture.
first_gem = { column: 0, row: 0, columns: 1, rows: 1 }

second_gem = { column: 4, row: 3, columns: 1, rows: 1 }

empty_square = { column: 8, row: 4, columns: 1, rows: 1 }

no_tooltips : { areas : List(Bag.Area), panel_side : U32 }
no_tooltips = { areas: [], panel_side: 5120 }

in_field : Bag.Moment
in_field = { gold: "523", trip: "" }

test_item : Str -> Item
test_item = |name|
	match Item.parse("Item Class: Belts\nRarity: Normal\n${name}") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

## The full bag with one square drawn over another.
copied : { from : Bag.Place, to : Bag.Place } -> Bag.Seen
copied = |{ from, to }| {
	cell_of = |place, index| index + (place.row * cells * bag_columns + place.column) * cells
	source = |index| {
		across = index % (bag_columns * cells)
		down = index // (bag_columns * cells)
		is_inside = across // cells == to.column and down // cells == to.row
		if (is_inside) cell_of(from, down % cells * bag_columns * cells + across % cells) else index
	}
	{ ..full_bag, squares: full_bag.squares.map_with_index(|color, index| full_bag.squares.get(source(index)).ok_or(color)) }
}

## Reads items one after another, with the cursor drawn around each.
read_each : Bag.Remembered, List({ name : Str, place : Bag.Place }) -> Bag.Remembered
read_each = |before, reads|
	reads.fold(
		before,
		|remembered, { name, place }| {
			is_edge = |edge| edge == place.column * 2 or edge == (place.column + place.columns) * 2 - 1
			is_beside = |index| is_edge(index // 20) and index % 20 // 4 >= place.row and index % 20 // 4 < place.row + place.rows
			edges = full_bag.edges.map_with_index(|color, index| if (is_beside(index)) 0xebd37f else color)
			Bag.sync(remembered, { seen: { ..full_bag, edges }, covered: no_tooltips, moment: in_field, read: Ok(test_item(name)) }).remembered
		},
	)

marked : Bag.Remembered, Bag.Seen -> List(Str)
marked = |remembered, seen| Bag.sync(remembered, { seen, covered: no_tooltips, moment: in_field, read: Err(NothingRead) }).in_sight.map(|entry| entry.item.name)

after_belt = Bag.sync(Bag.nothing, { seen: belt_bag, covered: no_tooltips, moment: in_field, read: Ok(test_item("belt")) })

after_first_gem = read_each(after_belt.remembered, [{ name: "first gem", place: first_gem }])

after_gems = read_each(after_first_gem, [{ name: "second gem", place: second_gem }])

expect Bag.pointed_at(belt_bag) == Ok(belt_place)
expect Bag.pointed_at(full_bag) == Err(NotInBag)
expect Bag.frame(belt_place, 5120) == { left: 3070, top: 2436, right: 3390, bottom: 2596 }
expect Bag.count_free(full_bag) == 27

# The cursor glowed on the belt when it was read, and doesn't later.
expect after_belt.in_sight.map(|entry| entry.place) == [belt_place]
expect marked(after_belt.remembered, full_bag) == ["belt"]
expect !(after_belt.unchecked.is_empty())
expect Bag.sync(Bag.nothing, { seen: { ..full_bag, squares: full_bag.squares.map(|_| 0x050505) }, covered: no_tooltips, moment: in_field, read: Err(NothingRead) }).unchecked == []

# Neither gem is marked until both are checked, because either could be in the other's square.
expect marked(after_first_gem, full_bag) == ["belt"]

# Only the stack with a new number on it changes.
expect {
	places = Bag.stacks_of(after_gems, ["first gem", "second gem", "other gem"])
	sizes = Bag.recount(after_gems, [{ place: second_gem, count: 7 }]).checked.map(|{ item, .. }| { name: item.name, size: item.stack_size })
	places == [first_gem, second_gem] and sizes == [{ name: "belt", size: 1 }, { name: "first gem", size: 1 }, { name: "second gem", size: 7 }]
}
expect marked(after_gems, full_bag) == ["belt", "first gem", "second gem"]

# One of them left, then one that looks the same is back in its square.
one_gem_left = Bag.sync(after_gems, { seen: copied({ from: empty_square, to: first_gem }), covered: no_tooltips, moment: in_field, read: Err(NothingRead) })
expect one_gem_left.in_sight.map(|entry| entry.item.name) == ["belt"]
expect marked(one_gem_left.remembered, full_bag) == ["belt"]

# An unchecked one that looks the same takes the place of the checked one.
expect marked(Bag.sync(after_first_gem, { seen: full_bag, covered: no_tooltips, moment: in_field, read: Err(NothingRead) }).remembered, copied({ from: empty_square, to: second_gem })) == ["belt"]

# Another item that looks the same is in a checked one's square, so the other could have moved too.
expect marked(read_each(after_gems, [{ name: "new gem", place: first_gem }]), full_bag) == ["belt"]

# A different item is in a checked one's square.
expect marked(after_gems, copied({ from: { ..first_gem, column: 1 }, to: first_gem })) == ["belt"]

# The tooltip over the gems doesn't mean they've left.
expect {
	{ remembered, still_there, in_sight, .. } = Bag.sync(after_gems, { seen: belt_bag, covered: no_tooltips, moment: in_field, read: Err(NothingRead) })
	all = ["belt", "first gem", "second gem"]
	marked(remembered, full_bag) == all and still_there.map(|entry| entry.item.name) == all and in_sight.map(|entry| entry.item.name) == ["belt", "second gem"]
}

## The full bag with some cells drawn over, counting them from the left and top of the bag.
drawn_over : { color : U32, is_under : { across : U64, down : U64 } -> Bool } -> Bag.Seen
drawn_over = |{ color, is_under }| { ..full_bag, squares: full_bag.squares.map_with_index(|before, index| if (is_under({ across: index % 96, down: index // 96 })) color else before) }

# A tooltip over part of an item can be as dark as an empty square, or have a bright edge. Only what's
# beside it tells whether something else is there, but an empty square is one wherever it is. An item
# that hasn't left doesn't need checking.
expect {
	over_left_square = |{ across, down }| across < 8 and down >= 24 and down < 32
	over_top = |{ across, down }| across < 16 and down >= 24 and down < 26
	over_belt = |{ across, down }| across < 16 and down >= 24 and down < 32
	cells_at = |{ right, bottom }| { areas: [{ left: 2900, top: 2000, right: 3070 + right * 20, bottom: 1956 + bottom * 20 }], panel_side: 5120 }
	look = |seen, covered| {
		{ remembered, still_there, unchecked, .. } = Bag.sync(after_belt.remembered, { seen: { ..seen, stacks: Bag.all_squares.drop_if(|square| Bag.overlap(square, belt_place)) }, covered, moment: in_field, read: Err(NothingRead) })
		(remembered.checked.len(), still_there.len(), !(unchecked.is_empty()))
	}
	dark = drawn_over({ color: 0x050001, is_under: over_left_square })
	empty = drawn_over({ color: 0x050505, is_under: over_left_square })
	bright = drawn_over({ color: 0xc8c8c8, is_under: over_top })
	replaced = drawn_over({ color: 0xc8c8c8, is_under: over_belt })
	[
		look(dark, cells_at({ right: 8, bottom: 32 })),
		look(bright, cells_at({ right: 16, bottom: 26 })),
		look(replaced, cells_at({ right: 8, bottom: 32 })),
		look(empty, cells_at({ right: 16, bottom: 32 })),
		look(bright, no_tooltips),
		look(replaced, cells_at({ right: 16, bottom: 32 })),
	] == [(1, 1, False), (1, 1, False), (0, 0, True), (0, 0, True), (0, 0, True), (1, 1, False)]
}

# The glow of an orb that was just used fades after the item was checked.
expect {
	glowing = after_belt.remembered.checked.map(|entry| { ..entry, picture: entry.picture.map(|color| if (color % 0x100 < 0x80) color + 0x40 else color) })
	{ in_sight, gone, .. } = Bag.sync({ ..after_belt.remembered, checked: glowing }, { seen: full_bag, covered: no_tooltips, moment: in_field, read: Err(NothingRead) })
	in_sight.len() == 1 and gone.is_empty()
}

# A quest item is known for good once it was read, even when it was out of sight for a while. Anything
# new in its place still has to be checked.
expect {
	only_belt = drawn_over({ color: 0x050505, is_under: |{ across, down }| across >= 16 or down < 24 or down >= 32 })
	nothing_left = drawn_over({ color: 0x050505, is_under: |_| True })
	something_new = { ..only_belt, squares: only_belt.squares.map(|color| if (color == 0x050505) color else 0xc8c8c8) }
	remember_as = |class| {
		checked = after_belt.remembered.checked.map(|entry| { ..entry, item: Item.parse("Item Class: ${class}\nRarity: Normal\nOld Key").ok_or(entry.item) })
		later = |remembered, seen| Bag.sync(remembered, { seen, covered: no_tooltips, moment: { gold: "900", trip: "later" }, read: Err(NothingRead) })
		without = later({ ..after_belt.remembered, checked }, nothing_left).remembered
		[only_belt, something_new].map(|seen| !(later(without, seen).unchecked.is_empty()))
	}
	[remember_as("Quest Items"), remember_as("Belts")] == [[False, True], [True, True]]
}

# A stack doesn't need checking, but anything else beside it does.
expect {
	only_gem = drawn_over({ color: 0x050505, is_under: |{ across, down }| across >= 8 or down >= 8 })
	unchecked_in = |seen| Bag.sync(Bag.nothing, { seen, covered: no_tooltips, moment: in_field, read: Err(NothingRead) }).unchecked
	[only_gem, { ..only_gem, stacks: [first_gem] }].map(unchecked_in) == [[first_gem], []] and !(unchecked_in({ ..full_bag, stacks: [first_gem] }).is_empty())
}

# Bright text over an empty square isn't an item, and over a checked one doesn't mean it has left.
expect {
	text_over = |{ column, row, .. }| { text: "ARMOUR: 22", left: 3070 + column.to_u32_wrap() * 160, top: 1976 + row.to_u32_wrap() * 160, right: 3230 + column.to_u32_wrap() * 160, bottom: 2096 + row.to_u32_wrap() * 160 }
	look = |place| {
		bright = { ..full_bag, squares: full_bag.squares.map_with_index(|color, index| if (index % 96 // cells == place.column and index // 96 // cells == place.row) 0xc8c8c8 else if (index % 96 // cells == 0 and index // 96 // cells == 0) color else 0x050505) }
		read = |seen| Bag.sync({ ..after_gems, checked: after_gems.checked.keep_if(|entry| entry.place == first_gem).map(|entry| { ..entry, lookalikes: 1 }) }, { seen, covered: no_tooltips, moment: in_field, read: Err(NothingRead) })
		[bright, Bag.without_text(bright, [text_over(place)], 5120)].map(read).map(|{ remembered, unchecked, .. }| (remembered.checked.len(), !(unchecked.is_empty())))
	}
	[look(empty_square), look(first_gem)] == [[(1, True), (1, False)], [(0, True), (1, False)]]
}

# With the bag closed, they're taken to be there until the next trip, unless one could be another item
# that looks the same.
expect {
	still_there = |remembered, trip| Bag.sync(remembered, { seen: Bag.hidden, covered: no_tooltips, moment: { gold: "", trip }, read: Err(NothingRead) }).still_there.map(|entry| entry.item.name)
	[still_there(after_gems, ""), still_there(after_gems, "second"), still_there(after_first_gem, "")] == [["belt", "first gem", "second gem"], [], ["belt"]]
}

# Without knowing the trip, items could have been swapped for ones that look the same once the gold
# is different.
expect Bag.sync(after_gems, { seen: full_bag, covered: no_tooltips, moment: { ..in_field, gold: "530" }, read: Err(NothingRead) }).remembered == { gold: "530", trip: "", checked: [] }
expect Bag.sync(after_gems, { seen: Bag.hidden, covered: no_tooltips, moment: { ..in_field, gold: "" }, read: Err(NothingRead) }).remembered == after_gems

# Using some of a stack changes its number, but another item in its square is still noticed.
expect {
	stack = match Item.parse("Item Class: Stackable Currency\nRarity: Currency\nOrb of Transmutation\n--------\nStack Size: 10/40") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}
	edges = full_bag.edges.map_with_index(|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color)
	after_stack = Bag.sync(Bag.nothing, { seen: { ..full_bag, edges }, covered: no_tooltips, moment: in_field, read: Ok(stack) }).remembered
	with_number = |{ rows }| { ..full_bag, squares: full_bag.squares.map_with_index(|color, index| if (index // 96 >= 1 and index // 96 <= rows and index % 96 >= 10 and index % 96 < 12) 0xffffff else color) }
	marked(after_stack, with_number({ rows: 2 })) == ["Orb of Transmutation"] and marked(after_stack, with_number({ rows: 3 })) == []
}

# What's greyed out for disenchanting hasn't left, doesn't need checking, and isn't remembered the way
# it looks now.
expect {
	greyed = |{ place, with_cursor }| {
		squares = full_bag.squares.map_with_index(
			|color, index| {
				is_inside = index % 96 // cells == place.column and index // 96 // cells == place.row
				grey = brightness(color) // 3
				if (is_inside) grey * 0x10101 + 0x1a else color
			},
		)
		edges = full_bag.edges.map_with_index(|color, index| if (with_cursor and index // 20 // 2 == place.column and index % 20 // 4 == place.row) 0xebd37f else color)
		{ squares, edges, stacks: [] }
	}
	sync = |before, seen, read| Bag.sync(before, { seen: Bag.without_greyed_out(seen, before), covered: no_tooltips, moment: in_field, read })
	offered = greyed({ place: first_gem, with_cursor: False })
	read_there = sync(after_gems, greyed({ place: first_gem, with_cursor: True }), Ok(test_item("first gem")))
	in_sight = sync(after_gems, offered, Err(NothingRead)).in_sight.map(|entry| entry.item.name)
	only_greyed = { ..offered, squares: offered.squares.map_with_index(|color, index| if (index % 96 // cells == 0 and index // 96 // cells == 0) color else 0x050505) }
	in_sight == ["belt", "second gem"]
		and [sync(after_gems, offered, Err(NothingRead)).remembered, read_there.remembered].all(|remembered| marked(remembered, full_bag) == ["belt", "first gem", "second gem"])
		and sync(Bag.nothing, only_greyed, Err(NothingRead)).unchecked == []
}

# The game makes the background of an item red when it can't be worn, and blue when it can. An item that
# was read before that changed has to be read again, whichever way it went.
expect {
	boots : Try({ unusable : Bag.Picture, usable : Bag.Picture }, [InvalidJson(Str)])
	boots = Json.parse(boots_in_bag_text)
	{ unusable, usable } = boots.ok_or({ unusable: [], usable: [] })
	place = { column: 3, row: 0, columns: 2, rows: 2 }
	bag_with = |picture| {
		is_inside = |index| index // 96 < 16 and index % 96 >= 24 and index % 96 < 40
		is_beside = |index| (index // 20 == 6 or index // 20 == 9) and index % 20 < 8
		{
			squares: full_bag.squares.map_with_index(|_, index| if (is_inside(index)) picture.get(index // 96 * 16 + index % 96 - 24).ok_or(0) else 0x050505),
			edges: full_bag.edges.map_with_index(|_, index| if (is_beside(index)) 0xebd37f else 0x050505),
			stacks: [],
		}
	}
	read_in = |picture, remembered, name| Bag.sync(remembered, { seen: bag_with(picture), covered: no_tooltips, moment: in_field, read: Ok(test_item(name)) }).remembered
	look_again = |before, after| {
		{ in_sight, still_there, unchecked, .. } = Bag.sync(read_in(before, Bag.nothing, "boots"), { seen: bag_with(after), covered: no_tooltips, moment: in_field, read: Err(NothingRead) })
		(in_sight.len(), still_there.len(), !(unchecked.is_empty()))
	}
	read_twice = read_in(usable, read_in(unusable, Bag.nothing, "unmet"), "met")
	[look_again(unusable, unusable), look_again(unusable, usable), look_again(usable, unusable)] == [(1, 1, False), (0, 0, True), (0, 0, True)]
		and Bag.pointed_at(bag_with(usable)) == Ok(place)
		and read_twice.checked.map(|{ item, .. }| item.name) == ["met"]
}

## The marks on the full bag at one moment, after everything was checked at another.
marked_later : Bag.Moment, Bag.Moment -> List(Str)
marked_later = |moment, later| {
	before = { ..after_gems, gold: moment.gold, trip: moment.trip }
	Bag.sync(before, { seen: full_bag, covered: no_tooltips, moment: later, read: Err(NothingRead) }).in_sight.map(|entry| entry.item.name)
}

# They outlast finding and selling things, but not buying, or going out again even if the gold is the
# same. Without knowing the trip, any change in gold could mean another one.
expect {
	on_trip = { gold: "523", trip: "first" }
	all = ["belt", "first gem", "second gem"]
	[
		marked_later(on_trip, { ..on_trip, gold: "1030" }),
		marked_later(on_trip, { ..on_trip, gold: "99" }),
		marked_later(on_trip, { ..on_trip, trip: "second" }),
		marked_later(on_trip, { gold: "1030", trip: "second" }),
		marked_later(on_trip, { ..on_trip, trip: "" }),
		marked_later(in_field, { ..in_field, gold: "1030" }),
		marked_later(in_field, in_field),
	] == [all, [], [], [], [], [], all]
}

# An ordinary trip: check some items, find more gold, go home, and sell them one by one.
expect {
	entering = |code| "2026/12/15 21:06:10 ${code} 2caa05ff [DEBUG Client 18028] Generating level 4 area \"${code}\" with seed 1"
	trip_after = |codes| Trip.current(codes.map(entering)).ok_or("")
	without = |sold| {
		square_at = |index| { column: index % 96 // cells, row: index // 96 // cells, columns: 1, rows: 1 }
		{ ..full_bag, squares: full_bag.squares.map_with_index(|color, index| if (sold.any(|place| Bag.overlap(place, square_at(index)))) 0x050505 else color) }
	}
	other_place = { ..first_gem, column: 1 }
	checked = { ..read_each(after_gems, [{ name: "other", place: other_place }]), trip: trip_after(["G9_town", "G9_4"]) }
	presses = [
		{ codes: ["G9_town", "G9_4"], gold: "2000", sold: [] },
		{ codes: ["G9_town", "G9_4", "G9_5", "G9_town"], gold: "2600", sold: [] },
		{ codes: ["G9_town", "G9_4", "G9_5", "G9_town"], gold: "2700", sold: [belt_place] },
		{ codes: ["G9_town", "G9_4", "G9_5", "G9_town"], gold: "2900", sold: [belt_place, other_place] },
		{ codes: ["G9_town", "G9_4", "G9_5", "G9_town", "G9_5"], gold: "2900", sold: [belt_place, other_place] },
	]
	var $remembered = checked
	var $marked = []
	for { codes, gold, sold } in presses {
		synced = Bag.sync($remembered, { seen: without(sold), covered: no_tooltips, moment: { gold, trip: trip_after(codes) }, read: Err(NothingRead) })
		$remembered = synced.remembered
		$marked = $marked.append(synced.in_sight.map(|entry| entry.item.name))
	}
	all = ["belt", "first gem", "second gem", "other"]
	$marked == [all, all, all.drop_first(1), ["first gem", "second gem"], []]
}

# A hint such as "Compare" hangs over the top right of the item that's being read.
expect {
	covered = belt_bag.squares.map_with_index(|color, index| if (index // 96 >= 24 and index // 96 < 29 and index % 96 >= 12) 0x050505 else color)
	read = Bag.sync(Bag.nothing, { seen: { ..belt_bag, squares: covered }, covered: no_tooltips, moment: in_field, read: Ok(test_item("belt")) })
	marked(read.remembered, full_bag) == ["belt"]
}
