import Item
import Verdict
import Worn

## Keeps the remembered gear in step with the gear slots on screen.
Gear := [].{

	## Average colours from a grid over a slot. The same item always gives the same ones.
	Picture : List(U32)

	SlotPicture : { slot : Str, picture : Picture }

	Area : { left : U32, top : U32, right : U32, bottom : U32 }

	## The worn items as text, and what each slot looked like when its item was read.
	Remembered : { worn : List(Str), pictures : List(SlotPicture) }

	grid : { columns : U32, rows : U32 }
	grid = { columns: 6, rows: 6 }

	## The slots that can be seen on a screen this wide, when some areas are covered.
	## Like text, they're measured on a picture 3200 pixels tall.
	visible_slots : U32, List(Area) -> List({ slot : Str, area : Area, frame : Area })
	visible_slots = |screen_width, covered| {
		slots
			.map(
				|slot| {
					area = from_right_edge(slot.area, screen_width)
					{ slot: slot.name, area, frame: widen(area, slot.margin) }
				},
			)
			.drop_if(|{ area, .. }| covered.any(|cover| overlaps(area, cover)))
	}

	bag_area : U32 -> Area
	bag_area = |screen_width| from_right_edge({ left: 2047, top: 1958, right: 132, bottom: 2752 }, screen_width)

	bag_grid : { columns : U32, rows : U32 }
	bag_grid = { columns: 12, rows: 5 }

	## Counts the empty squares in a picture of the bag.
	count_free : Picture -> U64
	count_free = |picture| picture.count_if(|color| brightness(color) < 12)

	## Whether the gear panel is open, going by the gold under the bag. Inspecting an item and the
	## crafting menu both change how the gear looks, and skill tooltips cover it.
	is_shown : List({ text : Str, left : U32, top : U32, .. }), U32 -> Bool
	is_shown = |lines, screen_width| {
		is_gold = |line| {
			from_right = screen_width.minus_saturated(line.left)
			is_digit = |byte| byte >= '0' and byte <= '9'
			from_right > 950 and from_right < 1300 and line.top > 2780 and line.top < 2880 and line.text.to_utf8().any(is_digit)
		}
		is_other_view = |line| line.text.starts_with("INSPECT MODE") or line.text.starts_with("CRAFTING TARGET") or (line.top < 400 and line.text.caseless_ascii_equals("Skills"))
		lines.any(is_gold) and !(lines.any(is_other_view))
	}

	## Whether a kind of item goes in either hand.
	is_held : Str -> Bool
	is_held = |class| slots_for(class).any(|name| name == "weapon" or name == "off hand")

	## Leaves out the slots that look empty, for when a tooltip might be darkening them.
	without_empty : List(SlotPicture) -> List(SlotPicture)
	without_empty = |seen| seen.drop_if(|entry| is_empty(entry.picture))

	## Brings the remembered gear up to date with the worn item that was just read, if any, and
	## the slots that can be seen. Returns the slots that need to be pointed at.
	sync : Remembered, { read : Try(Str, [NothingRead]), seen : List(SlotPicture) }, Verdict.Profile -> { remembered : Remembered, unsure_of : List(Str) }
	sync = |before, { read, seen }, profile| {
		after_reading = match read {
			Err(NothingRead) => before
			Ok(text) => remember(before, text, seen, profile)
		}
		filled = Gear.without_empty(seen)
		empty = seen.keep_if(|entry| is_empty(entry.picture))

		# With more items than slots left for them, something came off. When one of two rings is
		# gone there's no telling which, so both are forgotten.
		came_off = |class| {
			possible = slots_for(class)
			left = possible.drop_if(|name| empty.any(|entry| entry.slot == name))
			!(possible.is_empty()) and after_reading.worn.count_if(|text| class_of(text) == class) > left.len()
		}
		missing = after_reading.worn.map(class_of).keep_if(came_off)
		worn = after_reading.worn.drop_if(|text| missing.contains(class_of(text)))
		kept = after_reading.pictures.drop_if(|known| empty.any(|entry| entry.slot == known.slot) or missing.any(|class| slots_for(class).contains(known.slot)))

		# A slot seen for the first time is taken to hold the item remembered for it.
		pictures = filled.fold(
			kept,
			|known, entry| if (!(known.any(|other| other.slot == entry.slot)) and has_spare_item(entry.slot, worn, known)) known.append(entry) else known,
		)
		is_settled = |entry| pictures.any(|known| known.slot == entry.slot and looks_same(known.picture, entry.picture))
		{
			remembered: { worn, pictures },
			unsure_of: filled.drop_if(is_settled).map(|entry| entry.slot),
		}
	}
}

