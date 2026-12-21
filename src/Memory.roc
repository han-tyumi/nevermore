import Age
import Bag
import Color
import Digits
import Fixture
import Gear
import GemTab
import Gems
import Item
import Kind
import Level
import Likeness
import Options
import Owned
import Ready
import Resistances
import Resisted
import Sight
import Squares
import Start
import Stash
import Support
import Tooltip
import Trip
import Upgrade
import Verdict
import Worn

## Everything that's remembered from one press to the next, and how it's saved. The level and areas
## come from the game's log, the options from its settings file, and today from the clock. Only the
## level is saved of these, because each press reads them again. The options that a card has
## suggested are saved too, so that's only once. The orbs that the game refuses are only known for
## one press. How many supports there's room for goes by the gear that was on when the skills window
## was seen. What can be out of date comes with when it was read. The level at the last look at a
## seller's gear tells whether a seller may have new things since.
Memory := {
	level : Level.Known,
	area : Try(Ready.Area, [Unsure]),
	area_level : Try(U64, [Unsure]),
	today : Try(Str, [Untold]),
	orbs : Verdict.Orbs,
	refused : Upgrade.Refused,
	in_stash : Owned.InStash,
	worn : List(Item),
	gear_seen_at : Try(Age.Moment, [NeverRead]),
	pictures : List(Gear.SlotPicture),
	rings : List(Gear.RingPlace),
	bag : Bag.Remembered,
	likenesses : List(Likeness.Known),
	can_salvage : Bool,
	options : Options,
	suggested : List(Str),
	resistances : Resistances.Remembered,
	skill_levels : Gems.Known,
	support_room : Support.Remembered,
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
					|entry| if entry.place == place {
						{ ..entry, item, is_carried_over: False }
					} else {
						entry
					},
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
		numbers = numbers_on_stacks(before, seen.stash)

		# An item that was picked up has left its square, but it's as likely to be put back as on.
		bag =
			if seen.is_holding_item {
				before.bag
			} else {
				Bag.recount(
					checked.remembered,
					numbers.keep_if(|{ place, .. }| in_sight.contains(place)),
				)
			}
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
		this_press = before.now()
		sees_all_gear = seen.pointed_at == Err(NoTooltip) and !seen.gear.is_empty()
		shows_sellers_gear =
			seen.purpose == Ok(Sell) and !seen.sells_random and seen.random_item.is_err()
		seller_seen_at = match before.level {
			Ok(level) if shows_sellers_gear => Ok(level)
			_ => before.seller_seen_at
		}
		skill_levels = Gems.remember(
			before.skill_levels,
			{ rows: seen.skill_rows, now: this_press },
		)
		from_gear = Gems.levels_from_gear(gear.remembered.worn)
		gems = gems_after(before, seen, { skill_levels, from_gear, profile })
		{
			memory: {
				..before,
				orbs,
				refused: match (seen.owned, seen.refused_orbs) {
					(Ok(item), [_, ..]) => Ok({ item, orbs: seen.refused_orbs })
					_ => Err(NoneRefused)
				},
				in_stash: { ..in_stash, gems },
				worn: gear.remembered.worn,
				gear_seen_at: if (sees_all_gear) Ok(this_press) else before.gear_seen_at,
				pictures: gear.remembered.pictures,
				rings: gear.remembered.rings,
				bag,
				likenesses,
				can_salvage: before.can_salvage or seen.is_salvage_bench_near,
				resistances: Resistances.after_look(
					resistances_with(before, gear.remembered.worn),
					{ just_read: seen.resistances ?? [], now: this_press },
				),
				skill_levels,
				support_room: if seen.support_room.is_empty() {
					room_with(before, gear.remembered.worn)
				} else {
					Ok({ room: seen.support_room, seen_at: this_press })
				},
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
				now: before.now(),
			},
		)
		worn = if (wears) Worn.wear(
			before.worn,
			{ item, profile: { ..profile, resisted: before.resisted() } },
		) else before.worn
		{
			..before,
			worn,
			rings: Gear.rings_in(before.rings, worn),
			orbs,
			refused: Err(NoneRefused),
			in_stash,
			resistances: resistances_with(before, worn),
			support_room: room_with(before, worn),
		}
	}

	## What's known of the character, which tells which changes in the build have started.
	character : Memory -> Start.Character
	character = |{ level, skill_levels, worn, .. }| {
		level,
		skills: skill_levels.map(|row| { name: row.name, level: row.level }),
		worn,
	}

	## When this press is, to tell how old what's remembered is.
	now : Memory -> Age.Moment
	now = |{ level, area_level, today, .. }| { level, area_level, day: today }

	## What the character resists, as far as that's known.
	resisted : Memory -> Resisted.Now
	resisted = |memory| {
		area_level = memory.area.map_ok(|area| area.level)
		Resistances.resisted(
			memory.resistances,
			{ worn: memory.worn, now: memory.now(), area_level },
		)
	}

	## Where the bag had stacks of orbs, which count along with the ones in the currency tab.
	orb_places : Memory -> List(Squares.Place)
	orb_places = |{ bag, .. }| Bag.stacks_of(bag, Verdict.every_orb.map(Verdict.orb_name))

	## Items are saved as the text they were read from, so they're read afresh each time.
	to_saved : Memory -> Str
	to_saved = |memory| {
		{ level, orbs, in_stash, worn, gear_seen_at, pictures, rings, bag, .. } = memory
		{ likenesses, can_salvage, suggested, resistances, skill_levels, support_room, .. } = memory
		saved : Saved
		saved = {
			version: saved_version,
			level,
			orbs,
			in_stash,
			worn: worn.map(|item| item.text),
			gear_seen_at,
			pictures,
			rings: rings.map(|{ slot, ring }| { slot, text: ring.text }),
			bag: {
				gold: bag.gold,
				trip: bag.trip,
				checked: bag.checked.map(saved_entry),
				aside: bag.aside.map(saved_entry),
			},
			likenesses,
			can_salvage,
			suggested,
			resistances,
			skill_levels,
			support_room,
			seller_seen_at: memory.seller_seen_at,
		}
		Json.to_str(saved)
	}

	## Reads what was saved, or starts afresh.
	from_saved : Str -> Memory
	from_saved = |text| Memory.read_saved(text) ?? Memory.fresh

	## Reads what was saved, or says why it can't.
	read_saved : Str -> Try(Memory, [NotUnderstood(Str), OtherVersion(U64)])
	read_saved = |text| {
		versioned : Try({ version : U64 }, [InvalidJson(Str)])
		versioned = Json.parse(text)
		{ version } = versioned ? |InvalidJson(problem)| NotUnderstood(problem)
		if version != saved_version {
			return Err(OtherVersion(version))
		}
		parsed : Try(Saved, [InvalidJson(Str)])
		parsed = Json.parse(text)
		parsed.map_ok(remembered).map_err(|InvalidJson(problem)| NotUnderstood(problem))
	}

	## What a first start remembers: nothing.
	fresh : Memory
	fresh = {
		level: Err(UnknownLevel),
		area: Err(Unsure),
		area_level: Err(Unsure),
		today: Err(Untold),
		orbs: Owned.nothing.orbs,
		refused: Err(NoneRefused),
		in_stash: Owned.nothing.in_stash,
		worn: [],
		gear_seen_at: Err(NeverRead),
		pictures: [],
		rings: [],
		bag: Bag.nothing,
		likenesses: [],
		can_salvage: False,
		options: Options.unknown,
		suggested: [],
		resistances: NeverRead,
		skill_levels: [],
		support_room: Err(NotKnown),
		seller_seen_at: Err(NeverSeen),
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

## The numbers that could be read on the stacks of orbs in the bag while the currency tab was open.
numbers_on_stacks : Memory, List(Squares.Picture) -> List({ place : Squares.Place, count : U64 })
numbers_on_stacks = |before, stash| {
	numbers = before.orb_places().map2(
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
gear_after = |{ worn, pictures, rings, .. }, seen, { gone, profile }| {
	{ gear: in_slots, near_tooltip, .. } = seen
	read = match seen.worn {
		Ok(item) => PointedAt(item)
		Err(_) => NothingRead
	}
	looked = Gear.sync(
		{ worn, pictures, rings },
		{ read, seen: in_slots, near_tooltip, profile },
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
			{ worn: others, pictures, rings },
			{ read: PutOn(item), seen: in_slots, near_tooltip, profile },
		)
		_ => looked
	}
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
			worn: worn.drop_if(|other| Worn.holds([other], { item: old, profile })),
		})
		_ => {
			# Reading an item again can give different text.
			is_read_again = |entry|
				pointed_at.map_ok(|item| item.shares_name(entry.item)) ?? False
			fits = |entry| Kind.slots_for(entry.item.class).any(|slot| unsure_of.contains(slot))
			match gone.keep_if(|entry| fits(entry) and !is_read_again(entry)) {
				[{ item, .. }] => Ok({ item, worn })
				_ => Err(NoneSwapped)
			}
		}
	}
}

