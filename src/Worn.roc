import Fixture
import Item
import Kind
import Reach
import Verdict

## The worn items.
Worn :: [].{

	## Whether an item is one of the worn ones, however each was read.
	holds : List(Item), Item, Verdict.Profile -> Bool
	holds = |worn, item, profile| worn.any(|other| is_same_item(other, item, profile))

	## Adds an item, taking off whatever it replaces, or was before an orb was used on it.
	wear : List(Item), Item, Verdict.Profile -> List(Item)
	wear = |worn, item, profile| {
		others = worn.drop_if(|other| is_same_item(other, item, profile))
		replaced = match before_orbs(others, item) {
			Ok(old) if others.len() == worn.len() => [old]
			_ => Worn.replaced_by(others, item, profile)
		}
		others.drop_if(|other| replaced.contains(other)).append(item)
	}

	## Whether it's clear which item has changed, once another one is seen in one of its slots.
	is_place_clear : List(Item), Item, Verdict.Profile -> Bool
	is_place_clear = |worn, item, profile| Kind.slots_for(item.class).len() == 1 or Worn.holds(worn, item, profile) or before_orbs(worn, item).is_ok() or !worn.any(|other| other.class == item.class)

	## Puts the latest reading of a worn item in place of one that didn't tell which of its stats can't
	## be changed.
	read_again : List(Item), Item, Verdict.Profile -> List(Item)
	read_again = |worn, item, profile| {
		tells_more = |other| item.modifiers.len() < other.modifiers.len() and item.stats.len() == other.stats.len()
		worn.map(|other| if (is_same_item(other, item, profile) and tells_more(other)) item else other)
	}

	## What to call a worn item in a sentence. Two rings can be worn, so a ring goes by its name.
	your : Item -> Str
	your = |item| if (Kind.slots_for(item.class).len() == 1) "your ${Kind.called(item.class)}" else item.name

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

	## What stays on next to an item, and what comes off for it.
	beside : List(Item), Item, Verdict.Profile -> Reach.Gear
	beside = |worn, item, profile| {
		replaced = Worn.replaced_by(worn, item, profile)
		{ kept: worn.drop_if(|other| replaced.contains(other)), replaced }
	}

	## The score of everything an item would replace, or 0 for an empty slot.
	score_to_beat : List(Item), Item, Verdict.Profile -> Dec
	score_to_beat = |worn, item, profile| Worn.replaced_by(worn, item, profile).map(|other| Verdict.score(other, profile)).sum()
}

## The one of some items that surely became another one by using orbs on it.
before_orbs : List(Item), Item -> Try(Item, [Unsure])
before_orbs = |items, now|
	match items.keep_if(|item| item.is_before(now)) {
		[old] => Ok(old)
		_ => Err(Unsure)
	}

## Copied text has more detail than the screen, so this compares what both have.
is_same_item : Item, Item, Verdict.Profile -> Bool
is_same_item = |one, other, profile| one.class == other.class and one.name.caseless_ascii_equals(other.name) and Verdict.score(one, profile) == Verdict.score(other, profile) and shared_stats_match(one, other)

## A stat that only one of them has can be one that was misread.
shared_stats_match : Item, Item -> Bool
shared_stats_match = |one, other| {
	stats_of = |item| item.stats.concat(item.granted_skill.map_ok(|skill| [Item.stat_of(skill)]) ?? [])
	stats_of(one).all(
		|stat| {
			shared = stats_of(other).keep_if(|known| Item.is_same_stat(known.pattern, stat.pattern))
			shared.is_empty() or shared.any(|known| known.value == stat.value)
		},
	)
}

test_profile : Verdict.Profile
test_profile = { ..Fixture.profile, weights: [{ stat: "+# to maximum Life", weight: 1 }] }

test_item : Str, Str -> Item
test_item = |class, life| Fixture.item("Item Class: ${class}\nRarity: Magic\nThing\n--------\n+${life} to maximum Life")

ring : Str -> Item
ring = |life| test_item("Rings", life)

sceptre : Str, Str -> Item
sceptre = |skill_level, damage| Fixture.item("Item Class: Sceptres\nRarity: Magic\nCoercive Rattling Sceptre\n--------\nGrants Skill: Level ${skill_level} Skeletal Warrior Minion\nAllies in your Presence deal ${damage}% increased Damage")

