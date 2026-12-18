import Bag
import Color
import Digits
import Fixture
import Gear
import Gems
import Item
import Kind
import Level
import Likeness
import Options
import Owned
import Ready
import Resistances
import Sight
import Squares
import Stash
import Tooltip
import Trip
import Verdict
import Worn

## Everything that's remembered from one press to the next, and how it's saved. The level and area
## come from the game's log, and the options from its settings file. The area and options aren't
## saved, because each press reads them again. The options that a card has suggested are, so that's
## only once. Resistances come from gear, so they're forgotten when what's worn changes. The level
## at the last look at a seller's gear tells whether a seller may have new things since.
Memory := {
	level : Level.Known,
	area : Try(Ready.Area, [Unsure]),
	orbs : Verdict.Orbs,
	in_stash : Owned.InStash,
	worn : List(Item),
	pictures : List(Gear.SlotPicture),
	bag : Bag.Remembered,
	likenesses : List(Likeness.Known),
	can_salvage : Bool,
	options : Options,
	suggested : List(Str),
	resistances : Resistances.Known,
	skill_levels : Gems.Known,
	seller_seen_at : Try(U64, [NeverSeen]),
}.{
	is_eq : _

	## What a look at the screen leaves behind: what's remembered from then on, the gear slots that
	## have to be pointed at, and where the checked items are that should still be there and that
	## can be seen. The unchecked ones that are known not to be for the build don't count as
	## unchecked. Those that show an empty socket are apart from the rest, because they're for the
	## salvage bench.
	Looked : {
		memory : Memory,
		unsure_of : List(Kind.Slot),
		still_there : List(Squares.Place),
		in_sight : List(Squares.Place),
		not_for_build : List(Squares.Place),
		with_empty_socket : List(Squares.Place),
		has_unchecked : Bool,
	}

	## Brings everything up to date with the screen.
	after_look : Memory, Sight.Seen, { profile : Verdict.Profile, trip : Trip.Known } -> Looked
	after_look = |before, shown, { profile, trip }| {
		crafted = crafted_item(before, { seen: shown, profile })
		seen = if (crafted == Ok(Worn)) { ..shown, worn: shown.owned } else shown
		bag_before = match (crafted, shown.owned) {
			(Ok(InBag(place)), Ok(item)) => {
				..before.bag,
				checked: before.bag.checked.map(
					|entry| if (entry.place == place) { ..entry, item } else entry,
				),
			}
			_ => before.bag
		}
		in_bag = if (seen.purpose.is_ok()) Squares.without_greyed_out(
			seen.bag,
			bag_before.checked,
		) else seen.bag
		read =
			if (seen.owned == seen.worn) Err(NothingRead) else seen.owned.map_err(|_| NothingRead)
		checked = Bag.sync(
			bag_before,
			{
				seen: in_bag,
				covered: { areas: seen.covered, panel_side: seen.panel_side },
				moment: { gold: seen.gold, trip },
				read,
			},
		)
		in_sight = checked.in_sight.map(|entry| entry.place)
		bag = Bag.recount(
			checked.remembered,
			numbers_on_stacks(before, seen.stash).keep_if(|{ place, .. }| in_sight.contains(place)),
		)
		gear = gear_after(before, seen, { gone: checked.gone, profile })
		just_read = if (read.is_ok()) bag.checked.keep_if(
			|entry| Ok(entry.place) == Squares.pointed_at(in_bag),
		) else []
		likenesses = just_read.fold(before.likenesses, Likeness.remember)
		not_for_build = Likeness.not_for_build(
			likenesses,
			{ squares: in_bag.squares, unchecked: checked.unchecked, profile },
		)
		with_empty_socket = if (before.options.sockets() == Shown) not_for_build.keep_if(
			|place| Squares.has_empty_socket(in_bag.squares, place),
		) else []
		{ orbs, in_stash } = owned_after(before, seen, { bag, crafted, profile })
		still_true = if (gear.remembered.worn == before.worn) before.resistances else []
		shows_sellers_gear =
			seen.purpose == Ok(Sell) and !seen.sells_random and seen.random_item.is_err()
		seller_seen_at = match before.level {
			Ok(level) if shows_sellers_gear => Ok(level)
			_ => before.seller_seen_at
		}
		{
			memory: {
				..before,
				orbs,
				in_stash,
				worn: gear.remembered.worn,
				pictures: gear.remembered.pictures,
				bag,
				likenesses,
				can_salvage: before.can_salvage or seen.is_salvage_bench_near,
				resistances: Resistances.update(still_true, seen.resistances ?? []),
				skill_levels: Gems.remember(before.skill_levels, seen.skill_rows),
				seller_seen_at,
			},
			unsure_of: gear.unsure_of,
			still_there: checked.still_there.map(|entry| entry.place),
			in_sight,
			not_for_build: not_for_build.drop_if(|place| with_empty_socket.contains(place)),
			with_empty_socket,
			has_unchecked: checked.unchecked.any(
				|square| !not_for_build.any(|place| Squares.overlap(place, square)),
			),
		}
	}

	## Adds what an item the game copied tells, which may be one that's being put on.
	after_copy : Memory, Item, { profile : Verdict.Profile, puts_on : Bool } -> Memory
	after_copy = |before, item, { profile, puts_on }| {
		wears = puts_on and Kind.is_gear(item.class)
		bag = before.bag.checked.map(|entry| entry.item)

		# Copied text doesn't say where the stack is.
		stack = Ok({ item, is_in_bag: bag.any(|other| other.name == item.name) })
		{ orbs, in_stash } = Owned.update(
			{ orbs: before.orbs, in_stash: before.in_stash },
			{
				tab: [],
				bag,
				stack,
				spent: if (wears) Verdict.spent_orb(
					{ known: before.worn, now: item },
				) else Err(NoneSpent),
			},
		)
		{
			..before,
			worn: if (wears) Worn.wear(before.worn, { item, profile }) else before.worn,
			orbs,
			in_stash,
			resistances: if (wears) [] else before.resistances,
		}
	}

	## Where the bag had stacks of orbs, which count along with the ones in the currency tab.
	orb_places : Memory -> List(Squares.Place)
	orb_places = |{ bag, .. }| Bag.stacks_of(bag, Verdict.every_orb.map(Verdict.orb_name))

	## Items are saved as the text they were read from, so they're read afresh each time.
	to_saved : Memory -> Str
	to_saved = |memory| {
		{ level, orbs, in_stash, worn, pictures, bag, likenesses, .. } = memory
		{ can_salvage, suggested, resistances, skill_levels, seller_seen_at, .. } = memory
		{ runes, is_counted, has_seen_runes, .. } = in_stash
		saved : Saved
		saved = {
			version: saved_version,
			level,
			orbs,
			in_stash: { orbs: in_stash.orbs, runes, is_counted, has_seen_runes },
			worn: worn.map(|item| item.text),
			pictures,
			bag: {
				gold: bag.gold,
				trip: bag.trip,
				checked: bag.checked.map(
					|{ item, place, picture, lookalikes }| {
						text: item.text,
						place,
						picture,
						lookalikes,
					},
				),
			},
			likenesses,
			can_salvage,
			suggested,
			resistances,
			skill_levels,
			seller_seen_at,
		}
		Json.to_str(saved)
	}

	## What a first start remembers: nothing.
	fresh : Memory
	fresh = remembered(Saved.{})

	## Reads what was saved, or starts afresh.
	from_saved : Str -> Memory
	from_saved = |text| Memory.read_saved(text) ?? Memory.fresh

	## Reads what was saved, or says why it can't.
	read_saved : Str -> Try(Memory, [NotUnderstood(Str), Newer(U64)])
	read_saved = |text| {
		parsed : Try(Saved, [InvalidJson(Str)])
		parsed = Json.parse(text)
		match parsed {
			Ok(saved) if saved.version > saved_version => Err(Newer(saved.version))
			Ok(saved) => Ok(remembered(saved))
			Err(InvalidJson(problem)) => Err(NotUnderstood(problem))
		}
	}
}