## The resistances, once this is what's worn.
resistances_with : Memory, List(Item) -> Resistances.Remembered
resistances_with = |before, worn|
	match Worn.changed(before.worn, worn, { names: |stat| stat.contains("resistance") }) {
		Ok(class) => Resistances.after_gear(before.resistances, class)
		Err(NoneChanged) => before.resistances
	}

## The room for supports, once this is what's worn. It goes by the attributes.
room_with : Memory, List(Item) -> Support.Remembered
room_with = |before, worn| {
	names_attribute = |stat|
		["strength", "dexterity", "intelligence", "attributes"].any(|name| stat.contains(name))
	changed = Worn.changed(before.worn, worn, { names: names_attribute })
	if (changed.is_ok()) Err(NotKnown) else before.support_room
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
		{
			tab: seen.stash,
			bag: bag.checked.map(|entry| entry.item),
			stack,
			spent,
			now: before.now(),
		},
	)
}

## The gems in the stash's gem tab. One that turns up in the bag was most likely taken from there,
## unless it was in the bag already.
gems_after :
	Memory,
	Sight.Seen,
	{
		skill_levels : Gems.Known,
		from_gear : U64,
		profile : Verdict.Profile,
	} -> GemTab.Known
gems_after = |before, seen, { skill_levels, from_gear, profile }| {
	in_bag = before.bag.checked.keep_oks(|entry| GemTab.gem_in(entry.item))
	after_skills = GemTab.after_skills(
		before.in_stash.gems,
		{ before: before.skill_levels, after: skill_levels, from_gear, in_bag },
	)
	left = match seen.gem_in_bag {
		Ok(gem) if !in_bag.contains(gem) => GemTab.without(after_skills, gem)
		_ => after_skills
	}
	match seen.gem_tab {
		Ok({ listing, pointed_at }) =>
			GemTab.after_tab(
				left,
				listing,
				{ pointed_at, supports: profile.supports, now: before.now() },
			)
		Err(NotOpen) => left
	}
}

