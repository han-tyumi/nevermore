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
	## if the bag wasn't showing.
	Seen : { squares : Picture, edges : Picture }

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
	hidden = { squares: [], edges: [] }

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

	count_free : Seen -> U64
	count_free = |{ squares, .. }| places_like({ columns: 1, rows: 1 }).count_if(|place| is_empty(squares, place))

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

	## Leaves out what the game greys out while disenchanting, as if a tooltip were over it: what
	## can't be disenchanted, and what's already in the offer. It looks different from when it was
	## checked, but it's still there. A checked item that looks the same isn't greyed out.
	without_greyed_out : Seen, Remembered -> Seen
	without_greyed_out = |seen, { checked, .. }| {
		{ squares, edges } = seen
		is_grey = |place| picture_of(squares, place).all(is_colorless)
		under_cursor = Bag.pointed_at(seen).map_ok(|place| [place]).ok_or([])
		in_color = checked.keep_if(|entry| is_in_place(squares, entry)).map(|entry| entry.place).concat(under_cursor.drop_if(is_grey))
		greyed_out = places_like({ columns: 1, rows: 1 }).keep_if(|square| is_filled(squares, square) and is_grey(square) and !(in_color.any(|place| overlap(place, square))))
		{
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
		covered = places_like({ columns: 1, rows: 1 }).keep_if(|square| is_under_text(square) and !(under_cursor.any(|place| Bag.overlap(place, square))))
		{ ..seen, squares: cover(seen.squares, covered) }
	}

	## Brings what's remembered up to date with the bag on screen, and the item that was just read
	## if there is one. Returns the checked items that should still be there, the ones of those that
	## can be seen, the ones that left their place, and whether unchecked ones can be seen.
	sync : Remembered, { seen : Seen, moment : Moment, read : Try(Item, [NothingRead]) } -> { remembered : Remembered, still_there : List(Checked), in_sight : List(Checked), gone : List(Checked), has_unchecked : Bool }
	sync = |before, { seen, moment, read }| {
		{ squares, .. } = seen
		if squares.is_empty() {
			# The bag is emptied between trips.
			return { remembered: before, still_there: if (before.trip == moment.trip) before.checked.keep_if(|entry| is_sure(before.checked, entry)) else [], in_sight: [], gone: [], has_unchecked: False }
		}

		# New items go in the squares that old ones left, and can look the same.
		known = if (is_same_trip(before, moment)) before.checked else []

		now_read = match (read, Bag.pointed_at(seen)) {
			(Ok(item), Ok(place)) => {
				picture = without_hint(picture_of(squares, place), squares, place)
				[{ item, place, picture: if (item.class == "Stackable Currency") without_number(picture) else picture, lookalikes: 0 }]
			}
			_ => []
		}
		is_replaced = |old| now_read.any(|new| Bag.overlap(old.place, new.place) and (old.place != new.place or old.item != new.item))
		gone = known.keep_if(|old| is_replaced(old) or has_left(squares, old))

		# When one of two items that look the same is gone, there's no telling which is left.
		checked = known
			.drop_if(|old| gone.any(|other| Bag.is_alike(other.picture, old.picture)) or now_read.any(|new| new.place == old.place))
			.concat(now_read)
			.map(|entry| { ..entry, lookalikes: U64.max(entry.lookalikes, count_alike(squares, entry)) })

		still_there = checked.keep_if(|entry| is_sure(checked, entry))
		in_sight = still_there.keep_if(|entry| is_in_place(squares, entry))
		{
			remembered: { gold: moment.gold, trip: moment.trip, checked },
			still_there,
			in_sight,
			gone,
			has_unchecked: places_like({ columns: 1, rows: 1 }).any(|place| is_filled(squares, place) and !(in_sight.any(|entry| Bag.overlap(entry.place, place)))),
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

	## Generous, because mistaking two items for one is worse than the other way around.
	is_alike : Picture, Picture -> Bool
	is_alike = |one, other| Bag.matches(one, other, 24)

	## Whether two pictures agree wherever both were seen, as long as that's most of them.
	matches : Picture, Picture, U32 -> Bool
	matches = |one, other, tolerance| {
		seen = List.map2(one, other, |first, second| { first, second }).drop_if(|{ first, second }| first == unseen or second == unseen)
		one.len() == other.len() and seen.len() * 2 > one.len() and seen.all(|{ first, second }| color_apart(first, second) <= tolerance)
	}
}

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

## Leaves out the sides and bottom, where the cursor glows, and the top, which a tooltip can touch.
picture_of : Bag.Picture, Bag.Place -> Bag.Picture
picture_of = |squares, { column, row, columns, rows }| {
	var $picture = []
	for down in (row * cells + 1)..<((row + rows) * cells - 2) {
		$picture = $picture.concat(squares.sublist({ start: (down * bag_columns + column) * cells + 2, len: columns * cells - 4 }))
	}
	$picture
}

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

## Everywhere an item of some size could be.
places_like : { columns : U64, rows : U64 } -> List(Bag.Place)
places_like = |{ columns, rows }| {
	var $places = []
	for row in 0..<(bag_rows + 1 - rows) {
		for column in 0..<(bag_columns + 1 - columns) {
			$places = $places.append({ column, row, columns, rows })
		}
	}
	$places
}

## Whether an empty square can be seen. A tooltip over one makes it darker.
is_empty : Bag.Picture, Bag.Place -> Bool
is_empty = |squares, place| {
	picture = picture_of(squares, place)
	!(picture.is_empty()) and picture.all(|color| brightness(color) >= 3 and brightness(color) <= 10)
}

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

is_in_place : Bag.Picture, Bag.Checked -> Bool
is_in_place = |squares, { place, picture, .. }| Bag.matches(picture_of(squares, place), picture, 6)

## Whether something else, or nothing, can be seen where an item was. A tooltip doesn't count.
has_left : Bag.Picture, Bag.Checked -> Bool
has_left = |squares, entry| {
	under = places_like({ columns: 1, rows: 1 }).keep_if(|square| Bag.overlap(square, entry.place))
	under.any(|square| is_empty(squares, square)) or (under.all(|square| is_filled(squares, square)) and !(is_in_place(squares, entry)))
}

## Whether everything that looks like a checked item is checked too. Otherwise an unchecked one could
## have taken its place.
is_sure : List(Bag.Checked), Bag.Checked -> Bool
is_sure = |checked, entry| checked.count_if(|other| Bag.is_alike(other.picture, entry.picture)) >= entry.lookalikes

count_alike : Bag.Picture, Bag.Checked -> U64
count_alike = |squares, { place, picture, .. }|
	places_like({ columns: place.columns, rows: place.rows }).count_if(|other| Bag.is_alike(picture_of(squares, other), picture))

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
			Bag.sync(remembered, { seen: { ..full_bag, edges }, moment: in_field, read: Ok(test_item(name)) }).remembered
		},
	)