## A newer version can save things differently, so its files aren't read.
saved_version : U64
saved_version = 1

## What's saved. Older files lack what was added later, and the first didn't say which version saved
## them.
Saved := {
	version : U64 ?? 1,
	level : Level.Known ?? Err(UnknownLevel),
	orbs : Verdict.Orbs ?? Verdict.no_orbs,
	in_stash ?: {
		orbs : Verdict.Orbs,
		runes : List(Str),
		is_counted : Bool,
		has_seen_runes ?: Bool,
	},
	worn : List(Str) ?? [],
	pictures : List(Gear.SlotPicture) ?? [],
	bag ?: {
		gold : Try(U64, [Unclear]),
		trip ?: Trip.Known,
		checked :
			List(
				{
					text : Str,
					place : Squares.Place,
					picture : Squares.Picture,
					lookalikes : U64,
				},
			),

	},
	likenesses : List(Likeness.Known) ?? [],
	can_salvage : Bool ?? False,
	suggested : List(Str) ?? [],
	resistances : Resistances.Known ?? [],
	skill_levels : Gems.Known ?? [],
	seller_seen_at : Try(U64, [NeverSeen]) ?? Err(NeverSeen),
}.{
	parser_for : _
	encoder_for : _
}

remembered : Saved -> Memory
remembered = |saved| {
	{ level, orbs, worn, pictures, likenesses, can_salvage, .. } = saved
	{ suggested, resistances, skill_levels, seller_seen_at, .. } = saved

	# A bag from before the trip was remembered is forgotten.
	bag = match saved.?bag {
		Ok({ gold, checked, .. } as known) =>
			match known.?trip {
				Ok(trip) => {
					gold,
					trip,
					checked: checked.keep_oks(
						|entry| Item.parse(entry.text).map_ok(
							|item| {
								item,
								place: entry.place,
								picture: entry.picture,
								lookalikes: entry.lookalikes,
							},
						),
					),
				}
				Err(_) => Bag.nothing
			}
		Err(_) => Bag.nothing
	}

	# A count from before the two were told apart can be of the stack in the bag.
	without_stack = |counts, { item, .. }| {
		emptied = |orb| Verdict.with_count(counts, { orb, count: 0 })
		Verdict.orb_named(item.name).map_ok(emptied) ?? counts
	}
	others = bag.checked.fold(orbs, without_stack)
	in_stash = match saved.?in_stash {
		Ok({ orbs: stashed, runes, is_counted, .. } as known) => {
			orbs: stashed,
			runes,
			is_counted,
			has_seen_runes: known.?has_seen_runes ?? !runes.is_empty(),
		}
		Err(_) => { ..Owned.nothing.in_stash, orbs: others }
	}
	{
		level,
		area: Err(Unsure),
		orbs,
		in_stash,
		worn: worn.keep_oks(Item.parse),
		pictures,
		bag,
		likenesses,
		can_salvage,
		options: Options.unknown,
		suggested,
		resistances,
		skill_levels,
		seller_seen_at,
	}
}

## The numbers that could be read on the stacks of orbs in the bag while the currency tab was open.
numbers_on_stacks : Memory, List(Squares.Picture) -> List({ place : Squares.Place, count : U64 })
numbers_on_stacks = |before, stash| {
	numbers = List.map2(
		before.orb_places(),
		stash.drop_first(Stash.slots.len()),
		|place, colors| Digits.read(colors).map_ok(|count| { place, count }),
	)
	numbers.keep_oks(|number| number)
}

## The gear, with a checked item that was put on since the last look.
gear_after :
	Memory,
	Sight.Seen,
	{ gone : List(Bag.Checked), profile : Verdict.Profile } -> {
		remembered : Gear.Remembered,
		unsure_of : List(Kind.Slot),
	}