## What is saved, as JSON. Items are the text they were read from.
Saved : {
	version : U64,
	level : Level.Known,
	orbs : Verdict.Orbs,
	in_stash : Owned.InStash,
	worn : List(Str),
	gear_seen_at : Try(Age.Moment, [NeverRead]),
	pictures : List(Gear.SlotPicture),
	rings : List({ slot : Kind.Slot, text : Str }),
	bag : {
		gold : Try(U64, [Unclear]),
		trip : Trip.Known,
		checked : List(SavedEntry),
		aside : List(SavedEntry),
	},
	likenesses : List(Likeness.Known),
	can_salvage : Bool,
	suggested : List(Str),
	resistances : Resistances.Remembered,
	skill_levels : Gems.Known,
	support_room : Support.Remembered,
	seller_seen_at : Try(U64, [NeverSeen]),
}

SavedEntry : {
	text : Str,
	place : Squares.Place,
	picture : Squares.Picture,
	is_carried_over : Bool,
}

saved_entry : Bag.Checked -> SavedEntry
saved_entry = |{ item, place, picture, is_carried_over }| {
	text: item.text,
	place,
	picture,
	is_carried_over,
}

## The shape of what's saved, in state.json and in recordings. It goes up with every change to that
## shape, and a file of another version isn't read.
saved_version : U64
saved_version = 6

remembered : Saved -> Memory
remembered = |saved| {
	{ level, orbs, in_stash, worn, gear_seen_at, pictures, rings, bag, .. } = saved
	{ likenesses, can_salvage, suggested, resistances, skill_levels, support_room, .. } = saved
	{
		level,
		area: Err(Unsure),
		area_level: Err(Unsure),
		today: Err(Untold),
		orbs,
		refused: Err(NoneRefused),
		in_stash,
		worn: worn.keep_oks(Item.parse),
		gear_seen_at,
		pictures,
		rings: rings.keep_oks(
			|{ slot, text }| Item.parse(text).map_ok(|ring| { slot, ring }),
		),
		bag: {
			gold: bag.gold,
			trip: bag.trip,
			checked: bag.checked.keep_oks(remembered_entry),
			aside: bag.aside.keep_oks(remembered_entry),
		},
		likenesses,
		can_salvage,
		options: Options.unknown,
		suggested,
		resistances,
		skill_levels,
		support_room,
		seller_seen_at: saved.seller_seen_at,
	}
}

remembered_entry : SavedEntry -> Try(Bag.Checked, [NotAnItem])
remembered_entry = |{ text, place, picture, is_carried_over }|
	Item.parse(text).map_ok(|item| { item, place, picture, is_carried_over })

