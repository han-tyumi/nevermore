import pf.Overlay

import Age
import Color
import Digits
import Fixture
import Item
import Kind
import Verdict
import Window
import Worn

## Keeps the remembered gear in step with the gear slots on screen.
Gear :: [].{

	## Average colours from a grid over a slot. The same item always gives the same ones.
	Picture : List(U32)

	## What a gear slot looked like.
	SlotPicture : { slot : Kind.Slot, picture : Picture }

	## The slot that a worn ring is in.
	RingPlace : { slot : Kind.Slot, ring : Item }

	## The worn items, what each slot looked like when its item was read, and which slot each ring
	## is in, as far as that's known.
	Remembered : {
		worn : List(Item),
		pictures : List(SlotPicture),
		rings : List(RingPlace),
	}

	## Brings the remembered gear up to date with the worn item that was just read, if any, or the
	## one that was put on without reading it there, and the slots that can be seen. A tooltip may
	## be darkening part of the ones near it. Returns the slots that need to be pointed at.
	sync :
		Remembered,
		{
			read : [NothingRead, PointedAt(Item), PutOn(Item)],
			seen : List(SlotPicture),
			near_tooltip : List(Kind.Slot),
			profile : Verdict.Profile,
		} -> {
			remembered : Remembered,
			unsure_of : List(Kind.Slot),
		}
	sync = |before, { read, seen, near_tooltip, profile }| {
		after_reading = match read {
			NothingRead => before
			PointedAt(item) => remember(
				before,
				{ item, is_pointed_at: True, seen, near_tooltip, profile },
			)
			PutOn(item) => remember(
				before,
				{ item, is_pointed_at: False, seen, near_tooltip, profile },
			)
		}

		# The off hand shows nothing that can be pointed at while a weapon takes both hands.
		is_taken_up = |slot|
			after_reading.worn.any(
				|{ class, .. }| Kind.takes_up(class).contains(slot)
					and !Kind.slots_for(class).contains(slot),
			)
		filled = Gear.without_empty(seen).drop_if(|entry| is_taken_up(entry.slot))
		empty = seen.keep_if(|entry| is_empty(entry.picture))

		is_emptied = |slot| empty.any(|entry| entry.slot == slot)
		taken_off = after_reading.rings.keep_if(|place| is_emptied(place.slot))
		still_on = after_reading.worn.drop_if(|item| taken_off.any(|{ ring, .. }| ring == item))

		# With more items than slots left for them, something came off. When one of two rings is
		# gone and it isn't known which slot each was in, both are forgotten.
		came_off = |class| {
			possible = Kind.slots_for(class)
			left = possible.drop_if(is_emptied)
			worn_of_class = still_on.count_if(|item| item.class == class)
			!possible.is_empty() and worn_of_class > left.len()
		}
		missing = still_on.map(|item| item.class).keep_if(came_off)
		worn = still_on.drop_if(|item| missing.contains(item.class))
		is_in_missing_slot = |known| missing.any(|class| Kind.slots_for(class).contains(known.slot))
		is_gone = |known|
			is_emptied(known.slot) or is_in_missing_slot(known) or is_taken_up(known.slot)
		kept = after_reading.pictures.drop_if(is_gone)

		# A slot seen for the first time is taken to hold the item remembered for it.
		add_first_seen = |known, entry| {
			is_first_seen = !known.any(|other| other.slot == entry.slot)
			if is_first_seen and has_spare_item(entry.slot, { worn, pictures: known }) {
				known.append(entry)
			} else {
				known
			}
		}
		pictures = filled.fold(kept, add_first_seen)
		is_settled = |entry| is_as_before(entry, { pictures, near_tooltip })
		{
			remembered: {
				worn,
				pictures,
				rings: Gear.rings_in(after_reading.rings, worn),
			},
			unsure_of: filled.drop_if(is_settled).map(|entry| entry.slot),
		}
	}

	## Where the rings are, once these items are worn. With two of them on, knowing where one is
	## tells where the other is.
	rings_in : List(RingPlace), List(Item) -> List(RingPlace)
	rings_in = |places, worn| {
		rings = worn.keep_if(|item| item.class == Rings)
		placed = places.keep_if(|{ ring, .. }| rings.contains(ring))
		is_placed = |ring| placed.any(|place| place.ring == ring)
		match (placed, rings.drop_if(is_placed)) {
			([{ slot, .. }], [ring]) => placed.append({ slot: beside_ring(slot), ring })
			_ => placed
		}
	}

	## How old the last look at all of the gear is. New gear comes about every level.
	age : Try(Age.Moment, [NeverRead]), Age.Moment -> Age.Known
	age = |seen_at, now| Age.of(seen_at, { now, levels_it_lasts: 2 })

	## Leaves out the slots that look empty, for when a tooltip might be darkening them.
	without_empty : List(SlotPicture) -> List(SlotPicture)
	without_empty = |seen| seen.drop_if(|entry| is_empty(entry.picture))

	## The slots these tooltips could reach. How far one goes past its text can't be told, but it's
	## never more than this from where it seems to end.
	slots_near : List(Overlay.ScreenArea), U32 -> List(Kind.Slot)
	slots_near = |tooltips, panel_side| {
		reached = tooltips.map(|area| widen(area, { across: 220, down: 0 }))
		is_reached = |slot| {
			area = from_side(slot.area, panel_side)
			reached.any(|tooltip| overlaps(area, tooltip))
		}
		slots.keep_if(is_reached).map(|slot| slot.name)
	}

	## How many cells of colour are read from a slot, across and down.
	grid : { columns : U32, rows : U32 }
	grid = { columns: 6, rows: 6 }

	## The slots that can be seen when some areas are covered. Like text, they're measured on a
	## picture 3200 pixels tall.
	visible_slots :
		U32,
		List(Overlay.ScreenArea) -> List(
			{
				slot : Kind.Slot,
				area : Overlay.ScreenArea,
				frame : Overlay.ScreenArea,
			},
		)
	visible_slots = |panel_side, covered| {
		slots
			.map(
				|slot| {
					area = from_side(slot.area, panel_side)
					{ slot: slot.name, area, frame: widen(area, slot.margin) }
				},
			)
			.drop_if(|{ area, .. }| covered.any(|cover| overlaps(area, cover)))
	}

	## Where to read the gold again when it was missed. It's always there in the inventory, and
	## beside a window for selling, disenchanting or stashing.
	missed_gold :
		List({ text : Str, left : U32, top : U32, .. }),
		Try(U32, [UnknownShape]) -> Try(
			Overlay.ScreenArea,
			[NotMissed],
		)
	missed_gold = |lines, panel| {
		panel_side = panel ? |_| NotMissed
		is_inventory = lines.any(|line| line.text == "INVENTORY")
		is_open = Window.purpose(lines).is_ok() or Window.is_stash(lines) or is_inventory
		if is_open and Gear.gold(lines, panel_side).is_err() {
			Ok({ left: panel_side - 1250, top: 2800, right: panel_side - 900, bottom: 2900 })
		} else {
			Err(NotMissed)
		}
	}

	## The gold shown under the bag, unless it isn't showing.
	gold : List({ text : Str, left : U32, top : U32, .. }), U32 -> Try(U64, [Unclear])
	gold = |lines, panel_side|
		lines.keep_oks(|line| gold_in(line, panel_side)).first().map_err(|_| Unclear)

	## Whether the gear panel is open, going by the gold under the bag. Inspecting an item and the
	## crafting menu both change how the gear looks, and skill tooltips cover it. Gear that's
	## pointed at beside the skills comes with a button to put it on or take it off. The game's
	## explanations can dim everything behind them, and the gold along with it.
	is_shown : List({ text : Str, left : U32, top : U32, color : U32, .. }), U32 -> Bool
	is_shown = |lines, panel_side| {
		is_gear_button = |{ text, .. }|
			text.ends_with("Equip") or text.ends_with("Unequip") or text.starts_with("EQUIPPED")
		is_on_gear = lines.any(is_gear_button)
		is_skills_title = |line|
			!is_on_gear and line.top < 400 and line.text.caseless_ascii_equals("Skills")
		is_other_title = |{ text, .. }|
			text.starts_with("INSPECT MODE") or text.starts_with("CRAFTING TARGET")
		is_other_view = |line| is_other_title(line) or is_skills_title(line)
		is_lit_gold = |line|
			gold_in(line, panel_side).is_ok() and Color.brightness(line.color) > 170
		lines.any(is_lit_gold) and !lines.any(is_other_view)
	}
}

