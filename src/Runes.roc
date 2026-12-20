import Age
import Fixture
import Item
import Level
import Resistances
import Stash
import Verdict
import Worn

## Picks runes by the resistance to raise first.
Runes :: [].{

	## A rune to put in an item, and the resistance it raises. Text read off the screen doesn't tell
	## whether the socket is empty.
	Tip : {
		rune : Str,
		damage : Resistances.Damage,
		age : Age.Known,
		is_surely_empty : Bool,
	}

	## Why there's no tip. A socket that a rune could go in is worth a look at the resistances.
	NoTip : [NoneFits, LookFirst({ why : Resistances.WhyLook, is_surely_empty : Bool })]

	## The rune for an item's socket, by the resistance that's lowest with the item on. Like any
	## rune, it's only for an item worth keeping, and only if the build wants what it adds.
	tip_for :
		Item,
		{
			worn : List(Item),
			level : Level.Known,
			resistances : Resistances.Current,
			profile : Verdict.Profile,
		} -> Try(Tip, NoTip)
	tip_for = |item, { worn, level, resistances, profile }| {
		is_surely_empty = item.socket == Empty
		best_to_raise = |damages| {
			is_raised = |{ stat, .. }|
				Runes.raised_by(stat).map_ok(|damage| damages.contains(damage)) ?? False
			runes = known_runes.map(
				|rune| { ..rune, rune_effects: rune.rune_effects.keep_if(is_raised) },
			)
			Verdict.best_rune(runes, { worn: [item], level, profile })
		}
		{ known, age } = match resistances {
			Ok(current) => current
			Err(why) => {
				_ = best_to_raise([Fire, Cold, Lightning])?
				return Err(LookFirst({ why, is_surely_empty }))
			}
		}
		replaced = Worn.replaced_by(worn, { item, profile })
		with_item_on = known.map(
			|{ damage, percent }| {
				damage,
				percent: percent + given_by([item], damage) - given_by(replaced, damage),
			},
		)
		{ rune, stat, .. } = best_to_raise(Resistances.to_raise(with_item_on))?
		damage = Runes.raised_by(stat) ? |_| NoneFits
		Ok({ rune: rune.name, damage, age, is_surely_empty })
	}

	## The same runes without what raises another resistance than the lowest, so that no socket goes
	## to one that can wait.
	lowest_first : List(Item), Resistances.Current -> List(Item)
	lowest_first = |runes, resistances| {
		to_raise = resistances.map_ok(|{ known, .. }| Resistances.to_raise(known)) ?? []
		can_wait = |{ stat, .. }|
			Runes.raised_by(stat).map_ok(|damage| !to_raise.contains(damage)) ?? False
		if to_raise.is_empty() {
			runes
		} else {
			runes.map(|rune| { ..rune, rune_effects: rune.rune_effects.drop_if(can_wait) })
		}
	}

	## What picking a rune for its stat went by.
	Basis : [NoResistance, Lowest(Age.Known), LookFirst(Resistances.WhyLook)]

	## What picking a rune for this stat went by.
	basis : Str, Resistances.Current -> Basis
	basis = |stat, resistances|
		match (Runes.raised_by(stat), resistances) {
			(Err(NoResistance), _) => NoResistance
			(Ok(_), Ok({ age, .. })) => Lowest(age)
			(Ok(_), Err(why)) => LookFirst(why)
		}

	## The resistance that a stat raises.
	raised_by : Str -> Try(Resistances.Damage, [NoResistance])
	raised_by = |stat|
		Resistances.damage_types
			.find_first(|damage| Item.is_same_stat(Item.stat_of(stat).pattern, pattern_of(damage)))
			.map_err(|_| NoResistance)
}

## How much of one resistance some items give together. What they give to all of them is left out,
## because it doesn't change which is lowest.
given_by : List(Item), Resistances.Damage -> I64
given_by = |items, damage|
	items.join_map(|item| item.stats)
		.keep_if(|{ pattern, .. }| Item.is_same_stat(pattern, pattern_of(damage)))
		.map(|{ value, .. }| value)
		.sum()
		.to_i64_wrap()

pattern_of : Resistances.Damage -> Str
pattern_of = |damage| "+#% to ${Resistances.damage_name(damage)} Resistance"

## The runes whose tooltips are known. The stash can't tell all of them by their pictures.
known_runes : List(Item)
known_runes = Stash.runes.concat([glacial_rune].keep_oks(Item.parse))

glacial_rune : Str
glacial_rune =
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Lesser Glacial Rune
	\\--------
	\\Martial Weapon: Adds 3 to 5 Cold Damage
	\\Wand or Staff: Gain 12% of Damage as Extra Cold Damage
	\\Armour: +10% to Cold Resistance

## An item with two good stats, a socket, and whatever else is given.
socketed : Str, Str -> Item
socketed = |class, others| Fixture.item(
	\\Item Class: ${class}
	\\Rarity: Rare
	\\Thing
	\\Thing
	\\--------
	\\Sockets: S
	\\+5 to maximum Life
	\\+6 to maximum Life${others}
)

## Fire, cold and lightning resistance.
resisting : (I64, I64, I64) -> Resistances.Known
resisting = |(fire, cold, lightning)| [
	{ damage: Fire, percent: fire },
	{ damage: Cold, percent: cold },
	{ damage: Lightning, percent: lightning },
]

tip_with :
	Item, { worn : List(Item), resistances : Resistances.Known } -> Try(Runes.Tip, Runes.NoTip)