after_wand : Memory
after_wand = look(new_memory, Fixture.worn_wand)

look : Memory, Str -> Memory
look = |memory, text| look_at(memory, screen_from(text))

look_at : Memory, Sight.Screen -> Memory
look_at = |memory, screen| {
	profile = Fixture.wand_and_belt_profile
	memory.after_look(Sight.of(screen), { profile, trip: Err(Untold) }).memory
}

screen_from : Str -> Sight.Screen
screen_from = Fixture.read

new_memory : Memory
new_memory = Memory.fresh

expect look(after_wand, Fixture.character) == {
	..after_wand,
	gear_seen_at: Ok(after_wand.now()),
	resistances: Read({
		known: [
			{ damage: Fire, percent: 6 },
			{ damage: Lightning, percent: 0 },
			{ damage: Chaos, percent: 0 },
		],
		at: after_wand.now(),
	}),
}

after_belt : Memory
after_belt = look(after_wand, Fixture.linen_belt)

# There was less gold here, and the belt is gone.
expect look(after_belt, Fixture.character).bag.checked == []

## What someone wearing the linen belt remembers when a checked belt isn't in the bag any more.
after_belt_left : Sight.Screen -> Memory
after_belt_left = |screen| {
	wearing = {
		..after_wand,
		worn: [Fixture.item(Fixture.worn_linen_belt)],
		pictures: screen_from(Fixture.full_bag).slots,
		bag: bag_without_belt,
	}
	look_at(wearing, screen)
}

## A bag where a belt was checked, before something else was in its place.
bag_without_belt : Bag.Remembered
bag_without_belt = {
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
	{ ..synced.remembered, checked: synced.remembered.checked.map(whitened) }
}

## The full bag, with a belt on that looks different.
with_another_belt : Sight.Screen
with_another_belt = {
	screen = screen_from(Fixture.full_bag)
	whitened = |entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }
	slots = screen.slots.map(|entry| if (entry.slot == Belt) whitened(entry) else entry)
	{ ..screen, slots }
}

# With nothing pointed at, a checked belt that left the bag is the one in the slot that changed.
expect after_belt_left(with_another_belt).worn.map(|item| item.name) == ["Good Belt"]
expect after_belt_left(screen_from(Fixture.full_bag)).worn.map(|item| item.name) == ["Linen Belt"]

# A belt that was only picked up isn't put on, though the slot it fits in lights up, and it's still
# remembered.
expect {
	hint = {
		text: "X Return Item",
		left: 2450,
		top: 3106,
		right: 2782,
		bottom: 3145,
		color: 0xb5b593,
	}
	holding = { ..with_another_belt, lines: with_another_belt.lines.append(hint) }
	{ worn, bag, .. } = after_belt_left(holding)
	belts = worn.concat(bag.checked.map(|entry| entry.item))
	belts.map(|item| item.name) == ["Linen Belt", "Good Belt"]
}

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

# The number on a checked stack in the bag, which is 12 now, adds to the one in the tab.
expect after_orb.orb_places().len() == 1

## Looks at a tab of the stash with the full bag beside it.
look_in_stash : Memory, List(Squares.Picture) -> Memory
look_in_stash = |memory, stash| look_at(memory, { ..screen_from(Fixture.full_bag), stash })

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

copy : Memory, Str, { puts_on : Bool } -> Memory
copy = |memory, text, { puts_on }|
	memory.after_copy(Fixture.item(text), { profile: Fixture.wand_and_belt_profile, puts_on })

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

blue_wand : Str
blue_wand =
	\\Magic
	\\Bone Wand of Excitement
	\\--------
	\\Grants Skill: Level 2 Bone Blast
	\\12% increased Mana Regeneration Rate

white_wand : Str
white_wand = "Normal\nBone Wand\n--------\nGrants Skill: Level 2 Bone Blast"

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
	checked = in_bag.map(
		|{ text, place }| { item: wand(text), place, picture: [], is_carried_over: False },
	)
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

framed_squares : Squares.Place
framed_squares = { column: 3, row: 0, columns: 1, rows: 3 }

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

# It's read there, so it isn't carried over from before any more, unlike what's beside it.
expect {
	carried_over = |place| {
		item: Fixture.item("Item Class: Wands\nRarity: ${blue_wand}"),
		place,
		picture: [],
		is_carried_over: True,
	}
	checked = [framed_squares, { ..framed_squares, column: 5 }].map(carried_over)
	before = { ..new_memory, bag: { ..Bag.nothing, checked } }
	after = look_at(before, crafting_screen({ framed: SquaresInBag }))
	after.bag.checked.map(|entry| entry.is_carried_over) == [False, True]
}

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