## Puts on the item that was read, and works out which slot it's in.
remember :
	Gear.Remembered,
	{
		item : Item,
		is_pointed_at : Bool,
		seen : List(Gear.SlotPicture),
		near_tooltip : List(Kind.Slot),
		profile : Verdict.Profile,
	} -> Gear.Remembered
remember = |before, { item, is_pointed_at, seen, near_tooltip, profile }| {
	{ pictures: pictures_before, .. } = before
	is_known = Worn.holds(before.worn, { item, profile })
	possible = Kind.slots_for(item.class)
	is_settled = |entry| is_as_before(entry, { pictures: pictures_before, near_tooltip })
	could_hold = seen.keep_if(
		|entry| possible.contains(entry.slot) and !is_empty(entry.picture),
	)
	changed = could_hold.drop_if(is_settled)
	in_slot = if item.class == Rings {
		ring_slot({ is_pointed_at, could_hold, changed })
	} else {
		Err(Unsure)
	}
	is_there = |place| Ok(place.slot) == in_slot
	was_there = before.rings.keep_if(is_there).map(|{ ring, .. }| ring)
	has_rival = |other| other.class == item.class

	# When it isn't known which of two rings this one took the place of, both are forgotten.
	is_unclear = was_there.is_empty()
		and before.worn.count_if(has_rival) == 2
		and !Worn.is_place_clear(before.worn, { item, profile })
	worn =
		if is_known {
			Worn.read_again(before.worn, { item, profile })
		} else if !was_there.is_empty() {
			before.worn.drop_if(|other| was_there.contains(other)).append(item)
		} else if is_unclear {
			before.worn.drop_if(has_rival).append(item)
		} else {
			Worn.wear(before.worn, { item, profile })
		}
	this_ring = worn.keep_if(|other| Worn.holds([other], { item, profile }))
	now_there = match in_slot {
		Ok(slot) => this_ring.map(|ring| { slot, ring })
		Err(Unsure) => []
	}
	elsewhere = before.rings.drop_if(|place| is_there(place) or this_ring.contains(place.ring))

	# A tooltip hides what's left of its item, so the first slot in sight is likely the one.
	in_order = (if (is_known) [] else changed).concat(could_hold)
	found = match in_slot {
		Ok(slot) => could_hold.find_first(|entry| entry.slot == slot).map_err(|_| NotInSight)
		Err(Unsure) => in_order.first().map_err(|_| NotInSight)
	}
	is_replaced = |known, entry|
		known.slot == entry.slot or (is_unclear and possible.contains(known.slot))
	pictures = match found {
		Ok(entry) => before.pictures.drop_if(|known| is_replaced(known, entry)).append(entry)

		# If its slot can't be seen now, the next look at it counts.
		Err(NotInSight) => before.pictures.drop_if(
			|known| possible.contains(known.slot) and !seen.any(|entry| entry.slot == known.slot),
		)
	}
	{ worn, pictures, rings: Gear.rings_in(now_there.concat(elsewhere), worn) }
}

