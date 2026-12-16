import Item
import Kind
import Verdict

## The worn items.
Worn := [].{

	## Whether an item is one of the worn ones, however each was read.
	holds : List(Item), Item, Verdict.Profile -> Bool
	holds = |worn, item, profile| worn.any(|other| is_same_item(other, item, profile))

	## Adds an item, taking off whatever it replaces.
	wear : List(Item), Item, Verdict.Profile -> List(Item)
	wear = |worn, item, profile| {
		others = worn.drop_if(|other| is_same_item(other, item, profile))
		replaced = replaced_by(others, item, profile)
		others.drop_if(|other| replaced.contains(other)).append(item)
	}

	## The score of everything an item would replace, or 0 for an empty slot.
	score_to_beat : List(Item), Item, Verdict.Profile -> Dec
	score_to_beat = |worn, item, profile| replaced_by(worn, item, profile).map(|other| Verdict.score(other, profile)).sum()
}

## Copied text has more detail than the screen, so this compares what both have.
is_same_item : Item, Item, Verdict.Profile -> Bool
is_same_item = |one, other, profile| one.class == other.class and one.name.caseless_ascii_equals(other.name) and Verdict.score(one, profile) == Verdict.score(other, profile)

## Rings have two slots, so a new one replaces the weaker.
replaced_by : List(Item), Item, Verdict.Profile -> List(Item)
replaced_by = |worn, item, profile| {
	rivals = worn.keep_if(|other| Kind.compete(item.class, other.class))
	has_two_slots = Kind.slots_for(item.class).len() == 2
	match rivals {
		[_] if has_two_slots => []
		[first, second, ..] if has_two_slots => if (Verdict.score(second, profile) < Verdict.score(first, profile)) [second] else [first]
		_ => rivals
	}
}

test_profile : Verdict.Profile
test_profile = {
	slots: [],
	granted_skills: [],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "+# to maximum Life", weight: 1 }],
	skills: [],
}

item_from : Str -> Item
item_from = |text|
	match Item.parse(text) {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

test_item : Str, Str -> Item
test_item = |class, life| item_from("Item Class: ${class}\nRarity: Magic\nThing\n--------\n+${life} to maximum Life")

ring : Str -> Item
ring = |life| test_item("Rings", life)

wand = test_item("Wands", "3")

focus = test_item("Foci", "4")

staff = test_item("Staves", "6")

expect Worn.wear([ring("5"), wand], ring("9"), test_profile) == [ring("5"), wand, ring("9")]
expect Worn.wear([ring("5"), ring("9")], ring("7"), test_profile) == [ring("9"), ring("7")]
expect Worn.wear([ring("5"), ring("9")], ring("5"), test_profile) == [ring("9"), ring("5")]
expect Worn.wear([wand, focus, ring("5")], staff, test_profile) == [ring("5"), staff]
expect Worn.wear([staff], wand, test_profile) == [wand]
expect Worn.wear([wand, focus], test_item("Shields", "2"), test_profile) == [wand, test_item("Shields", "2")]
expect Worn.wear([ring("5"), wand], item_from("Item Class: Rings\nRarity: Magic\nTHING\n--------\n5 to Maximum Life"), test_profile).len() == 2
expect Worn.score_to_beat([ring("9"), ring("5"), wand], ring("50"), test_profile) == 5
expect Worn.score_to_beat([ring("9"), wand], ring("50"), test_profile) == 0
expect Worn.score_to_beat([wand, focus, ring("5")], staff, test_profile) == 7
expect Worn.score_to_beat([staff], wand, test_profile) == 6