gear_after = |{ worn, pictures, .. }, seen, { gone, profile }| {
	looked = Gear.sync(
		{ worn, pictures },
		{ read: seen.worn.map_err(|_| NothingRead), seen: seen.gear, profile },
	)
	match swapped_in(
		worn,
		{
			gone,
			pointed_at: seen.owned,
			place: seen.place_in_bag,
			unsure_of: looked.unsure_of,
			profile,
		},
	) {
		Ok({ item, worn: others }) if seen.worn.is_err() => Gear.sync(
			{ worn: others, pictures },
			{ read: Ok(item), seen: seen.gear, profile },
		)
		_ => looked
	}
}

## Which remembered item the crafting menu shows, if that's clear. The frame around it tells where
## it is. Without that, it has to keep the stats it had, because others can have the same base.
crafted_item :
	Memory,
	{
		seen : Sight.Seen,
		profile : Verdict.Profile,
	} -> Try([Worn, InBag(Squares.Place)], [Unclear])
crafted_item = |{ worn, bag, .. }, { seen: { crafting_on, owned, .. }, profile }| {
	item = owned ? |_| Unclear
	could_be = |entry, place| entry.place == place and entry.item.can_become(item)
	was_in_bag = |place| bag.checked.any(|entry| could_be(entry, place))
	match crafting_on {
		Ok(Worn) if Worn.is_place_clear(worn, { item, profile }) => Ok(Worn)
		Ok(InBag(place)) if was_in_bag(place) => Ok(InBag(place))
		Ok(Unseen) => {
			is_this = |other| other.has_own_stats() and other.is_before(item)
			match (worn.keep_if(is_this), bag.checked.keep_if(|entry| is_this(entry.item))) {
				([_], []) => Ok(Worn)
				([], [{ place, .. }]) => Ok(InBag(place))
				_ => Err(Unclear)
			}
		}
		_ => Err(Unclear)
	}
}

## The orbs and runes, going by the stash, the bag as it is now, and what the item that was read had
## used on it.
owned_after :
	Memory,
	Sight.Seen,
	{
		bag : Bag.Remembered,
		crafted : Try([Worn, InBag(Squares.Place)], [Unclear]),
		profile : Verdict.Profile,
	} -> Owned.Known
owned_after = |before, seen, { bag, crafted, profile }| {
	can_be_read = |entry| seen.crafting_on.is_err() or crafted == Ok(InBag(entry.place))
	spent = match (seen.worn, seen.owned) {
		(Ok(item), _) if !Worn.holds(before.worn, { item, profile }) => Verdict.spent_orb({
			known: before.worn,
			now: item,
		})
		(Err(_), Ok(item)) => Verdict.spent_orb({
			known: before.bag.checked.keep_if(can_be_read).map(|entry| entry.item),
			now: item,
		})
		_ => Err(NoneSpent)
	}
	stack = seen.owned.map_ok(|item| { item, is_in_bag: seen.place_in_bag.is_ok() })
		.map_err(|_| NoStack)
	Owned.update(
		{ orbs: before.orbs, in_stash: before.in_stash },
		{ tab: seen.stash, bag: bag.checked.map(|entry| entry.item), stack, spent },
	)
}

## The checked item that was put on since the last look, if that's clear, and what else is worn. The
## one it replaces goes where it was in the bag.
swapped_in :
	List(Item),
	{
		gone : List(Bag.Checked),
		pointed_at : Try(Item, Tooltip.Problem),
		place : Try(Squares.Place, [NotInBag]),
		unsure_of : List(Kind.Slot),
		profile : Verdict.Profile,
	} -> Try(
		{ item : Item, worn : List(Item) },
		[NoneSwapped],
	)
swapped_in = |worn, { gone, pointed_at, place, unsure_of, profile }| {
	taken_off = match (pointed_at, place) {
		(Ok(item), Ok(_)) if Worn.holds(worn, { item, profile }) => Ok(item)
		_ => Err(NoneSwapped)
	}
	swapped = match (taken_off, place) {
		(Ok(old), Ok(now_at)) => {
			is_rival = |entry| Kind.compete(entry.item.class, old.class)
			is_swap = |entry| is_rival(entry) and !Worn.holds([old], { item: entry.item, profile })
			gone.find_first(|entry| Squares.overlap(entry.place, now_at) and is_swap(entry))
		}
		_ => Err(NotFound)
	}
	match (swapped, taken_off) {
		(Ok({ item, .. }), Ok(old)) => Ok({
			item,
			worn: worn.drop_if(|other| Worn.holds([old], { item: other, profile })),
		})
		_ => {
			# Reading an item again can give different text.
			is_read_again = |entry|
				pointed_at.map_ok(|item| item.name.caseless_ascii_equals(entry.item.name)) ?? False
			fits = |entry| Kind.slots_for(entry.item.class).any(|slot| unsure_of.contains(slot))
			match gone.keep_if(|entry| fits(entry) and !is_read_again(entry)) {
				[{ item, .. }] => Ok({ item, worn })
				_ => Err(NoneSwapped)
			}
		}
	}
}

new_memory : Memory
new_memory = Memory.fresh

screen_from : Str -> Sight.Screen
screen_from = Fixture.read

look_at : Memory, Sight.Screen -> Memory
look_at = |memory, screen| {
	profile = Fixture.wand_and_belt_profile
	memory.after_look(Sight.of(screen), { profile, trip: Err(Untold) }).memory
}

look : Memory, Str -> Memory
look = |memory, text| look_at(memory, screen_from(text))

## What's read when a line of text is on screen, besides what's in the fixture.
look_with : Memory, Str, { line : Str } -> Memory
look_with = |memory, text, { line }| {
	screen = screen_from(text)
	look_at(
		memory,
		{
			..screen,
			lines: screen.lines.append({
				text: line,
				left: 100,
				top: 1500,
				right: 400,
				bottom: 1540,
				color: 0xffffff,
			}),
		},
	)
}