## Which slot a ring is in, if that's clear. The one that's pointed at glows, so when only one can
## be seen and it doesn't, it's the other. A ring that was put on without pointing at it there is in
## the only slot that looks different.
ring_slot :
	{
		is_pointed_at : Bool,
		could_hold : List(Gear.SlotPicture),
		changed : List(Gear.SlotPicture),
	} -> Try(Kind.Slot, [Unsure])
ring_slot = |{ is_pointed_at, could_hold, changed }|
	match (if (is_pointed_at) could_hold.keep_if(glows) else changed, could_hold) {
		([{ slot, .. }], _) => Ok(slot)
		([], [{ slot, .. }]) if is_pointed_at => Ok(beside_ring(slot))
		_ => Err(Unsure)
	}

beside_ring : Kind.Slot -> Kind.Slot
beside_ring = |slot| if (slot == LeftRing) RightRing else LeftRing

## Whether a small slot is pointed at, going by its bottom right corner. That's almost black, or
## green while an item that fits is held, and lights up golden.
glows : Gear.SlotPicture -> Bool
glows = |{ picture, .. }|
	picture.last().map_ok(|corner| Color.channels(corner).red > 30) ?? False

## Whether a slot can still hold what it held in one of these pictures.
is_as_before :
	Gear.SlotPicture, { pictures : List(Gear.SlotPicture), near_tooltip : List(Kind.Slot) } -> Bool
is_as_before = |entry, { pictures, near_tooltip }| {
	may_be_darkened = near_tooltip.contains(entry.slot)
	pictures.any(|known| could_be_same(known, entry, { may_be_darkened: may_be_darkened }))
}

## Whether a slot can still hold what it held. A flask looks different with every drink. A tooltip
## over part of a slot makes it darker, and never brighter.
could_be_same : Gear.SlotPicture, Gear.SlotPicture, { may_be_darkened : Bool } -> Bool
could_be_same = |known, entry, { may_be_darkened }| {
	is_flask = [LifeFlask, ManaFlask].contains(entry.slot)
	shades_before = shades(known.picture)
	darkened = shades(entry.picture).map_with_index(
		|shade, index| shade.min(shades_before.get(index) ?? 0),
	)
	is_darkened = may_be_darkened and is_close(darkened, shades(entry.picture))
	known.slot == entry.slot
		and (is_flask or is_darkened or looks_same(known.picture, entry.picture))
}

## The same item is at most a few shades off, which adds up to far less than another item.
looks_same : Gear.Picture, Gear.Picture -> Bool
looks_same = |one, other| one.len() == other.len() and is_close(shades(one), shades(other))