tip_with = |item, { worn, resistances }|
	Runes.tip_for(
		item,
		{
			worn,
			level: Ok(8),
			resistances: Ok({ known: resistances, age: Fresh }),
			profile: test_profile,
		},
	)

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: [
		{ class: Boots, needs_energy_shield: False },
		{ class: Wands, needs_energy_shield: False },
	],
	weights: [
		{ stat: "+# to maximum Life", weight: 1 },
		{ stat: "+# to Intelligence", weight: 9 },
		{ stat: "Gain #% of Damage as Extra Cold Damage", weight: 1 },
		{ stat: "+#% to Fire Resistance", weight: 1 },
		{ stat: "+#% to Cold Resistance", weight: 1 },
		{ stat: "+#% to Lightning Resistance", weight: 1 },
	],
}

# Each resistance has its own rune. Intelligence is worth more to this build, but comes after them.
expect {
	boots = socketed("Boots", "")
	[(6, 18, 20), (20, 6, 18), (18, 20, 6)].map(
		|percents| {
			tip = tip_with(boots, { worn: [boots], resistances: resisting(percents) })
			tip.map_ok(|{ rune, damage, .. }| (rune, damage))
		},
	) == [
		Ok(("Lesser Desert Rune", Fire)),
		Ok(("Lesser Glacial Rune", Cold)),
		Ok(("Lesser Storm Rune", Lightning)),
	]
}

# Nothing is said once the resistances are all at the cap.
expect {
	boots = socketed("Boots", "")
	has_tip = |resistances| tip_with(boots, { worn: [boots], resistances }).is_ok()
	[resisting((75, 75, 75)), resisting((75, 74, 75))].map(has_tip) == [False, True]
}

# Until they can be gone by, they're worth a look for a socket that a rune could go in, and for no
# other item.
expect {
	tip_without = |item|
		Runes.tip_for(
			item,
			{ worn: [item], level: Ok(8), resistances: Err(NeverRead), profile: test_profile },
		)
	boots = socketed("Boots", "")
	[
		boots,
		socketed("Boots", "\nItem Level: 5"),
		{ ..boots, socket: NoSocket },
		{ ..boots, socket: Filled },
		socketed("Wands", ""),
	].map(tip_without) == [
		Err(LookFirst({ why: NeverRead, is_surely_empty: False })),
		Err(LookFirst({ why: NeverRead, is_surely_empty: True })),
		Err(NoneFits),
		Err(NoneFits),
		Err(NoneFits),
	]
}

# A rune for a resistance went by the lowest, and one for anything else didn't.
expect {
	read = Ok({ known: resisting((6, 18, 20)), age: Aged(AtLevel(7)) })
	[
		Runes.basis("+10% to Fire Resistance", read),
		Runes.basis("+10% to Fire Resistance", Err(NeverRead)),
		Runes.basis("+9 to Intelligence", Err(NeverRead)),
	] == [Lowest(Aged(AtLevel(7))), LookFirst(NeverRead), NoResistance]
}

# In a wand the same rune raises damage instead, and an item without a socket has no room for one.
expect {
	boots = socketed("Boots", "")
	plain = { ..boots, socket: NoSocket }
	[socketed("Wands", ""), plain, { ..boots, socket: Filled }].all(
		|item| tip_with(item, { worn: [item], resistances: resisting((20, 6, 20)) }).is_err(),
	)
}

# Only copied text tells that the socket is empty.
expect {
	is_sure = |others| {
		boots = socketed("Boots", others)
		tip_with(boots, { worn: [boots], resistances: resisting((20, 6, 20)) }).map_ok(
			|tip| tip.is_surely_empty,
		)
	}
	["", "\nItem Level: 5"].map(is_sure) == [Ok(False), Ok(True)]
}

# What new boots give counts, and so does what comes off for them.
expect {
	raised = |new, old| {
		tip = tip_with(
			socketed("Boots", new),
			{ worn: [socketed("Boots", old)], resistances: resisting((20, 25, 40)) },
		)
		tip.map_ok(|{ damage, .. }| damage)
	}
	[
		raised("", ""),
		raised("\n+9% to Fire Resistance", ""),
		raised("", "\n+9% to Cold Resistance"),
	] == [Ok(Fire), Ok(Cold), Ok(Cold)]
}

# An item that has the stat already could have the rune in it.
expect {
	boots = socketed("Boots", "\n+10% to Cold Resistance")
	tip_with(boots, { worn: [boots], resistances: resisting((20, 6, 20)) }) == Err(NoneFits)
}

# Only another resistance can wait. What a rune does to a weapon stays.
expect {
	effects = |resistances|
		Runes.lowest_first(known_runes, Ok({ known: resistances, age: Fresh })).map(
			|rune| rune.rune_effects.map(|{ gear, .. }| gear),
		)
	everything = [
		["Martial Weapon", "Wand or Staff", "Armour"],
		["Martial Weapon", "Wand or Staff", "Armour"],
		["All Equipment"],
		["All Equipment"],
		["Martial Weapon", "Wand or Staff", "Armour"],
	]
	[[], resisting((75, 75, 75)), resisting((20, 6, 20))].map(effects) == [
		everything,
		everything,
		[
			["Martial Weapon", "Wand or Staff"],
			["Martial Weapon", "Wand or Staff"],
			["All Equipment"],
			["All Equipment"],
			["Martial Weapon", "Wand or Staff", "Armour"],
		],
	]
}