expect after_bench == {
	..after_belt,
	can_salvage: True,
	gear_seen_at: Ok(after_belt.now()),
}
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

expect Memory.from_saved(Memory.fresh.to_saved()) == Memory.fresh
expect {
	bag = { ..after_belt.bag, checked: [], aside: after_belt.bag.checked }
	with_aside = { ..wearing_rings, bag }
	!with_aside.bag.aside.is_empty() and Memory.from_saved(with_aside.to_saved()) == with_aside
}

## Someone who wears two rings, whose slots are known.
wearing_rings : Memory
wearing_rings = {
	..new_memory,
	worn: [ring_with("5"), ring_with("7")],
	pictures: [filled_with(LeftRing, 0x5a5a5a), filled_with(RightRing, 0x636363)],
	rings: [
		{ slot: LeftRing, ring: ring_with("5") },
		{ slot: RightRing, ring: ring_with("7") },
	],
}

filled_with : Kind.Slot, U32 -> Gear.SlotPicture
filled_with = |slot, color| { slot, picture: List.repeat(color, 36) }

ring_with : Str -> Item
ring_with = |mana| Fixture.item(
	"Item Class: Rings\nRarity: Magic\nThing\n--------\n+${mana} to maximum Mana",
)

# Only the ring that was taken off is forgotten, and a ring that's put on takes the slot of the one
# that isn't worn any more.
expect {
	slots = [filled_with(LeftRing, 0x5a5a5a), filled_with(RightRing, 0)]
	{ worn, rings, .. } = look_at(wearing_rings, { ..screen_from(Fixture.full_bag), slots })
	(worn, rings) == ([ring_with("5")], [{ slot: LeftRing, ring: ring_with("5") }])
}
expect {
	left = bag_without_belt.checked.map(|entry| { ..entry, item: ring_with("9") })
	before = { ..wearing_rings, bag: { ..bag_without_belt, checked: left } }
	slots = [filled_with(LeftRing, 0x5a5a5a), filled_with(RightRing, 0x909090)]
	look_at(before, { ..screen_from(Fixture.full_bag), slots }).worn == [
		ring_with("5"),
		ring_with("9"),
	]
}
expect {
	options = { profile: Fixture.wand_and_belt_profile, puts_on: True }
	{ worn, rings, .. } = wearing_rings.after_copy(ring_with("9"), options)
	worn.len() == 2 and rings.len() == 2 and rings.all(|{ ring, .. }| worn.contains(ring))
}

# A worn ring that's read is in the slot that glows, even if the other one looks different too. Only
# the right one is golden down to its corner here.
expect {
	seen = {
		..Sight.of(screen_from(Fixture.full_bag)),
		worn: Ok(ring_with("9")),
		gear: [filled_with(LeftRing, 0x0a0a90), filled_with(RightRing, 0x907040)],
	}
	options = { gone: [], profile: Fixture.wand_and_belt_profile }
	{ remembered: { worn, .. }, unsure_of } = gear_after(wearing_rings, seen, options)
	(worn, unsure_of) == ([ring_with("5"), ring_with("9")], [LeftRing])
}

# A file says which version saved it, and one from any other isn't read.
expect {
	text = after_belt.to_saved()
	of_version = |version| text.replace_first("\"version\":6", "\"version\":${version}")
	["5", "6", "7"].map(|version| Memory.read_saved(of_version(version))) == [
		Err(OtherVersion(5)),
		Ok(after_belt),
		Err(OtherVersion(7)),
	]
}

# An older file can have fields of another kind, and its version still says why it isn't read.
expect Memory.read_saved("{\"version\":1,\"level\":8}") == Err(OtherVersion(1))

# A file that isn't what's saved says why, and so does one that lacks a field.
expect {
	text = after_belt.to_saved()
	is_not_understood = |saved| match Memory.read_saved(saved) {
		Err(NotUnderstood(_)) => True
		_ => False
	}
	[
		is_not_understood(text),
		is_not_understood(text.drop_suffix("}")),
		is_not_understood(text.replace_first("\"can_salvage\":false", "\"can_salvage\":0")),
		is_not_understood(text.replace_first(",\"version\":6", "")),
		is_not_understood(text.replace_first("\"can_salvage\":false,", "")),
	] == [False, True, True, True, True]
}
expect Memory.from_saved("{") == Memory.fresh