is_close : List(U32), List(U32) -> Bool
is_close = |one, other| {
	differences = one.map_with_index(|shade, index| shade.abs_diff(other.get(index) ?? 0))
	differences.sum() < 72
}

has_spare_item : Kind.Slot, { worn : List(Item), pictures : List(Gear.SlotPicture) } -> Bool
has_spare_item = |name, { worn, pictures }| {
	fitting = worn.map(|item| Kind.slots_for(item.class)).keep_if(
		|possible| possible.contains(name),
	)
	fitting.len() > pictures.count_if(|known| fitting.any(|possible| possible.contains(known.slot)))
}

is_empty : Gear.Picture -> Bool
is_empty = |picture| shades(picture).all(|shade| shade < 48)

## Leaves out the sides and bottom, which glow in a small slot that's pointed at, and the top left
## corner, where the game puts a badge while a build plan is loaded.
shades : Gear.Picture -> List(U32)
shades = |picture| {
	can_change = |index| {
		row = index // Gear.grid.columns.to_u64()
		column = index % Gear.grid.columns.to_u64()
		column == 0 or column == 5 or row == 5 or (column == 1 and row < 2)
	}
	picture.map_with_index(|color, index| if (can_change(index)) 0 else Color.brightness(color))
}

Margin : { across : U32, down : U32 }

## The left and right are measured from the panel's right side. Each area leaves out the slot's
## border and the glow inside it when it's pointed at, and the margin reaches from there to the
## border.
slots : List({ name : Kind.Slot, area : Overlay.ScreenArea, margin : Margin })
slots = [
	{
		name: Weapon,
		area: { left: 1796, top: 598, right: 1551, bottom: 1064 },
		margin: { across: 39, down: 74 },
	},
	{
		name: OffHand,
		area: { left: 651, top: 598, right: 404, bottom: 1064 },
		margin: { across: 39, down: 74 },
	},
	{
		name: Helmet,
		area: { left: 1215, top: 519, right: 987, bottom: 747 },
		margin: { across: 36, down: 36 },
	},
	{
		name: Amulet,
		area: { left: 885, top: 732, right: 741, bottom: 881 },
		margin: { across: 23, down: 24 },
	},
	{
		name: LeftRing,
		area: { left: 1457, top: 965, right: 1312, bottom: 1114 },
		margin: { across: 23, down: 24 },
	},
	{
		name: RightRing,
		area: { left: 885, top: 965, right: 741, bottom: 1114 },
		margin: { across: 23, down: 24 },
	},
	{
		name: BodyArmour,
		area: { left: 1225, top: 887, right: 981, bottom: 1236 },
		margin: { across: 39, down: 55 },
	},
	{
		name: Gloves,
		area: { left: 1578, top: 1218, right: 1333, bottom: 1468 },
		margin: { across: 39, down: 39 },
	},
	{
		name: Belt,
		area: { left: 1225, top: 1345, right: 979, bottom: 1485 },
		margin: { across: 39, down: 22 },
	},
	{
		name: Boots,
		area: { left: 869, top: 1218, right: 624, bottom: 1468 },
		margin: { across: 39, down: 39 },
	},
	{
		name: LifeFlask,
		area: { left: 1573, top: 1618, right: 1497, bottom: 1802 },
		margin: { across: 36, down: 56 },
	},
	{
		name: ManaFlask,
		area: { left: 703, top: 1618, right: 632, bottom: 1802 },
		margin: { across: 36, down: 56 },
	},
]

from_side : Overlay.ScreenArea, U32 -> Overlay.ScreenArea
from_side = |area, panel_side| {
	..area,
	left: panel_side.minus_saturated(area.left),
	right: panel_side.minus_saturated(area.right),
}

widen : Overlay.ScreenArea, Margin -> Overlay.ScreenArea
widen = |{ left, top, right, bottom }, { across, down }| {
	left: left.minus_saturated(across),
	top: top.minus_saturated(down),
	right: right + across,
	bottom: bottom + down,
}

overlaps : Overlay.ScreenArea, Overlay.ScreenArea -> Bool
overlaps = |one, other| {
	is_across = one.left < other.right and other.left < one.right
	is_down = one.top < other.bottom and other.top < one.bottom
	is_across and is_down
}

## The amount of gold in a line, if it's where the gold is. The game writes it with commas.
gold_in : { text : Str, left : U32, top : U32, .. }, U32 -> Try(U64, [NotGold])
gold_in = |line, panel_side| {
	from_right = panel_side.minus_saturated(line.left)
	is_under_bag = from_right > 950 and from_right < 1300 and line.top > 2780 and line.top < 2880
	digits = line.text.to_utf8().keep_if(Digits.is_digit) |> Str.from_utf8_lossy
	if (is_under_bag) U64.from_str(digits).map_err(|_| NotGold) else Err(NotGold)
}

