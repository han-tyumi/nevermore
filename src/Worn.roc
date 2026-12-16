import Item
import Verdict

## The worn items, kept as the text the game copied.
Worn := [].{

	## Whether an item is one of the worn ones, however each was read.
	holds : List(Str), Item, Verdict.Profile -> Bool
	holds = |worn, item, profile| worn.any(|text| is_same_item(text, item, profile))

	## Adds an item, taking off whatever it replaces.
	wear : List(Str), Str, Verdict.Profile -> List(Str)
	wear = |worn, text, profile|
		match Item.parse(text) {
			Err(NotAnItem) => worn
			Ok(item) => {
				others = worn.drop_if(|worn_text| is_same_item(worn_text, item, profile))
				replaced = replaced_by(others, item, profile)
				others.drop_if(|worn_text| replaced.contains(worn_text)).append(text)
			}
		}

	## The score of everything an item would replace, or 0 for an empty slot.
	score_to_beat : List(Str), Item, Verdict.Profile -> Dec
	score_to_beat = |worn, item, profile| replaced_by(worn, item, profile).map(|text| score_of(text, profile)).sum()
}

## Copied text has more detail than the screen, so this compares what both have.
is_same_item : Str, Item, Verdict.Profile -> Bool
is_same_item = |text, item, profile|
	match Item.parse(text) {
		Ok(other) => other.class == item.class and other.name.caseless_ascii_equals(item.name) and Verdict.score(other, profile) == Verdict.score(item, profile)
		Err(NotAnItem) => False
	}

## A staff takes both hands. Rings have two slots, so a new one replaces the weaker.
replaced_by : List(Str), Item, Verdict.Profile -> List(Str)
replaced_by = |worn, item, profile| {
	same_class = worn.keep_if(|text| class_of(text) == item.class)
	if item.class == "Staves" {
		worn.keep_if(|text| class_of(text) == "Staves" or one_handed.contains(class_of(text)))
	} else if one_handed.contains(item.class) {
		worn.keep_if(|text| class_of(text) == "Staves" or class_of(text) == item.class)
	} else if item.class == "Rings" {
		match same_class {
			[first, second, ..] => if (score_of(second, profile) < score_of(first, profile)) [second] else [first]
			_ => []
		}
	} else {
		same_class
	}
}

one_handed : List(Str)
one_handed = ["Wands", "Sceptres", "Foci", "Shields"]

class_of : Str -> Str
class_of = |text| Item.parse(text).map_ok(|item| item.class).ok_or("")

score_of : Str, Verdict.Profile -> Dec
score_of = |text, profile| Item.parse(text).map_ok(|item| Verdict.score(item, profile)).ok_or(0)

test_profile : Verdict.Profile
test_profile = {
	name: "Test",
	slots: [],
	granted_skills: [],
	energy_shield_weight: 0,
	weights: [{ stat: "+# to maximum Life", weight: 1 }],
	skills: [],
}

test_item : Str, Str -> Str
test_item = |class, life| "Item Class: ${class}\nRarity: Magic\nThing\n--------\n+${life} to maximum Life"

ring : Str -> Str
ring = |life| test_item("Rings", life)

wand = test_item("Wands", "3")

focus = test_item("Foci", "4")

staff = test_item("Staves", "6")

to_beat : List(Str), Str -> Try(Dec, [NotAnItem])
to_beat = |worn, text| Item.parse(text).map_ok(|item| Worn.score_to_beat(worn, item, test_profile))

expect Worn.wear([ring("5"), wand], ring("9"), test_profile) == [ring("5"), wand, ring("9")]
expect Worn.wear([ring("5"), ring("9")], ring("7"), test_profile) == [ring("9"), ring("7")]
expect Worn.wear([ring("5"), ring("9")], ring("5"), test_profile) == [ring("9"), ring("5")]
expect Worn.wear([wand], "hello", test_profile) == [wand]
expect Worn.wear([wand, focus, ring("5")], staff, test_profile) == [ring("5"), staff]
expect Worn.wear([staff], wand, test_profile) == [wand]
expect Worn.wear([ring("5"), wand], "Item Class: Rings\nRarity: Magic\nThing\n--------\n5 to Maximum Life", test_profile).len() == 2
expect to_beat([ring("9"), ring("5"), wand], ring("50")) == Ok(5)
expect to_beat([ring("9"), wand], ring("50")) == Ok(0)
expect to_beat([wand, focus, ring("5")], staff) == Ok(7)
expect to_beat([staff], wand) == Ok(6)
