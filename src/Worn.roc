import Fixture
import Item
import Kind
import Reach
import Verdict

## The worn items.
Worn :: [].{

	## Adds an item, taking off whatever it replaces, or was before an orb was used on it.
	wear : List(Item), { item : Item, profile : Verdict.Profile } -> List(Item)
	wear = |worn, { item, profile }| {
		others = worn.drop_if(|other| is_same_item(other, { item, profile }))
		replaced = match before_orbs(others, item) {
			Ok(old) if others.len() == worn.len() => [old]
			_ => Worn.replaced_by(others, { item, profile })
		}
		others.drop_if(|other| replaced.contains(other)).append(item)
	}

	## Whether it's clear which item has changed, once another one is seen in one of its slots.
	is_place_clear : List(Item), { item : Item, profile : Verdict.Profile } -> Bool
	is_place_clear = |worn, { item, profile }|
		Kind.slots_for(item.class)
			.len() == 1 or Worn.holds(worn, { item, profile }) or before_orbs(worn, item)
			.is_ok() or !worn.any(|other| other.class == item.class)

	## Whether an item is one of the worn ones, however each was read.
	holds : List(Item), { item : Item, profile : Verdict.Profile } -> Bool
	holds = |worn, { item, profile }| worn.any(|other| is_same_item(other, { item, profile }))

	## Puts the latest reading of a worn item in place of one without its own name, or one that
	## didn't tell which of its stats can't be changed.
	read_again : List(Item), { item : Item, profile : Verdict.Profile } -> List(Item)
	read_again = |worn, { item, profile }| {
		tells_more = |other|
			if other.is_unnamed() {
				True
			} else {
				item.modifiers.len() < other.modifiers.len()
					and item.stats.len() == other.stats.len()
			}
		worn.map(
			|other| if is_same_item(other, { item, profile }) and tells_more(other) {
				item
			} else {
				other
			},
		)
	}

	## What to call a worn item in a sentence. Two rings can be worn, so a ring goes by its name.
	your : Item -> Str
	your = |item|
		if (Kind.slots_for(item.class).len() == 1) "your ${Kind.called(item.class)}" else item.name

	## What stays on next to an item, and what comes off for it.
	beside : List(Item), { item : Item, profile : Verdict.Profile } -> Reach.Gear
	beside = |worn, { item, profile }| {
		replaced = Worn.replaced_by(worn, { item, profile })
		{ kept: worn.drop_if(|other| replaced.contains(other)), replaced }
	}

	## The first kind of gear with other stats than before, of the ones that name something. Other
	## gear without any of those changes nothing about it, unless it isn't identified, because then
	## it can have any. Flasks are left out, because they change nothing about the character.
	changed : List(Item), List(Item), { names : Str -> Bool } -> Try(Kind.Class, [NoneChanged])
	changed = |before, now, { names }| {
		told_by = |{ class, is_identified, stats, .. }| {
			class,
			is_identified,
			stats: stats.keep_if(|{ pattern, .. }| names(pattern.with_ascii_lowercased())),
		}
		tells_nothing = |{ class, is_identified, stats }|
			Kind.is_flask(class) or (is_identified and stats.is_empty())
		told_before = before.map(told_by).drop_if(tells_nothing)
		told_now = now.map(told_by).drop_if(tells_nothing)
		times_in = |told, one| told.count_if(|other| other == one)
		told_now.concat(told_before)
			.find_first(|one| times_in(told_before, one) != times_in(told_now, one))
			.map_ok(|{ class, .. }| class)
			.map_err(|_| NoneChanged)
	}

	## The score of everything an item would replace, or 0 for an empty slot.
	score_to_beat : List(Item), { item : Item, profile : Verdict.Profile } -> Dec
	score_to_beat = |worn, { item, profile }| {
		replaced = Worn.replaced_by(worn, { item, profile })
		Verdict.score_beside(replaced, { replaced, profile })
	}

	## Rings have two slots, so a new one replaces the one it beats by more.
	replaced_by : List(Item), { item : Item, profile : Verdict.Profile } -> List(Item)
	replaced_by = |worn, { item, profile }| {
		rivals = worn.keep_if(|other| Kind.compete(item.class, other.class))
		has_two_slots = Kind.slots_for(item.class).len() == 2
		match rivals {
			[_] if has_two_slots => []
			[first, second, ..] if has_two_slots =>
				if gain_over(second, { item, profile }) > gain_over(first, { item, profile }) {
					[second]
				} else {
					[first]
				}
			_ => rivals
		}
	}
}