look :
	Gear.Remembered,
	List(Gear.SlotPicture) -> {
		remembered : Gear.Remembered,
		unsure_of : List(Kind.Slot),
	}
look = |before, seen|
	Gear.sync(
		before,
		{ read: NothingRead, seen, near_tooltip: [], profile: test_profile },
	)

test_profile : Verdict.Profile
test_profile = { ..Fixture.profile, weights: [{ stat: "+# to maximum Life", weight: 1 }] }

in_boots : Gear.Remembered
in_boots = { worn: [boots], pictures: [shown(Boots, 90)], rings: [] }

boots : Item
boots = test_item("Boots", "5")

test_item : Str, Str -> Item
test_item = |class, life| Fixture.item(
	\\Item Class: ${class}
	\\Rarity: Magic
	\\Thing
	\\--------
	\\+${life} to maximum Life
)

## A slot filled with one shade of grey, with sides and a bottom that are almost black.
shown : Kind.Slot, U32 -> Gear.SlotPicture
shown = |slot, shade| {
	filled = |index| if (is_edge(index)) 0x0b0b0b else shade * 0x10101
	{ slot, picture: List.repeat(0, 36).map_with_index(|_, index| filled(index)) }
}

is_edge : U64 -> Bool
is_edge = |index| index % 6 == 0 or index % 6 == 5 or index >= 30

expect look(in_boots, [shown(Boots, 90)]) == { remembered: in_boots, unsure_of: [] }
expect look(in_boots, [shown(Boots, 120)]) == { remembered: in_boots, unsure_of: [Boots] }

## A small slot as it looks pointed at, with its sides and bottom glowing.
glowing : Gear.SlotPicture -> Gear.SlotPicture
glowing = |{ slot, picture }| {
	slot,
	picture: picture.map_with_index(
		|color, index| if (is_edge(index)) color + 0x303030 else color,
	),
}

# A small slot's sides and bottom glow while it's pointed at, and stop when it isn't.
expect {
	one_amulet = { worn: [test_item("Amulets", "5")], pictures: [], rings: [] }
	pointed_at = Gear.sync(
		one_amulet,
		{
			read: PointedAt(test_item("Amulets", "5")),
			seen: [glowing(shown(Amulet, 90))],
			near_tooltip: [],
			profile: test_profile,
		},
	)
	look(pointed_at.remembered, [shown(Amulet, 90)]).unsure_of == []
}
expect {
	one_amulet = { worn: [test_item("Amulets", "5")], pictures: [], rings: [] }
	look(one_amulet, [glowing(shown(Amulet, 20))]).remembered.worn == []
}
expect look(in_boots, [shown(Boots, 20)]) == {
	remembered: { worn: [], pictures: [], rings: [] },
	unsure_of: [],
}
expect look(in_boots, []) == { remembered: in_boots, unsure_of: [] }
expect look({ worn: [boots], pictures: [], rings: [] }, [shown(Boots, 90)]) == {
	remembered: in_boots,
	unsure_of: [],
}
expect look({ worn: [], pictures: [], rings: [] }, [shown(Boots, 90)]).unsure_of == [Boots]

# A tooltip can darken a slot near it, but a brighter one holds something else.
expect [(50, [Boots]), (50, [Belt]), (120, [Boots])].map(
	|(shade, near_tooltip)| {
		seen = [shown(Boots, shade)]
		options = { read: NothingRead, seen, near_tooltip, profile: test_profile }
		Gear.sync(in_boots, options).unsure_of
	},
) == [[], [Boots], [Boots]]

# This is where a flask's tooltip seems to end, short of the off hand that it darkens.
expect {
	tooltip = { left: 2710, top: 476, right: 4458, bottom: 1656 }
	is_clear = Gear.visible_slots(5120, [tooltip]).any(|{ slot, .. }| slot == OffHand)
	is_clear and Gear.slots_near([tooltip], 5120).contains(OffHand)
}
expect Gear.slots_near([{ left: 0, top: 476, right: 2900, bottom: 1656 }], 5120) == []

# A flask empties and fills up again. With none remembered, it still has to be pointed at.
expect [("Life Flasks", LifeFlask), ("Mana Flasks", ManaFlask)].map(
	|(class, slot)| {
		with_flask = { worn: [test_item(class, "5")], pictures: [shown(slot, 90)], rings: [] }
		look(with_flask, [shown(slot, 200)]).unsure_of
	},
) == [[], []]
expect look({ worn: [], pictures: [], rings: [] }, [shown(LifeFlask, 90)]).unsure_of == [LifeFlask]