copy : Memory, Str, { puts_on : Bool } -> Memory
copy = |memory, text, { puts_on }|
	memory.after_copy(Fixture.item(text), { profile: Fixture.wand_and_belt_profile, puts_on })

after_wand : Memory
after_wand = look(new_memory, Fixture.worn_wand)

after_belt : Memory
after_belt = look(after_wand, Fixture.linen_belt)

## What's remembered once a stack of one orb in the bag has been checked too.
after_orb : Memory
after_orb = {
	stack = Ok(
		Fixture.item(
			\\Item Class: Stackable Currency
			\\Rarity: Currency
			\\Orb of Transmutation
			\\--------
			\\Stack Size: 1/40
		),
	)
	bag = screen_from(Fixture.full_bag).bag
	edges = bag.edges.map_with_index(
		|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color,
	)
	checked = Bag.sync(
		after_belt.bag,
		{
			seen: { ..bag, edges },
			covered: { areas: [], panel_side: Ok(5120) },
			moment: { gold: Ok(523), trip: Err(Untold) },
			read: stack,
		},
	)
	{ ..after_belt, bag: checked.remembered, orbs: { ..after_belt.orbs, transmutation: 1 } }
}

expect look(after_wand, Fixture.character) == {
	..after_wand,
	resistances: [
		{ damage: Fire, percent: 6 },
		{ damage: Lightning, percent: 0 },
		{ damage: Chaos, percent: 0 },
	],
}

# There was less gold here, and the belt is gone.
expect look(after_belt, Fixture.character).bag.checked == []

## The names of what's worn by someone wearing the linen belt, after a checked belt left the bag,
## when the gear looks like this.
worn_after_belt_left : List(Gear.SlotPicture) -> List(Str)
worn_after_belt_left = |pictures| {
	belt = Fixture.item(
		\\Item Class: Belts
		\\Rarity: Magic
		\\Good Belt
		\\--------
		\\Requires: Level 9
		\\40% increased Mana Recovery from Flasks
	)
	synced = Bag.sync(
		Bag.nothing,
		{
			seen: screen_from(Fixture.linen_belt).bag,
			covered: { areas: [], panel_side: Ok(5120) },
			moment: { gold: Ok(523), trip: Err(Untold) },
			read: Ok(belt),
		},
	)
	whitened = |entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }
	left_the_bag = { ..synced.remembered, checked: synced.remembered.checked.map(whitened) }
	wearing = {
		..after_wand,
		worn: [Fixture.item(Fixture.worn_linen_belt)],
		pictures,
		bag: left_the_bag,
	}
	look_at(wearing, screen_from(Fixture.full_bag)).worn.map(|item| item.name)
}

# With nothing pointed at, a checked belt that left the bag is the one in the slot that changed.
expect {
	whitened = |entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }
	looked_different = screen_from(Fixture.full_bag).slots.map(
		|entry| if (entry.slot == Belt) whitened(entry) else entry,
	)
	worn_after_belt_left(looked_different) == ["Good Belt"]
}
expect worn_after_belt_left(screen_from(Fixture.full_bag).slots) == ["Linen Belt"]

# Disenchanting greys the gear out, which says nothing about what's worn.
expect {
	dressed = { ..after_belt, pictures: screen_from(Fixture.character).slots }
	grey = {
		..screen_from(Fixture.character),
		slots: dressed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0x202020) }),
	}
	disenchanting = {
		..grey,
		lines: grey.lines.append({
			text: "YOUR OFFER",
			left: 946,
			top: 1646,
			right: 1234,
			bottom: 1684,
			color: 0x735d36,
		}),
	}
	look_at(dressed, disenchanting).worn == dressed.worn
}
expect {
	dressed = { ..after_belt, pictures: screen_from(Fixture.character).slots }
	grey = {
		..screen_from(Fixture.character),
		slots: dressed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0x202020) }),
	}
	disenchanting = {
		..grey,
		lines: grey.lines.append({
			text: "YOUR OFFER",
			left: 946,
			top: 1646,
			right: 1234,
			bottom: 1684,
			color: 0x735d36,
		}),
	}
	look_at(dressed, disenchanting).pictures == dressed.pictures
}
expect {
	dressed = { ..after_belt, pictures: screen_from(Fixture.character).slots }
	grey = {
		..screen_from(Fixture.character),
		slots: dressed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0x202020) }),
	}
	look_at(dressed, grey).worn != dressed.worn
}

## Looks at a tab of the stash with the full bag beside it.
look_in_stash : Memory, List(Squares.Picture) -> Memory
look_in_stash = |memory, stash| look_at(memory, { ..screen_from(Fixture.full_bag), stash })

# The number on a checked stack in the bag, which is 12 now, adds to the one in the tab.
expect after_orb.orb_places().len() == 1
expect {
	number = (Fixture.stash_tabs.currency.get(1) ?? []).drop_first(20)
	memory = look_in_stash(after_orb, Fixture.stash_tabs.currency.append(number))
	memory.orbs.transmutation == 23
}
expect {
	number = (Fixture.stash_tabs.currency.get(1) ?? []).drop_first(20)
	memory = look_in_stash(after_orb, Fixture.stash_tabs.currency.append(number))
	stacks = memory.bag.checked.keep_if(|{ item, .. }| item.name == "Orb of Transmutation").map(
		|{ item, .. }| item.stack_size,
	)
	stacks == [12]
}

# If it can't be read, the stack is still as big as it was.
expect look_in_stash(after_orb, Fixture.stash_tabs.currency.append([])).orbs.transmutation == 12

## The wand worn, with one orb left.
one_orb : Memory
one_orb = {
	wand =
		\\Item Class: Wands
		\\Rarity: Normal
		\\Bone Wand
		\\--------
		\\Grants Skill: Level 2 Bone Blast
	{
		..after_wand,
		worn: copy(new_memory, wand, { puts_on: True }).worn,
		orbs: { ..after_wand.orbs, transmutation: 1 },
	}
}

