import Bag
import Item
import Kind
import Reach
import Squares
import Verdict
import "screens/boots_in_bag.json" as boots_in_bag_text : Str

## Remembers what each kind of item looks like in the bag, so that one can be told from another without
## pointing at it.
Likeness := [].{

	## The picture is without the background.
	Known : { class : Str, is_unique : Bool, columns : U64, rows : U64, picture : Squares.Picture }

	## Adds an item that was just read. One that looks the same takes the place of the one before it, so
	## there's only one of each. Stacks are told by the number on them.
	remember : List(Known), Bag.Checked -> List(Known)
	remember = |known, { item, place: { columns, rows, .. }, picture: in_color, .. }| {
		picture = Squares.without_background(in_color)
		is_unique = item.rarity == "Unique"
		is_same = |other| other.class == item.class and other.is_unique == is_unique and looks_like(other, picture)
		if item.rarity == "Currency" {
			known
		} else {
			known.drop_if(is_same).append({ class: item.class, is_unique, columns, rows, picture }).take_last(most_known)
		}
	}

	## Where the unchecked items are that look like a kind of gear this build never uses, and like nothing
	## else that was read. One that's partly covered isn't among them.
	not_for_build : List(Known), { squares : Squares.Picture, unchecked : List(Squares.Place) }, Verdict.Profile -> List(Squares.Place)
	not_for_build = |known, { squares, unchecked }, profile| {
		is_unused = |{ class, is_unique, .. }| !(is_unique) and Kind.is_gear(class) and !(profile.slots.any(|slot| slot.class == class))
		is_unchecked = |place| unchecked.count_if(|square| Squares.overlap(square, place)) == place.columns * place.rows
		sizes = known.keep_if(is_unused).fold([], |found, { columns, rows, .. }| if (found.contains({ columns, rows })) found else found.append({ columns, rows }))
		sizes.join_map(Squares.places_like).keep_if(is_unchecked).keep_if(
			|place| {
				picture = Squares.without_background(Squares.picture_of(squares, place))
				alike = known.keep_if(|other| looks_like(other, picture))
				!(alike.is_empty()) and alike.all(is_unused)
			},
		)
	}
}

## Two items of the same base are at most 2 apart, wherever they are in the bag, and any two others are
## over 6 apart in at least a fifth of the picture. A socket doesn't make it another base.
looks_like : Likeness.Known, Squares.Picture -> Bool
looks_like = |{ columns, rows, picture, .. }, other| Squares.matches(Squares.without_socket(picture, { columns, rows }), other, 6)

## Each takes up about half a kilobyte.
most_known : U64
most_known = 200

## The same boots on a red background and a blue one, as the colours of two by two squares.
boots : { unusable : Squares.Picture, usable : Squares.Picture }
boots = {
	parsed : Try({ unusable : Squares.Picture, usable : Squares.Picture }, [InvalidJson(Str)])
	parsed = Json.parse(boots_in_bag_text)
	parsed.ok_or({ unusable: [], usable: [] })
}

first_place = { column: 3, row: 0, columns: 2, rows: 2 }

other_place = { column: 8, row: 2, columns: 2, rows: 2 }

## The squares of a bag with only these colours in it.
bag_with : Squares.Picture, Squares.Place -> Squares.Picture
bag_with = |colors, { column, row, .. }|
	List.repeat(0x050505, 96 * 40).map_with_index(
		|empty, index| {
			across = index % 96
			down = index // 96
			is_inside = across >= column * 8 and across < column * 8 + 16 and down >= row * 8 and down < row * 8 + 16
			if (is_inside) colors.get((down - row * 8) * 16 + across - column * 8).ok_or(empty) else empty
		},
	)

## What's known after reading the red boots as some item.
after_reading : List(Likeness.Known), Str -> List(Likeness.Known)
after_reading = |known, text|
	match Item.parse(text) {
		Ok(item) => Likeness.remember(known, { item, place: first_place, picture: Squares.picture_of(bag_with(boots.unusable, first_place), first_place), lookalikes: 1 })
		Err(NotAnItem) => known
	}