new_boots : Item
new_boots = test_item("Boots", "9")

expect point_at(in_boots, { item: new_boots, seen: [shown(Boots, 120)] }) == {
	remembered: { worn: [new_boots], pictures: [shown(Boots, 120)], rings: [] },
	unsure_of: [],
}
expect point_at(in_boots, { item: new_boots, seen: [] }).remembered == {
	worn: [new_boots],
	pictures: [],
	rings: [],
}

## Points at a worn item, with these slots in sight.
point_at :
	Gear.Remembered,
	{ item : Item, seen : List(Gear.SlotPicture) } -> {
		remembered : Gear.Remembered,
		unsure_of : List(Kind.Slot),
	}
point_at = |before, { item, seen }|
	Gear.sync(before, { read: PointedAt(item), seen, near_tooltip: [], profile: test_profile })

one_ring : Gear.Remembered
one_ring = { worn: [test_item("Rings", "5")], pictures: [], rings: [] }

expect look(one_ring, [shown(LeftRing, 90), shown(RightRing, 20)]) == {
	remembered: { ..one_ring, pictures: [shown(LeftRing, 90)], rings: [] },
	unsure_of: [],
}
expect look(one_ring, [shown(LeftRing, 90), shown(RightRing, 99)]).unsure_of == [RightRing]
expect look(
	{
		worn: [test_item("Rings", "5"), test_item("Rings", "7")],
		pictures: [shown(LeftRing, 90), shown(RightRing, 99)],
		rings: [],
	},
	[shown(LeftRing, 90), shown(RightRing, 20)],
) == {
	remembered: { worn: [], pictures: [], rings: [] },
	unsure_of: [LeftRing],
}

two_rings : Gear.Remembered
two_rings = {
	worn: [test_item("Rings", "5"), test_item("Rings", "7")],
	pictures: [shown(LeftRing, 90), shown(RightRing, 99)],
	rings: [],
}

## Points at a ring with this much life, with these slots in sight.
point_at_ring :
	Gear.Remembered,
	{ life : Str, seen : List(Gear.SlotPicture) } -> {
		remembered : Gear.Remembered,
		unsure_of : List(Kind.Slot),
	}
point_at_ring = |before, { life, seen }|
	point_at(before, { item: test_item("Rings", life), seen })

# Another ring could have taken the place of either, so the other slot has to be pointed at, whether
# the slots have changed or not.
expect [(90, 99), (120, 99), (90, 120)].all(
	|(left, right)| {
		seen = [shown(LeftRing, left), shown(RightRing, right)]
		is_in_right = right == 120
		point_at_ring(two_rings, { life: "9", seen }) == {
			remembered: {
				worn: [test_item("Rings", "9")],
				pictures: [if (is_in_right) shown(RightRing, 120) else shown(LeftRing, left)],
				rings: [],
			},
			unsure_of: [if (is_in_right) LeftRing else RightRing],
		}
	},
)

# A ring that became another one by using an orb on it leaves the other ring as it was.
expect {
	white = Fixture.item("Item Class: Rings\nRarity: Normal\nThing")
	before = { ..two_rings, worn: [white, test_item("Rings", "7")] }
	{ remembered, unsure_of } = point_at_ring(before, { life: "9", seen: two_rings.pictures })
	remembered.worn == [test_item("Rings", "7"), test_item("Rings", "9")] and unsure_of == []
}

## Two rings, with the left one just pointed at.
rings_in_place : Gear.Remembered
rings_in_place = point_at_ring(
	two_rings,
	{ life: "5", seen: [glowing(shown(LeftRing, 90)), shown(RightRing, 99)] },
).remembered

# The slot that glows is the one that's pointed at, and the other ring is in the other slot.
expect rings_in_place.rings == [
	{ slot: LeftRing, ring: test_item("Rings", "5") },
	{ slot: RightRing, ring: test_item("Rings", "7") },
]

# Another ring in the slot of one leaves the other as it was, even if it looks the same.
expect [(LeftRing, "7"), (RightRing, "5")].all(
	|(slot, still_on)| [90, 120].all(
		|shade| {
			beside = if (slot == LeftRing) shown(RightRing, 99) else shown(LeftRing, 90)
			seen = [beside, glowing(shown(slot, shade))]
			swapped = point_at_ring(rings_in_place, { life: "9", seen })
			after = [test_item("Rings", still_on), test_item("Rings", "9")]
			swapped.unsure_of == [] and swapped.remembered.worn == after
				and swapped.remembered.rings.first()
					== Ok({ slot, ring: test_item("Rings", "9") })
		},
	),
)