# The options that were suggested are kept. The options themselves are read again on each press.
expect {
	suggested = {
		..after_belt,
		suggested: [Options.sockets_name],
		options: Options.from_lines(["always_show_sockets=false"]),
	}
	Memory.from_saved(suggested.to_saved()) == { ..suggested, options: Options.unknown }
}

# What the belt looks like outlasts the trip, and so does the belt while it's in its place.
expect after_belt.likenesses.map(|{ class, .. }| class) == [Belts]

## The belt's memory, after a look at the bag on the next trip.
next_trip : Memory
next_trip = {
	looked = after_belt.after_look(
		Sight.of(screen_from(Fixture.full_bag)),
		{ profile: Fixture.wand_and_belt_profile, trip: Ok("next") },
	)
	looked.memory
}

expect next_trip.bag.checked == after_belt.bag.checked.map(
	|entry| { ..entry, is_carried_over: True },
)
expect next_trip.likenesses == after_belt.likenesses
expect Memory.from_saved(next_trip.to_saved()) == next_trip

# Something else in the bag still has to be checked, beside a belt that the build has no use for and
# that looks like one that was read.
expect {
	profile = {
		..Fixture.wand_and_belt_profile,
		slots: [{ class: Wands, needs_energy_shield: False }],
	}
	{ not_for_build, .. } = { ..after_belt, bag: Bag.nothing }.after_look(
		Sight.of(screen_from(Fixture.full_bag)),
		{ profile, trip: Err(Untold) },
	)
	not_for_build == [{ column: 0, row: 3, columns: 2, rows: 1 }]
}
expect {
	profile = {
		..Fixture.wand_and_belt_profile,
		slots: [{ class: Wands, needs_energy_shield: False }],
	}
	{ has_unchecked, .. } = after_belt.after_look(
		Sight.of(screen_from(Fixture.full_bag)),
		{ profile, trip: Ok("next") },
	)
	has_unchecked
}

