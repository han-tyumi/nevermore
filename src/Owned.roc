import Fixture
import Item
import Squares
import Stash
import Verdict

## Keeps count of the orbs and remembers the runes, going by what the stash and bag show.
Owned :: [].{

	## What was last seen in the stash, whether every orb in it was counted in one look, and whether
	## the runes were ever seen.
	InStash : { orbs : Verdict.Orbs, runes : List(Str), is_counted : Bool, has_seen_runes : Bool }

	## The orbs in the stash and bag together, and what's in the stash.
	Known : { orbs : Verdict.Orbs, in_stash : InStash }

	## Everything that says how many orbs there are: the open tab, the stacks in the bag that were
	## checked, a stack that was just read, and the orb that was just used, if any.
	Signs : {
		tab : List(Squares.Picture),
		bag : List(Item),
		stack : Try({ item : Item, is_in_bag : Bool }, [NoStack]),
		spent : Try(Verdict.Orb, [NoneSpent]),
	}

	## Adds what was last seen in the stash to the stacks in the bag, for every orb there's news of.
	update : Known, Signs -> Known
	update = |before, { tab, bag, stack, spent }| {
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
				has_seen_runes: before.in_stash.has_seen_runes or !runes_in_tab.is_empty(),
			},
		}
	}

	## Before any orb or rune was counted.
	nothing : Known
	nothing = {
		orbs: Verdict.no_orbs,
		in_stash: { orbs: Verdict.no_orbs, runes: [], is_counted: False, has_seen_runes: False },
	}
}

after_tab : Owned.Known
after_tab = Owned.update(
	{ ..Owned.nothing, orbs: { ..Verdict.no_orbs, regal: 5 } },
	{ ..no_signs, tab: Fixture.stash_tabs.currency },
)

no_signs : Owned.Signs
no_signs = { tab: [], bag: [], stack: Err(NoStack), spent: Err(NoneSpent) }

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
	[after_tab, after_runes].map(|{ in_stash, .. }| in_stash.has_seen_runes) == [False, True]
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