wand : Item
wand = test_item("Wands", "3")

focus : Item
focus = test_item("Foci", "4")

staff : Item
staff = test_item("Staves", "6")

expect Worn.wear([ring("5"), wand], ring("9"), test_profile) == [ring("5"), wand, ring("9")]
expect Worn.wear([ring("5"), ring("9")], ring("7"), test_profile) == [ring("9"), ring("7")]
expect Worn.wear([ring("5"), ring("9")], ring("5"), test_profile) == [ring("9"), ring("5")]
expect Worn.wear([wand, focus, ring("5")], staff, test_profile) == [ring("5"), staff]
expect Worn.wear([staff], wand, test_profile) == [wand]
expect Worn.wear([wand, focus], test_item("Targes", "2"), test_profile) == [wand, test_item("Targes", "2")]
expect Worn.wear([ring("5"), wand], Fixture.item("Item Class: Rings\nRarity: Magic\nTHING\n--------\n5 to Maximum Life"), test_profile).len() == 2
expect Worn.wear([sceptre("2", "32")], sceptre("3", "33"), test_profile) == [sceptre("3", "33")]
expect Worn.holds([sceptre("3", "33")], sceptre("3", "33"), test_profile)
expect !Worn.holds([sceptre("3", "33")], sceptre("2", "33"), test_profile)
expect !Worn.holds([sceptre("3", "33")], sceptre("3", "32"), test_profile)
expect Worn.holds([sceptre("3", "33")], Fixture.item("Item Class: Sceptres\nRarity: Magic\nCOERCIVE RATTLING SCEPTRE\n--------\n[O Grants Skill: Level 3 Skeletal Warrior Minion\nA1lies in your Presence deal 33% increased Damage"), test_profile)
expect {
	flask = |charges| Fixture.item("Item Class: Life Flasks\nRarity: Normal\nMedium Life Flask\n--------\nRecovers 90 Life over 5 Seconds\nCurrently has ${charges} Charges")
	Worn.holds([flask("65")], flask("10"), test_profile)
}
expect {
	reforged = Fixture.item("Item Class: Wands\nRarity: Magic\nThing\n--------\n+3 to maximum Life (fractured)")
	Worn.read_again([ring("5"), wand], reforged, test_profile) == [ring("5"), reforged]
}
expect {
	reforged = Fixture.item("Item Class: Wands\nRarity: Magic\nThing\n--------\n+3 to maximum Life (fractured)")
	Worn.read_again([reforged], wand, test_profile) == [reforged]
}

# The better of two rings is the one that changed here, so that goes instead of the weaker one. Looking at
# it again changes nothing, though the other could have become it too.
expect {
	iron_ring = |text| Fixture.item("Item Class: Rings\nRarity: ${text}")
	better = iron_ring("Magic\nHale Iron Ring\n--------\n+9 to maximum Life")
	yellow = iron_ring("Rare\nDoom Loop\nIron Ring\n--------\n+9 to maximum Life\n+5 to Strength")
	Worn.wear([better, ring("5")], yellow, test_profile) == [ring("5"), yellow]
}
expect {
	iron_ring = |text| Fixture.item("Item Class: Rings\nRarity: ${text}")
	better = iron_ring("Magic\nHale Iron Ring\n--------\n+9 to maximum Life")
	white = iron_ring("Normal\nIron Ring")
	Worn.wear([white, better], better, test_profile) == [white, better]
}

# Which of two rings was framed is only clear from the ring itself.
expect {
	places = [([ring("5"), wand], wand), ([ring("5"), ring("9")], ring("9")), ([wand], ring("5")), ([ring("5"), ring("9")], test_item("Rings", "7")), ([ring("5")], test_item("Rings", "7"))]
	places.map(|(worn, item)| Worn.is_place_clear(worn, item, test_profile)) == [True, True, True, False, False]
}
expect Worn.beside([ring("9"), ring("5"), wand], ring("50"), test_profile) == { kept: [ring("9"), wand], replaced: [ring("5")] }
expect Worn.score_to_beat([ring("9"), ring("5"), wand], ring("50"), test_profile) == 5
expect Worn.score_to_beat([ring("9"), wand], ring("50"), test_profile) == 0
expect Worn.score_to_beat([wand, focus, ring("5")], staff, test_profile) == 7
expect Worn.score_to_beat([staff], wand, test_profile) == 6