marked : Bag.Remembered, Bag.Seen -> List(Str)
marked = |remembered, seen| Bag.sync(remembered, { seen, moment: in_field, read: Err(NothingRead) }).in_sight.map(|entry| entry.item.name)

after_belt = Bag.sync(Bag.nothing, { seen: belt_bag, moment: in_field, read: Ok(test_item("belt")) })

after_first_gem = read_each(after_belt.remembered, [{ name: "first gem", place: first_gem }])

after_gems = read_each(after_first_gem, [{ name: "second gem", place: second_gem }])

expect Bag.pointed_at(belt_bag) == Ok(belt_place)
expect Bag.pointed_at(full_bag) == Err(NotInBag)
expect Bag.frame(belt_place, 5120) == { left: 3070, top: 2436, right: 3390, bottom: 2596 }
expect Bag.count_free(full_bag) == 27

# The cursor glowed on the belt when it was read, and doesn't later.
expect after_belt.in_sight.map(|entry| entry.place) == [belt_place]
expect marked(after_belt.remembered, full_bag) == ["belt"]
expect after_belt.has_unchecked
expect !(Bag.sync(Bag.nothing, { seen: { ..full_bag, squares: full_bag.squares.map(|_| 0x050505) }, moment: in_field, read: Err(NothingRead) }).has_unchecked)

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
one_gem_left = Bag.sync(after_gems, { seen: copied({ from: empty_square, to: first_gem }), moment: in_field, read: Err(NothingRead) })
expect one_gem_left.in_sight.map(|entry| entry.item.name) == ["belt"]
expect marked(one_gem_left.remembered, full_bag) == ["belt"]

# An unchecked one that looks the same takes the place of the checked one.
expect marked(Bag.sync(after_first_gem, { seen: full_bag, moment: in_field, read: Err(NothingRead) }).remembered, copied({ from: empty_square, to: second_gem })) == ["belt"]

# Another item that looks the same is in a checked one's square, so the other could have moved too.
expect marked(read_each(after_gems, [{ name: "new gem", place: first_gem }]), full_bag) == ["belt"]

# A different item is in a checked one's square.
expect marked(after_gems, copied({ from: { ..first_gem, column: 1 }, to: first_gem })) == ["belt"]

# The tooltip over the gems doesn't mean they've left.
expect {
	{ remembered, still_there, in_sight, .. } = Bag.sync(after_gems, { seen: belt_bag, moment: in_field, read: Err(NothingRead) })
	all = ["belt", "first gem", "second gem"]
	marked(remembered, full_bag) == all and still_there.map(|entry| entry.item.name) == all and in_sight.map(|entry| entry.item.name) == ["belt", "second gem"]
}

