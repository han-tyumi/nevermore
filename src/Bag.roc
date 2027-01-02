import pf.Overlay

import Color
import Fixture
import Item
import Squares
import Trip

## Remembers which items in the bag have been checked.
##
## An item is known by its squares and what they look like. The game draws an item exactly the same
## each time, so whatever looks the same in the same place is taken for the same item. Another with
## the same picture could only be there after a trip or after buying something, so what was read
## before that is carried over until it's read again.
Bag :: [].{

	## An item that was read. It's carried over if that was before this trip, or before something
	## was bought.
	Checked : {
		item : Item,
		place : Squares.Place,
		picture : Squares.Picture,
		is_carried_over : Bool,
	}

	## The checked items, and when they were last seen. The ones set aside were checked on an
	## earlier trip, and haven't been in sight since.
	Remembered : {
		gold : Try(U64, [Unclear]),
		trip : Trip.Known,
		checked : List(Checked),
		aside : List(Checked),
	}

	## When the bag was seen: how much gold there was, and which trip it was.
	Moment : { gold : Try(U64, [Unclear]), trip : Trip.Known }

	## What [Bag.sync] gives.
	Synced : {
		remembered : Remembered,
		still_there : List(Checked),
		in_sight : List(Checked),
		gone : List(Checked),
		unchecked : List(Squares.Place),
	}

	## Brings what's remembered up to date with the bag on screen, and the item that was just read
	## if there is one. Returns the checked items that should still be there, the ones of those that
	## can be seen, the ones that left their place, and the squares where unchecked ones can be seen
	## that could matter. A stack can't be better than what's worn, so it doesn't.
	##
	## The covered areas are where tooltips could be, which can be more than they cover.
	sync :
		Remembered,
		{
			seen : Squares.Seen,
			covered : { areas : List(Overlay.ScreenArea), panel_side : Try(U32, [UnknownShape]) },
			moment : Moment,
			read : Try(Item, [NothingRead]),
		} -> Synced
	sync = |before, { seen, covered, moment, read }| {
		{ squares, stacks, .. } = seen
		if squares.is_empty() {
			# Most of the bag is emptied between trips.
			still_there = if (before.trip == moment.trip) before.checked else []
			return {
				remembered: before,
				still_there,
				in_sight: [],
				gone: [],
				unchecked: [],
			}
		}
		is_in_sight = |{ place, picture, .. }| {
			shown = Squares.without_blue(Squares.picture_of(squares, place))
			Squares.matches(shown, Squares.without_blue(picture), { tolerance: 6 })
		}

		# Nothing looks like a quest item, which can stay in the bag for many trips, so that's
		# remembered until something else is read in its place.
		is_sure = |entry| is_same_trip(before, moment) or entry.item.is_for_quest()
		unsure = before.checked.drop_if(is_sure).concat(before.aside)
		carried_over = unsure.keep_if(is_in_sight).map(|entry| { ..entry, is_carried_over: True })
		known = before.checked.keep_if(is_sure).concat(carried_over)
		uncovered = Squares.without_covered(squares, covered)
		clear_of_tooltips = Squares.without_covered_or_beside(squares, covered)

		now_read = match (read, Squares.pointed_at(seen)) {
			(Ok(item), Ok(place)) => {
				shown = Squares.picture_of(squares, place)
				picture = Squares.without_hint(shown, { squares, place })
				is_stack = item.class == StackableCurrency
				kept_picture = if (is_stack) Squares.without_number(picture) else picture
				[{ item, place, picture: kept_picture, is_carried_over: False }]
			}
			_ => []
		}
		is_replaced = |old| {
			is_other = |new| old.place != new.place or old.item != new.item
			now_read.any(|new| Squares.overlap(old.place, new.place) and is_other(new))
		}
		has_left = |{ place, picture, .. }|
			Squares.has_left(place, { picture, squares, uncovered, clear_of_tooltips })
		gone = known.keep_if(|old| is_replaced(old) or (!old.item.is_for_quest() and has_left(old)))
		is_gone = |old| gone.any(|other| other.place == old.place)
		is_read_again = |old| now_read.any(|new| new.place == old.place)
		checked = known.drop_if(|old| is_gone(old) or is_read_again(old)).concat(now_read)

		is_read_over = |old| now_read.any(|new| Squares.overlap(old.place, new.place))
		aside = unsure.drop_if(
			|entry| is_in_sight(entry) or has_left(entry) or is_read_over(entry),
		)

		still_there = checked.drop_if(has_left)
		is_taken = |place| still_there.any(|entry| Squares.overlap(entry.place, place))
		is_unchecked = |place|
			Squares.is_filled(squares, place) and !stacks.contains(place) and !is_taken(place)
		{
			remembered: { gold: moment.gold, trip: moment.trip, checked, aside },
			still_there,
			in_sight: still_there.keep_if(is_in_sight),
			gone,
			unchecked: Squares.all_squares.keep_if(is_unchecked),
		}
	}

	## Before anything in the bag was checked.
	nothing : Remembered
	nothing = { gold: Err(Unclear), trip: Err(Untold), checked: [], aside: [] }

	## Where the stacks of some kinds were when they were checked.
	stacks_of : Remembered, List(Str) -> List(Squares.Place)
	stacks_of = |{ checked, .. }, names|
		checked.keep_if(|{ item, .. }| names.contains(item.name)).map(|entry| entry.place)

	## Brings the sizes of checked stacks up to date with the numbers on them.
	recount : Remembered, List({ place : Squares.Place, count : U64 }) -> Remembered
	recount = |remembered, counts| {
		recounted = |entry| {
			counted = counts.find_first(|{ place, .. }| place == entry.place)
			resized = |{ count, .. }| { ..entry, item: entry.item.with_stack_size(count) }
			counted.map_ok(resized) ?? entry
		}
		{ ..remembered, checked: remembered.checked.map(recounted) }
	}
}

