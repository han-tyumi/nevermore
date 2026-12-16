import Item
import Verdict

## The worn items, kept as the text the game copied.
Worn := [].{

	## Adds an item. When its slots are full, it replaces the weakest one.
	wear : List(Str), Str, Verdict.Profile -> List(Str)
	wear = |worn, text, profile|
		match Item.parse(text) {
			Err(NotAnItem) => worn
			Ok(item) => {
				others = worn.drop_if(|worn_text| worn_text == text)
				room = others.keep_if(|worn_text| is_class(worn_text, item.class)).len() < slot_count(item.class)
				kept = if room {
					others
				} else {
					match weakest(others, item.class, profile) {
						Ok(weakest_text) => others.drop_if(|worn_text| worn_text == weakest_text)
						Err(NothingWorn) => others
					}
				}
				kept.append(text)
			}
		}

	## The worn item a new one would replace. An empty slot means it replaces nothing.
	rival : List(Str), Item, Verdict.Profile -> Try(Item, [NothingWorn])
	rival = |worn, item, profile|
		if worn.keep_if(|text| is_class(text, item.class)).len() < slot_count(item.class) {
			Err(NothingWorn)
		} else {
			text = weakest(worn, item.class, profile)?
			Item.parse(text).map_err(|_| NothingWorn)
		}
}

slot_count : Str -> U64
slot_count = |class| if (class == "Rings") 2 else 1

is_class : Str, Str -> Bool
is_class = |text, class| Item.parse(text).map_ok(|item| item.class == class).ok_or(False)

weakest : List(Str), Str, Verdict.Profile -> Try(Str, [NothingWorn])
weakest = |worn, class, profile| {
	var $weakest : Try({ text : Str, item_score : Dec }, [NothingWorn])
	var $weakest = Err(NothingWorn)
	for text in worn {
		match Item.parse(text) {
			Ok(item) if item.class == class => {
				item_score = Verdict.score(item, profile)
				is_weaker = match $weakest {
					Ok(current) => item_score < current.item_score
					Err(_) => True
				}
				if is_weaker {
					$weakest = Ok({ text, item_score })
				}
			}
			_ => {}
		}
	}
	$weakest.map_ok(|found| found.text)
}

test_profile : Verdict.Profile
test_profile = {
	name: "Test",
	slots: [],
	energy_shield_weight: 0,
	weights: [{ stat: "+# to maximum Life", weight: 1 }],
}

ring : Str -> Str
ring = |life| "Item Class: Rings\nRarity: Magic\nIron Ring\n--------\n+${life} to maximum Life"

wand = "Item Class: Wands\nRarity: Normal\nBone Wand"

rival_life : List(Str), Str -> Try(Dec, [NothingWorn, NotAnItem])
rival_life = |worn, text| {
	item = Item.parse(text)?
	rival = Worn.rival(worn, item, test_profile)?
	Ok(Verdict.score(rival, test_profile))
}

expect Worn.wear([ring("5"), wand], ring("9"), test_profile) == [ring("5"), wand, ring("9")]
expect Worn.wear([ring("5"), ring("9")], ring("7"), test_profile) == [ring("9"), ring("7")]
expect Worn.wear([ring("5"), ring("9")], ring("5"), test_profile) == [ring("9"), ring("5")]
expect Worn.wear([wand], "hello", test_profile) == [wand]
expect rival_life([ring("9"), ring("5"), wand], ring("50")) == Ok(5)
expect rival_life([ring("9"), wand], ring("50")) == Err(NothingWorn)
