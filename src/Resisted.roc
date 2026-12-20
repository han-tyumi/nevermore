import Age
import Item

## How much more of a resistance is worth, going by how much of it there is.
Resisted :: [].{

	## A kind of damage that can be resisted.
	Damage : [Fire, Cold, Lightning, Chaos]

	## Resistances, as percentages that can be below 0.
	Known : List({ damage : Damage, percent : I64 })

	## The fire, cold and lightning resistance there is, how much of each is enough for now, and
	## where that was read. Without a number for one, all of it counts.
	Now : { known : Known, enough : I64, source : Source }

	## The character screen, and how long ago, or else what the worn gear adds up to.
	Source : [Screen(Age.Known), Gear]

	## What wearing an item in place of others does to a resistance that's worth a word.
	Change : [
		Raises({ lowest : List(Damage), source : Source }),
		Drops({ damage : Damage, to : I64, source : Source }),
		Overshoots({ damage : Damage, to : I64, enough : I64, source : Source }),
	]

	## Nothing is known, so every point counts in full.
	unknown : Now
	unknown = { known: [], enough: 0, source: Gear }

	## The share of a stat's weight that counts, from 0 to 1, with some items on in place of others.
	## A point of resistance counts in full up to what's enough, half from there to the cap, and not
	## at all past that. A stat that doesn't raise a known resistance counts in full.
	share : Str, { now : Now, items : List(Item), replaced : List(Item) } -> Dec
	share = |pattern, { now, items, replaced }| {
		shares = Resisted.raised_by(pattern).map(
			|damage|
				match now.known.find_first(|entry| entry.damage == damage) {
					Ok({ percent, .. }) => {
						from = percent - Resisted.given_by(replaced, damage)
						points = Resisted.given_by(items, damage)
						worth = worth_between(from, from + points, { enough: now.enough })
						worth / points.max(1).to_dec()
					}
					Err(NotFound) => 1
				},
		)
		if (shares.is_empty()) 1 else shares.sum() / shares.len().to_dec()
	}

	## The lowest resistances, if all three are known and an item raises one of those. While none is
	## lower than the rest, that's no reason to wear it.
	why_better : Now, { item : Item, replaced : List(Item) } -> Try(Change, [NothingToSay])
	why_better = |now, { item, replaced }| {
		{ damages, percent } = Resisted.lowest(now.known) ? |_| NothingToSay
		raised = after_swap(now, { item, replaced }).keep_if(|{ gain, .. }| gain > 0)
		is_raised = raised.any(|{ damage, .. }| damages.contains(damage))
		has_lowest = now.known.len() == 3 and damages.len() < 3
		if is_raised and has_lowest and percent < Resisted.cap {
			Ok(Raises({ lowest: damages, source: now.source }))
		} else {
			Err(NothingToSay)
		}
	}

	## The resistance that would end up lower than what's enough, or else the one that an item takes
	## furthest past that.
	why_worse : Now, { item : Item, replaced : List(Item) } -> Try(Change, [NothingToSay])
	why_worse = |{ enough, source, .. } as now, { item, replaced }| {
		swapped = after_swap(now, { item, replaced }).sort_by(|{ to, .. }| to)
		match swapped.find_first(|{ gain, to, .. }| gain < 0 and to < enough) {
			Ok({ damage, to, .. }) => Ok(Drops({ damage, to, source }))
			Err(NotFound) =>
				swapped
					.find_last(|{ gain, to, .. }| gain > 0 and to > enough)
					.map_ok(|{ damage, to, .. }| Overshoots({ damage, to, enough, source }))
					.map_err(|_| NothingToSay)
		}
	}

	## The fire, cold or lightning resistances that are lowest. Chaos resistance is left out,
	## because guides call it nice to have, but not expected.
	lowest : Known -> Try({ damages : List(Damage), percent : I64 }, [NoneKnown])
	lowest = |known| {
		elemental = known.drop_if(|{ damage, .. }| damage == Chaos)
		least = elemental.map(|{ percent, .. }| percent).min() ? |_| NoneKnown
		Ok({
			damages: elemental.keep_if(|{ percent, .. }| percent == least)
				.map(|{ damage, .. }| damage),
			percent: least,
		})
	}

	## How much of one resistance some items give together.
	given_by : List(Item), Damage -> I64
	given_by = |items, damage|
		items.join_map(|item| item.stats)
			.keep_if(|{ pattern, .. }| Resisted.raised_by(pattern).contains(damage))
			.map(|{ value, .. }| value)
			.sum()
			.to_i64_wrap()

	## The resistances that a stat raises.
	raised_by : Str -> List(Damage)
	raised_by = |pattern|
		if Item.is_same_stat(pattern, "+#% to all Elemental Resistances") {
			[Fire, Cold, Lightning]
		} else {
			stats = [pattern].concat(Item.halves_of(pattern))
			Resisted.every_damage.keep_if(
				|damage| stats.any(
					|stat| Item.is_same_stat(
						stat,
						"+#% to ${Resisted.damage_name(damage)} Resistance",
					),
				),
			)
		}

	## In the order the character screen shows them.
	every_damage : List(Damage)
	every_damage = [Fire, Cold, Lightning, Chaos]

	## A kind of damage as the game names it.
	damage_name : Damage -> Str
	damage_name = |damage|
		match damage {
			Fire => "Fire"
			Cold => "Cold"
			Lightning => "Lightning"
			Chaos => "Chaos"
		}

	## The most that fire, cold or lightning resistance can be, unless something raises it.
	cap : I64
	cap = 75
}