## How much better than a worn item another one would be in its place.
gain_over : Item, { item : Item, profile : Verdict.Profile } -> Dec
gain_over = |other, { item, profile }| {
	score_there = |items| Verdict.score_beside(items, { replaced: [other], profile })
	score_there([item]) - score_there([other])
}

## The one of some items that surely became another one by using orbs on it.
before_orbs : List(Item), Item -> Try(Item, [Unsure])
before_orbs = |items, now|
	match items.keep_if(|item| item.is_before(now)) {
		[old] => Ok(old)
		_ => Err(Unsure)
	}

## Copied text has more detail than the screen, so this compares what both have. A yellow item keeps
## its name when it gains a stat, which can be one that adds nothing to its score.
is_same_item : Item, { item : Item, profile : Verdict.Profile } -> Bool
is_same_item = |one, { item: other, profile }| {
	has_same_name = one.class == other.class and one.shares_name(other)
	has_same_score = Verdict.score(one, profile) == Verdict.score(other, profile)
	has_changed = one.rarity == Rare and one.gained_stat(other)
	has_same_name and has_same_score and !has_changed and shared_stats_match(one, other)
}

## A stat that only one of them has can be one that was misread.
shared_stats_match : Item, Item -> Bool
shared_stats_match = |one, other| {
	stats_of = |item|
		item.stats.concat(item.granted_skill.map_ok(|skill| [Item.stat_of(skill)]) ?? [])
	stats_of(one).all(
		|stat| {
			shared = stats_of(other).keep_if(|known| Item.is_same_stat(known.pattern, stat.pattern))
			shared.is_empty() or shared.any(|known| known.value == stat.value)
		},
	)
}

ring : Str -> Item
ring = |life| test_item("Rings", life)

wand : Item
wand = test_item("Wands", "3")

test_item : Str, Str -> Item
test_item = |class, life| Fixture.item(
	\\Item Class: ${class}
	\\Rarity: Magic
	\\Thing
	\\--------
	\\+${life} to maximum Life
)

test_profile : Verdict.Profile
test_profile = { ..Fixture.profile, weights: [{ stat: "+# to maximum Life", weight: 1 }] }

expect Worn.wear([ring("5"), wand], { item: ring("9"), profile: test_profile }) == [
	ring("5"),
	wand,
	ring("9"),
]
expect Worn.wear([ring("5"), ring("9")], { item: ring("7"), profile: test_profile }) == [
	ring("9"),
	ring("7"),
]
expect Worn.wear([ring("5"), ring("9")], { item: ring("5"), profile: test_profile }) == [
	ring("9"),
	ring("5"),
]

# Gear with a stat for life that's put on, taken off or swapped has changed, and a flask or another
# order hasn't.
expect {
	flask = test_item("Life Flasks", "5")
	before = [ring("5"), ring("5"), wand]
	[
		[wand, ring("5"), ring("5")],
		[ring("5"), ring("5"), wand, flask],
		[ring("5"), ring("5")],
		[ring("5"), wand],
		[ring("5"), ring("5"), test_item("Wands", "4")],
		[ring("5"), ring("5"), wand, test_item("Belts", "4")],
	].map(|now| Worn.changed(before, now, { names: names_life })) == [
		Err(NoneChanged),
		Err(NoneChanged),
		Ok(Wands),
		Ok(Rings),
		Ok(Wands),
		Ok(Belts),
	]
}

names_life : Str -> Bool
names_life = |pattern| pattern.contains("life")

# What else it has makes no difference, unless it could have anything.
expect {
	belt = |lines| Fixture.item("Item Class: Belts\nRarity: Magic\nBelt\n--------\n${lines}")
	before = [ring("5"), belt("+5 to Strength")]
	[
		belt("+9 to Strength"),
		belt("+5 to Strength\n+5 to Maximum Life"),
		belt("Unidentified"),
	].map(|now| Worn.changed(before, [ring("5"), now], { names: names_life })) == [
		Err(NoneChanged),
		Ok(Belts),
		Ok(Belts),
	]
}

