import Age
import Fixture
import Item
import Level
import Resistances
import Resisted
import Stash
import Verdict
import Worn

## Picks runes by the resistance to raise first.
Runes :: [].{

	## A rune to put in an item, and the resistance it raises. Text read off the screen doesn't tell
	## whether the socket is empty.
	Tip : {
		rune : Str,
		damage : Resisted.Damage,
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
				percent: percent + Resisted.given_by([item], damage)
					- Resisted.given_by(replaced, damage),
			},
		)
		{ rune, stat, .. } = best_to_raise(Resistances.to_raise(with_item_on))?
		damage = Runes.raised_by(stat) ? |_| NoneFits
		Ok({ rune: rune.name, damage, age, is_surely_empty })
	}

	## A rune, the gear to put it in, what it adds there, and what picking it went by.
	Use : { rune : Str, gear : Item, stat : Str, basis : Basis }

	## Whether to take the rune that's pointed at from a reward. The others can't be read, so the
	## better one may not be among them, and whether this one has a use too is worth knowing.
	Choice : [TakeIt(Use), TakeAnother({ better : Use, has_use : Bool })]

	## Whether to take a rune for one of these items, out of all the runes that are known.
	choose :
		Item,
		{
			gear : List(Item),
			level : Level.Known,
			resistances : Resistances.Current,
			profile : Verdict.Profile,
		} -> Try(Choice, [NotCompared])
	choose = |rune, { gear, level, resistances, profile }| {
		others = known_runes.drop_if(|other| other.name == rune.name)
		if others.len() == known_runes.len() {
			return Err(NotCompared)
		}
		best_of = |runes|
			Verdict.best_rune(
				Runes.lowest_first(runes, resistances),
				{ worn: gear, level, profile },
			)
		{ rune: best, item, stat } = best_of([rune].concat(others)) ? |_| NotCompared
		use = { rune: best.name, gear: item, stat, basis: Runes.basis(stat, resistances) }
		if best.name == rune.name {
			Ok(TakeIt(use))
		} else {
			Ok(TakeAnother({ better: use, has_use: best_of([rune]).is_ok() }))
		}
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

	## The only resistance that a stat raises.
	raised_by : Str -> Try(Resisted.Damage, [NoResistance])
	raised_by = |stat|
		match Resisted.raised_by(Item.stat_of(stat).pattern) {
			[only] => Ok(only)
			_ => Err(NoResistance)
		}
}

## The runes whose tooltips are known. The stash can't tell all of them by their pictures.
known_runes : List(Item)
known_runes = Stash.runes.concat([glacial_rune, iron_rune].keep_oks(Item.parse))

glacial_rune : Str
glacial_rune =
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Lesser Glacial Rune
	\\--------
	\\Martial Weapon: Adds 3 to 5 Cold Damage
	\\Wand or Staff: Gain 12% of Damage as Extra Cold Damage
	\\Armour: +10% to Cold Resistance

iron_rune : Str
iron_rune =
	\\Item Class: Stackable Currency
	\\Rarity: Currency
	\\Lesser Iron Rune
	\\--------
	\\Martial Weapon: 14% increased Physical Damage
	\\Wand or Staff: 25% increased Spell Damage
	\\Armour: 14% increased Armour, Evasion and Energy Shield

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
resisting : (I64, I64, I64) -> Resisted.Known
resisting = |(fire, cold, lightning)| [
	{ damage: Fire, percent: fire },
	{ damage: Cold, percent: cold },
	{ damage: Lightning, percent: lightning },
]

tip_with :
	Item, { worn : List(Item), resistances : Resisted.Known } -> Try(Runes.Tip, Runes.NoTip)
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
			["Martial Weapon", "Wand or Staff", "Armour"],
		],
	]
}

## Whether to take a rune with this name, for a wand and boots with a socket.
offered : Str, Resistances.Current -> Try(Runes.Choice, [NotCompared])
offered = |name, resistances| {
	rune = Fixture.item("Item Class: Stackable Currency\nRarity: Currency\n${name}")
	known = known_runes.find_first(|other| other.name == name) ?? rune
	weights = [
		{ stat: "+# to maximum Life", weight: 1 },
		{ stat: "#% increased Spell Damage", weight: 1 },
		{ stat: "+#% to Fire Resistance", weight: 3 },
		{ stat: "+#% to Cold Resistance", weight: 3 },
	]
	profile = { ..test_profile, weights }
	gear = [socketed("Wands", ""), socketed("Boots", "")]
	Runes.choose(known, { gear, level: Ok(8), resistances, profile })
}

## What it's best to take.
best_offered : Try(Runes.Choice, [NotCompared]) -> Str
best_offered = |choice|
	match choice {
		Ok(TakeIt({ rune, gear, stat, .. })) => "${rune}, ${gear.class.name()}: ${stat}"
		Ok(TakeAnother({ better, has_use })) =>
			"Not this, but ${better.rune}${if (has_use) ". This one would do" else ""}"
		Err(NotCompared) => "Not compared"
	}

# The rune that does most for the gear is the one to take, where of the resistances only the lowest
# counts. One that isn't known can't be ranked.
expect {
	low_in = |percents| Ok({ known: resisting(percents), age: Fresh })
	names = ["Desert", "Glacial", "Iron", "Vision"].map(|kind| "Lesser ${kind} Rune")
	choices = |percents| names.map(|name| best_offered(offered(name, low_in(percents))))
	[choices((6, 20, 20)), choices((20, 6, 20))] == [
		[
			"Lesser Desert Rune, Boots: +10% to Fire Resistance",
			"Not this, but Lesser Desert Rune",
			"Not this, but Lesser Desert Rune. This one would do",
			"Not compared",
		],
		[
			"Not this, but Lesser Glacial Rune",
			"Lesser Glacial Rune, Boots: +10% to Cold Resistance",
			"Not this, but Lesser Glacial Rune. This one would do",
			"Not compared",
		],
	]
}

# It's told what picking it went by, which can be missing.
expect {
	basis = |resistances|
		match offered("Lesser Desert Rune", resistances) {
			Ok(TakeIt(use)) => Ok(use.basis)
			_ => Err(NotTaken)
		}
	[basis(Ok({ known: resisting((6, 20, 20)), age: Fresh })), basis(Err(NeverRead))] == [
		Ok(Lowest(Fresh)),
		Ok(LookFirst(NeverRead)),
	]
}
