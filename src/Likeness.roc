import Bag
import Fixture
import Item
import Kind
import Reach
import Resisted
import Squares
import Verdict

## Remembers what each kind of item looks like in the bag, so that one can be told from another
## without pointing at it.
Likeness :: [].{

	## The picture is without the background.
	Known : {
		class : Kind.Class,
		is_unique : Bool,
		columns : U64,
		rows : U64,
		picture : Squares.Picture,
	}

	## Adds an item that was just read. One that looks the same takes the place of the one before
	## it, so there's only one of each. Stacks are told by the number on them.
	remember : List(Known), Bag.Checked -> List(Known)
	remember = |known, { item, place: { columns, rows, .. }, picture: in_color, .. }| {
		picture = Squares.without_background(in_color)
		is_unique = item.rarity == Unique
		is_same = |other|
			other.class == item.class and other.is_unique == is_unique and looks_like(
				other,
				picture,
			)
		if item.rarity == Currency {
			known
		} else {
			known.drop_if(is_same)
				.append({ class: item.class, is_unique, columns, rows, picture })
				.take_last(most_known)
		}
	}

	## Where the unchecked items are that look like a kind of gear this build never uses, and like
	## nothing else that was read. One that's partly covered isn't among them. The squares can be
	## those of the bag, or of a seller's window or a stash tab.
	not_for_build :
		List(Known),
		{
			squares : Squares.Picture,
			unchecked : List(Squares.Place),
			profile : Verdict.Profile,
		} -> List(Squares.Place)
	not_for_build = |known, { squares, unchecked, profile }| {
		used = profile.slots.concat(profile.later_slots.map(|{ slot, .. }| slot))
		is_unused = |{ class, is_unique, .. }|
			!is_unique and Kind.is_gear(class) and !used.any(|slot| slot.class == class)
		is_unchecked = |place| {
			overlapping = unchecked.count_if(|square| Squares.overlap(square, place))
			overlapping == place.columns * place.rows
		}
		add_size = |found, { columns, rows, .. }|
			if (found.contains({ columns, rows })) found else found.append({ columns, rows })
		sizes = known.keep_if(is_unused).fold([], add_size)
		places_of = |{ columns, rows }|
			unchecked.map(|{ column, row, .. }| { column, row, columns, rows })
		is_like_unused = |place| {
			picture = Squares.without_background(Squares.picture_of(squares, place))
			alike = known.keep_if(|other| looks_like(other, picture))
			!alike.is_empty() and alike.all(is_unused)
		}
		sizes.join_map(places_of).keep_if(is_unchecked).keep_if(is_like_unused)
	}
}

## Each takes up about half a kilobyte.
most_known : U64
most_known = 200

## Two items of the same base are at most 2 apart, wherever they are in the bag, and any two others
## are over 6 apart in at least a fifth of the picture. A socket doesn't make it another base.
looks_like : Likeness.Known, Squares.Picture -> Bool
looks_like = |{ columns, rows, picture, .. }, other|
	Squares.matches(Squares.without_socket(picture, { columns, rows }), other, { tolerance: 6 })

## Which items aren't for the build, when each of their squares is unchecked.
found_in : Squares.Picture, List(Likeness.Known) -> List(Squares.Place)
found_in = |squares, known|
	Likeness.not_for_build(
		known,
		{ squares, unchecked: Squares.all_squares, profile: wands_and_boots },
	)