# The last orb went into the wand, so there's no stack left to point at and count.
expect look(one_orb, Fixture.worn_wand).orbs.transmutation == 0
expect {
	used = look(one_orb, Fixture.worn_wand)
	look(used, Fixture.worn_wand).orbs == used.orbs
}

## A look at a seller's window with only a tooltip for something there.
look_at_sale : Memory, List(Str) -> Memory
look_at_sale = |memory, tooltip| {
	lines = tooltip.map_with_index(
		|text, index| {
			text,
			left: 100,
			top: 600 + index.to_u32_wrap() * 100,
			right: 600,
			bottom: 640 + index.to_u32_wrap() * 100,
			color: 0xa3a3a3,
		},
	)
	look_at(memory, { ..Sight.unreadable, lines })
}

# Orbs for sale aren't owned.
expect look_at_sale(
	after_wand,
	["REGAL ORB", "STACK SIZE: 3/20", "2,000", "Y Buy Item"],
) == after_wand

# A look at a seller's gear remembers the level, once that's known. A seller of random items doesn't
# show any gear.
expect {
	at_twelve = { ..after_wand, level: Ok(12) }
	screen = screen_from(Fixture.full_bag)
	seen_with = |memory, texts| {
		lines = texts.map(
			|text| { text, left: 917, top: 592, right: 1265, bottom: 642, color: 0xedd58f },
		)
		look_at(memory, { ..screen, lines: screen.lines.concat(lines) }).seller_seen_at
	}
	[
		seen_with(at_twelve, []),
		seen_with(at_twelve, ["BUY OR SELL"]),
		seen_with(at_twelve, ["BUY OR SELL", "OBSCURITIES"]),
		look_at_sale(at_twelve, ["RANDOM BELT", "635", "Y Buy Item"]).seller_seen_at,
		seen_with({ ..at_twelve, level: Err(UnknownLevel) }, ["BUY OR SELL"]),
		seen_with({ ..at_twelve, level: Ok(100) }, ["BUY OR SELL"]),
	] == [
		Err(NeverSeen),
		Ok(12),
		Err(NeverSeen),
		Err(NeverSeen),
		Err(NeverSeen),
		Ok(100),
	]
}