focus : Item
focus = test_item("Foci", "4")

staff : Item
staff = test_item("Staves", "6")

expect Worn.wear([wand, focus, ring("5")], { item: staff, profile: test_profile }) == [
	ring("5"),
	staff,
]
expect Worn.wear([staff], { item: wand, profile: test_profile }) == [wand]
expect Worn.wear([wand, focus], { item: test_item("Targes", "2"), profile: test_profile }) == [
	wand,
	test_item("Targes", "2"),
]
expect {
	other_ring = Fixture.item(
		\\Item Class: Rings
		\\Rarity: Magic
		\\THING
		\\--------
		\\5 to Maximum Life
	)
	Worn.wear([ring("5"), wand], { item: other_ring, profile: test_profile }).len() == 2
}

sceptre : Str, Str -> Item
sceptre = |skill_level, damage| Fixture.item(
	\\Item Class: Sceptres
	\\Rarity: Magic
	\\Coercive Rattling Sceptre
	\\--------
	\\Grants Skill: Level ${skill_level} Skeletal Warrior Minion
	\\Allies in your Presence deal ${damage}% increased Damage
)

expect Worn.wear(
	[sceptre("2", "32")],
	{ item: sceptre("3", "33"), profile: test_profile },
) == [sceptre("3", "33")]
expect Worn.holds([sceptre("3", "33")], { item: sceptre("3", "33"), profile: test_profile })
expect !Worn.holds([sceptre("3", "33")], { item: sceptre("2", "33"), profile: test_profile })
expect !Worn.holds([sceptre("3", "33")], { item: sceptre("3", "32"), profile: test_profile })
expect Worn.holds(
	[sceptre("3", "33")],
	{
		item: Fixture.item(
			\\Item Class: Sceptres
			\\Rarity: Magic
			\\COERCIVE RATTLING SCEPTRE
			\\--------
			\\[O Grants Skill: Level 3 Skeletal Warrior Minion
			\\A1lies in your Presence deal 33% increased Damage
		),
		profile: test_profile,
	},
)

yellow_ring : Str -> Item
yellow_ring = |stats|
	Fixture.item(
		\\Item Class: Rings
		\\Rarity: Rare
		\\Doom Loop
		\\Iron Ring
		\\--------
		\\${stats}
	)

# A yellow item that gained a stat has changed, even if the build has no use for that stat. One that
# seems to have lost a stat was misread.
expect {
	before = yellow_ring("+5 to maximum Life")
	now = yellow_ring("13% increased Evasion Rating\n+5 to maximum Life")
	wear = |worn, item| Worn.wear([worn], { item, profile: test_profile })
	[Worn.holds([before], { item: now, profile: test_profile }), wear(before, now) == [now]] == [
		False,
		True,
	]
}
expect {
	known = yellow_ring("13% increased Evasion Rating\n+5 to maximum Life")
	misread = yellow_ring("+5 to maximum Life")
	Worn.holds([known], { item: misread, profile: test_profile })
}

# Each stat of the worn item has to be among the new reading's, not the other way round.
expect {
	with_strength = |lines| Fixture.item(
		\\Item Class: Rings
		\\Rarity: Magic
		\\Thing
		\\--------
		\\${lines}
	)
	Worn.holds(
		[with_strength("+5 to Strength")],
		{ item: with_strength("+5 to Strength\n+7 to Strength"), profile: test_profile },
	)
}

expect {
	flask = |charges| Fixture.item(
		\\Item Class: Life Flasks
		\\Rarity: Normal
		\\Medium Life Flask
		\\--------
		\\Recovers 90 Life over 5 Seconds
		\\Currently has ${charges} Charges
	)
	Worn.holds([flask("65")], { item: flask("10"), profile: test_profile })
}
expect {
	reforged = Fixture.item(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Thing
		\\--------
		\\+3 to maximum Life (fractured)
	)
	Worn.read_again([ring("5"), wand], { item: reforged, profile: test_profile }) == [
		ring("5"),
		reforged,
	]
}
expect {
	reforged = Fixture.item(
		\\Item Class: Wands
		\\Rarity: Magic
		\\Thing
		\\--------
		\\+3 to maximum Life (fractured)
	)
	Worn.read_again([reforged], { item: wand, profile: test_profile }) == [reforged]
}

# The better of two rings is the one that changed here, so that goes instead of the weaker one.
# Looking at it again changes nothing, though the other could have become it too.
expect {
	iron_ring = |text| Fixture.item("Item Class: Rings\nRarity: ${text}")
	better = iron_ring("Magic\nHale Iron Ring\n--------\n+9 to maximum Life")
	yellow = iron_ring("Rare\nDoom Loop\nIron Ring\n--------\n+9 to maximum Life\n+5 to Strength")
	Worn.wear([better, ring("5")], { item: yellow, profile: test_profile }) == [ring("5"), yellow]
}
expect {
	iron_ring = |text| Fixture.item("Item Class: Rings\nRarity: ${text}")
	better = iron_ring("Magic\nHale Iron Ring\n--------\n+9 to maximum Life")
	white = iron_ring("Normal\nIron Ring")
	Worn.wear([white, better], { item: better, profile: test_profile }) == [white, better]
}

# Which of two rings was framed is only clear from the ring itself.
expect {
	places = [
		([ring("5"), wand], wand),
		([ring("5"), ring("9")], ring("9")),
		([wand], ring("5")),
		([ring("5"), ring("9")], test_item("Rings", "7")),
		([ring("5")], test_item("Rings", "7")),
	]
	places.map(|(worn, item)| Worn.is_place_clear(worn, { item, profile: test_profile })) == [
		True,
		True,
		True,
		False,
		False,
	]
}
expect Worn.beside([ring("9"), ring("5"), wand], { item: ring("50"), profile: test_profile }) == {
	kept: [ring("9"), wand],
	replaced: [ring("5")],
}
expect Worn.score_to_beat(
	[ring("9"), ring("5"), wand],
	{ item: ring("50"), profile: test_profile },
) == 5
expect Worn.score_to_beat([ring("9"), wand], { item: ring("50"), profile: test_profile }) == 0
expect Worn.score_to_beat([wand, focus, ring("5")], { item: staff, profile: test_profile }) == 7
expect Worn.score_to_beat([staff], { item: wand, profile: test_profile }) == 6

# A ring goes in the place where it adds more. Here, that's where no fire resistance is lost for
# cold that there's enough of, though the ring there has the higher score.
expect {
	magic_ring = |stats| Fixture.item("Item Class: Rings\nRarity: Magic\nThing\n--------\n${stats}")
	fire_ring = magic_ring("+25% to Fire Resistance")
	better_cold_ring = magic_ring("+30% to Cold Resistance")
	cold_ring = magic_ring("+27% to Cold Resistance")
	worn = [fire_ring, better_cold_ring]
	flat = {
		..test_profile,
		weights: ["Fire", "Cold"].map(
			|damage| { stat: "+#% to ${damage} Resistance", weight: 1 },
		),
	}
	resisting = |fire, cold| {
		known: [{ damage: Fire, percent: fire }, { damage: Cold, percent: cold }],
		enough: 30,
		source: Gear,
	}
	low_in_fire = { ..flat, resisted: resisting(25, 60) }
	beaten = |profile| (
		Worn.replaced_by(worn, { item: cold_ring, profile }),
		Worn.score_to_beat(worn, { item: cold_ring, profile }),
	)
	[beaten(flat), beaten(low_in_fire)] == [([fire_ring], 25), ([better_cold_ring], 15)]
}

# A yellow ring that's read without its own name is the one with its stats, and takes the name once
# that's read.
expect {
	unnamed = |stats| Fixture.item("Item Class: Rings\nRarity: Rare\nIron Ring\n--------\n${stats}")
	named = yellow_ring("+5 to maximum Life")
	about = |item| { item, profile: test_profile }
	same = unnamed("+5 to maximum Life")
	[
		Worn.holds([named], about(same)),
		Worn.holds([named], about(unnamed("+6 to maximum Life"))),
		Worn.read_again([same], about(named)) == [named],
		Worn.read_again([named], about(same)) == [named],
	] == [True, False, True, True]
}