## The sides are measured from the right edge of the screen, where the game puts this panel.
## Each area leaves out the slot's border and the glow inside it when it's pointed at, and the
## margin reaches from there to the border.
slots : List({ name : Str, holds : List(Str), area : Gear.Area, margin : Margin })
slots = [
	{ name: "weapon", holds: weapons, area: { left: 1796, top: 598, right: 1551, bottom: 1064 }, margin: { across: 39, down: 74 } },
	{ name: "off hand", holds: ["Sceptres", "Foci", "Shields", "Bucklers", "Quivers"], area: { left: 651, top: 598, right: 404, bottom: 1064 }, margin: { across: 39, down: 74 } },
	{ name: "helmet", holds: ["Helmets"], area: { left: 1215, top: 519, right: 987, bottom: 747 }, margin: { across: 36, down: 36 } },
	{ name: "amulet", holds: ["Amulets"], area: { left: 885, top: 732, right: 741, bottom: 881 }, margin: { across: 23, down: 24 } },
	{ name: "left ring", holds: ["Rings"], area: { left: 1457, top: 965, right: 1312, bottom: 1114 }, margin: { across: 23, down: 24 } },
	{ name: "right ring", holds: ["Rings"], area: { left: 885, top: 965, right: 741, bottom: 1114 }, margin: { across: 23, down: 24 } },
	{ name: "body armour", holds: ["Body Armours"], area: { left: 1225, top: 887, right: 981, bottom: 1236 }, margin: { across: 39, down: 55 } },
	{ name: "gloves", holds: ["Gloves"], area: { left: 1578, top: 1218, right: 1333, bottom: 1468 }, margin: { across: 39, down: 39 } },
	{ name: "belt", holds: ["Belts"], area: { left: 1225, top: 1345, right: 979, bottom: 1485 }, margin: { across: 39, down: 22 } },
	{ name: "boots", holds: ["Boots"], area: { left: 869, top: 1218, right: 624, bottom: 1468 }, margin: { across: 39, down: 39 } },
	{ name: "life flask", holds: ["Life Flasks"], area: { left: 1573, top: 1618, right: 1497, bottom: 1802 }, margin: { across: 36, down: 56 } },
	{ name: "mana flask", holds: ["Mana Flasks"], area: { left: 703, top: 1618, right: 632, bottom: 1802 }, margin: { across: 36, down: 56 } },
]

weapons : List(Str)
weapons = ["Bows", "Claws", "Crossbows", "Daggers", "Flails", "One Hand Axes", "One Hand Maces", "One Hand Swords", "Quarterstaves", "Spears", "Staves", "Talismans", "Two Hand Axes", "Two Hand Maces", "Two Hand Swords", "Wands"]

slots_for : Str -> List(Str)
slots_for = |class| slots.keep_if(|slot| slot.holds.contains(class)).map(|slot| slot.name)

from_right_edge : Gear.Area, U32 -> Gear.Area
from_right_edge = |area, screen_width| { ..area, left: screen_width.minus_saturated(area.left), right: screen_width.minus_saturated(area.right) }

Margin : { across : U32, down : U32 }

widen : Gear.Area, Margin -> Gear.Area
widen = |{ left, top, right, bottom }, { across, down }| { left: left.minus_saturated(across), top: top.minus_saturated(down), right: right + across, bottom: bottom + down }

overlaps : Gear.Area, Gear.Area -> Bool
overlaps = |one, other| one.left < other.right and other.left < one.right and one.top < other.bottom and other.top < one.bottom

class_of : Str -> Str
class_of = |text| Item.parse(text).map_ok(|item| item.class).ok_or("")

## Puts on the item that was read, and works out which slot it's in.
remember : Gear.Remembered, Str, List(Gear.SlotPicture), Verdict.Profile -> Gear.Remembered
remember = |before, text, seen, profile| {
	already_worn = Item.parse(text).map_ok(|item| Worn.holds(before.worn, item, profile)).ok_or(True)
	worn = if (already_worn) before.worn else Worn.wear(before.worn, text, profile)
	possible = slots_for(class_of(text))
	is_settled = |entry| before.pictures.any(|known| known.slot == entry.slot and looks_same(known.picture, entry.picture))
	found = seen.find_first(|entry| possible.contains(entry.slot) and !(is_empty(entry.picture)) and !(is_settled(entry)))
	pictures = match found {
		Ok(entry) => before.pictures.drop_if(|known| known.slot == entry.slot).append(entry)

		# If its slot can't be seen now, the next look at it counts.
		Err(_) => before.pictures.drop_if(|known| possible.contains(known.slot) and !(seen.any(|entry| entry.slot == known.slot)))
	}
	{ worn, pictures }
}

has_spare_item : Str, List(Str), List(Gear.SlotPicture) -> Bool
has_spare_item = |name, worn, pictures| {
	shares_items = |other| slots.any(|slot| slot.name == name and slot.holds.any(|class| slots_for(class).contains(other)))
	items = worn.count_if(|text| slots_for(class_of(text)).contains(name))
	items > pictures.count_if(|known| shares_items(known.slot))
}