## Whether this is the same trip, with nothing bought. Squares are mostly emptied by selling and
## stashing, and filled again by buying something or on the next trip. More gold was found, or came
## from a sale. Without knowing the trip, any change in gold could mean another one.
is_same_trip : Bag.Remembered, Bag.Moment -> Bool
is_same_trip = |before, now| {
	has_more = match (before.gold, now.gold) {
		(Ok(old), Ok(new)) => new > old
		_ => False
	}
	now.trip == before.trip and (now.gold == before.gold or (has_more and now.trip.is_ok()))
}

after_belt : Bag.Synced
after_belt = Bag.sync(
	Bag.nothing,
	{ seen: belt_bag, covered: no_tooltips, moment: in_field, read: Ok(test_item("belt")) },
)

belt_bag : Squares.Seen
belt_bag = Fixture.bag_in(Fixture.linen_belt)

no_tooltips : { areas : List(Overlay.ScreenArea), panel_side : Try(U32, [UnknownShape]) }
no_tooltips = { areas: [], panel_side: Ok(5120) }

in_field : Bag.Moment
in_field = { gold: Ok(523), trip: Err(Untold) }

test_item : Str -> Item
test_item = |name| Fixture.item("Item Class: Belts\nRarity: Normal\n${name}")

belt_place : Squares.Place
belt_place = { column: 0, row: 3, columns: 2, rows: 1 }

# The cursor glowed on the belt when it was read, and doesn't later.
expect after_belt.in_sight.map(|entry| entry.place) == [belt_place]

marked : Bag.Remembered, Squares.Seen -> List(Str)
marked = |remembered, seen| look_at(remembered, seen).in_sight.map(|entry| entry.item.name)

## What's known after looking at the bag in the field, with nothing read and nothing over it.
look_at : Bag.Remembered, Squares.Seen -> Bag.Synced
look_at = |remembered, seen|
	Bag.sync(remembered, { seen, covered: no_tooltips, moment: in_field, read: Err(NothingRead) })

full_bag : Squares.Seen
full_bag = Fixture.bag_in(Fixture.full_bag)

expect marked(after_belt.remembered, full_bag) == ["belt"]
expect !after_belt.unchecked.is_empty()
expect {
	empty_bag = { ..full_bag, squares: full_bag.squares.map(|_| 0x050505) }
	look_at(Bag.nothing, empty_bag).unchecked == []
}

after_first_gem : Bag.Remembered
after_first_gem = read_each(after_belt.remembered, [{ name: "first gem", place: first_gem }])

## Reads items one after another, with the cursor drawn around each.
read_each : Bag.Remembered, List({ name : Str, place : Squares.Place }) -> Bag.Remembered
read_each = |before, reads|
	reads.fold(before, |remembered, read| read_on(remembered, full_bag, read))

## Reads an item in the bag as it's seen, with the cursor drawn around it.
read_on :
	Bag.Remembered, Squares.Seen, { name : Str, place : Squares.Place } -> Bag.Remembered