# What's known about the stash is kept.
expect {
	memory = look_in_stash(
		look_in_stash(after_wand, Fixture.stash_tabs.currency),
		Fixture.stash_tabs.runes,
	)
	memory.in_stash.runes_seen_at.is_ok() and Memory.from_saved(memory.to_saved()) == memory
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
				.keep_if(|{ item, .. }| item.class == StackableCurrency)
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
percents_of = |{ resistances, .. }|
	match resistances {
		Read({ known, .. }) => known.map(|{ percent, .. }| percent)
		NeverRead | GearChanged(_) => []
	}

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

## A belt with these lines, as the game copies it.
belt_with : Str -> Str
belt_with = |lines| "Item Class: Belts\nRarity: Magic\nBelt\n--------\n${lines}"

# Resistances come from gear, so they can't be gone by once gear with any of them changes. Other
# gear leaves them as they were, and so does another stat on the same gear.
expect {
	known = look_at(after_wand, cold_read_again)
	put_on = |memory, lines| copy(memory, belt_with(lines), { puts_on: True })
	in_plain = put_on(known, "+5 to maximum Life")
	in_warm = look_at(put_on(known, "+9% to Fire Resistance"), cold_read_again)
	memories = [
		copy(known, belt_with("+9% to Fire Resistance"), { puts_on: False }),
		in_plain,
		put_on(in_plain, "+5 to maximum Life\n+9 to maximum Mana"),
		put_on(in_plain, "+9% to Fire Resistance"),
		in_warm,
		put_on(in_warm, "+9% to Fire Resistance\n+5 to maximum Life"),
		put_on(in_warm, "+8% to Fire Resistance"),
		put_on(in_warm, "+5 to maximum Life"),
	]
	all = [6, 18, 0, 0]
	memories.map(percents_of) == [all, all, all, [], all, all, [], []]
}
expect {
	known = look_at(after_wand, cold_read_again)
	warm = belt_with("+9% to all Elemental Resistances")
	copy(known, warm, { puts_on: True }).resistances == GearChanged(Belts)
}

# All of the gear is seen when nothing is pointed at, and what's read at a press is as old as that.
expect {
	later = { ..after_wand, level: Ok(12), area_level: Ok(15), today: Ok("2026-12-15") }
	gear_seen_at = |text| look(later, text).gear_seen_at
	now = { level: Ok(12), area_level: Ok(15), day: Ok("2026-12-15") }
	[Fixture.character, Fixture.full_bag, Fixture.linen_belt].map(gear_seen_at) == [
		Ok(now),
		Ok(now),
		Err(NeverRead),
	]
}

# They're saved, below 0 too.
expect {
	known = {
		..after_belt,
		resistances: Read({
			known: [{ damage: Fire, percent: 6 }, { damage: Chaos, percent: -5 }],
			at: { level: Ok(12), area_level: Ok(15), day: Ok("2026-12-15") },
		}),
	}
	Memory.from_saved(known.to_saved()) == known
}
expect [NeverRead, GearChanged(Belts)].all(
	|resistances| {
		known = { ..after_belt, resistances }
		Memory.from_saved(known.to_saved()) == known
	},
)

# A look with the skills window open remembers each skill's level.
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
	known.skill_levels == [
		{ name: "CONTAGION", level: 1, is_raised: False, seen_at: after_belt.now() },
	]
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

# The room for supports is remembered until gear with an attribute changes, with when it was read,
# and saved.
expect {
	capacity = Fixture.lines(
		\\793|2603|1387|2643|174|174|141|SUPPORT GEM CAPACITY:
		\\740|2682|961|2736|218|216|205|STR (2/3)
	)
	screen = screen_from(Fixture.worn_wand)
	at_twelve = { ..after_wand, level: Ok(12), today: Ok("2026-12-15") }
	known = look_at(at_twelve, { ..screen, lines: screen.lines.concat(capacity) })
	later = look({ ..known, level: Ok(13) }, Fixture.worn_wand)
	put_on = |lines| copy(later, belt_with(lines), { puts_on: True })
	read = Ok({
		room: [{ attribute: Strength, used: 2, holds: 3 }],
		seen_at: { level: Ok(12), area_level: Err(Unsure), day: Ok("2026-12-15") },
	})
	kept = [known, later, put_on("+9% to Fire Resistance"), Memory.from_saved(known.to_saved())]
	forgotten = [
		"+9 to Strength",
		"+9 to Strength and Dexterity",
		"+9 to Intelligence",
		"9% increased Dexterity",
		"+3 to all Attributes",
	].map(put_on)
	rooms = |memories| memories.map(|memory| memory.support_room)
	rooms(kept) == kept.map(|_| read) and rooms(forgotten) == forgotten.map(|_| Err(NotKnown))
}

# The level a seller's gear was seen at is kept.
expect {
	seen = { ..after_belt, seller_seen_at: Ok(12) }
	Memory.from_saved(seen.to_saved()) == seen
}

## The belt's memory, saved with two resistances.
with_resistances : Str
with_resistances = {
	known = "{\"damage\":\"Fire\",\"percent\":6},{\"damage\":\"Chaos\",\"percent\":-5}"
	saved = { ..after_belt, resistances: Read({ known: [], at: after_belt.now() }) }.to_saved()
	saved.replace_first("\"known\":[]", "\"known\":[${known}]")
}

# Resistances are saved by their names, and read back the same.
expect Memory.from_saved(with_resistances).to_saved() == with_resistances
expect percents_of(Memory.from_saved(with_resistances)) == [6, -5]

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

# The belt that was worn comes off, even if one of its stats is missed when it's read in the bag.
expect {
	yellow_belt = |name, stats| Fixture.item(
		\\Item Class: Belts
		\\Rarity: Rare
		\\${name}
		\\Linen Belt
		\\--------
		\\${stats}
	)
	known = yellow_belt("Doom Cord", "13% increased Evasion Rating\n+5 to maximum Life")
	misread = yellow_belt("Doom Cord", "+5 to maximum Life")
	put_on = yellow_belt("Grim Lash", "+9 to maximum Life")
	place = { column: 0, row: 3, columns: 2, rows: 1 }
	swapped = swapped_in(
		[known],
		{
			gone: [{ item: put_on, place, picture: [], is_carried_over: False }],
			pointed_at: Ok(misread),
			place: Ok(place),
			unsure_of: [],
			profile: Fixture.profile,
		},
	)
	swapped == Ok({ item: put_on, worn: [] })
}

# What the character resists goes by the last area they fought in, and by the worn gear until it's
# been read.
expect {
	ring = Fixture.item(
		\\Item Class: Rings
		\\Rarity: Normal
		\\Ring
		\\--------
		\\+25% to Fire Resistance
	)
	in_maps = Ok({ level: 65, is_there: True, deaths: 0, latest_death: NotRecent })
	resisted = { ..new_memory, worn: [ring], area: in_maps }.resisted()
	fire = resisted.known.find_first(|{ damage, .. }| damage == Fire)
	(fire.map_ok(|{ percent, .. }| percent), resisted.enough) == (Ok(25), 75)
}

# A ring that's put on takes the place of the one that a card would name.
expect {
	ring = |stats| Fixture.item("Item Class: Rings\nRarity: Magic\nThing\n--------\n${stats}")
	fire_ring = ring("+25% to Fire Resistance")
	better_cold_ring = ring("+40% to Cold Resistance")
	cold_ring = ring("+30% to Cold Resistance")
	profile = {
		..Fixture.profile,
		slots: [{ class: Rings, needs_energy_shield: False }],
		weights: ["Fire", "Cold"].map(
			|damage| { stat: "+#% to ${damage} Resistance", weight: 1 },
		),
	}
	before = { ..new_memory, worn: [fire_ring, better_cold_ring] }
	before.after_copy(cold_ring, { profile, puts_on: True }).worn == [fire_ring, cold_ring]
}

# A tooltip can darken the boots here, but not the helmet.
expect {
	screen = screen_from(Fixture.forgemark_material)
	whitened = |entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }
	before = { ..after_wand, pictures: screen.slots.map(whitened) }
	profile = Fixture.wand_and_belt_profile
	looked = before.after_look(Sight.of(screen), { profile, trip: Err(Untold) })
	[Boots, Helmet].map(|slot| looked.unsure_of.contains(slot)) == [False, True]
}