# What the other slot looked like still counts, whether it's hidden by the tooltip or has changed.
expect {
	read_right = |life, seen| point_at_ring(rings_in_place, { life, seen })
	glowing_right = glowing(shown(RightRing, 120))
	(
		read_right("9", [glowing_right]).remembered.pictures.map(|entry| entry.slot),
		read_right("7", [shown(LeftRing, 120), glowing_right]).unsure_of,
	) == ([LeftRing, RightRing], [LeftRing])
}

# A slot that lights up green fits what's held, and isn't the one that's pointed at.
expect {
	green = |{ slot, picture }| {
		slot,
		picture: picture.map_with_index(
			|color, index| if (is_edge(index)) 0x082708 else color,
		),
	}
	seen = [green(shown(LeftRing, 90)), glowing(shown(RightRing, 99))]
	point_at_ring(rings_in_place, { life: "9", seen }).remembered.worn == [
		test_item("Rings", "5"),
		test_item("Rings", "9"),
	]
}

# When only one slot can be seen and it doesn't glow, the ring is in the other one.
expect {
	{ remembered, unsure_of } = point_at_ring(
		rings_in_place,
		{ life: "9", seen: [shown(RightRing, 120)] },
	)
	remembered.rings == [
		{ slot: LeftRing, ring: test_item("Rings", "9") },
		{ slot: RightRing, ring: test_item("Rings", "7") },
	] and unsure_of == [RightRing]
}

# Both are forgotten when neither slot can be seen or neither glows, because the ring could be in
# either.
expect [[], [shown(LeftRing, 90), shown(RightRing, 120)]].all(
	|seen| {
		{ remembered, .. } = point_at_ring(rings_in_place, { life: "9", seen })
		(remembered.worn, remembered.rings) == ([test_item("Rings", "9")], [])
	},
)

# A ring that's read in the other slot than before has moved there.
expect {
	seen = [shown(LeftRing, 99), glowing(shown(RightRing, 90))]
	point_at_ring(rings_in_place, { life: "5", seen }).remembered.rings == [
		{ slot: RightRing, ring: test_item("Rings", "5") },
		{ slot: LeftRing, ring: test_item("Rings", "7") },
	]
}

# One that's taken off leaves the other as it was.
expect look(rings_in_place, [shown(LeftRing, 20), shown(RightRing, 99)]) == {
	remembered: {
		worn: [test_item("Rings", "7")],
		pictures: [shown(RightRing, 99)],
		rings: [{ slot: RightRing, ring: test_item("Rings", "7") }],
	},
	unsure_of: [],
}

# A ring that was put on without reading it there is in the only slot that looks different, which
# a slot under the edge of a tooltip doesn't. If both or neither do, it could be in either.
expect {
	put_on = |{ seen, near_tooltip }| {
		read = PutOn(test_item("Rings", "9"))
		{ remembered, .. } = Gear.sync(
			rings_in_place,
			{ read, seen, near_tooltip, profile: test_profile },
		)
		remembered.worn.map(|{ stats, .. }| stats.map(|stat| stat.value))
	}
	[
		put_on({ seen: [shown(LeftRing, 90), shown(RightRing, 120)], near_tooltip: [] }),
		put_on({ seen: [shown(LeftRing, 60), shown(RightRing, 120)], near_tooltip: [LeftRing] }),
		put_on({ seen: [shown(LeftRing, 60), shown(RightRing, 120)], near_tooltip: [] }),
		put_on({ seen: [shown(RightRing, 99)], near_tooltip: [] }),
	] == [[[5], [9]], [[5], [9]], [[9]], [[9]]]
}

# When only one of the rings is still on, the other one that's worn took its place.
expect {
	worn = [test_item("Rings", "7"), test_item("Rings", "9")]
	Gear.rings_in(rings_in_place.rings, worn) == [
		{ slot: RightRing, ring: test_item("Rings", "7") },
		{ slot: LeftRing, ring: test_item("Rings", "9") },
	]
}
expect Gear.rings_in(rings_in_place.rings, [test_item("Rings", "9")]) == []

# Next to the only ring that's known, another one goes in the slot that isn't known.
expect {
	before = { ..one_ring, pictures: [shown(LeftRing, 90)], rings: [] }
	{ remembered, .. } = point_at_ring(
		before,
		{ life: "7", seen: [glowing(shown(RightRing, 99))] },
	)
	remembered.worn == two_rings.worn
		and remembered.pictures.map(|entry| entry.slot) == [LeftRing, RightRing]
}

