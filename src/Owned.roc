import Age
import Fixture
import GemTab
import Item
import Squares
import Stash
import Verdict

## Keeps count of the orbs and remembers the runes, going by what the stash and bag show.
Owned :: [].{

	## What was last seen in the stash, whether every orb in it was counted in one look, and when
	## each was last counted and the runes last seen. The oldest count comes first. The gems are the
	## ones that were pointed at.
	InStash : {
		orbs : Verdict.Orbs,
		runes : List(Str),
		is_counted : Bool,
		counts : List({ orb : Verdict.Orb, at : Age.Moment }),
		runes_seen_at : Try(Age.Moment, [NeverRead]),
		gems : GemTab.Known,
	}

	## The orbs in the stash and bag together, and what's in the stash.
	Known : { orbs : Verdict.Orbs, in_stash : InStash }

	## Everything that says how many orbs there are: the open tab, the stacks in the bag that were
	## checked, a stack that was just read, and the orb that was just used, if any.
	Signs : {
		tab : List(Squares.Picture),
		bag : List(Item),
		stack : Try({ item : Item, is_in_bag : Bool }, [NoStack]),
		spent : Try(Verdict.Orb, [NoneSpent]),
		now : Age.Moment,
	}

	## Adds what was last seen in the stash to the stacks in the bag, for every orb there's news of.
	update : Known, Signs -> Known
	update = |before, { tab, bag, stack, spent, now }| {
		in_tab = Stash.count_orbs(tab)
		read = match stack {
			Ok({ item, .. }) => Verdict.orb_named(item.name)
				.map_ok(|orb| [{ orb, count: item.stack_size }]) ?? []
			Err(NoStack) => []
		}
		is_in_bag = stack.map_ok(|found| found.is_in_bag) ?? False
		seen_in_stash = if (is_in_bag) in_tab else read.concat(in_tab)
		in_bag = |orb|
			bag.keep_if(|item| item.name == Verdict.orb_name(orb)).map(|item| item.stack_size).sum()
		stashed = seen_in_stash.fold(
			before.in_stash.orbs,
			|orbs, { orb, count }| Verdict.with_count(orbs, { orb, count }),
		)
		news = read.concat(in_tab).map(|{ orb, .. }| orb)
		orbs = news.fold(
			before.orbs,
			|counted, orb| Verdict.with_count(
				counted,
				{ orb, count: Verdict.count_of(stashed, orb) + in_bag(orb) },
			),
		)

		# A stack in the bag says nothing about the ones in the stash, so that count stays as old as
		# it was.
		is_whole_count = |orb| {
			is_in_tab = in_tab.any(|counted| counted.orb == orb)
			!is_in_bag or is_in_tab or Verdict.count_of(stashed, orb) == 0
		}
		counts = news.keep_if(is_whole_count).fold(
			before.in_stash.counts,
			|known, orb| known.drop_if(|count| count.orb == orb).append({ orb, at: now }),
		)

		# A count from this look already leaves out the orb that was used.
		missed : Try(Verdict.Orb, [Counted])
		missed = match spent {
			Ok(orb) if !news.contains(orb) => Ok(orb)
			_ => Err(Counted)
		}
		runes_in_tab = Stash.find_runes(tab)
		runes = runes_in_tab.fold(
			before.in_stash.runes,
			|known, { rune, is_owned }| {
				others = known.drop_if(|other| other == rune)
				if (is_owned) others.append(rune) else others
			},
		)
		{
			orbs: missed.map_ok(|orb| Verdict.use_one(orbs, orb)) ?? orbs,
			in_stash: {
				orbs: match missed {
					Ok(orb) if in_bag(orb) == 0 => Verdict.use_one(stashed, orb)
					_ => stashed
				},
				runes,
				is_counted: before.in_stash.is_counted or in_tab.len() == Verdict.every_orb.len(),
				counts,
				runes_seen_at: if runes_in_tab.is_empty() {
					before.in_stash.runes_seen_at
				} else {
					Ok(now)
				},
				gems: before.in_stash.gems,
			},
		}
	}

	## How old the oldest count of some orbs is.
	count_age : InStash, { orbs : List(Verdict.Orb), now : Age.Moment } -> Age.Known
	count_age = |{ counts, .. }, { orbs, now }| {
		oldest = counts.find_first(|{ orb, .. }| orbs.contains(orb))
		read_at = oldest.map_ok(|{ at, .. }| at).map_err(|_| NeverRead)
		Age.of(read_at, { now, levels_it_lasts: levels_a_count_lasts })
	}

	## How old what's known about the runes in the stash is.
	runes_age : InStash, Age.Moment -> Age.Known
	runes_age = |{ runes_seen_at, .. }, now|
		Age.of(runes_seen_at, { now, levels_it_lasts: levels_runes_last })

	## Before any orb or rune was counted.
	nothing : Known
	nothing = {
		orbs: Verdict.no_orbs,
		in_stash: {
			orbs: Verdict.no_orbs,
			runes: [],
			is_counted: False,
			counts: [],
			runes_seen_at: Err(NeverRead),
			gems: [],
		},
	}
}