## How much of the points between two percentages counts.
worth_between : I64, I64, { enough : I64 } -> Dec
worth_between = |from, to, { enough }| {
	points_up_to = |limit| to.min(limit) - from.min(limit)
	(points_up_to(enough) + points_up_to(Resisted.cap)).to_dec() / 2
}

## The fire, cold and lightning resistance there would be with an item on in place of others.
after_swap :
	Resisted.Now,
	{ item : Item, replaced : List(Item) } -> List(
		{ damage : Resisted.Damage, gain : I64, to : I64 },
	)
after_swap = |{ known, .. }, { item, replaced }|
	known.map(
		|{ damage, percent }| {
			gain = Resisted.given_by([item], damage) - Resisted.given_by(replaced, damage)
			{ damage, gain, to: percent + gain }
		},
	)

fire_ring : Item
fire_ring = ring("+25% to Fire Resistance")

cold_ring : Item
cold_ring = ring("+27% to Cold Resistance")

ring : Str -> Item
ring = |stats|
	match Item.parse("Item Class: Rings\nRarity: Magic\nRing\n--------\n${stats}") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

## Fire, cold and lightning resistance, read just now in the campaign.
having : (I64, I64, I64) -> Resisted.Now
having = |(fire, cold, lightning)| {
	known: [
		{ damage: Fire, percent: fire },
		{ damage: Cold, percent: cold },
		{ damage: Lightning, percent: lightning },
	],
	enough: 30,
	source: Screen(Fresh),
}

# Chaos is never named as lowest, even when it's below the rest or the only one known.
expect Resisted.lowest([
	{ damage: Fire, percent: 6 },
	{ damage: Cold, percent: 18 },
	{ damage: Lightning, percent: 0 },
	{ damage: Chaos, percent: -20 },
]) == Ok({
	damages: [Lightning],
	percent: 0,
})
expect Resisted.lowest([{ damage: Chaos, percent: 0 }]) == Err(NoneKnown)
expect Resisted.lowest([
	{ damage: Fire, percent: 0 },
	{ damage: Lightning, percent: 0 },
	{ damage: Chaos, percent: 0 },
]) == Ok({
	damages: [Fire, Lightning],
	percent: 0,
})

# A stat can raise one resistance, two or three, and be misread a little. One that only names a
# resistance raises none.
expect [
	"+#% to Fire Resistance",
	"#% to Lightning Resistanc",
	"+#% to Cold and Chaos Resistances",
	"+#% to all Elemental Resistances",
	"#% increased Fire Damage",
	"Minions have +#% to Fire Resistance",
].map(Resisted.raised_by) == [
	[Fire],
	[Lightning],
	[Cold, Chaos],
	[Fire, Cold, Lightning],
	[],
	[],
]

expect {
	worn = [fire_ring, ring("+5% to all Elemental Resistances\n+3% to Fire and Cold Resistances")]
	[Fire, Cold, Lightning, Chaos].map(|damage| Resisted.given_by(worn, damage)) == [33, 8, 5, 0]
}