read_on = |remembered, seen, { name, place }| {
	is_edge = |edge| edge == place.column * 2 or edge == (place.column + place.columns) * 2 - 1
	is_in_rows = |row| row >= place.row and row < place.row + place.rows
	is_beside = |index| is_edge(index // 20) and is_in_rows(index % 20 // 4)
	edges = seen.edges.map_with_index(|color, index| if (is_beside(index)) 0xebd37f else color)
	synced = Bag.sync(
		remembered,
		{
			seen: { ..seen, edges },
			covered: no_tooltips,
			moment: in_field,
			read: Ok(test_item(name)),
		},
	)
	synced.remembered
}

## These two squares of the full bag have the same picture.
first_gem : Squares.Place
first_gem = { column: 0, row: 0, columns: 1, rows: 1 }

# What was read in its place stays checked, whatever looks like it elsewhere, which isn't.
expect marked(after_first_gem, full_bag) == ["belt", "first gem"]
expect {
	{ unchecked, .. } = look_at(after_first_gem, full_bag)
	[first_gem, second_gem].map(|place| unchecked.contains(place)) == [False, True]
}

after_gems : Bag.Remembered
after_gems = read_each(after_first_gem, [{ name: "second gem", place: second_gem }])

second_gem : Squares.Place
second_gem = { column: 4, row: 3, columns: 1, rows: 1 }

# Only the stack with a new number on it changes.
expect {
	places = Bag.stacks_of(after_gems, ["first gem", "second gem", "other gem"])
	places == [first_gem, second_gem]
}
expect {
	recounted = Bag.recount(after_gems, [{ place: second_gem, count: 7 }])
	sizes = recounted.checked.map(|{ item, .. }| { name: item.name, size: item.stack_size })
	sizes == [
		{ name: "belt", size: 1 },
		{ name: "first gem", size: 1 },
		{ name: "second gem", size: 7 },
	]
}
expect marked(after_gems, full_bag) == ["belt", "first gem", "second gem"]

# One of them left, which leaves the other where it is.
one_gem_left : Bag.Synced
one_gem_left = look_at(after_gems, copied(full_bag, { from: empty_square, to: first_gem }))

## The bag with one square drawn over another.
copied : Squares.Seen, { from : Squares.Place, to : Squares.Place } -> Squares.Seen
copied = |seen, { from, to }| {
	cell_of = |place, index|
		index + (place.row * Squares.cells * Squares.bag_columns + place.column) * Squares.cells
	source = |index| {
		across = index % (Squares.bag_columns * Squares.cells)
		down = index // (Squares.bag_columns * Squares.cells)
		is_inside = across // Squares.cells == to.column and down // Squares.cells == to.row
		offset = down % Squares.cells * Squares.bag_columns * Squares.cells + across % Squares.cells
		if (is_inside) cell_of(from, offset) else index
	}
	{
		..seen,
		squares: seen.squares.map_with_index(
			|color, index| seen.squares.get(source(index)) ?? color,
		),
	}
}

empty_square : Squares.Place
empty_square = { column: 8, row: 4, columns: 1, rows: 1 }

expect one_gem_left.in_sight.map(|entry| entry.item.name) == ["belt", "second gem"]

# Then one that looks the same is back in its square, and only that one has to be read.
expect {
	{ in_sight, unchecked, .. } = look_at(one_gem_left.remembered, full_bag)
	in_sight.map(|entry| entry.item.name) == ["belt", "second gem"]
		and [first_gem, second_gem].map(|place| unchecked.contains(place)) == [True, False]
}

## The full bag with a third gem that looks the same.
three_gems : Squares.Seen
three_gems = copied(full_bag, { from: first_gem, to: empty_square })

# The first gem left, and one that looks the same was read in a square that nothing had been in.
# That leaves the second where it is.
expect {
	third_only = copied(three_gems, { from: { ..empty_square, column: 9 }, to: first_gem })
	remembered = read_on(after_gems, third_only, { name: "third gem", place: empty_square })
	marked(remembered, third_only) == ["belt", "second gem", "third gem"]
}

# So does one that was read where the belt was.
expect {
	gem_in_belt = copied(full_bag, { from: first_gem, to: { ..belt_place, columns: 1 } })
	seen = copied(gem_in_belt, { from: empty_square, to: { ..belt_place, column: 1, columns: 1 } })
	place = { ..belt_place, columns: 1 }
	marked(read_on(after_gems, seen, { name: "third gem", place }), seen) == [
		"first gem",
		"second gem",
		"third gem",
	]
}

# Another item that looks the same was read in a checked one's square, which leaves the other where
# it is.
expect marked(read_each(after_gems, [{ name: "new gem", place: first_gem }]), full_bag) == [
	"belt",
	"second gem",
	"new gem",
]

# A different item is in a checked one's square, which leaves the other too.
expect {
	other_in_first = copied(full_bag, { from: { ..first_gem, column: 1 }, to: first_gem })
	marked(after_gems, other_in_first) == ["belt", "second gem"]
}

# The tooltip over the gems doesn't mean they've left.
expect {
	{ remembered, .. } = look_at(after_gems, belt_bag)
	all = ["belt", "first gem", "second gem"]
	marked(remembered, full_bag) == all
}
expect {
	{ still_there, .. } = look_at(after_gems, belt_bag)
	all = ["belt", "first gem", "second gem"]
	still_there.map(|entry| entry.item.name) == all
}
expect {
	{ in_sight, .. } = look_at(after_gems, belt_bag)
	in_sight.map(|entry| entry.item.name) == ["belt", "second gem"]
}

## The full bag with some cells drawn over, counting them from the left and top of the bag.
drawn_over : { color : U32, is_under : { across : U64, down : U64 } -> Bool } -> Squares.Seen
drawn_over = |{ color, is_under }| {
	..full_bag,
	squares: full_bag.squares.map_with_index(
		|before, index| if (is_under({ across: index % 96, down: index // 96 })) color else before,
	),
}

## A colour as it shows through the last column of a tooltip.
dimmed : U32 -> U32
dimmed = |color| {
	{ red, green, blue } = Color.channels(color)
	(red * 83 // 100) * 0x10000 + (green * 83 // 100) * 0x100 + blue * 83 // 100
}

# A tooltip over part of an item can be as dark as an empty square, or have a bright edge. Only
# what's beside it tells whether something else is there. The tooltip can go on for a bit, so what's
# dimmed or dark there doesn't, and neither does a bright edge in the dark. An empty square is one
# wherever it is. An item that hasn't left doesn't need checking.
expect {
	over_left_square = |{ across, down }| across < 8 and down >= 24 and down < 32
	over_top = |{ across, down }| across < 16 and down >= 24 and down < 26
	over_belt = |{ across, down }| across < 16 and down >= 24 and down < 32
	cells_at = |{ right, bottom }| {
		area = { left: 2900, top: 2000, right: 3070 + right * 20, bottom: 1956 + bottom * 20 }
		{ areas: [area], panel_side: Ok(5120) }
	}
	look = |seen, covered| {
		stacks = Squares.all_squares.drop_if(|square| Squares.overlap(square, belt_place))
		{ remembered, still_there, unchecked, .. } = Bag.sync(
			after_belt.remembered,
			{ seen: { ..seen, stacks }, covered, moment: in_field, read: Err(NothingRead) },
		)
		(remembered.checked.len(), still_there.len(), !unchecked.is_empty())
	}
	dark = drawn_over({ color: 0x050001, is_under: over_left_square })
	empty = drawn_over({ color: 0x050505, is_under: over_left_square })
	bright = drawn_over({ color: 0xc8c8c8, is_under: over_top })
	replaced = drawn_over({ color: 0xc8c8c8, is_under: over_belt })
	some_past_end = |{ across, down }| across >= 10 and across < 14 and down == 27
	dark_past_end = drawn_over({ color: 0x050001, is_under: some_past_end })
	is_edge = |index| some_past_end({ across: index % 96, down: index // 96 })
	with_edge = |color, index| if (is_edge(index)) 0xc8c8c8 else color
	all_dark = drawn_over({ color: 0x050001, is_under: over_belt })
	edge_past_end = { ..all_dark, squares: all_dark.squares.map_with_index(with_edge) }
	dim = |color, index| if (is_edge(index)) dimmed(color) else color
	dimmed_past_end = { ..full_bag, squares: full_bag.squares.map_with_index(dim) }
	[
		look(dark, cells_at({ right: 8, bottom: 32 })),
		look(bright, cells_at({ right: 16, bottom: 26 })),
		look(dark_past_end, cells_at({ right: 8, bottom: 32 })),
		look(edge_past_end, cells_at({ right: 8, bottom: 32 })),
		look(dimmed_past_end, cells_at({ right: 8, bottom: 32 })),
		look(replaced, cells_at({ right: 8, bottom: 32 })),
		look(empty, cells_at({ right: 16, bottom: 32 })),
		look(bright, no_tooltips),
		look(replaced, cells_at({ right: 16, bottom: 32 })),
	] == [
		(1, 1, False),
		(1, 1, False),
		(1, 1, False),
		(1, 1, False),
		(1, 1, False),
		(0, 0, True),
		(0, 0, True),
		(0, 0, True),
		(1, 1, False),
	]
}

## The belt as it was checked while the glow of an orb that was just used was on it.
glowing_belt : Bag.Remembered
glowing_belt = {
	glow = |color| if (Color.channels(color).blue < 0x80) color + 0x40 else color
	glowed = |entry| { ..entry, picture: entry.picture.map(glow) }
	checked = after_belt.remembered.checked.map(glowed)
	{ ..after_belt.remembered, checked }
}

# The glow of an orb that was just used fades after the item was checked.
expect look_at(glowing_belt, full_bag).in_sight.len() == 1
expect look_at(glowing_belt, full_bag).gone.is_empty()

# A quest item is known for good once it was read, even when it was out of sight for a while.
# Anything new in its place still has to be checked.
expect {
	only_belt = drawn_over({
		color: 0x050505,
		is_under: |{ across, down }| across >= 16 or down < 24 or down >= 32,
	})
	nothing_left = drawn_over({ color: 0x050505, is_under: |_| True })
	something_new = {
		..only_belt,
		squares: only_belt.squares.map(|color| if (color == 0x050505) color else 0xc8c8c8),
	}
	remember_as = |class| {
		checked = after_belt.remembered.checked.map(
			|entry| {
				..entry,
				item: Fixture.item("Item Class: ${class}\nRarity: Normal\nOld Key"),
			},
		)
		later = |remembered, seen| {
			moment = { gold: Ok(900), trip: Ok("later") }
			Bag.sync(remembered, { seen, covered: no_tooltips, moment, read: Err(NothingRead) })
		}
		without = later({ ..after_belt.remembered, checked }, nothing_left).remembered
		{
			has_unchecked: [only_belt, something_new].map(
				|seen| !later(without, seen).unchecked.is_empty(),
			),
			is_carried_over: without.checked.map(|entry| entry.is_carried_over),
		}
	}
	[remember_as("Quest Items"), remember_as("Belts")] == [
		{ has_unchecked: [False, True], is_carried_over: [False] },
		{ has_unchecked: [True, True], is_carried_over: [] },
	]
}

# A stack doesn't need checking, but anything else beside it does.
expect {
	only_gem = drawn_over({
		color: 0x050505,
		is_under: |{ across, down }| across >= 8 or down >= 8,
	})
	unchecked_in = |seen| look_at(Bag.nothing, seen).unchecked
	[only_gem, { ..only_gem, stacks: [first_gem] }].map(unchecked_in) == [[first_gem], []]
}
expect !look_at(Bag.nothing, { ..full_bag, stacks: [first_gem] }).unchecked.is_empty()

## The square of the full bag that a point of its picture is in.
square_of : U64 -> { column : U64, row : U64 }
square_of = |index| { column: index % 96 // Squares.cells, row: index // 96 // Squares.cells }

# Bright text over an empty square isn't an item, and over a checked one doesn't mean it has left.
expect {
	text_over = |{ column, row, .. }| {
		text: "ARMOUR: 22",
		left: 3070 + column.to_u32_wrap() * 160,
		top: 1976 + row.to_u32_wrap() * 160,
		right: 3230 + column.to_u32_wrap() * 160,
		bottom: 2096 + row.to_u32_wrap() * 160,
	}
	look = |place| {
		lit = |color, index| {
			square = square_of(index)
			if square == { column: place.column, row: place.row } {
				0xc8c8c8
			} else if square == { column: 0, row: 0 } {
				color
			} else {
				0x050505
			}
		}
		bright = { ..full_bag, squares: full_bag.squares.map_with_index(lit) }
		checked = after_gems.checked.keep_if(|entry| entry.place == first_gem)
		read = |seen| look_at({ ..after_gems, checked }, seen)
		without_text = Squares.without_text(bright, { lines: [text_over(place)], panel_side: 5120 })
		[bright, without_text]
			.map(read)
			.map(|{ remembered, unchecked, .. }| (remembered.checked.len(), !unchecked.is_empty()))
	}
	[look(empty_square), look(first_gem)] == [[(1, True), (1, False)], [(0, True), (1, False)]]
}

# With the bag closed, they're taken to be there until the next trip.
expect {
	still_there = |remembered, trip| {
		synced = Bag.sync(
			remembered,
			{
				seen: Squares.hidden,
				covered: no_tooltips,
				moment: { gold: Err(Unclear), trip },
				read: Err(NothingRead),
			},
		)
		synced.still_there.map(|entry| entry.item.name)
	}
	[still_there(after_gems, Err(Untold)), still_there(after_gems, Ok("second"))] == [
		["belt", "first gem", "second gem"],
		[],
	]
}

# Without knowing the trip, items could have been swapped for ones that look the same once the gold
# is different.
expect {
	{ remembered, .. } = Bag.sync(
		after_gems,
		{
			seen: full_bag,
			covered: no_tooltips,
			moment: { ..in_field, gold: Ok(530) },
			read: Err(NothingRead),
		},
	)
	checked = after_gems.checked.map(|entry| { ..entry, is_carried_over: True })
	remembered == { gold: Ok(530), trip: Err(Untold), checked, aside: [] }
}
expect {
	{ remembered, .. } = Bag.sync(
		after_gems,
		{
			seen: Squares.hidden,
			covered: no_tooltips,
			moment: { ..in_field, gold: Err(Unclear) },
			read: Err(NothingRead),
		},
	)
	remembered == after_gems
}

## The full bag after the stack of orbs in its second square was read.
after_stack : Bag.Remembered
after_stack = {
	stack = Fixture.item(
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Orb of Transmutation
		\\--------
		\\Stack Size: 10/40
	)
	edges = full_bag.edges.map_with_index(
		|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color,
	)
	synced = Bag.sync(
		Bag.nothing,
		{ seen: { ..full_bag, edges }, covered: no_tooltips, moment: in_field, read: Ok(stack) },
	)
	synced.remembered
}

## The full bag with a number this many rows tall over the stack.
with_number : { rows : U64 } -> Squares.Seen
with_number = |{ rows }| {
	is_in_rows = |down| down >= 1 and down <= rows
	is_number = |index| is_in_rows(index // 96) and index % 96 >= 10 and index % 96 < 12
	{
		..full_bag,
		squares: full_bag.squares.map_with_index(
			|color, index| if (is_number(index)) 0xffffff else color,
		),
	}
}

# Using some of a stack changes its number, but another item in its square is still noticed.
expect marked(after_stack, with_number({ rows: 2 })) == ["Orb of Transmutation"]
expect marked(after_stack, with_number({ rows: 3 })) == []

## Syncs what's remembered with a bag that may have squares greyed out.
sync_greyed : Bag.Remembered, { seen : Squares.Seen, read : Try(Item, [NothingRead]) } -> Bag.Synced
sync_greyed = |before, { seen, read }|
	Bag.sync(
		before,
		{
			seen: Squares.without_greyed_out(seen, before.checked),
			covered: no_tooltips,
			moment: in_field,
			read,
		},
	)

offered : Squares.Seen
offered = greyed({ place: first_gem, has_cursor: False })

## The full bag with one square greyed out, as it is while disenchanting.
greyed : { place : Squares.Place, has_cursor : Bool } -> Squares.Seen
greyed = |{ place, has_cursor }| {
	is_inside = |index| square_of(index) == { column: place.column, row: place.row }
	squares = full_bag.squares.map_with_index(
		|color, index| {
			grey = Color.brightness(color) // 3
			if (is_inside(index)) grey * 0x10101 + 0x1a else color
		},
	)
	is_cursor_at = |{ column, row }| has_cursor and column == place.column and row == place.row
	is_beside = |index| is_cursor_at({ column: index // 20 // 2, row: index % 20 // 4 })
	edges = full_bag.edges.map_with_index(|color, index| if (is_beside(index)) 0xebd37f else color)
	{ squares, edges, stacks: [] }
}

# What's greyed out for disenchanting hasn't left, doesn't need checking, and isn't remembered the
# way it looks now.
expect {
	{ in_sight, .. } = sync_greyed(after_gems, { seen: offered, read: Err(NothingRead) })
	in_sight.map(|entry| entry.item.name) == ["belt", "second gem"]
}
expect {
	read_there = sync_greyed(
		after_gems,
		{ seen: greyed({ place: first_gem, has_cursor: True }), read: Ok(test_item("first gem")) },
	)
	looked = sync_greyed(after_gems, { seen: offered, read: Err(NothingRead) })
	all = ["belt", "first gem", "second gem"]
	[looked.remembered, read_there.remembered].all(|remembered| marked(remembered, full_bag) == all)
}
expect {
	only_greyed = {
		..offered,
		squares: offered.squares.map_with_index(
			|color, index| if (square_of(index) == { column: 0, row: 0 }) color else 0x050505,
		),
	}
	sync_greyed(Bag.nothing, { seen: only_greyed, read: Err(NothingRead) }).unchecked == []
}

## What's remembered once an item with this name was read from this picture of it.
read_in : Squares.Picture, { remembered : Bag.Remembered, name : Str } -> Bag.Remembered
read_in = |picture, { remembered, name }| {
	synced = Bag.sync(
		remembered,
		{
			seen: bag_with(picture),
			covered: no_tooltips,
			moment: in_field,
			read: Ok(test_item(name)),
		},
	)
	synced.remembered
}

## The full bag with nothing in it but an item drawn from this picture, which is pointed at.
bag_with : Squares.Picture -> Squares.Seen
bag_with = |picture| {
	is_inside = |index| index // 96 < 16 and index % 96 >= 24 and index % 96 < 40
	is_beside = |index| (index // 20 == 6 or index // 20 == 9) and index % 20 < 8
	drawn = |index| picture.get(index // 96 * 16 + index % 96 - 24) ?? 0
	{
		squares: full_bag.squares.map_with_index(
			|_, index| if (is_inside(index)) drawn(index) else 0x050505,
		),
		edges: full_bag.edges.map_with_index(
			|_, index| if (is_beside(index)) 0xebd37f else 0x050505,
		),
		stacks: [],
	}
}

# The game makes the background of an item red when it can't be worn, and blue when it can. An item
# that was read before that changed has to be read again, whichever way it went.
expect {
	{ unusable, usable } = Fixture.boots
	look_again = |before, after| {
		{ in_sight, still_there, unchecked, .. } = Bag.sync(
			read_in(before, { remembered: Bag.nothing, name: "boots" }),
			{
				seen: bag_with(after),
				covered: no_tooltips,
				moment: in_field,
				read: Err(NothingRead),
			},
		)
		(in_sight.len(), still_there.len(), !unchecked.is_empty())
	}
	[
		look_again(unusable, unusable),
		look_again(unusable, usable),
		look_again(usable, unusable),
	] == [(1, 1, False), (0, 0, True), (0, 0, True)]
}
expect {
	{ usable, .. } = Fixture.boots
	place = { column: 3, row: 0, columns: 2, rows: 2 }
	Squares.pointed_at(bag_with(usable)) == Ok(place)
}
expect {
	{ unusable, usable } = Fixture.boots
	read_twice = read_in(
		usable,
		{ remembered: read_in(unusable, { remembered: Bag.nothing, name: "unmet" }), name: "met" },
	)
	read_twice.checked.map(|{ item, .. }| item.name) == ["met"]
}

## The names of what's carried over in the full bag at one moment, and of the rest that's known,
## after everything was checked at another.
known_later : Bag.Moment, Bag.Moment -> { carried_over : List(Str), others : List(Str) }
known_later = |moment, later| {
	before = { ..after_gems, gold: moment.gold, trip: moment.trip }
	{ in_sight, .. } = look_later(before, { seen: full_bag, covered: no_tooltips, moment: later })
	names = |entries| entries.map(|entry| entry.item.name)
	{
		carried_over: names(in_sight.keep_if(|entry| entry.is_carried_over)),
		others: names(in_sight.drop_if(|entry| entry.is_carried_over)),
	}
}

## What's known after looking at the bag at some moment, with nothing read.
look_later :
	Bag.Remembered,
	{
		seen : Squares.Seen,
		covered : { areas : List(Overlay.ScreenArea), panel_side : Try(U32, [UnknownShape]) },
		moment : Bag.Moment,
	} -> Bag.Synced
look_later = |before, { seen, covered, moment }|
	Bag.sync(before, { seen, covered, moment, read: Err(NothingRead) })

# They outlast finding and selling things. After buying, or going out again even if the gold is the
# same, they could be others that look the same, so they're carried over. Without knowing the trip,
# any change in gold could mean another one.
expect {
	on_trip = { gold: Ok(523), trip: Ok("first") }
	all = ["belt", "first gem", "second gem"]
	sure = { carried_over: [], others: all }
	unsure = { carried_over: all, others: [] }
	[
		known_later(on_trip, { ..on_trip, gold: Ok(1030) }),
		known_later(on_trip, { ..on_trip, gold: Ok(99) }),
		known_later(on_trip, { ..on_trip, trip: Ok("second") }),
		known_later(on_trip, { gold: Ok(1030), trip: Ok("second") }),
		known_later(on_trip, { ..on_trip, trip: Err(Untold) }),
		known_later(in_field, { ..in_field, gold: Ok(1030) }),
		known_later(in_field, in_field),
	] == [sure, unsure, unsure, unsure, unsure, unsure, sure]
}

next_trip : Bag.Moment
next_trip = { gold: Ok(523), trip: Ok("next") }

# What's carried over stays that way for the rest of the trip, until it's read again.
expect {
	look_on_trip = |remembered|
		look_later(remembered, { seen: full_bag, covered: no_tooltips, moment: next_trip })
	carried_over = |{ checked, .. }|
		checked.keep_if(|entry| entry.is_carried_over).map(|entry| entry.item.name)
	first_look = look_on_trip(after_gems).remembered
	second_look = look_on_trip(first_look).remembered
	read_again = read_each(
		{ ..second_look, trip: Err(Untold) },
		[{ name: "first gem", place: first_gem }],
	)
	[first_look, second_look, read_again].map(carried_over) == [
		["belt", "first gem", "second gem"],
		["belt", "first gem", "second gem"],
		["belt", "second gem"],
	]
}

# What looks different at the first look of a trip is forgotten. It hasn't left just now, so
# it isn't what was put on.
expect {
	{ remembered, gone, .. } = look_later(
		after_gems,
		{ seen: other_in_first, covered: no_tooltips, moment: next_trip },
	)
	(names_of(remembered.checked), names_of(remembered.aside), gone.len()) == (
		["belt", "second gem"],
		[],
		0,
	)
}

names_of : List(Bag.Checked) -> List(Str)
names_of = |entries| entries.map(|entry| entry.item.name)

## The first look of a trip, with a tooltip over the first gem.
under_tooltip : Bag.Synced
under_tooltip = look_later(
	after_gems,
	{ seen: other_in_first, covered: over_first, moment: next_trip },
)

over_first : { areas : List(Overlay.ScreenArea), panel_side : Try(U32, [UnknownShape]) }
over_first = {
	areas: [{ left: 3070, top: 1956, right: 3230, bottom: 2116 }],
	panel_side: Ok(5120),
}

## The full bag with something else in the first gem's square.
other_in_first : Squares.Seen
other_in_first = copied(full_bag, { from: { ..first_gem, column: 1 }, to: first_gem })

# What's under a tooltip then is set aside, and counts for nothing until it can be seen.
expect {
	{ remembered, still_there, gone, .. } = under_tooltip
	names_of(remembered.checked) == ["belt", "second gem"]
		and names_of(remembered.aside) == ["first gem"]
		and names_of(still_there) == ["belt", "second gem"]
		and gone.is_empty()
}

# Once it can be seen, it's carried over if it looks the same, and forgotten if it doesn't. Until
# then it stays aside, on another trip too.
expect {
	look = |{ seen, covered, moment }| {
		{ remembered, gone, .. } = look_later(under_tooltip.remembered, { seen, covered, moment })
		carried_over = remembered.checked.keep_if(|entry| entry.is_carried_over)
		(names_of(carried_over), names_of(remembered.aside), gone.len())
	}
	later_trip = { ..next_trip, trip: Ok("later") }
	[
		look({ seen: full_bag, covered: no_tooltips, moment: next_trip }),
		look({ seen: full_bag, covered: no_tooltips, moment: later_trip }),
		look({ seen: other_in_first, covered: no_tooltips, moment: next_trip }),
		look({ seen: other_in_first, covered: over_first, moment: next_trip }),
		look({ seen: other_in_first, covered: over_first, moment: later_trip }),
	] == [
		(["belt", "second gem", "first gem"], [], 0),
		(["belt", "second gem", "first gem"], [], 0),
		(["belt", "second gem"], [], 0),
		(["belt", "second gem"], ["first gem"], 0),
		(["belt", "second gem"], ["first gem"], 0),
	]
}

# Whatever is read in its place took it.
expect {
	{ remembered, .. } = Bag.sync(
		under_tooltip.remembered,
		{
			seen: { ..other_in_first, edges: first_pointed_at },
			covered: over_first,
			moment: next_trip,
			read: Ok(test_item("other")),
		},
	)
	(names_of(remembered.checked), remembered.aside) == (["belt", "second gem", "other"], [])
}

## The edges of the full bag's squares while the first one is pointed at.
first_pointed_at : List(U32)
first_pointed_at = full_bag.edges.map_with_index(
	|color, index| if (index // 20 < 2 and index % 20 < 4) 0xebd37f else color,
)

# An ordinary trip: check some items, find more gold, go home, and sell them one by one.
expect {
	entering = |code|
		"2026/12/15 21:06:10 ${code} 2caa05ff [DEBUG Client 18028]"
			.concat(" Generating level 4 area \"${code}\" with seed 1")
	trip_after = |codes| Trip.current(codes.map(entering))
	without = |sold| {
		is_sold = |index| {
			{ column, row } = square_of(index)
			square = { column, row, columns: 1, rows: 1 }
			sold.any(|place| Squares.overlap(place, square))
		}
		{
			..full_bag,
			squares: full_bag.squares.map_with_index(
				|color, index| if (is_sold(index)) 0x050505 else color,
			),
		}
	}
	other_place = { ..first_gem, column: 1 }
	checked = {
		..read_each(after_gems, [{ name: "other", place: other_place }]),
		trip: trip_after(["G9_town", "G9_4"]),
	}
	presses = [
		{ codes: ["G9_town", "G9_4"], gold: Ok(2000), sold: [] },
		{ codes: ["G9_town", "G9_4", "G9_5", "G9_town"], gold: Ok(2600), sold: [] },
		{ codes: ["G9_town", "G9_4", "G9_5", "G9_town"], gold: Ok(2700), sold: [belt_place] },
		{
			codes: ["G9_town", "G9_4", "G9_5", "G9_town"],
			gold: Ok(2900),
			sold: [belt_place, other_place],
		},
		{
			codes: ["G9_town", "G9_4", "G9_5", "G9_town", "G9_5"],
			gold: Ok(2900),
			sold: [belt_place, other_place],
		},
	]
	var $remembered = checked
	var $marked = []
	for { codes, gold, sold } in presses {
		synced = Bag.sync(
			$remembered,
			{
				seen: without(sold),
				covered: no_tooltips,
				moment: { gold, trip: trip_after(codes) },
				read: Err(NothingRead),
			},
		)
		$remembered = synced.remembered
		$marked = $marked.append(synced.in_sight.map(|entry| entry.item.name))
	}
	all = ["belt", "first gem", "second gem", "other"]
	gems = ["first gem", "second gem"]
	$marked == [all, all, all.drop_first(1), gems, gems]
		and $remembered.checked.all(|entry| entry.is_carried_over)
}

# A hint such as "Compare" hangs over the top right of the item that's being read.
expect {
	covered = belt_bag.squares.map_with_index(
		|color, index| {
			is_under_hint = index // 96 >= 24 and index // 96 < 29 and index % 96 >= 12
			if (is_under_hint) 0x050505 else color
		},
	)
	read = Bag.sync(
		Bag.nothing,
		{
			seen: { ..belt_bag, squares: covered },
			covered: no_tooltips,
			moment: in_field,
			read: Ok(test_item("belt")),
		},
	)
	marked(read.remembered, full_bag) == ["belt"]
}