## Orbs drop all the time, and a few can be used up within a level without a look.
levels_a_count_lasts : U64
levels_a_count_lasts = 2

## Runes are found far less often than orbs.
levels_runes_last : U64
levels_runes_last = 5

after_tab : Owned.Known
after_tab = Owned.update(
	{ ..Owned.nothing, orbs: { ..Verdict.no_orbs, regal: 5 } },
	{ ..no_signs, tab: Fixture.stash_tabs.currency },
)

no_signs : Owned.Signs
no_signs = {
	tab: [],
	bag: [],
	stack: Err(NoStack),
	spent: Err(NoneSpent),
	now: at_level(8),
}

at_level : U64 -> Age.Moment
at_level = |level| { level: Ok(level), area_level: Err(Unsure), day: Err(Untold) }

expect after_tab.orbs == { ..Verdict.no_orbs, transmutation: 11, augmentation: 12 }
expect after_tab.in_stash.is_counted
expect Owned.update(after_tab, no_signs) == after_tab

transmutations_in_bag : List(Item)
transmutations_in_bag = stack_of("Orb of Transmutation", 3)

stack_of : Str, U64 -> List(Item)
stack_of = |orb, count| {
	copied =
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\${orb}
		\\--------
		\\Stack Size: ${count.to_str()}/40
	[Fixture.item(copied)]
}

# Stacks in the bag add to it, whichever of the two is seen last.
expect {
	signs = { ..no_signs, tab: Fixture.stash_tabs.currency, bag: transmutations_in_bag }
	Owned.update(Owned.nothing, signs).orbs.transmutation == 14
}

stack_read : Str, U64, { is_in_bag : Bool } -> Try({ item : Item, is_in_bag : Bool }, [NoStack])
stack_read = |orb, count, { is_in_bag }|
	stack_of(orb, count).first().map_ok(|item| { item, is_in_bag }).map_err(|_| NoStack)

expect {
	stack = stack_read("Orb of Transmutation", 3, { is_in_bag: True })
	counted = Owned.update(after_tab, { ..no_signs, bag: transmutations_in_bag, stack })
	counted.orbs == { ..after_tab.orbs, transmutation: 14 }
}
expect {
	stack = stack_read("Orb of Transmutation", 9, { is_in_bag: False })
	counted = Owned.update(after_tab, { ..no_signs, bag: transmutations_in_bag, stack })
	counted.orbs == { ..after_tab.orbs, transmutation: 12 }
}

# An orb that was used is taken off once, and not at all if the count was read since.
expect Owned.update(after_tab, { ..no_signs, spent: Ok(Augmentation) }).orbs.augmentation == 11
expect {
	signs = { ..no_signs, tab: Fixture.stash_tabs.currency, spent: Ok(Augmentation) }
	Owned.update(after_tab, signs).orbs.augmentation == 12
}