is_empty : Gear.Picture -> Bool
is_empty = |picture| shades(picture).all(|shade| shade < 48)

looks_same : Gear.Picture, Gear.Picture -> Bool
looks_same = |one, other| {
	other_shades = shades(other)
	differences = shades(one).map_with_index(|shade, index| U32.abs_diff(shade, other_shades.get(index).ok_or(0)))
	one.len() == other.len() and differences.sum() < 4 * one.len().to_u32_wrap()
}

## Leaves out the top left corner, where the game puts a badge while a build plan is loaded.
shades : Gear.Picture -> List(U32)
shades = |picture| picture.map_with_index(|color, index| if (index == 0 or index == 1 or index == 6 or index == 7) 0 else brightness(color))

brightness : U32 -> U32
brightness = |color| U32.max(color // 0x10000, U32.max(color // 0x100 % 0x100, color % 0x100))

test_profile : Verdict.Profile
test_profile = { slots: [], granted_skills: [], energy_shield_weight: 0, weights: [{ stat: "+# to maximum Life", weight: 1 }], skills: [] }

test_item : Str, Str -> Str
test_item = |class, life| "Item Class: ${class}\nRarity: Magic\nThing\n--------\n+${life} to maximum Life"

## A slot filled with one shade of grey.
shown : Str, U32 -> Gear.SlotPicture
shown = |slot, shade| { slot, picture: List.repeat(shade * 0x10101, 36) }

boots = test_item("Boots", "5")

new_boots = test_item("Boots", "9")

in_boots : Gear.Remembered
in_boots = { worn: [boots], pictures: [shown("boots", 90)] }

look : Gear.Remembered, List(Gear.SlotPicture) -> { remembered : Gear.Remembered, unsure_of : List(Str) }
look = |before, seen| Gear.sync(before, { read: Err(NothingRead), seen }, test_profile)

expect look(in_boots, [shown("boots", 90)]) == { remembered: in_boots, unsure_of: [] }
expect look(in_boots, [shown("boots", 120)]) == { remembered: in_boots, unsure_of: ["boots"] }
expect look(in_boots, [shown("boots", 20)]) == { remembered: { worn: [], pictures: [] }, unsure_of: [] }
expect look(in_boots, []) == { remembered: in_boots, unsure_of: [] }
expect look({ worn: [boots], pictures: [] }, [shown("boots", 90)]) == { remembered: in_boots, unsure_of: [] }
expect look({ worn: [], pictures: [] }, [shown("boots", 90)]).unsure_of == ["boots"]
expect Gear.sync(in_boots, { read: Ok(new_boots), seen: [shown("boots", 120)] }, test_profile) == { remembered: { worn: [new_boots], pictures: [shown("boots", 120)] }, unsure_of: [] }
expect Gear.sync(in_boots, { read: Ok(new_boots), seen: [] }, test_profile).remembered == { worn: [new_boots], pictures: [] }

one_ring : Gear.Remembered
one_ring = { worn: [test_item("Rings", "5")], pictures: [] }

expect look(one_ring, [shown("left ring", 90), shown("right ring", 20)]) == { remembered: { ..one_ring, pictures: [shown("left ring", 90)] }, unsure_of: [] }
expect look(one_ring, [shown("left ring", 90), shown("right ring", 99)]).unsure_of == ["right ring"]
expect look({ worn: [test_item("Rings", "5"), test_item("Rings", "7")], pictures: [shown("left ring", 90), shown("right ring", 99)] }, [shown("left ring", 90), shown("right ring", 20)]) == { remembered: { worn: [], pictures: [] }, unsure_of: ["left ring"] }
expect Gear.visible_slots(5120, [{ left: 0, top: 0, right: 4000, bottom: 3200 }]).map(|entry| entry.slot) == ["off hand", "amulet", "right ring", "boots", "mana flask"]
expect Gear.visible_slots(5120, []).find_first(|entry| entry.slot == "belt").map_ok(|entry| entry.frame) == Ok({ left: 3856, top: 1323, right: 4180, bottom: 1507 })
expect Gear.is_shown([{ text: "1,087", left: 3987, top: 2827 }], 5120)
expect !(Gear.is_shown([{ text: "1,087", left: 3987, top: 2827 }, { text: "INSPECT MODE", left: 2322, top: 2906 }], 5120))
expect !(Gear.is_shown([{ text: "414", left: 4872, top: 1010 }], 5120))
expect !(Gear.is_shown([{ text: "414", left: 4006, top: 2827 }, { text: "SKILLS", left: 2470, top: 265 }], 5120))
expect Gear.without_empty([shown("boots", 90), shown("belt", 20)]) == [shown("boots", 90)]
expect ["Wands", "Sceptres", "Rings"].map(Gear.is_held) == [True, True, False]
expect Gear.count_free([0x060606, 0x210f0f, 0x050505]) == 2