plain_buckler = "Item Class: Bucklers\nRarity: Normal\nLeather Buckler"

wands_and_boots : Verdict.Profile
wands_and_boots = {
	slots: ["Wands", "Boots"].map(|class| { class, needs_energy_shield: False }),
	granted_skills: [],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [],
	skills: [],
	plan: Reach.no_plan,
	play: { sources: [], stages: [] },
}

## Which of them aren't for the build, when each of their squares is unchecked.
found_in : Squares.Picture, List(Likeness.Known) -> List(Squares.Place)
found_in = |squares, known| Likeness.not_for_build(known, { squares, unchecked: Squares.all_squares }, wands_and_boots)

# One that's read on a red background is known on a blue one, and elsewhere in the bag.
expect found_in(bag_with(boots.usable, other_place), after_reading([], plain_buckler)) == [other_place]
expect found_in(bag_with(boots.usable, other_place), []) == []

# Gear that the build uses always has to be pointed at, and so does what isn't gear.
expect ["Boots", "Quest Items", "Jewels"].all(|class| found_in(bag_with(boots.usable, other_place), after_reading([], "Item Class: ${class}\nRarity: Normal\nThing")) == [])

# If something that matters was seen to look the same, there's no telling which it is.
expect ["Item Class: Boots\nRarity: Normal\nThing", "Item Class: Bucklers\nRarity: Unique\nThing\nLeather Buckler"].all(|text| found_in(bag_with(boots.usable, other_place), after_reading(after_reading([], plain_buckler), text)) == [])

# Another item, or the game at another brightness, is just unknown.
expect {
	brighter = boots.usable.map(|color| color + 0x080808)
	with_mark = boots.usable.map_with_index(|color, index| if (index // 16 >= 10 and index // 16 < 12 and index % 16 >= 6 and index % 16 < 10) 0xc8c8c8 else color)
	[brighter, with_mark].all(|colors| found_in(bag_with(colors, other_place), after_reading([], plain_buckler)) == [])
}

# One with a socket is still of the same base, whichever of the two was read.
expect {
	with_socket = boots.usable.map_with_index(|color, index| if (index // 16 >= 5 and index // 16 < 11 and index % 16 >= 5 and index % 16 < 11) 0x090707 else color)
	found_in(bag_with(with_socket, other_place), after_reading([], plain_buckler)) == [other_place]
}

# A checked square, or one that a tooltip could be over, isn't part of an unchecked item.
expect {
	unchecked = Squares.all_squares.drop_if(|square| square == { column: 8, row: 2, columns: 1, rows: 1 })
	Likeness.not_for_build(after_reading([], plain_buckler), { squares: bag_with(boots.usable, other_place), unchecked }, wands_and_boots) == []
}

# Belts and rings have no room for a socket, so all of them counts.
expect [{ columns: 2, rows: 1 }, { columns: 1, rows: 1 }].all(
	|{ columns, rows }| {
		read_again = |known| Item.parse("Item Class: Belts\nRarity: Normal\nRawhide Belt").map_ok(|item| Likeness.remember(known, { item, place: { column: 0, row: 0, columns, rows }, picture: List.repeat(0x101010, (columns * 8 - 4) * (rows * 8 - 3)), lookalikes: 1 })).ok_or(known)
		read_again(read_again([])).len() == 1
	},
)

# Reading another one like it adds nothing, and a stack isn't remembered.
expect after_reading(after_reading([], plain_buckler), "Item Class: Bucklers\nRarity: Magic\nLeather Buckler of Skill").len() == 1
expect after_reading([], "Item Class: Stackable Currency\nRarity: Currency\nRegal Orb") == []

# The ones that were read last are kept.
expect {
	others = List.repeat({ class: "Bows", is_unique: False, columns: 2, rows: 4, picture: [] }, 300)
	known = after_reading(others, plain_buckler)
	known.len() == most_known and known.last().map_ok(|{ class, .. }| class) == Ok("Bucklers")
}