## The crafting menu open for a blue wand with two stats, with a frame around what's given.
crafting_screen : { framed : [Weapon, SquaresInBag, Nothing] } -> Sight.Screen
crafting_screen = |{ framed }| {
	screen = screen_from(Fixture.regal_orb)
	cyan = 0x2e5460
	dark = 0x0f0d0d
	is_beside = |index| (index // 5 == 3 or index // 5 == 4) and index % 5 < 3
	{
		..screen,
		slots: [{ slot: Weapon, picture: List.repeat(if (framed == Weapon) cyan else dark, 8) }],
		bag: {
			squares: [],
			stacks: [],
			edges: List.repeat(dark, 13 * 5).map_with_index(
				|color, index| if (framed == SquaresInBag and is_beside(index)) cyan else color,
			),
		},
	}
}

framed_squares : Squares.Place
framed_squares = { column: 3, row: 0, columns: 1, rows: 3 }

white_wand : Str
white_wand = "Normal\nBone Wand\n--------\nGrants Skill: Level 2 Bone Blast"

blue_wand : Str
blue_wand =
	\\Magic
	\\Bone Wand of Excitement
	\\--------
	\\Grants Skill: Level 2 Bone Blast
	\\12% increased Mana Regeneration Rate

other_wand : Str
other_wand = "Rare\nDoom Song\nBone Wand\n--------\n+9 to maximum Life"

## The names of the worn and checked wands, and how many of the orbs are left out of three, after
## looking at the crafting menu twice.
after_crafting : {
	worn : Str,
	in_bag : List({ text : Str, place : Squares.Place }),
	framed : [Weapon, SquaresInBag, Nothing],
} -> {
	worn : List(Str),
	in_bag : List(Str),
	orbs : (U64, U64),
}
after_crafting = |{ worn, in_bag, framed }| {
	wand = |text| Fixture.item("Item Class: Wands\nRarity: ${text}")
	checked = in_bag.map(|{ text, place }| { item: wand(text), place, picture: [], lookalikes: 1 })
	before = {
		..new_memory,
		orbs: { ..Verdict.no_orbs, transmutation: 3, augmentation: 3 },
		worn: [wand(worn)],
		bag: { ..Bag.nothing, checked },
	}
	screen = crafting_screen({ framed: framed })
	after = look_at(look_at(before, screen), screen)
	names = |items| items.map(|item| item.name)
	{
		worn: names(after.worn),
		in_bag: names(after.bag.checked.map(|entry| entry.item)),
		orbs: (after.orbs.transmutation, after.orbs.augmentation),
	}
}

improved : Str
improved = "Apprentice's Bone Wand of Excitement"

# The wand in the framed slot is the worn one, even if that was white and has nothing to tell it by.
expect [blue_wand, white_wand, other_wand].map(
	|worn| after_crafting({ worn, in_bag: [], framed: Weapon }),
) == [
	{ worn: [improved], in_bag: [], orbs: (3, 2) },
	{ worn: [improved], in_bag: [], orbs: (2, 3) },
	{ worn: [improved], in_bag: [], orbs: (3, 3) },
]

# The one in the framed squares is the one that was checked there, whatever else looks like it.
expect [blue_wand, white_wand].map(
	|text| after_crafting({
		worn: text,
		in_bag: [{ text, place: framed_squares }, { text, place: { ..framed_squares, column: 5 } }],
		framed: SquaresInBag,
	}),
) == [
	{
		worn: ["Bone Wand of Excitement"],
		in_bag: [improved, "Bone Wand of Excitement"],
		orbs: (3, 2),
	},
	{ worn: ["Bone Wand"], in_bag: [improved, "Bone Wand"], orbs: (2, 3) },
]

# Without a frame, it's the only one whose stats are still there.
expect after_crafting({
	worn: blue_wand,
	in_bag: [{ text: other_wand, place: framed_squares }],
	framed: Nothing,
}) == {
	worn: [improved],
	in_bag: ["Doom Song"],
	orbs: (3, 2),
}
expect after_crafting({
	worn: other_wand,
	in_bag: [{ text: blue_wand, place: framed_squares }],
	framed: Nothing,
}) == {
	worn: ["Doom Song"],
	in_bag: [improved],
	orbs: (3, 2),
}

# It's not clear here, because it was never checked, has nothing to tell it by, or could be either
# one. No orb is taken off for it.
expect after_crafting({
	worn: white_wand,
	in_bag: [
		{ text: other_wand, place: framed_squares },
		{ text: blue_wand, place: { ..framed_squares, column: 5 } },
	],
	framed: SquaresInBag,
}) == {
	worn: ["Bone Wand"],
	in_bag: ["Doom Song", "Bone Wand of Excitement"],
	orbs: (3, 3),
}
expect after_crafting({
	worn: other_wand,
	in_bag: [{ text: white_wand, place: framed_squares }],
	framed: Nothing,
}) == {
	worn: ["Doom Song"],
	in_bag: ["Bone Wand"],
	orbs: (3, 3),
}
expect after_crafting({
	worn: blue_wand,
	in_bag: [{ text: blue_wand, place: framed_squares }],
	framed: Nothing,
}) == {
	worn: ["Bone Wand of Excitement"],
	in_bag: ["Bone Wand of Excitement"],
	orbs: (3, 3),
}

# The sides of a slot in the menu aren't how its item looks when nothing is open.
expect look_at(after_wand, crafting_screen({ framed: Weapon })).pictures == []

# One of two rings is framed here, but it isn't clear which one it was.
expect {
	screen = crafting_screen({ framed: Weapon })
	lines = screen.lines.map(|line| if (line.text == "WAND") { ..line, text: "RING" } else line)
	rings = ["Iron Ring", "Ruby Ring"].map(
		|name| Fixture.item(
			\\Item Class: Rings
			\\Rarity: Magic
			\\${name} of Skill
			\\--------
			\\9% increased Cast Speed
		),
	)
	worn_after = |worn|
		look_at({ ..new_memory, worn }, { ..screen, lines }).worn.map(|item| item.name)
	[worn_after(rings), worn_after([])] == [
		["Iron Ring of Skill", "Ruby Ring of Skill"],
		[improved],
	]
}

after_bench : Memory
after_bench = look_with(after_belt, Fixture.full_bag, { line: "SALVAGE BENCH" })

expect after_bench == { ..after_belt, can_salvage: True }
expect look(after_bench, Fixture.full_bag).can_salvage
expect {
	told = look_with(after_belt, Fixture.full_bag, { line: "Salvage it at the Salvage Bench" })
	!told.can_salvage
}

expect copy(new_memory, Fixture.copied_belt, { puts_on: False }) == new_memory
expect {
	orbs =
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Regal Orb
		\\--------
		\\Stack Size: 3/20
	copy(new_memory, orbs, { puts_on: True }).orbs == { ..Verdict.no_orbs, regal: 3 }
}
expect {
	jewel = "Item Class: Jewels\nRarity: Magic\nEmerald"
	copy(new_memory, jewel, { puts_on: True }) == new_memory
}

expect Memory.from_saved(after_belt.to_saved()) == after_belt
expect Memory.from_saved(after_bench.to_saved()) == after_bench

# Files from before the bag was remembered, from before the visit to a town was, and from before the
# trip was.
expect {
	text = after_belt.to_saved()
	without_bag =
		match text {
			"${_},\"level\":${after_bag}" => "{\"level\":${after_bag}"
			_ => text
		}
	without_visit = text.replace_first(",\"trip\":{\"Err\":\"Untold\"}", "")
	without_trip = text.replace_first(
		"\"trip\":{\"Err\":\"Untold\"}",
		"\"town_visit\":\"2026/12/15 21:06:10 30892781 2caa05ff\"",
	)
	[without_bag, without_visit, without_trip].all(
		|older| older != text and Memory.from_saved(older) == { ..after_belt, bag: Bag.nothing },
	)
}

# A file says which version saved it, and one from a newer version isn't read. Files from before
# they did are from the first.
expect {
	text = after_belt.to_saved()
	newer = text.replace_first("\"version\":1", "\"version\":2")
	newer != text
}
expect {
	text = after_belt.to_saved()
	older = text.replace_first(",\"version\":1", "")
	older != text
}
expect {
	text = after_belt.to_saved()
	newer = text.replace_first("\"version\":1", "\"version\":2")
	older = text.replace_first(",\"version\":1", "")
	[text, older, newer].map(Memory.from_saved) == [after_belt, after_belt, new_memory]
}
expect {
	text = after_belt.to_saved()
	newer = text.replace_first("\"version\":1", "\"version\":2")
	Memory.read_saved(newer) == Err(Newer(2))
}

# A file that isn't what's saved says why, and so does one with a field that can't be read.
expect {
	is_not_understood = |text| match Memory.read_saved(text) {
		Err(NotUnderstood(_)) => True
		_ => False
	}
	[
		is_not_understood("{\"level\":8,"),
		is_not_understood("{\"level\":\"eight\"}"),
		is_not_understood("{\"level\":{\"Ok\":8}}"),
	] == [True, True, False]
}

# A file from before salvaging was remembered.
expect {
	text = after_belt.to_saved()
	older = text.replace_first("\"can_salvage\":false,", "")
	older != text
}
expect {
	text = after_belt.to_saved()
	older = text.replace_first("\"can_salvage\":false,", "")
	Memory.from_saved(older) == after_belt
}

# The options that were suggested are kept, and older files have none. The options themselves are
# read again on each press.
expect {
	suggested = {
		..after_belt,
		suggested: [Options.sockets_name],
		options: Options.from_lines(["always_show_sockets=false"]),
	}
	text = suggested.to_saved()
	older = text.replace_first(",\"suggested\":[\"always_show_sockets\"]", "")
	older != text
}
expect {
	suggested = {
		..after_belt,
		suggested: [Options.sockets_name],
		options: Options.from_lines(["always_show_sockets=false"]),
	}
	text = suggested.to_saved()
	older = text.replace_first(",\"suggested\":[\"always_show_sockets\"]", "")
	[text, older].map(Memory.from_saved) == [{ ..suggested, options: Options.unknown }, after_belt]
}

## The belt's memory, after a look at the bag on the next trip.
next_trip : Memory
next_trip = {
	looked = after_belt.after_look(
		Sight.of(screen_from(Fixture.full_bag)),
		{ profile: Fixture.wand_and_belt_profile, trip: Ok("next") },
	)
	looked.memory
}

# What the belt looks like outlasts the trip, unlike the belt, and isn't in older files.
expect after_belt.likenesses.map(|{ class, .. }| class) == ["Belts"]
expect next_trip.bag.checked == []
expect next_trip.likenesses == after_belt.likenesses
expect {
	text = after_belt.to_saved()
	older =
		match text {
			"${before},\"likenesses\":[${_}}],${after}" => "${before},${after}"
			_ => text
		}
	Memory.from_saved(older) == { ..after_belt, likenesses: [] }
}

# Something else in the bag still has to be checked, beside a belt that the build has no use for.
expect {
	profile = {
		..Fixture.wand_and_belt_profile,
		slots: [{ class: "Wands", needs_energy_shield: False }],
	}
	{ not_for_build, .. } = after_belt.after_look(
		Sight.of(screen_from(Fixture.full_bag)),
		{ profile, trip: Ok("next") },
	)
	not_for_build == [{ column: 0, row: 3, columns: 2, rows: 1 }]
}
expect {
	profile = {
		..Fixture.wand_and_belt_profile,
		slots: [{ class: "Wands", needs_energy_shield: False }],
	}
	{ has_unchecked, .. } = after_belt.after_look(
		Sight.of(screen_from(Fixture.full_bag)),
		{ profile, trip: Ok("next") },
	)
	has_unchecked
}

## How a file saves a stash that nothing is known about yet.
unknown_stash : Str
unknown_stash = {
	orbs = "{\"augmentation\":0,\"exalted\":0,\"regal\":0,\"transmutation\":0}"
	"\"in_stash\":{\"has_seen_runes\":false,\"is_counted\":false,\"orbs\":${orbs},\"runes\":[]},"
}

# A file from before the orbs in the stash were told apart from the ones in the bag, which add up to
# the same.
expect {
	text = after_orb.to_saved()
	older = text.replace_first(unknown_stash, "")
	older != text
}
expect {
	text = after_orb.to_saved()
	older = text.replace_first(unknown_stash, "")
	Memory.from_saved(older) == after_orb
}

# What's known about the stash is kept, even from before it was remembered that its runes were seen.
expect {
	memory = look_in_stash(
		look_in_stash(after_wand, Fixture.stash_tabs.currency),
		Fixture.stash_tabs.runes,
	)
	text = memory.to_saved()
	older = text.replace_first("\"has_seen_runes\":true,", "")
	older != text
}
expect {
	memory = look_in_stash(
		look_in_stash(after_wand, Fixture.stash_tabs.currency),
		Fixture.stash_tabs.runes,
	)
	text = memory.to_saved()
	older = text.replace_first("\"has_seen_runes\":true,", "")
	[text, older].map(Memory.from_saved) == [memory, memory]
}

# A file from before gear pictures were kept.
expect {
	belt = Fixture.copied_belt.replace_each("\n", "\\n")
	orbs = "{\"augmentation\":1,\"exalted\":0,\"regal\":0,\"transmutation\":2}"
	saved = "{\"level\":{\"Ok\":8},\"orbs\":${orbs},\"worn\":[\"${belt}\"]}"
	Memory.from_saved(saved) == {
		level: Ok(8),
		area: Err(Unsure),
		orbs: { transmutation: 2, augmentation: 1, regal: 0, exalted: 0 },
		in_stash: {
			orbs: { transmutation: 2, augmentation: 1, regal: 0, exalted: 0 },
			runes: [],
			is_counted: False,
			has_seen_runes: False,
		},
		worn: copy(new_memory, Fixture.copied_belt, { puts_on: True }).worn,
		pictures: [],
		bag: Bag.nothing,
		likenesses: [],
		can_salvage: False,
		options: Options.unknown,
		suggested: [],
		resistances: [],
		skill_levels: [],
		seller_seen_at: Err(NeverSeen),
	}
}

# A seller greys out what can't be sold, such as a quest item, so that doesn't need checking there.
expect {
	screen = screen_from(Fixture.full_bag)
	grey = {
		..screen.bag,
		squares: screen.bag.squares.map(
			|color| if (Color.brightness(color) > 10) 0x1e1e3c else color,
		),
	}
	has_unchecked_with = |lines| {
		texts = lines.map(
			|text| { text, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff },
		)
		looked = new_memory.after_look(
			Sight.of({ ..screen, lines: screen.lines.concat(texts), bag: grey }),
			{ profile: Fixture.wand_and_belt_profile, trip: Err(Untold) },
		)
		looked.has_unchecked
	}
	[has_unchecked_with([]), has_unchecked_with(["Buy or Sell"])] == [True, False]
}

# The tooltip is over the orb here, with something bright in it. Without it, the orb is gone.
expect {
	screen = screen_from(Fixture.linen_belt)
	under_tooltip = { column: 3, row: 0, columns: 1, rows: 1 }
	before = {
		..after_orb,
		bag: {
			..after_orb.bag,
			checked: after_orb.bag.checked
				.keep_if(|{ item, .. }| item.class == "Stackable Currency")
				.map(|entry| { ..entry, place: under_tooltip }),
		},
	}
	squares = screen.bag.squares.map_with_index(
		|color, index| if (index % 96 // 8 == 3 and index // 96 < 8) 0xc8c8c8 else color,
	)
	count_orbs = |lines| {
		looked = look_at(before, { ..screen, lines, bag: { ..screen.bag, squares } })
		looked.bag.checked.count_if(|{ place, .. }| place == under_tooltip)
	}
	without_tooltip = screen.lines.keep_if(|line| line.text == "523")
	[count_orbs(screen.lines), count_orbs(without_tooltip)] == [1, 0]
}

## The character screen, with the row of cold resistance read by itself and its number found.
cold_read_again : Sight.Screen
cold_read_again = {
	screen = screen_from(Fixture.character)
	{
		..screen,
		lines: screen.lines.map(
			|line| if (line.text == "(Uncapped Max 75%)") {
				..line,
				text: "18% (Uncapped 18% Max 75%)",
			} else line,
		),
	}
}

percents_of : Memory -> List(I64)
percents_of = |memory| memory.resistances.map(|{ percent, .. }| percent)

# A number that can't be read is the one from before, and the screen without them leaves them all.
expect {
	first = look_at(after_wand, cold_read_again)
	[
		percents_of(look(after_wand, Fixture.character)),
		percents_of(first),
		percents_of(look(first, Fixture.character)),
		percents_of(look(first, Fixture.worn_wand)),
	] == [[6, 0, 0], [6, 18, 0, 0], [6, 18, 0, 0], [6, 18, 0, 0]]
}

# Resistances come from gear, so they're forgotten when it changes.
expect {
	known = look_at(after_wand, cold_read_again)
	before_wand = look_at(new_memory, cold_read_again)
	memories = [
		copy(known, Fixture.worn_linen_belt, { puts_on: False }),
		copy(known, Fixture.worn_linen_belt, { puts_on: True }),
		before_wand,
		look(before_wand, Fixture.worn_wand),
	]
	memories.map(percents_of) == [[6, 18, 0, 0], [], [6, 18, 0, 0], []]
}

# Below 0 too, and from a file from before resistances were remembered.
expect {
	known = {
		..after_belt,
		resistances: [{ damage: Fire, percent: 6 }, { damage: Chaos, percent: -5 }],
	}
	Memory.from_saved(known.to_saved()) == known
}
expect {
	text = after_belt.to_saved()
	older = text.replace_first("\"resistances\":[],", "")
	older != text
}
expect {
	text = after_belt.to_saved()
	older = text.replace_first("\"resistances\":[],", "")
	Memory.from_saved(older) == after_belt
}

# A look with the skills window open remembers each skill's level, which a file from before that
# was remembered doesn't have.
expect {
	skills_window = {
		text: "SUPPORT GEM CAPACITY:",
		left: 793,
		top: 2603,
		right: 1387,
		bottom: 2643,
		color: 0xaeae8d,
	}
	row = {
		text: "LVL:I CONTAGION",
		left: 558,
		top: 1841,
		right: 981,
		bottom: 1880,
		color: 0xd9d4c0,
	}
	screen = screen_from(Fixture.worn_wand)
	known = look_at(after_belt, { ..screen, lines: screen.lines.concat([skills_window, row]) })
	known.skill_levels == [{ name: "CONTAGION", level: 1, is_raised: False }]
}
expect {
	skills_window = {
		text: "SUPPORT GEM CAPACITY:",
		left: 793,
		top: 2603,
		right: 1387,
		bottom: 2643,
		color: 0xaeae8d,
	}
	row = {
		text: "LVL:I CONTAGION",
		left: 558,
		top: 1841,
		right: 981,
		bottom: 1880,
		color: 0xd9d4c0,
	}
	screen = screen_from(Fixture.worn_wand)
	known = look_at(after_belt, { ..screen, lines: screen.lines.concat([skills_window, row]) })
	Memory.from_saved(known.to_saved()) == known
}
expect {
	text = after_belt.to_saved()
	older = text.replace_first(",\"skill_levels\":[]", "")
	older != text
}
expect {
	text = after_belt.to_saved()
	older = text.replace_first(",\"skill_levels\":[]", "")
	Memory.from_saved(older) == after_belt
}

# The level a seller's gear was seen at is kept, and older files have none.
expect {
	seen = { ..after_belt, seller_seen_at: Ok(12) }
	text = seen.to_saved()
	older = text.replace_first(",\"seller_seen_at\":{\"Ok\":12}", "")
	older != text
}
expect {
	seen = { ..after_belt, seller_seen_at: Ok(12) }
	text = seen.to_saved()
	older = text.replace_first(",\"seller_seen_at\":{\"Ok\":12}", "")
	[text, older].map(Memory.from_saved) == [seen, after_belt]
}

## The belt's memory, saved with two resistances.
with_resistances : Str
with_resistances = {
	resistances = "{\"damage\":\"Fire\",\"percent\":6},{\"damage\":\"Chaos\",\"percent\":-5}"
	after_belt.to_saved().replace_first("\"resistances\":[]", "\"resistances\":[${resistances}]")
}

# Resistances are saved by their names, and read back the same.
expect Memory.from_saved(with_resistances).to_saved() == with_resistances
expect Memory.from_saved(with_resistances).resistances == [
	{ damage: Fire, percent: 6 },
	{ damage: Chaos, percent: -5 },
]

## A fresh memory, saved with two pictures of gear.
with_pictures : Str
with_pictures = {
	ring = "{\"picture\":[90],\"slot\":\"left ring\"}"
	armour = "{\"picture\":[20],\"slot\":\"body armour\"}"
	Memory.fresh.to_saved().replace_first("\"pictures\":[]", "\"pictures\":[${ring},${armour}]")
}

# Gear slots are saved by their names, and read back the same.
expect {
	is_read_back = Memory.from_saved(with_pictures).to_saved() == with_pictures
	with_pictures.contains("left ring") and is_read_back
}
expect Memory.from_saved(with_pictures).pictures == [
	{ slot: LeftRing, picture: [90] },
	{ slot: BodyArmour, picture: [20] },
]