wands_and_boots : Verdict.Profile
wands_and_boots = {
	slots: [Wands, Boots].map(|class| { class, needs_energy_shield: False }),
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

other_place : Squares.Place
other_place = { column: 8, row: 2, columns: 2, rows: 2 }

## What's known after reading the red boots as some item.
after_reading : List(Likeness.Known), Str -> List(Likeness.Known)
after_reading = |known, text|
	match Item.parse(text) {
		Ok(item) => Likeness.remember(
			known,
			{
				item,
				place: first_place,
				picture: Squares.picture_of(
					bag_with(Fixture.boots.unusable, first_place),
					first_place,
				),
				is_carried_over: False,
			},
		)
		Err(NotAnItem) => known
	}

first_place : Squares.Place
first_place = { column: 3, row: 0, columns: 2, rows: 2 }

## The squares of a bag with only these colours in it.
bag_with : Squares.Picture, Squares.Place -> Squares.Picture
bag_with = |colors, { column, row, .. }|
	List.repeat(0x050505, 96 * 40).map_with_index(
		|empty, index| {
			across = index % 96
			down = index // 96
			is_across = across >= column * 8 and across < column * 8 + 16
			is_down = down >= row * 8 and down < row * 8 + 16
			if is_across and is_down {
				colors.get((down - row * 8) * 16 + across - column * 8) ?? empty
			} else {
				empty
			}
		},
	)

plain_buckler : Str
plain_buckler = "Item Class: Bucklers\nRarity: Normal\nLeather Buckler"

# One that's read on a red background is known on a blue one, and elsewhere in the bag.
expect found_in(
	bag_with(Fixture.boots.usable, other_place),
	after_reading([], plain_buckler),
) == [other_place]
expect found_in(bag_with(Fixture.boots.usable, other_place), []) == []

# A seller's window or a stash tab has more rows than the bag, and gear is found in all of them.
expect {
	taller = List.repeat(0x050505, 96 * 48).concat(bag_with(Fixture.boots.usable, other_place))
	lower = Squares.all_squares.map(|square| { ..square, row: square.row + 6 })
	Likeness.not_for_build(
		after_reading([], plain_buckler),
		{ squares: taller, unchecked: lower, profile: wands_and_boots },
	) == [{ ..other_place, row: 8 }]
}

# Gear that the build uses always has to be pointed at, and so does what isn't gear.
expect {
	is_not_found = |class| {
		known = after_reading([], "Item Class: ${class}\nRarity: Normal\nThing")
		found_in(bag_with(Fixture.boots.usable, other_place), known) == []
	}
	["Boots", "Quest Items", "Jewels"].all(is_not_found)
}

# If something that matters was seen to look the same, there's no telling which it is.
expect {
	is_not_found = |text| {
		known = after_reading(after_reading([], plain_buckler), text)
		found_in(bag_with(Fixture.boots.usable, other_place), known) == []
	}
	plain_boots = "Item Class: Boots\nRarity: Normal\nThing"
	unique_buckler = "Item Class: Bucklers\nRarity: Unique\nThing\nLeather Buckler"
	[plain_boots, unique_buckler].all(is_not_found)
}

# Another item, or the game at another brightness, is just unknown.
expect {
	brighter = Fixture.boots.usable.map(|color| color + 0x080808)
	is_mark = |index| index // 16 >= 10 and index // 16 < 12 and index % 16 >= 6 and index % 16 < 10
	with_mark = Fixture.boots.usable.map_with_index(
		|color, index| if (is_mark(index)) 0xc8c8c8 else color,
	)
	known = after_reading([], plain_buckler)
	[brighter, with_mark].all(|colors| found_in(bag_with(colors, other_place), known) == [])
}

# One with a socket is still of the same base, whichever of the two was read.
expect {
	is_socket = |index|
		index // 16 >= 5 and index // 16 < 11 and index % 16 >= 5 and index % 16 < 11
	with_socket = Fixture.boots.usable.map_with_index(
		|color, index| if (is_socket(index)) 0x090707 else color,
	)
	known = after_reading([], plain_buckler)
	found_in(bag_with(with_socket, other_place), known) == [other_place]
}

# A checked square, or one that a tooltip could be over, isn't part of an unchecked item.
expect {
	unchecked = Squares.all_squares.drop_if(
		|square| square == { column: 8, row: 2, columns: 1, rows: 1 },
	)
	squares = bag_with(Fixture.boots.usable, other_place)
	known = after_reading([], plain_buckler)
	Likeness.not_for_build(known, { squares, unchecked, profile: wands_and_boots }) == []
}

# Belts and rings have no room for a socket, so all of them counts.
expect [{ columns: 2, rows: 1 }, { columns: 1, rows: 1 }].all(
	|{ columns, rows }| {
		read_again = |known|
			Likeness.remember(
				known,
				{
					item: Fixture.item("Item Class: Belts\nRarity: Normal\nRawhide Belt"),
					place: { column: 0, row: 0, columns, rows },
					picture: List.repeat(0x101010, (columns * 8 - 4) * (rows * 8 - 3)),
					is_carried_over: False,
				},
			)
		read_again(read_again([])).len() == 1
	},
)

# Reading another one like it adds nothing, and a stack isn't remembered.
expect {
	magic_buckler = "Item Class: Bucklers\nRarity: Magic\nLeather Buckler of Skill"
	after_reading(after_reading([], plain_buckler), magic_buckler).len() == 1
}
expect after_reading([], "Item Class: Stackable Currency\nRarity: Currency\nRegal Orb") == []

# The ones that were read last are kept.
expect {
	others = List.repeat({ class: Bows, is_unique: False, columns: 2, rows: 4, picture: [] }, 300)
	known = after_reading(others, plain_buckler)
	known.len() == most_known
}
expect {
	others = List.repeat({ class: Bows, is_unique: False, columns: 2, rows: 4, picture: [] }, 300)
	known = after_reading(others, plain_buckler)
	known.last().map_ok(|{ class, .. }| class) == Ok(Bucklers)
}

# Gear the build only wears from a later level can be worth keeping, so it has to be pointed at.
expect {
	slot = { class: Bucklers, needs_energy_shield: False }
	Likeness.not_for_build(
		after_reading([], plain_buckler),
		{
			squares: bag_with(Fixture.boots.usable, other_place),
			unchecked: Squares.all_squares,
			profile: { ..wands_and_boots, later_slots: [{ slot, needs: [Level(31)] }] },
		},
	) == []
}