# Bright text over an empty square isn't an item, and over a checked one doesn't mean it has left.
expect {
	text_over = |{ column, row, .. }| { text: "ARMOUR: 22", left: 3070 + column.to_u32_wrap() * 160, top: 1976 + row.to_u32_wrap() * 160, right: 3230 + column.to_u32_wrap() * 160, bottom: 2096 + row.to_u32_wrap() * 160 }
	look = |place| {
		bright = { ..full_bag, squares: full_bag.squares.map_with_index(|color, index| if (index % 96 // cells == place.column and index // 96 // cells == place.row) 0xc8c8c8 else if (index % 96 // cells == 0 and index // 96 // cells == 0) color else 0x050505) }
		read = |seen| Bag.sync({ ..after_gems, checked: after_gems.checked.keep_if(|entry| entry.place == first_gem).map(|entry| { ..entry, lookalikes: 1 }) }, { seen, moment: in_field, read: Err(NothingRead) })
		[bright, Bag.without_text(bright, [text_over(place)], 5120)].map(read).map(|{ remembered, has_unchecked, .. }| (remembered.checked.len(), has_unchecked))
	}
	[look(empty_square), look(first_gem)] == [[(1, True), (1, False)], [(0, True), (1, False)]]
}

# With the bag closed, they're taken to be there until the next trip, unless one could be another item
# that looks the same.
expect {
	still_there = |remembered, trip| Bag.sync(remembered, { seen: Bag.hidden, moment: { gold: "", trip }, read: Err(NothingRead) }).still_there.map(|entry| entry.item.name)
	[still_there(after_gems, ""), still_there(after_gems, "second"), still_there(after_first_gem, "")] == [["belt", "first gem", "second gem"], [], ["belt"]]
}

# Without knowing the trip, items could have been swapped for ones that look the same once the gold
# is different.
expect Bag.sync(after_gems, { seen: full_bag, moment: { ..in_field, gold: "530" }, read: Err(NothingRead) }).remembered == { gold: "530", trip: "", checked: [] }
expect Bag.sync(after_gems, { seen: Bag.hidden, moment: { ..in_field, gold: "" }, read: Err(NothingRead) }).remembered == after_gems

# Using some of a stack changes its number, but another item in its square is still noticed.
expect {
	stack = match Item.parse("Item Class: Stackable Currency\nRarity: Currency\nOrb of Transmutation\n--------\nStack Size: 10/40") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}
	edges = full_bag.edges.map_with_index(|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color)
	after_stack = Bag.sync(Bag.nothing, { seen: { ..full_bag, edges }, moment: in_field, read: Ok(stack) }).remembered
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
		{ squares, edges }
	}
	sync = |before, seen, read| Bag.sync(before, { seen: Bag.without_greyed_out(seen, before), moment: in_field, read })
	offered = greyed({ place: first_gem, with_cursor: False })
	read_there = sync(after_gems, greyed({ place: first_gem, with_cursor: True }), Ok(test_item("first gem")))
	in_sight = sync(after_gems, offered, Err(NothingRead)).in_sight.map(|entry| entry.item.name)
	only_greyed = { ..offered, squares: offered.squares.map_with_index(|color, index| if (index % 96 // cells == 0 and index // 96 // cells == 0) color else 0x050505) }
	in_sight == ["belt", "second gem"]
		and [sync(after_gems, offered, Err(NothingRead)).remembered, read_there.remembered].all(|remembered| marked(remembered, full_bag) == ["belt", "first gem", "second gem"])
		and !(sync(Bag.nothing, only_greyed, Err(NothingRead)).has_unchecked)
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
		}
	}
	read_in = |picture, remembered, name| Bag.sync(remembered, { seen: bag_with(picture), moment: in_field, read: Ok(test_item(name)) }).remembered
	look_again = |before, after| {
		{ in_sight, still_there, has_unchecked, .. } = Bag.sync(read_in(before, Bag.nothing, "boots"), { seen: bag_with(after), moment: in_field, read: Err(NothingRead) })
		(in_sight.len(), still_there.len(), has_unchecked)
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
	Bag.sync(before, { seen: full_bag, moment: later, read: Err(NothingRead) }).in_sight.map(|entry| entry.item.name)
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
		synced = Bag.sync($remembered, { seen: without(sold), moment: { gold, trip: trip_after(codes) }, read: Err(NothingRead) })
		$remembered = synced.remembered
		$marked = $marked.append(synced.in_sight.map(|entry| entry.item.name))
	}
	all = ["belt", "first gem", "second gem", "other"]
	$marked == [all, all, all.drop_first(1), ["first gem", "second gem"], []]
}

# A hint such as "Compare" hangs over the top right of the item that's being read.
expect {
	covered = belt_bag.squares.map_with_index(|color, index| if (index // 96 >= 24 and index // 96 < 29 and index % 96 >= 12) 0x050505 else color)
	read = Bag.sync(Bag.nothing, { seen: { ..belt_bag, squares: covered }, moment: in_field, read: Ok(test_item("belt")) })
	marked(read.remembered, full_bag) == ["belt"]
}