# A point counts in full up to 30%, half from there to 75%, and not at all past that. One of a
# resistance that isn't known, or of another stat, counts in full.
expect {
	fire_share = |percent| share_of("+#% to Fire Resistance", having((percent, 0, 0)))
	[-40, 5, 10, 30, 50, 60, 75, 90].map(fire_share) == [1, 1, 0.9, 0.5, 0.5, 0.3, 0, 0]
}
expect {
	stats = ["+#% to Fire Resistance", "+#% to Chaos Resistance", "+# to maximum Life"]
	[
		share_of("+#% to Fire Resistance", { ..having((90, 0, 0)), known: [] }),
		share_of("+#% to Chaos Resistance", having((90, 90, 90))),
		share_of("+# to maximum Life", having((90, 90, 90))),
	] == stats.map(|_| 1)
}

## How much of a stat counts on a ring with 25% of each resistance, with nothing in its place yet.
share_of : Str, Resisted.Now -> Dec
share_of = |pattern, now| {
	all = ring("+25% to all Elemental Resistances\n+25% to Chaos Resistance")
	Resisted.share(pattern, { now, items: [all], replaced: [] })
}

# In maps, every point up to the cap counts in full.
expect share_of("+#% to Fire Resistance", { ..having((50, 0, 0)), enough: 75 }) == 1

# A stat that raises three of them counts for as much as they do on average.
expect share_of("+#% to all Elemental Resistances", having((0, 30, 75))) == 0.5

# What an item replaces gives its own first.
expect {
	share = |replaced| Resisted.share(
		"+#% to Fire Resistance",
		{ now: having((42, 0, 0)), items: [fire_ring], replaced },
	)
	[share([]), share([fire_ring]), share([cold_ring])] == [0.5, 0.76, 0.5]
}

# An item is said to raise the lowest resistance when it gives more of it than what it replaces, and
# there's a lowest one that isn't at the cap.
expect {
	without_cold = {
		..having((26, 30, 41)),
		known: having((26, 30, 41)).known.drop_if(
			|{ damage, .. }| damage == Cold,
		),
	}
	said = |percents, { item, replaced }|
		Resisted.why_better(having(percents), { item, replaced })
			.map_ok(
				|change|
					match change {
						Raises({ lowest, .. }) => lowest
						_ => []
					},
			)
	[
		said((26, 30, 41), { item: fire_ring, replaced: [cold_ring] }),
		said((26, 26, 41), { item: fire_ring, replaced: [] }),
		said((30, 26, 41), { item: fire_ring, replaced: [] }),
		said((26, 30, 41), { item: fire_ring, replaced: [fire_ring] }),
		said((75, 80, 80), { item: fire_ring, replaced: [] }),
		said((0, 0, 0), { item: fire_ring, replaced: [] }),
		Resisted.why_better(without_cold, { item: fire_ring, replaced: [] }).map_ok(|_| []),
	] == [
		Ok([Fire]),
		Ok([Fire, Cold]),
		Err(NothingToSay),
		Err(NothingToSay),
		Err(NothingToSay),
		Err(NothingToSay),
		Err(NothingToSay),
	]
}

# An item that isn't worth it says which resistance would end up too low, with the lowest first, or
# else which one it takes past what's enough.
expect {
	said = |percents, { item, replaced }|
		Resisted.why_worse(having(percents), { item, replaced })
	both = ring("+20% to Fire Resistance\n+20% to Lightning Resistance")
	source = Screen(Fresh)
	[
		said((42, 40, 41), { item: cold_ring, replaced: [fire_ring] }),
		said((42, 40, 31), { item: cold_ring, replaced: [both] }),
		said((60, 40, 41), { item: cold_ring, replaced: [fire_ring] }),
		said((60, 40, 41), { item: both, replaced: [] }),
		said((60, 2, 41), { item: cold_ring, replaced: [] }),
	] == [
		Ok(Drops({ damage: Fire, to: 17, source })),
		Ok(Drops({ damage: Lightning, to: 11, source })),
		Ok(Overshoots({ damage: Cold, to: 67, enough: 30, source })),
		Ok(Overshoots({ damage: Fire, to: 80, enough: 30, source })),
		Err(NothingToSay),
	]
}
