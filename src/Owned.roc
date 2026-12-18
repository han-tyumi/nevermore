import Item
import Squares
import Stash
import Verdict
import "screens/stash_tabs.json" as stash_tabs_text : Str

## Keeps count of the orbs and remembers the runes, going by what the stash and bag show.
Owned := [].{

	## What was last seen in the stash, whether every orb in it was counted in one look, and whether
	## the runes were ever seen.
	InStash : { orbs : Verdict.Orbs, runes : List(Str), is_counted : Bool, has_seen_runes : Bool }

	## The orbs in the stash and bag together, and what's in the stash.
	Known : { orbs : Verdict.Orbs, in_stash : InStash }

	nothing : Known
	nothing = { orbs: Verdict.no_orbs, in_stash: { orbs: Verdict.no_orbs, runes: [], is_counted: False, has_seen_runes: False } }

	## Everything that says how many orbs there are: the open tab, the stacks in the bag that were
	## checked, a stack that was just read, and the orb that was just used, if any.
	Signs : { tab : List(Squares.Picture), bag : List(Item), stack : Try({ item : Item, is_in_bag : Bool }, [NoStack]), spent : Try(Verdict.Orb, [NoneSpent]) }

	## Adds what was last seen in the stash to the stacks in the bag, for every orb there's news of.
	update : Known, Signs -> Known
	update = |before, { tab, bag, stack, spent }| {
		in_tab = Stash.count_orbs(tab).keep_oks(|{ orb, count }| Verdict.orb_named(orb).map_ok(|known| { orb: known, count }))
		read = match stack {
			Ok({ item, .. }) => Verdict.orb_named(item.name).map_ok(|orb| [{ orb, count: item.stack_size }]).ok_or([])
			Err(NoStack) => []
		}
		is_in_bag = stack.map_ok(|found| found.is_in_bag).ok_or(False)
		seen_in_stash = if (is_in_bag) in_tab else read.concat(in_tab)
		in_bag = |orb| bag.keep_if(|item| item.name == Verdict.orb_name(orb)).map(|item| item.stack_size).sum()
		stashed = seen_in_stash.fold(before.in_stash.orbs, |orbs, { orb, count }| Verdict.with_count(orbs, orb, count))
		news = read.concat(in_tab).map(|{ orb, .. }| orb)
		orbs = news.fold(before.orbs, |counted, orb| Verdict.with_count(counted, orb, Verdict.count_of(stashed, orb) + in_bag(orb)))

		# A count from this look already leaves out the orb that was used.
		missed : Try(Verdict.Orb, [Counted])
		missed = match spent {
			Ok(orb) if !(news.contains(orb)) => Ok(orb)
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
			orbs: missed.map_ok(|orb| Verdict.use_one(orbs, orb)).ok_or(orbs),
			in_stash: {
				orbs: match missed {
					Ok(orb) if in_bag(orb) == 0 => Verdict.use_one(stashed, orb)
					_ => stashed
				},
				runes,
				is_counted: before.in_stash.is_counted or in_tab.len() == Verdict.every_orb.len(),
				has_seen_runes: before.in_stash.has_seen_runes or !(runes_in_tab.is_empty()),
			},
		}
	}
}

## The currency tab has 11 Transmutation, 12 Augmentation and nothing else, and the other tab has runes.
tabs : { currency : List(Squares.Picture), runes : List(Squares.Picture) }
tabs = {
	parsed : Try({ currency : List(Squares.Picture), runes : List(Squares.Picture) }, [InvalidJson(Str)])
	parsed = Json.parse(stash_tabs_text)
	parsed.ok_or({ currency: [], runes: [] })
}

stack_of : Str, U64 -> List(Item)
stack_of = |orb, count| [Item.parse("Item Class: Stackable Currency\nRarity: Currency\n${orb}\n--------\nStack Size: ${count.to_str()}/40")].keep_oks(|item| item)

no_signs : Owned.Signs
no_signs = { tab: [], bag: [], stack: Err(NoStack), spent: Err(NoneSpent) }

stack_read : Str, U64, { is_in_bag : Bool } -> Try({ item : Item, is_in_bag : Bool }, [NoStack])
stack_read = |orb, count, { is_in_bag }| stack_of(orb, count).first().map_ok(|item| { item, is_in_bag }).map_err(|_| NoStack)

after_tab : Owned.Known
after_tab = Owned.update({ ..Owned.nothing, orbs: { ..Verdict.no_orbs, regal: 5 } }, { ..no_signs, tab: tabs.currency })

expect after_tab.orbs == { ..Verdict.no_orbs, transmutation: 11, augmentation: 12 }
expect after_tab.in_stash.is_counted
expect Owned.update(after_tab, no_signs) == after_tab

# Stacks in the bag add to it, whichever of the two is seen last.
expect Owned.update(Owned.nothing, { ..no_signs, tab: tabs.currency, bag: stack_of("Orb of Transmutation", 3) }).orbs.transmutation == 14
expect Owned.update(after_tab, { ..no_signs, bag: stack_of("Orb of Transmutation", 3), stack: stack_read("Orb of Transmutation", 3, { is_in_bag: True }) }).orbs == { ..after_tab.orbs, transmutation: 14 }
expect Owned.update(after_tab, { ..no_signs, bag: stack_of("Orb of Transmutation", 3), stack: stack_read("Orb of Transmutation", 9, { is_in_bag: False }) }).orbs == { ..after_tab.orbs, transmutation: 12 }

# An orb that was used is taken off once, and not at all if the count was read since.
expect Owned.update(after_tab, { ..no_signs, spent: Ok(Augmentation) }).orbs.augmentation == 11
expect Owned.update(after_tab, { ..no_signs, tab: tabs.currency, spent: Ok(Augmentation) }).orbs.augmentation == 12

# Runes are remembered while another tab is open, until their own tab shows they're gone.
expect {
	after_runes = Owned.update(after_tab, { ..no_signs, tab: tabs.runes })
	without_desert = tabs.runes.map_with_index(|picture, index| if (index == 4) Stash.slots.get(index).map_ok(|slot| slot.dimmed).ok_or([]).concat(picture.drop_first(12)) else picture)
	names = Stash.runes.map(|rune| rune.name)
	after_runes.orbs == after_tab.orbs
		and [after_tab, after_runes].map(|{ in_stash, .. }| in_stash.has_seen_runes) == [False, True]
		and Owned.update(after_runes, { ..no_signs, tab: tabs.currency }).in_stash.runes == names
		and Owned.update(after_runes, { ..no_signs, tab: without_desert }).in_stash.runes == names.drop_first(1)
}