# Pointing at the ring that was there already doesn't tell what's in the other slot. The tooltip
# hides the left slot while the right ring is pointed at.
expect {
	both = [shown(LeftRing, 90), shown(RightRing, 120)]
	point_at_ring(two_rings, { life: "5", seen: both }).unsure_of == [RightRing]
}
expect {
	{ remembered, .. } = point_at_ring(
		two_rings,
		{ life: "7", seen: [glowing(shown(RightRing, 120))] },
	)
	remembered.pictures == [shown(LeftRing, 90), glowing(shown(RightRing, 120))]
}
expect Gear.visible_slots(5120, [{ left: 0, top: 0, right: 4000, bottom: 3200 }])
	.map(|entry| entry.slot) == [
	OffHand,
	Amulet,
	RightRing,
	Boots,
	ManaFlask,
]
expect slots.all(|slot| Kind.all_slots.contains(slot.name))
expect Kind.all_slots.all(|name| slots.any(|slot| slot.name == name))
expect Gear.visible_slots(5120, [])
	.find_first(|entry| entry.slot == Belt)
	.map_ok(|entry| entry.frame) == Ok({ left: 3856, top: 1323, right: 4180, bottom: 1507 })

gold_line : { text : Str, left : U32, top : U32, color : U32 }
gold_line = { text: "1,087", left: 3987, top: 2827, color: 0xcaaf59 }

expect Gear.is_shown([gold_line], 5120)
expect {
	title = { ..gold_line, text: "BUY OR SELL", left: 922, top: 592 }
	missed = [
		([title], Ok(5120)),
		([{ ..title, text: "INVENTORY" }], Ok(5120)),
		([{ ..title, text: "Enter keywords here..." }], Ok(5468)),
		([title, gold_line], Ok(5120)),
		([{ ..title, text: "LIFE" }], Ok(5120)),
		([title], Err(UnknownShape)),
	]
	missed.map(
		|(lines, panel_side)| Gear.missed_gold(lines, panel_side).map_ok(|area| area.left),
	) == [
		Ok(3870),
		Ok(3870),
		Ok(4218),
		Err(NotMissed),
		Err(NotMissed),
		Err(NotMissed),
	]
}

# An explanation over the game dims everything behind it, so nothing can be told from the gear.
expect !Gear.is_shown([{ ..gold_line, color: 0x8e7b3c }], 5120)
expect Gear.gold(
	[{ text: "414", left: 4872, top: 1010 }, { text: "1,087", left: 3987, top: 2827 }],
	5120,
) == Ok(1087)
expect [5468, 0].map(
	|panel_side| Gear.gold([{ text: "5,066", left: 4328, top: 2829 }], panel_side),
) == [
	Ok(5066),
	Err(Unclear),
]
expect Gear.gold([{ text: "Gold", left: 3987, top: 2827 }], 5120) == Err(Unclear)
expect !Gear.is_shown(
	[gold_line, { ..gold_line, text: "INSPECT MODE", left: 2322, top: 2906 }],
	5120,
)
expect !Gear.is_shown([{ ..gold_line, left: 4872, top: 1010 }], 5120)
expect !Gear.is_shown([gold_line, { ..gold_line, text: "SKILLS", left: 2470, top: 265 }], 5120)
expect Gear.is_shown(
	[
		gold_line,
		{ ..gold_line, text: "SKILLS", left: 2470, top: 265 },
		{ ..gold_line, text: "X Equip", left: 3440, top: 1860 },
	],
	5120,
)
expect Gear.without_empty([shown(Boots, 90), shown(Belt, 20)]) == [shown(Boots, 90)]

# The other hand has nothing to point at while a staff is worn, whatever its slot looks like, and
# what was in it is forgotten. A quiver goes with a bow.
expect {
	holding = |class| {
		before = { worn: [test_item("Sceptres", "5")], pictures: [shown(OffHand, 90)], rings: [] }
		seen = [shown(Weapon, 120), shown(OffHand, 70)]
		point_at(before, { item: test_item(class, "9"), seen })
	}
	staff = holding("Staves")
	(staff.remembered.pictures, staff.unsure_of, holding("Bows").unsure_of) == (
		[shown(Weapon, 120)],
		[],
		[OffHand],
	)
}
expect {
	in_staff = { worn: [test_item("Staves", "5")], pictures: [shown(Weapon, 120)], rings: [] }
	look(in_staff, [shown(Weapon, 90), shown(OffHand, 70)]).unsure_of == [Weapon]
}

# A shield can be worn beside a two-handed mace, so it's remembered, and asked about once it looks
# different.
expect {
	pictures = [shown(Weapon, 120), shown(OffHand, 90)]
	worn = [test_item("Two Hand Maces", "5"), test_item("Tower Shields", "5")]
	held = { worn, pictures, rings: [] }
	changed = look(held, [shown(Weapon, 120), shown(OffHand, 70)])
	(changed.remembered, changed.unsure_of) == (held, [OffHand])
}