# Runes are remembered while another tab is open, until their own tab shows they're gone.
expect {
	after_runes = Owned.update(after_tab, { ..no_signs, tab: Fixture.stash_tabs.runes })
	after_runes.orbs == after_tab.orbs
}
expect {
	after_runes = Owned.update(after_tab, { ..no_signs, tab: Fixture.stash_tabs.runes })
	[after_tab, after_runes].map(|{ in_stash, .. }| in_stash.runes_seen_at) == [
		Err(NeverRead),
		Ok(at_level(8)),
	]
}
expect {
	after_runes = Owned.update(after_tab, { ..no_signs, tab: Fixture.stash_tabs.runes })
	names = Stash.runes.map(|rune| rune.name)
	after_currency = Owned.update(after_runes, { ..no_signs, tab: Fixture.stash_tabs.currency })
	after_currency.in_stash.runes == names
}
expect {
	after_runes = Owned.update(after_tab, { ..no_signs, tab: Fixture.stash_tabs.runes })
	dimmed = Stash.slots.get(4).map_ok(|slot| slot.dimmed) ?? []
	without_desert = Fixture.stash_tabs.runes.map_with_index(
		|picture, index| if (index == 4) dimmed.concat(picture.drop_first(12)) else picture,
	)
	names = Stash.runes.map(|rune| rune.name)
	after_desert = Owned.update(after_runes, { ..no_signs, tab: without_desert })
	after_desert.in_stash.runes == names.drop_first(1)
}

## How old the count of one orb is at level 11, after the tab was looked at at level 8 and then a
## stack of it was at level 10.
age_after_stack : { in_stash : U64, is_in_bag : Bool } -> Age.Known
age_after_stack = |{ in_stash, is_in_bag }| {
	before = {
		..after_tab,
		in_stash: {
			..after_tab.in_stash,
			orbs: { ..after_tab.in_stash.orbs, transmutation: in_stash },
		},
	}
	stack = stack_read("Orb of Transmutation", 3, { is_in_bag: is_in_bag })
	counted = Owned.update(before, { ..no_signs, stack, now: at_level(10) })
	Owned.count_age(counted.in_stash, { orbs: [Transmutation], now: at_level(11) })
}

# Pointing at a stack counts it again, unless it's in the bag and there were some in the stash too.
expect age_after_stack({ in_stash: 11, is_in_bag: False }) == Aged(AtLevel(10))
expect age_after_stack({ in_stash: 11, is_in_bag: True }) == Old(AtLevel(8))
expect age_after_stack({ in_stash: 0, is_in_bag: True }) == Aged(AtLevel(10))

# Of several orbs, the oldest count is the one to go by, whichever was counted first.
expect {
	stack = stack_read("Orb of Transmutation", 3, { is_in_bag: False })
	counted = Owned.update(after_tab, { ..no_signs, stack, now: at_level(10) })
	age_of = |orbs| Owned.count_age(counted.in_stash, { orbs, now: at_level(10) })
	[age_of([Transmutation]), age_of([Transmutation, Augmentation]), age_of([])] == [
		Fresh,
		Old(AtLevel(8)),
		NeverRead,
	]
}

# The whole tab counts every orb again, even the ones there are none of, and the one that's pointed
# at in the bag.
expect {
	stack = stack_read("Orb of Transmutation", 3, { is_in_bag: True })
	again = { ..no_signs, tab: Fixture.stash_tabs.currency, stack, now: at_level(10) }
	counted = Owned.update(after_tab, again)
	Owned.count_age(counted.in_stash, { orbs: Verdict.every_orb, now: at_level(10) }) == Fresh
}

# A count is old sooner than what's known about the runes.
expect {
	after_runes = Owned.update(after_tab, { ..no_signs, tab: Fixture.stash_tabs.runes })
	count_age_at = |level|
		Owned.count_age(after_tab.in_stash, { orbs: [Regal], now: at_level(level) })
	runes_age_at = |level| Owned.runes_age(after_runes.in_stash, at_level(level))
	[count_age_at(9), count_age_at(10), runes_age_at(12), runes_age_at(13)] == [
		Aged(AtLevel(8)),
		Old(AtLevel(8)),
		Aged(AtLevel(8)),
		Old(AtLevel(8)),
	]
}