stashed : Memory -> List(GemTab.Gem)
stashed = |{ in_stash, .. }| in_stash.gems.map(|{ gem, .. }| gem)

after_gem_tab : Memory
after_gem_tab = look_at_gems(new_memory, Fixture.pointed_in_gem_tab, Squares.hidden)

## A look at these lines at level 12, with this in the bag.
look_at_gems : Memory, Str, Squares.Seen -> Memory
look_at_gems = |before, rows, bag|
	look_at(
		{ ..before, level: Ok(12) },
		{ ..Sight.unreadable, width: Ok(5120), lines: Fixture.lines(rows), bag },
	)

# A gem pointed at in the gem tab is remembered with when that was, and saved.
expect after_gem_tab.in_stash.gems == [
	{ gem: UncutSkill(4), seen_at: { ..new_memory.now(), level: Ok(12) } },
]
expect Memory.from_saved(after_gem_tab.to_saved()) == { ..after_gem_tab, area: Err(Unsure) }

# It's saved by its kind and level, or by its name.
expect {
	support = { gem: MadeSupport("Heft"), seen_at: new_memory.now() }
	gems = after_gem_tab.in_stash.gems.append(support)
	known = { ..after_gem_tab, in_stash: { ..after_gem_tab.in_stash, gems } }
	saved = known.to_saved()
	is_there = |text| saved.contains(text)
	is_there("{\"gem\":{\"UncutSkill\":4},") and is_there("{\"gem\":{\"MadeSupport\":\"Heft\"},")
		and Memory.from_saved(saved) == known
}

# It stays while other things are looked at, and goes once the tab has none of its level.
expect stashed(look(after_gem_tab, Fixture.full_bag)) == [UncutSkill(4)]
expect stashed(look_at_gems(after_gem_tab, Fixture.gem_tab_lines, Squares.hidden)) == []

# Looking at orbs or copying an item leaves the gems as they were.
expect stashed(look_in_stash(after_gem_tab, Fixture.stash_tabs.currency)) == [UncutSkill(4)]
expect stashed(copy(after_gem_tab, Fixture.worn_linen_belt, { puts_on: True })) == [UncutSkill(4)]

# One that turns up in the bag was taken from the tab, but not one that was there already.
expect {
	in_bag = screen_from(Fixture.linen_belt).bag
	without_button = Fixture.pointed_in_gem_tab.replace_each("RESERVE", "")
	tooltip = without_button.replace_each("Unstash", "Stash")
	fetched = look_at_gems(after_gem_tab, tooltip, in_bag)
	seen_again = look_at_gems(
		{ ..fetched, in_stash: after_gem_tab.in_stash },
		tooltip,
		in_bag,
	)
	(fetched.bag.checked.len(), stashed(fetched), stashed(seen_again)) == (1, [], [UncutSkill(4)])
}

# One that a skill was levelled with is gone from the stash.
expect {
	skills = |level|
		\\793|2603|1387|2643|174|174|141|SUPPORT GEM CAPACITY:
		\\558|1841|981|1880|217|212|192|LVL:${level} CONTAGION
	after_window = |memory, level| look_at_gems(memory, skills(level), Squares.hidden)
	at_three = after_window(after_gem_tab, "3")
	[at_three, after_window(at_three, "4")].map(stashed) == [[UncutSkill(4)], []]
}
