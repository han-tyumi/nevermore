import pf.Overlay

import Advice
import Bag
import Build
import Cards
import Crafting
import Fixture
import Forgemark
import Gamble
import Gear
import Gems
import Item
import Kind
import Likeness
import Look
import Memory
import Next
import Options
import Play
import Resistances
import Sight
import Skill
import Squares
import Stash
import Tooltip
import Upgrade
import Verdict
import Window
import Worn

## Decides what a press is about, and which card and outlines to show for it.
Judge :: [].{

	## What one press read: the screen, an item the game copied, or that it had none to copy.
	Reading : [Showed(Sight.Screen), Copied({ text : Str, puts_on : Bool }), NothingCopied({ puts_on : Bool })]

	## What the card is about: the item pointed at, or the window or stash tab that's open, unless
	## there's none of those, or what needs doing whatever is on screen.
	Subject : [InFocus, Status]

	## What's remembered next, and the card to show.
	Judged : { memory : Memory, card : Overlay.Card }

	## Judges whatever a press read.
	press : Memory, Reading, { subject : Subject, build : Try(Verdict.Profile, Build.Failure), trip : Str, look : Look.Choices } -> Judged
	press = |before, reading, { subject, build, trip, look }|
		match (reading, build) {
			(NothingCopied(_), _) => { memory: before, card: Cards.nothing }
			(_, Err(failure)) => { memory: before, card: Cards.build_failure(failure) }
			(Showed(shown), Ok(profile)) => judge_shown(before, shown, { subject, profile, trip, look })
			(Copied({ text, puts_on }), Ok(profile)) => judge_copied(before, text, { profile, puts_on, look })
		}
}

## Brings everything remembered up to date with the screen, then makes the card. While a modifier
## is being picked, nothing has changed yet, so it's all left as it was.
judge_shown : Memory, Sight.Screen, { subject : Judge.Subject, profile : Verdict.Profile, trip : Str, look : Look.Choices } -> Judge.Judged
judge_shown = |before, shown, { subject, profile, trip, look }| {
	seen = Sight.of(shown)
	match seen.picking {
		Ok(_) if subject == Status => judge_shown(before, Sight.unreadable, { subject, profile, trip, look })
		Ok(picking) => { memory: before, card: Cards.with_key(picking_card(before, picking, { slots: shown.slots, gear_frames: seen.gear_frames, profile }), look) }
		Err(NotPicking) => {
			looked = before.after_look(seen, { profile, trip })
			{ memory, unsure_of, .. } = looked
			known = { before, seen, looked, bag: Advice.on_bag(memory, { unsure_of, profile }), profile, look }
			card = match topic(subject, seen) {
				PointedAt => item_card(known) |> mark_unused_in_window(known)
				PointedAtRandom(random) => random_item_card(random, known)
				RandomItems => random_items_card(known)
				OpenWindow(action) => window_card(action, known) |> mark_unused_in_window(known)
				StashTab => stash_tab_card(known) |> mark_unused_in_window(known)
				Skills => skills_card(known) |> with_gem_to_use(known)
				WhatToDo => to_do_card(known) |> with_resistances(known)
			}
			suggested = if (card.lines.contains(Cards.show_sockets)) memory.suggested.append(Options.sockets_name) else memory.suggested
			{ memory: { ..memory, suggested }, card: Cards.with_key(card, look) }
		}
	}
}

## Judges an item the game copied, which may be one that's being put on.
judge_copied : Memory, Str, { profile : Verdict.Profile, puts_on : Bool, look : Look.Choices } -> Judge.Judged
judge_copied = |before, text, { profile, puts_on, look }|
	match Item.parse(text) {
		Err(NotAnItem) => { memory: before, card: Cards.not_an_item }
		Ok(item) => {
			memory = before.after_copy(item, { profile, puts_on })
			card = match Advice.on_material(item, memory, { unsure_of: [], profile }) {
				Ok(advice) => forgemark_card(item, advice)
				Err(NotAMaterial) if Worn.holds(memory.worn, { item, profile }) => worn_card(memory, item, { profile, is_newly_worn: puts_on and Kind.is_gear(item.class) })
				Err(NotAMaterial) => verdict_card(item, Advice.on_item(item, memory, { unsure_of: [], profile }), { look, window: Err(NoWindow), can_see_worn: True })
			}
			{ memory, card }
		}
	}

## What the card is about, out of everything on screen. Someone who points at a quest item isn't
## asking about it, because the cursor is often there when the bag opens.
topic : Judge.Subject, Sight.Seen -> [PointedAt, PointedAtRandom(Tooltip.Random), RandomItems, OpenWindow(Verdict.Action), StashTab, Skills, WhatToDo]
topic = |subject, { pointed_at, random_item, sells_random, purpose, is_gear_shown, is_stash_open, is_skills_open, .. }|
	match (random_item, purpose) {
		(Ok(random), _) if subject == InFocus => PointedAtRandom(random)
		_ if subject == InFocus and pointed_at != Err(NoTooltip) and !(pointed_at.map_ok(Item.is_for_quest) ?? False) => PointedAt
		_ if subject == InFocus and is_skills_open => Skills
		_ if subject == Status or !is_gear_shown => WhatToDo
		_ if sells_random => RandomItems
		(_, Ok(open)) => OpenWindow(window_action(open))
		_ if is_stash_open => StashTab
		_ => WhatToDo
	}

## Everything the card for a look at the screen can go by.
Known : { before : Memory, seen : Sight.Seen, looked : Memory.Looked, bag : List(Advice.InBag), profile : Verdict.Profile, look : Look.Choices }

## The card for the item that's pointed at. What to use, or to use it on, stands out when nothing
## else in the bag is outlined.
item_card : Known -> Overlay.Card
item_card = |known| {
	card = about_item(known) |> with_news(known) |> Cards.point_out(unsure_frames(known))
	used = to_use_with_item(known)
	if !used.is_empty() {
		Cards.mark_use(card, used)
	} else if known.seen.purpose.is_err() {
		card |> mark_bag(checked_in_sight(known), { look: known.look }) |> mark_not_for_build(known)
	} else {
		# Whether these go in the window isn't known.
		mark_bag(card, checked_in_sight(known), { look: known.look })
	}
}

about_item : Known -> Overlay.Card
about_item = |known| {
	{ before, seen, looked: { memory, unsure_of, .. }, profile, look, .. } = known

	# On a screen of an unknown shape, worn gear is only seen when it's shown next to the item.
	can_see_worn = seen.panel_side.is_ok() or seen.worn.is_ok()
	match seen.planned_gem {
		Ok({ name, level, reserves_spirit: is_spirit }) => {
			note = profile.skills.find_first(|skill| Skill.is_same(skill.name, name)).map_ok(|skill| skill.note) ?? ""
			return Cards.planned_gem({ name, uncut_gem: Skill.uncut_gem(name, { reserves_spirit: is_spirit }), level, note })
		}
		Err(NoGem) => {}
	}
	match (seen.pointed_at, seen.orb_in_use) {
		(Err(NoTooltip), _) => Cards.nothing
		(Err(ShowsRanges), _) => Cards.unreadable(ShowsRanges)
		(Err(Unclear), _) => Cards.unreadable(Unclear)
		(Ok(item), Ok(orb)) => crafting_card(memory, item, { orb, profile })
		(Ok(item), Err(NotCrafting)) if seen.price != NotForSale => sale_card(memory, item, { price: seen.price, gold: seen.gold, profile, look, can_see_worn })
		(Ok(item), Err(NotCrafting)) if seen.place_in_bag.is_ok() and Worn.holds(memory.worn, { item, profile }) => {
			fitting = Kind.slots_for(item.class)
			is_still_worn = seen.gear.any(|entry| fitting.contains(entry.slot)) and !unsure_of.any(|slot| fitting.contains(slot))
			if (is_still_worn) verdict_card(item, verdict_on(item, known), { look, window: seen.purpose.map_ok(window_action), can_see_worn }) else Cards.last_worn
		}
		(Ok(item), Err(NotCrafting)) =>
			match Advice.on_material(item, memory, { unsure_of, profile }) {
				Ok(advice) => forgemark_card(item, advice)
				Err(NotAMaterial) if Worn.holds(memory.worn, { item, profile }) => worn_card(memory, item, { profile, is_newly_worn: memory.worn != before.worn and (seen.worn == seen.pointed_at or seen.crafting_on.is_ok()) })
				Err(NotAMaterial) => verdict_card(item, verdict_on(item, known), { look, window: seen.purpose.map_ok(window_action), can_see_worn })
			}
	}
}

## Where the worn item is that a forgemark material goes on, or the orb to use on any other item.
to_use_with_item : Known -> List(Overlay.ScreenArea)
to_use_with_item = |known| {
	{ seen, looked: { memory, unsure_of, .. }, profile, .. } = known
	match (seen.owned, seen.orb_in_use) {
		(Ok(item), Err(NotCrafting)) =>
			match Advice.on_material(item, memory, { unsure_of, profile }) {
				Ok({ target: Ok(target), .. }) => frames_of(target, known)
				_ if Gems.uncut_in(item.name).is_ok() => skill_row_for(item, known)
				_ => {
					tip = if (Worn.holds(memory.worn, { item, profile })) Advice.on_worn(item, { memory, profile }) else verdict_on(item, known).orb_tip
					match tip {
						Ok({ orb, .. }) => find(Verdict.orb_name(orb), known).map_ok(|area| [area]) ?? []
						Err(NoOrb) => []
					}
				}
			}
		_ => []
	}
}

## What to do with the item that's pointed at, which can be one of the checked ones.
verdict_on : Item, Known -> Verdict
verdict_on = |item, { seen, looked, bag, profile, .. }|
	match bag.find_first(|entry| entry.item == item and Ok(entry.place) == seen.place_in_bag) {
		Ok({ verdict, .. }) => verdict
		Err(_) => Advice.on_item(item, looked.memory, { unsure_of: looked.unsure_of, profile })
	}

## The card for the window that's open, which is only about what it's for.
window_card : Verdict.Action, Known -> Overlay.Card
window_card = |action, known| {
	{ looked: { has_unchecked, not_for_build, .. }, bag, look, .. } = known
	with_socket = unchecked_with_socket(known)
	for_window = checked_in_sight(known).keep_if(|{ verdict, .. }| verdict.action == action)
	settled = for_window.keep_if(|{ is_settled, .. }| is_settled)
	is_waiting = settled.len() < for_window.len()

	# These can be greyed out here, so they don't have to be in sight.
	for_others = [Sell, Disenchant, Salvage]
		.drop_if(|other| other == action)
		.map(|other| { action: other, count: bag.count_if(|{ verdict, is_settled, .. }| is_settled and verdict.action == other) + with_socket.count_if(|marked| marked.action == other) })
	Cards.for_window({ action, count: settled.len(), for_others, has_more_to_check: is_waiting or has_unchecked or !not_for_build.is_empty(), has_unchecked, not_for_build: not_for_build.len(), look })
		|> with_news(known)
		|> Cards.point_out(if (is_waiting) unsure_frames(known) else [])
		|> mark_bag(settled, { look: known.look })
}

## The card for the random item that's pointed at.
random_item_card : Tooltip.Random, Known -> Overlay.Card
random_item_card = |{ name, class, defences }, known| {
	price = match known.seen.price {
		Gold(amount) => Ok(amount)
		NotForSale | Unclear => Err(Unclear)
	}
	{ action, reason } = class.map_ok(|kind| Gamble.advise(kind, { defences, price, known: known_for_gamble(known) })) ?? { action: YourCall, reason: UnknownKind }
	Cards.random_item(name, { action, reason, look: known.look }) |> with_news(known) |> Cards.point_out(unsure_frames(known))
}

## The card for a seller's random items, when none is pointed at.
random_items_card : Known -> Overlay.Card
random_items_card = |known| {
	{ looked: { unsure_of, has_unchecked, .. }, .. } = known
	about = known_for_gamble(known)
	found = Gamble.best(about).map_ok(|weak| { weak, most_gold: Upgrade.gold_to_risk(about.gold ?? 0) })
	Cards.random_items(found, { is_sure: unsure_of.is_empty(), has_unchecked }) |> with_news(known) |> Cards.point_out(unsure_frames(known))
}

known_for_gamble : Known -> Gamble.Known
known_for_gamble = |{ seen, looked: { memory, unsure_of, .. }, profile, .. }| { gear: Advice.known_to(memory, profile), gold: U64.from_str(seen.gold).map_err(|_| Unclear), unsure_of, seen_slots: seen.gear.map(|{ slot, .. }| slot) }

## The card for the stash tab that's open.
stash_tab_card : Known -> Overlay.Card
stash_tab_card = |known| {
	{ before, seen, looked: { memory, .. }, profile, look, .. } = known

	# Someone who looks at a stash tab isn't asking about the bag, or another tab.
	steps = Next.steps({ ..known_for_steps(known), has_unchecked: False, has_seen_runes: True, area: Err(Unsure) }, profile)
	is_new = memory.orbs != before.orbs or memory.in_stash != before.in_stash
	Cards.stash_tab({ found: found_in_tab(seen.stash, memory), is_new, steps, look })
		|> with_news(known)
		|> suggest_sockets({ steps, memory })
		|> outline_steps({ used: to_use_in_steps(steps, known, { needs_both: True }), known })
}

## The card for the skills to use at the character's level, or what to do next when the build
## doesn't say.
skills_card : Known -> Overlay.Card
skills_card = |known|
	match planned_now(known) {
		Ok(steps) => Cards.skills_to_use(steps, known.looked.memory.level) |> with_news(known)
		Err(NothingPlanned) => to_do_card(known)
	}

planned_now : Known -> Try({ pack : List(Play.Step), boss : List(Play.Step) }, [NothingPlanned])
planned_now = |{ looked: { memory, .. }, profile, .. }|
	if (memory.level == Verdict.unknown_level) Err(NothingPlanned) else Play.now(profile.play, { level: memory.level, worn: memory.worn })

## The row of the skill that an uncut gem levels, if the skills window shows it.
skill_row_for : Item, Known -> List(Overlay.ScreenArea)
skill_row_for = |item, { seen, looked: { memory, .. }, profile, .. }|
	match Gems.uncut_in(item.name).map_ok(|uncut| Gems.use_on(uncut, { known: memory.skill_levels, level: memory.level, skills: profile.skills })) {
		Ok(Ok(Level({ skill, .. }))) => Gems.row_for(skill, seen.skill_rows).map_ok(|area| [area]) ?? []
		_ => []
	}

## Says what to do with an uncut gem in the bag that levels a skill in sight, and outlines both.
with_gem_to_use : Overlay.Card, Known -> Overlay.Card
with_gem_to_use = |card, known| {
	with_row = checked_in_sight(known).keep_oks(|{ item, area, verdict, .. }| skill_row_for(item, known).first().map_ok(|row| { item, verdict, areas: [area, row] }))
	match with_row.first() {
		Ok({ item, verdict, areas }) => Cards.mark_use(Cards.with_reason(card, { item: item.name, reason: verdict.reason }), areas)
		Err(_) => card
	}
}

## The card for what to do next, whatever is on screen.
to_do_card : Known -> Overlay.Card
to_do_card = |known| {
	{ seen, looked: { memory, still_there, not_for_build, .. }, bag, profile, look, .. } = known
	steps = Next.steps(known_for_steps(known), profile)
	with_socket = unchecked_with_socket(known)
	to_do = [Identify, Use, Sell, Disenchant, Salvage, Stash].map(|action| { action, count: bag.count_if(|{ place, verdict, is_settled, .. }| is_settled and still_there.contains(place) and verdict.action == action) + with_socket.count_if(|marked| marked.action == action) })
	seen_now = if (!seen.is_gear_shown) Nothing else if (seen.pointed_at == Err(NoTooltip)) Everything({ free_squares: seen.free_squares }) else Part
	Cards.status({ steps, to_do, not_for_build: not_for_build.len(), seen_now, level: memory.level, orbs: memory.orbs, play: planned_now(known), look })
		|> with_news(known)
		|> suggest_sockets({ steps, memory })
		|> outline_steps({ used: to_use_in_steps(steps, known, { needs_both: !seen.is_gear_shown }), known })
}

known_for_steps : Known -> Next.Known
known_for_steps = |known| {
	{ looked: { memory, unsure_of, still_there, in_sight: places, not_for_build, with_empty_socket, has_unchecked }, bag, .. } = known
	{
		worn: memory.worn,
		unsure_of,
		checked: bag.keep_if(|{ place, .. }| still_there.contains(place)).map(|{ item, place, verdict, .. }| { item, verdict, is_in_sight: places.contains(place) }),
		has_unchecked,
		some_not_for_build: !not_for_build.is_empty() or !with_empty_socket.is_empty(),
		has_seen_runes: memory.in_stash.has_seen_runes,
		seller_seen_at: memory.seller_seen_at,
		area: memory.area,
		resistances: memory.resistances,
		level: memory.level,
		orbs: memory.orbs,
		has_counted_orbs: memory.in_stash.is_counted,
		orbs_in_sight: Verdict.every_orb.keep_if(|orb| find(Verdict.orb_name(orb), known).is_ok()),
		stashed_runes: Stash.runes.keep_if(|rune| memory.in_stash.runes.contains(rune.name)).map(|rune| { rune, is_in_sight: find(rune.name, known).is_ok() }),
	}
}

## Where the orb or rune to use is, and the item to use it on. The item can be left out when there's
## nothing in sight to use on it.
to_use_in_steps : List(Next.Step), Known, { needs_both : Bool } -> List(Overlay.ScreenArea)
to_use_in_steps = |steps, known, { needs_both }| {
	with_target = |name, target|
		match find(name, known) {
			Ok(area) => target.append(area)
			Err(_) => if (needs_both) [] else target
		}
	steps.join_map(
		|step|
			match step {
				UseOrb({ orb, item, item_place, .. }) => {
					target = if (item_place == Worn) frames_of(item, known) else checked_in_sight(known).keep_if(|entry| entry.item == item and entry.verdict.action == Upgrade).map(|{ area, .. }| area)
					with_target(Verdict.orb_name(orb), target)
				}
				UseRune({ rune, item, .. }) => with_target(rune.name, frames_of(item, known))
				PointAtGear
				| Wear(_)
				| CheckBag(_)
				| LevelUp(_)
				| Died(_)
				| CountOrbs
				| SeeRunes
				| LookAtSellers => []
			},
	)
}

## Outlines the gear to point at, what to use, and the rest of the bag.
outline_steps : Overlay.Card, { used : List(Overlay.ScreenArea), known : Known } -> Overlay.Card
outline_steps = |card, { used, known }|
	card
		|> Cards.mark_gear(unsure_frames(known))
		|> mark_bag(checked_in_sight(known).drop_if(|{ area, .. }| used.contains(area)), { look: known.look })
		|> mark_not_for_build(known)
		|> Cards.mark_use(used)

InSight : { item : Item, area : Overlay.ScreenArea, verdict : Verdict, is_settled : Bool }

## The checked items that can be seen in the bag.
checked_in_sight : Known -> List(InSight)
checked_in_sight = |{ seen, looked, bag, .. }|
	match seen.panel_side {
		Ok(panel_side) =>
			bag
				.keep_if(|{ place, .. }| looked.in_sight.contains(place))
				.map(|{ item, place, verdict, is_settled }| { item, area: Squares.frame(place, panel_side), verdict, is_settled })
		Err(UnknownShape) => []
	}

## Where an orb or rune can be seen, in the bag or the stash.
find : Str, Known -> Try(Overlay.ScreenArea, [NotInSight])
find = |name, known|
	checked_in_sight(known)
		.find_first(|{ item, .. }| item.name == name)
		.map_ok(|{ area, .. }| area)
		.on_err(|_| Stash.find(known.seen.stash, name))

## The slot a worn item is in, if it can only be in one and that can be seen.
frames_of : Item, Known -> List(Overlay.ScreenArea)
frames_of = |item, { seen, .. }| seen.gear_frames.keep_if(|{ slot, .. }| Kind.slots_for(item.class) == [slot]).map(|{ frame, .. }| frame)

unsure_frames : Known -> List(Overlay.ScreenArea)
unsure_frames = |{ seen, looked, .. }| seen.gear_frames.keep_if(|{ slot, .. }| looked.unsure_of.contains(slot)).map(|{ frame, .. }| frame)

mark_bag : Overlay.Card, List(InSight), { look : Look.Choices } -> Overlay.Card
mark_bag = |card, items, { look }| Cards.mark_checked(card, items.map(|{ area, verdict, .. }| { area, action: verdict.action }), { look: look })

mark_not_for_build : Overlay.Card, Known -> Overlay.Card
mark_not_for_build = |card, known| {
	{ seen, looked, look, .. } = known
	Cards.mark_not_for_build(card, frames_in_bag(looked.not_for_build, seen))
		|> Cards.mark_checked(unchecked_with_socket(known), { look: look })
}

## The unchecked items that aren't for the build and show an empty socket. As with a checked one,
## they're salvaged, or kept until salvaging is unlocked.
unchecked_with_socket : Known -> List({ area : Overlay.ScreenArea, action : Verdict.Action })
unchecked_with_socket = |{ seen, looked, .. }| {
	action = if (looked.memory.can_salvage) Salvage else Stash
	frames_in_bag(looked.with_empty_socket, seen).map(|area| { area, action })
}

## Where these places in the bag are on screen. The bag isn't looked at on a screen of an unknown
## shape, so nothing is found in it.
frames_in_bag : List(Squares.Place), Sight.Seen -> List(Overlay.ScreenArea)
frames_in_bag = |places, seen|
	match seen.panel_side {
		Ok(panel_side) => places.map(|place| Squares.frame(place, panel_side))
		Err(UnknownShape) => []
	}

## Outlines the gear in a seller's window or a stash tab that this build never uses, as far as it's
## known without pointing at it.
mark_unused_in_window : Overlay.Card, Known -> Overlay.Card
mark_unused_in_window = |card, { seen, looked, profile, .. }|
	match seen.in_window {
		Ok({ grid, squares, uncovered }) => Cards.mark_unused(card, Likeness.not_for_build(looked.memory.likenesses, { squares, unchecked: uncovered, profile }).map(|place| Window.frame(grid, place)))
		Err(NoGrid) => card
	}

## Adds the resistances, if the character screen shows them.
with_resistances : Overlay.Card, Known -> Overlay.Card
with_resistances = |card, { seen, looked: { memory, .. }, .. }|
	match seen.resistances {
		Err(NotShown) => card
		Ok(read) => {
			unread = Resistances.damage_types.drop_if(|damage| read.any(|entry| entry.damage == damage))
			Cards.with_resistances(card, { known: memory.resistances, unread, target: memory.area.map_ok(|area| Resistances.target(area.level)) })
		}
	}

with_news : Overlay.Card, Known -> Overlay.Card
with_news = |card, { before, looked, .. }| if (looked.memory.can_salvage and !before.can_salvage) Cards.note_salvaging(card) else card

## Once, when a rune is to go in a socket that may not be empty, and the game hides sockets.
suggest_sockets : Overlay.Card, { steps : List(Next.Step), memory : Memory } -> Overlay.Card
suggest_sockets = |card, { steps, memory: { options, suggested, .. } }| {
	is_left_to_you = |step|
		match step {
			UseRune({ item, .. }) => item.socket != Empty
			PointAtGear
			| Wear(_)
			| CheckBag(_)
			| UseOrb(_)
			| LevelUp(_)
			| Died(_)
			| CountOrbs
			| SeeRunes
			| LookAtSellers => False
		}
	if (steps.any(is_left_to_you) and options.sockets() == Hidden and !suggested.contains(Options.sockets_name)) { ..card, lines: card.lines.append(Cards.show_sockets) } else card
}

found_in_tab : List(Squares.Picture), Memory -> Cards.Found
found_in_tab = |stash, { orbs, in_stash, .. }|
	if !Stash.count_orbs(stash).is_empty() {
		Orbs(orbs)
	} else if !Stash.find_runes(stash).is_empty() {
		Runes(in_stash.runes)
	} else {
		NothingKnown
	}

worn_card : Memory, Item, { profile : Verdict.Profile, is_newly_worn : Bool } -> Overlay.Card
worn_card = |memory, item, { profile, is_newly_worn }| Cards.worn({ name: item.name, is_new: is_newly_worn, orb_tip: Advice.on_worn(item, { memory, profile }) })

verdict_card : Item, Verdict, { look : Look.Choices, window : Try(Verdict.Action, [NoWindow]), can_see_worn : Bool } -> Overlay.Card
verdict_card = |item, verdict, { look, window, can_see_worn }| Cards.verdict(item, verdict, { look, is_for_window: window == Ok(verdict.action), can_see_worn })

## What to do with an item that belongs in the open window.
window_action : Window.Purpose -> Verdict.Action
window_action = |purpose|
	match purpose {
		Disenchant => Disenchant
		Sell => Sell
	}

sale_card : Memory, Item, { price : [NotForSale, Unclear, Gold(U64)], gold : Str, profile : Verdict.Profile, look : Look.Choices, can_see_worn : Bool } -> Overlay.Card
sale_card = |memory, item, { price, gold, profile, look, can_see_worn }| {
	cost = match price {
		Gold(amount) => Ok(amount)
		NotForSale | Unclear => Err(Unclear)
	}
	advice = Advice.on_sale(item, memory, { price: cost, gold: U64.from_str(gold).map_err(|_| Unclear), profile })
	Cards.verdict(item, advice, { look, is_for_window: False, can_see_worn })
}

forgemark_card : Item, { target : Try(Item, [NoneFits]), action : Verdict.Action, reason : Forgemark.Reason } -> Overlay.Card
forgemark_card = |material, { target, action, reason }| Cards.forgemark({ material: material.name, target: target.map_ok(|item| item.name), action, reason })

## Says which modifier to pick, and asks for what's worn in the item's place if that has changed.
picking_card : Memory, Sight.Picking, { slots : List(Gear.SlotPicture), gear_frames : List({ slot : Kind.Slot, frame : Overlay.ScreenArea }), profile : Verdict.Profile } -> Overlay.Card
picking_card = |{ worn, pictures, .. }, { effect, item: picked_on, choices }, { slots, gear_frames, profile }|
	match picked_on {
		Err(_) => Cards.unreadable_to_pick
		Ok(item) => {
			unsure_of = Gear.sync({ worn, pictures }, { read: Err(NothingRead), seen: Gear.without_empty(slots), profile }).unsure_of
			frames = gear_frames
				.keep_if(|{ slot, .. }| unsure_of.contains(slot) and Kind.slots_for(item.class).contains(slot))
				.map(|{ frame, .. }| frame)
			Cards.pick(item.name, Forgemark.pick(item, { effect, choices, worn_score: Worn.score_to_beat(worn, { item, profile }), profile })) |> Cards.point_out(frames)
		}
	}

## The game already says when an orb can't be used at all.
crafting_card : Memory, Item, { orb : Crafting.PickedOrb, profile : Verdict.Profile } -> Overlay.Card
crafting_card = |memory, item, { orb, profile }| {
	advice = match orb.refusal {
		Ok(refusal) => { action: CantUseIt, reason: Refused(refusal) }
		Err(NotRefused) => Advice.on_orb(item, { orb: Upgrade.menu_orb(orb.name), memory, profile })
	}
	Cards.crafting({ orb: orb.name, item: item.name, advice })
}

new_memory : Memory
new_memory = Memory.fresh

screen_from : Str -> Sight.Screen
screen_from = Fixture.read

## How most tests press: pointing at something, with the build the saved screens are judged by.
usual_press : { subject : Judge.Subject, profile : Verdict.Profile, trip : Str, look : Look.Choices }
usual_press = { subject: InFocus, profile: Fixture.wand_and_belt_profile, trip: "", look: Look.defaults }

look : Memory, Str -> Judge.Judged
look = |memory, text| judge_shown(memory, screen_from(text), usual_press)

texts : Judge.Judged -> List(Str)
texts = |judged| judged.card.lines.map(|line| line.text)

## Everything the card says, with its row last.
said : Judge.Judged -> List(Str)
said = |judged| texts(judged).concat(judged.card.row.map(|line| line.text))

outline_reminder : Str
outline_reminder = "Point at the outlined gear you're wearing so I can update it."

after_wand : Memory
after_wand = look(new_memory, Fixture.worn_wand).memory

wear : Memory, Str -> Judge.Judged
wear = |memory, text| judge_copied(memory, text, { profile: Fixture.wand_and_belt_profile, puts_on: True, look: Look.defaults })

expect texts(look(new_memory, Fixture.worn_wand)) == ["Remembered as worn", "Apprentice's Bone Wand of Excitement", outline_reminder]
expect texts(look(after_wand, Fixture.worn_wand)) == ["You're wearing this", "Apprentice's Bone Wand of Excitement", outline_reminder]

# The wand's slot is recognized on another screen, so only the rest are outlined.
expect look(new_memory, Fixture.character).card.outlines.len() == 9
expect look(after_wand, Fixture.character).card.outlines.len() == 8

expect texts(look({ ..new_memory, level: 8, pictures: screen_from(Fixture.character).slots }, Fixture.character)) == [
	"What to do next",
	"Point at the items in your bag to check them.",
	"Resistances: fire 6%, cold ?, lightning 0%, chaos 0%. Lowest: lightning.",
]

# A card about an item is only about that.
expect {
	screen = screen_from(Fixture.worn_wand)
	label = { text: "RESISTANCES", left: 448, top: 1270, right: 706, bottom: 1305, color: 0xdaceb0 }
	shown = judge_shown(after_wand, { ..screen, lines: screen.lines.append(label) }, usual_press)
	texts(shown) == texts(look(after_wand, Fixture.worn_wand))
}

# The number for cold couldn't be read here. What to aim for depends on the area's level.
expect {
	dressed = { ..new_memory, level: 8, pictures: screen_from(Fixture.character).slots, resistances: [{ damage: Cold, percent: 18 }] }
	in_area = |level| look({ ..dressed, area: Ok({ level, is_there: True, deaths: 0 }) }, Fixture.character).card.lines.last().map_ok(|line| line.text)
	[in_area(14), in_area(70)] == [
		Ok("Resistances: fire 6%, cold 18% last seen, lightning 0%, chaos 0%. Lowest: lightning. Aim for 30% in the campaign."),
		Ok("Resistances: fire 6%, cold 18% last seen, lightning 0%, chaos 0%. Lowest: lightning. Aim for 75% in maps."),
	]
}

expect texts(look(after_wand, Fixture.linen_belt)) == [
	"Wear",
	"Linen Belt",
	"It's better than what you're wearing.",
	"31% increased Mana Recovery from Flasks",
	"Score 3.1, yours 0",
	outline_reminder,
]
expect texts(look(wear(after_wand, Fixture.copied_belt).memory, Fixture.linen_belt)).first() == Ok("Sell")

unidentified_belt_text : Str
unidentified_belt_text = Fixture.linen_belt.replace_each("31% INCREASED MANA RECOVERY FROM FLASKS", "UNIDENTIFIED")

expect texts(look(wear(after_wand, Fixture.copied_belt).memory, unidentified_belt_text)) == [
	"Identify",
	"Linen Belt",
	"It could suit this build.",
	outline_reminder,
]

# In the build plan, a skill is about the uncut gem that makes it, with the build's note on it.
expect {
	at = |text, (left, top, right, bottom), color| { text, left, top, right, bottom, color }
	lines = [
		at("BUILD PLAN", (3922, 283, 4198, 323), 0xebebc0),
		at("RAVENOUS SWARM", (1577, 968, 2064, 1014), 0x75cdc1),
		at("LEVEL:", (1417, 1221, 1559, 1261), 0x719f9c),
		at("4", (1578, 1226, 1606, 1266), 0xdbd8ce),
		at("RESERVATION:", (1417, 1297, 1747, 1337), 0x719e9b),
		at("30 SPIRIT", (1769, 1296, 1988, 1342), 0xdedad0),
	]
	profile = { ..Fixture.wand_and_belt_profile, skills: [{ name: "RavenousSwarm", note: "Your first Spirit gem.", from_level: 10, is_cut: True }], play: test_play }
	shown = |shown_lines| texts(judge_shown({ ..new_memory, level: 12 }, { ..Sight.unreadable, width: 5120, lines: shown_lines }, { ..usual_press, profile }))
	gem = lines.drop_first(1)

	# Elsewhere, as in the skills window, it's a gem like any other.
	[shown(lines), shown(gem.append(skills_window))] == [
		["Uncut Spirit Gem", "Ravenous Swarm", "Cut it from one of level 4 or higher. An Uncut Skill Gem lists it too, but can't make it.", "Your first Spirit gem."],
		["Keep", "Ravenous Swarm", "This build uses it."],
	]
}

test_play : Play.Plan
test_play = { sources: [], stages: [{ from_level: 1, pack: [{ skill: "Contagion", how: "First" }], boss: [] }] }

skills_window : Tooltip.Line
skills_window = { text: "SUPPORT GEM CAPACITY:", left: 793, top: 2603, right: 1300, bottom: 2640, color: 0xd0c0a0 }

# With the skills window open, looking says which skills to use. The status shortcut still says what
# to do next, and so does a look when the build doesn't say, or the level isn't known yet.
expect {
	window = { ..Sight.unreadable, width: 5120, lines: [skills_window] }
	shown = |memory, { subject, profile }| texts(judge_shown(memory, window, { subject, profile, trip: "", look: Look.defaults }))
	at_twelve = { ..new_memory, level: 12 }
	nothing_known = ["Nothing to do that I know of", "Look again with just your inventory open to be sure."]
	with_play = { ..Fixture.wand_and_belt_profile, play: test_play }
	[
		shown(at_twelve, { subject: InFocus, profile: with_play }),
		shown(at_twelve, { subject: Status, profile: with_play }),
		shown(at_twelve, { subject: InFocus, profile: Fixture.wand_and_belt_profile }),
		shown(new_memory, { subject: InFocus, profile: with_play }),
	] == [["Skills to use at level 12", "On a pack", "1. Contagion: First"], nothing_known, nothing_known, nothing_known]
}

## An uncut gem's tooltip, as it's read on screen.
gem_lines : List(Tooltip.Line)
gem_lines = {
	at = |text, (left, top, right, bottom), color| { text, left, top, right, bottom, color }
	[
		at("UNCUT", (2283, 575, 2463, 608), 0xe6e09f),
		at("UNCUT SKILL GEM (LEVEL 2)", (1306, 798, 2090, 862), 0xada083),
		at("CREATES A SKILL GEM OR LEVEL AN EXISTING GEM TO LEVEL 2", (968, 910, 2424, 952), 0xa3a3f2),
	]
}

## The row of a skill in the skills window.
bone_cage_row : Tooltip.Line
bone_cage_row = { text: "LVL:I BONE CAGE", left: 558, top: 1841, right: 981, bottom: 1880, color: 0xd9d4c0 }

bone_cage_profile : Verdict.Profile
bone_cage_profile = { ..Fixture.wand_and_belt_profile, skills: [{ name: "BoneCage", note: "", from_level: 1, is_cut: True }] }

## A look at these lines at level 8.
look_at_gem : List(Tooltip.Line) -> Judge.Judged
look_at_gem = |lines| judge_shown({ ..new_memory, level: 8 }, { ..Sight.unreadable, width: 5120, lines }, { ..usual_press, profile: bone_cage_profile })

# Pointing at an uncut gem with the skills window open says which skill to level, and outlines its
# row.
expect texts(look_at_gem(gem_lines.concat([skills_window, bone_cage_row]))) == ["Use", "Uncut Skill Gem (level 2)", "Level Bone Cage to 2."]
expect texts(look_at_gem(gem_lines)) == ["Use", "Uncut Skill Gem (level 2)", "Look once with the skills window open, so I can say which skill to level."]
expect look_at_gem(gem_lines.concat([skills_window, bone_cage_row])).card.outlines.map(|outline| outline.area) == [{ left: 558, top: 1841, right: 981, bottom: 1880 }]
expect look_at_gem(gem_lines).card.outlines == []

skills_in_sight : Sight.Seen
skills_in_sight = Sight.of({ ..Sight.unreadable, width: 5120, lines: [skills_window, bone_cage_row] })

## Where an uncut gem is in the bag.
gem_place : Squares.Place
gem_place = { column: 0, row: 0, columns: 1, rows: 1 }

## The card once an uncut gem with this name is in the bag, in sight, with the skills window open.
card_with_gem : Str -> Overlay.Card
card_with_gem = |name| {
	looked = { ..new_memory, level: 8 }.after_look(skills_in_sight, { profile: bone_cage_profile, trip: "" })
	item = Fixture.item("Item Class: Uncut Gems\nRarity: Currency\n${name}")
	bag = [{ item, place: gem_place, verdict: Advice.on_item(item, looked.memory, { unsure_of: [], profile: bone_cage_profile }), is_settled: True }]
	with_gem_to_use(Cards.nothing, { before: new_memory, seen: skills_in_sight, looked: { ..looked, in_sight: [gem_place] }, bag, profile: bone_cage_profile, look: Look.defaults })
}

# With the skills window open, an uncut gem in the bag that levels a skill in sight is outlined,
# with its row.
expect card_with_gem("Uncut Skill Gem (level 2)").lines.last().map_ok(|line| line.text) == Ok("Uncut Skill Gem (level 2): Level Bone Cage to 2.")
expect {
	panel_side = skills_in_sight.panel_side?
	card_with_gem("Uncut Skill Gem (level 2)").outlines.map(|outline| outline.area) == [Squares.frame(gem_place, panel_side), { left: 558, top: 1841, right: 981, bottom: 1880 }]
}
expect card_with_gem("Uncut Skill Gem (level 1)") == Cards.nothing

## The outlines in the bag, which are all below the gear.
bag_outlines : Judge.Judged -> List(Overlay.Outline)
bag_outlines = |judged| judged.card.outlines.keep_if(|outline| outline.area.top >= Squares.area(5120).top)

after_belt : Memory
after_belt = look(after_wand, Fixture.linen_belt).memory

belt_area : Overlay.ScreenArea
belt_area = { left: 3070, top: 2436, right: 3390, bottom: 2596 }

# Once it's checked, the belt is outlined in the colour of its verdict on the next press too.
expect bag_outlines(look(after_wand, Fixture.linen_belt)) == [{ area: belt_area, color: 0xcd5aff }]
expect bag_outlines(look(after_belt, Fixture.full_bag)) == [{ area: belt_area, color: 0xcd5aff }]
expect bag_outlines(look(after_wand, Fixture.full_bag)) == []

## A grid of squares that is empty but for these colours on two by two of them.
squares_with : Squares.Picture, { place : Squares.Place, rows : U64 } -> Squares.Picture
squares_with = |colors, { place: { column, row, .. }, rows }|
	List.repeat(0x050505, 96 * rows * 8).map_with_index(
		|empty, index| {
			across = index % 96
			down = index // 96
			is_inside = across >= column * 8 and across < column * 8 + 16 and down >= row * 8 and down < row * 8 + 16
			if (is_inside) (colors.get((down - row * 8) * 16 + across - column * 8) ?? empty) else empty
		},
	)

## The cards for a seller's window, a stash tab, and the seller's window while the belt is pointed
## at, once gear like what's in them was read in the bag.
cards_with_unused_gear : List(Overlay.Card)
cards_with_unused_gear = {
	in_bag = { column: 3, row: 0, columns: 2, rows: 2 }
	item = Fixture.item("Item Class: Bucklers\nRarity: Normal\nLeather Buckler")
	read = { item, place: in_bag, picture: Squares.picture_of(squares_with(Fixture.boots.unusable, { place: in_bag, rows: 5 }), in_bag), lookalikes: 1 }
	memory = { ..after_wand, likenesses: Likeness.remember([], read) }
	in_window = { column: 3, row: 8, columns: 2, rows: 2 }
	judged = |title, { rows, shown }| {
		screen = screen_from(shown)
		lines = screen.lines.append({ text: title, left: 922, top: 592, right: 1300, bottom: 640, color: 0xaca082 })
		judge_shown(memory, { ..screen, lines, window_squares: squares_with(Fixture.boots.usable, { place: in_window, rows }) }, usual_press).card
	}
	[judged("BUY OR SELL", { rows: 11, shown: Fixture.full_bag }), judged("Enter keywords here...", { rows: 12, shown: Fixture.full_bag }), judged("BUY OR SELL", { rows: 11, shown: Fixture.linen_belt })]
}

# Gear the build never uses is outlined in grey in a seller's window and a stash tab, once one like
# it was read in the bag, also while something else is pointed at. The key says what grey means
# there.
expect {
	in_seller = { left: 610, top: 2050, right: 930, bottom: 2370 }
	in_stash = { left: 1180, top: 1778, right: 1500, bottom: 2098 }
	grey = |card| card.outlines.keep_if(|outline| outline.color == 0x808080).map(|outline| outline.area)
	cards_with_unused_gear.map(grey) == [[in_seller], [in_stash], [in_seller]]
}
expect cards_with_unused_gear.take_first(2).map(|card| card.row.map(|line| line.text)) == [["1 not for your build"], ["1 not for your build"]]

# Choosing the colour of gear worth trying changes the card and the outline in the bag with it.
orange_look : Look.Choices
orange_look = { ..Look.defaults, try_color: 0xff8800 }

orange_belt : Judge.Judged
orange_belt = judge_shown(after_wand, screen_from(Fixture.linen_belt), { ..usual_press, look: orange_look })
expect bag_outlines(orange_belt) == [{ area: belt_area, color: 0xff8800 }]
expect orange_belt.card.lines.first().map_ok(|line| line.color) == look(after_wand, Fixture.linen_belt).card.lines.first().map_ok(|_| 0xff8800)

# At 16:9, the panel and everything outlined in it are further right, but not by as much as the
# screen is wider.
expect {
	screen = screen_from(Fixture.linen_belt)
	further_right = |area| { ..area, left: area.left + 348, right: area.right + 348 }
	wide_screen = { ..screen, width: 5688, lines: screen.lines.map(further_right) }
	outlines = |shown| judge_shown(after_wand, shown, usual_press).card.outlines
	outlines(wide_screen) == outlines(screen).map(|outline| { ..outline, area: further_right(outline.area) })
}

## A look at the full bag with nothing pointed at, after reading some worn items. The gear on screen
## is taken to be what was read.
look_at_bag : Memory, { worn : List(Str) } -> Judge.Judged
look_at_bag = |memory, { worn }| look({ ..memory, worn: worn.map(Fixture.item), pictures: screen_from(Fixture.full_bag).slots }, Fixture.full_bag)

unchecked_reminder : Str
unchecked_reminder = "Point at the bag items without an outline to check them."

# A belt that was checked below its level is the first thing to do once the level is reached.
high_belt : Memory
high_belt = {
	belt = Ok(Fixture.item("Item Class: Belts\nRarity: Magic\nGood Belt\n--------\nRequires: Level 9\n40% increased Mana Recovery from Flasks"))
	{ ..after_wand, bag: Bag.sync(Bag.nothing, { seen: screen_from(Fixture.linen_belt).bag, covered: { areas: [], panel_side: Ok(5120) }, moment: { gold: "523", trip: "" }, read: belt }).remembered }
}

expect [8, 9, Verdict.unknown_level].map(|level| said(look_at_bag({ ..high_belt, level }, { worn: [Fixture.worn_linen_belt] })).drop_first(1)) == [
	[unchecked_reminder, "1 to stash"],
	["Wear Good Belt. It's better than yours.", unchecked_reminder],
	["Wear Good Belt if you're level 9. It's better than yours.", unchecked_reminder],
]

after_orb : Memory
after_orb = { ..after_stack("Orb of Transmutation\n--------\nStack Size: 1/40"), orbs: { ..after_belt.orbs, transmutation: 1 } }

# With the skills window open and nothing pointed at, the uncut gem in the bag and the row of the
# skill it levels are outlined.
expect {
	gem = Ok(Item.parse("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)")?)
	bag = screen_from(Fixture.full_bag).bag
	edges = bag.edges.map_with_index(|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color)
	checked = Bag.sync(after_belt.bag, { seen: { ..bag, edges }, covered: { areas: [], panel_side: Ok(5120) }, moment: { gold: "523", trip: "" }, read: gem })
	memory = { ..after_belt, level: 8, bag: checked.remembered, worn: [Fixture.item(Fixture.worn_linen_belt)], pictures: screen_from(Fixture.full_bag).slots }
	row = { text: "LVL:I BONE CAGE", left: 558, top: 1841, right: 981, bottom: 1880, color: 0xd9d4c0 }
	screen = screen_from(Fixture.full_bag)
	profile = { ..Fixture.wand_and_belt_profile, skills: [{ name: "BoneCage", note: "", from_level: 1, is_cut: True }] }
	judged = judge_shown(memory, { ..screen, lines: screen.lines.concat([skills_window, row]) }, { ..usual_press, profile })
	texts(judged).contains("Uncut Skill Gem (level 2): Level Bone Cage to 2.")
}
expect {
	gem = Ok(Item.parse("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)")?)
	bag = screen_from(Fixture.full_bag).bag
	edges = bag.edges.map_with_index(|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color)
	checked = Bag.sync(after_belt.bag, { seen: { ..bag, edges }, covered: { areas: [], panel_side: Ok(5120) }, moment: { gold: "523", trip: "" }, read: gem })
	memory = { ..after_belt, level: 8, bag: checked.remembered, worn: [Fixture.item(Fixture.worn_linen_belt)], pictures: screen_from(Fixture.full_bag).slots }
	row = { text: "LVL:I BONE CAGE", left: 558, top: 1841, right: 981, bottom: 1880, color: 0xd9d4c0 }
	screen = screen_from(Fixture.full_bag)
	profile = { ..Fixture.wand_and_belt_profile, skills: [{ name: "BoneCage", note: "", from_level: 1, is_cut: True }] }
	judged = judge_shown(memory, { ..screen, lines: screen.lines.concat([skills_window, row]) }, { ..usual_press, profile })
	[orb_area, { left: 558, top: 1841, right: 981, bottom: 1880 }].all(|area| judged.card.outlines.any(|outline| outline.area == area))
}

## What's remembered once a stack in the bag has been checked too.
after_stack : Str -> Memory
after_stack = |text| {
	stack = Ok(Fixture.item("Item Class: Stackable Currency\nRarity: Currency\n${text}"))
	bag = screen_from(Fixture.full_bag).bag
	edges = bag.edges.map_with_index(|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color)
	checked = Bag.sync(after_belt.bag, { seen: { ..bag, edges }, covered: { areas: [], panel_side: Ok(5120) }, moment: { gold: "523", trip: "" }, read: stack })
	{ ..after_belt, bag: checked.remembered }
}

look_at_belt : Memory, { bag : Squares.Seen, stash : List(Squares.Picture) } -> Judge.Judged
look_at_belt = |memory, { bag, stash }| judge_shown(memory, { ..screen_from(Fixture.linen_belt), bag, stash }, usual_press)

tooltip_over_orb : Squares.Seen
tooltip_over_orb = screen_from(Fixture.linen_belt).bag

orbs_in_stash : List(Squares.Picture)
orbs_in_stash = Stash.slots.map(|{ owned, .. }| owned)

# The orb to use is outlined instead, once its stack has been read in the bag.
expect texts(look(after_orb, Fixture.linen_belt)).contains("Use a Transmutation. You last had 1.")
expect {
	screen = screen_from(Fixture.linen_belt)

	# The tooltip is further left here, beside the bag.
	lines = screen.lines.map(|line| if (line.top > 2780) line else { ..line, left: line.left.minus_saturated(1500), right: line.right.minus_saturated(1500) })
	judged = judge_shown(after_orb, { ..screen, lines, bag: screen_from(Fixture.full_bag).bag }, usual_press)
	bag_outlines(judged) == [{ area: orb_area, color: 0x78b4ff }]
}
expect bag_outlines(look_at_belt(after_orb, { bag: tooltip_over_orb, stash: [] })) == [{ area: belt_area, color: 0xcd5aff }]

orb_area : Overlay.ScreenArea
orb_area = { left: 3230, top: 1956, right: 3390, bottom: 2116 }

# With nothing pointed at, the belt to use it on is outlined too.
expect {
	judged = look_at_bag(after_orb, { worn: [Fixture.worn_linen_belt] })
	texts(judged).contains("Use the outlined Transmutation on your belt, then look at it again.")
}
expect {
	judged = look_at_bag(after_orb, { worn: [Fixture.worn_linen_belt] })
	blue = judged.card.outlines.keep_if(|outline| outline.color == 0x78b4ff).map(|outline| outline.area)
	blue == [{ left: 3856, top: 1323, right: 4180, bottom: 1507 }, orb_area]
}
expect {
	judged = look_at_bag({ ..after_orb, bag: Bag.nothing }, { worn: [Fixture.worn_linen_belt] })
	texts(judged).contains("Use a Transmutation on your belt, then look at it again. You last had 1.")
}
expect {
	judged = look_at_bag({ ..after_orb, bag: Bag.nothing }, { worn: [Fixture.worn_linen_belt] })
	judged.card.outlines == [{ area: { left: 3856, top: 1323, right: 4180, bottom: 1507 }, color: 0x78b4ff }]
}

# So is the wand for a rune that was read in the bag.
expect {
	after_rune = after_stack("Lesser Rune\n--------\nWand or Staff: 12% more Spell Damage\nArmour: +10% to Fire Resistance")
	wand = "Item Class: Wands\nRarity: Rare\nFoe Song\nBone Wand\n--------\nSockets: S\n--------\n15% increased Mana Regeneration Rate\n20% increased Mana Recovery from Flasks"
	advice = |worn| {
		judged = look_at_bag(after_rune, { worn: [worn] })
		{ text: texts(judged).last(), outlines: judged.card.outlines.count_if(|outline| outline.color == 0x78b4ff) }
	}
	[wand, "${wand}\n--------\nItem Level: 5"].map(advice) == [
		{ text: Ok("If the socket in your wand is empty, put the outlined Lesser Rune in it: 12% more Spell Damage. You can't take it back out."), outlines: 2 },
		{ text: Ok("Put the outlined Lesser Rune in your wand: 12% more Spell Damage. You can't take it back out."), outlines: 2 },
	]
}

# When that's left to you and the game hides sockets, the card says once how to show them.
expect {
	after_rune = after_stack("Lesser Rune\n--------\nWand or Staff: 12% more Spell Damage\nArmour: +10% to Fire Resistance")
	wand = "Item Class: Wands\nRarity: Rare\nFoe Song\nBone Wand\n--------\nSockets: S\n--------\n15% increased Mana Regeneration Rate\n20% increased Mana Recovery from Flasks"
	look_with = |memory, { shown, worn }| look_at_bag({ ..memory, options: Options.from_lines(["always_show_sockets=${shown}"]) }, { worn: [worn] })
	suggests = |memory, seen| texts(look_with(memory, seen)).contains(Cards.show_sockets.text)
	hidden = { shown: "false", worn: wand }
	[
		suggests(after_rune, hidden),
		suggests(look_with(after_rune, hidden).memory, hidden),
		suggests(after_rune, { ..hidden, shown: "true" }),
		suggests(after_rune, { ..hidden, shown: "" }),
		suggests(after_rune, { ..hidden, worn: "${wand}\n--------\nItem Level: 5" }),
	] == [True, False, False, False, False]
}

# With nothing to do, it says how things are.
expect {
	screen = screen_from(Fixture.character)
	empty_bag = { ..screen.bag, squares: screen.bag.squares.map(|_| 0x060606) }
	shown = |memory| texts(judge_shown({ ..memory, pictures: screen.slots }, { ..screen, bag: empty_bag }, { subject: InFocus, profile: { ..Fixture.wand_and_belt_profile, play: test_play }, trip: "", look: Look.defaults }))
	[shown(new_memory), shown({ ..new_memory, level: 12 })] == [
		["Nothing to do right now", "I'll know your level once you level up, 60 of 60 bag squares free", "Resistances: fire 6%, cold ?, lightning 0%, chaos 0%. Lowest: lightning."],
		["Nothing to do right now", "Level 12, 60 of 60 bag squares free", "On a pack: Contagion", "Resistances: fire 6%, cold ?, lightning 0%, chaos 0%. Lowest: lightning."],
	]
}

# It can be in the stash instead.
expect bag_outlines(look_at_belt(after_orb, { bag: tooltip_over_orb, stash: orbs_in_stash })) == []
expect {
	outlines = look_at_belt(after_orb, { bag: tooltip_over_orb, stash: orbs_in_stash }).card.outlines
	outlines.contains({ area: { left: 782, top: 578, right: 938, bottom: 734 }, color: 0x78b4ff })
}

# No orb is suggested without one.
expect bag_outlines(look_at_belt(after_belt, { bag: tooltip_over_orb, stash: orbs_in_stash })) == [{ area: belt_area, color: 0xcd5aff }]

## Looks at a tab of the stash with the full bag beside it, and a belt on that an orb can be used
## on.
look_in_stash : Memory, List(Squares.Picture) -> Judge.Judged
look_in_stash = |memory, stash| {
	screen = screen_from(Fixture.full_bag)
	lines = screen.lines.append({ text: "Enter keywords here...", left: 1388, top: 2862, right: 1947, bottom: 2921, color: 0x827663 })
	judge_shown({ ..memory, worn: [Fixture.item(Fixture.worn_linen_belt)], pictures: screen.slots }, { ..screen, lines, stash }, usual_press)
}

# Looking at the tab is enough, without pointing at the orbs in it.
expect texts(look_in_stash(after_wand, Fixture.stash_tabs.currency)) == ["I've counted your orbs", "11 Transmutation, 12 Augmentation", "Use the outlined Transmutation on your belt, then look at it again."]
expect texts(look_in_stash(look_in_stash(after_wand, Fixture.stash_tabs.currency).memory, Fixture.stash_tabs.currency)).first() == Ok("Nothing new in this tab")

expect texts(look_in_stash(after_wand, Fixture.stash_tabs.runes)).take_first(2) == ["I've seen your runes", "Lesser Desert, Lesser Storm, Lesser Robust and Lesser Resolve"]

# A rune that was never pointed at is suggested, and outlined while its tab is open.
expect {
	wand = "Item Class: Wands\nRarity: Rare\nFoe Song\nBone Wand\n--------\nSockets: S\n--------\n15% increased Mana Regeneration Rate\n20% increased Mana Recovery from Flasks\n--------\nItem Level: 5"
	profile = { ..Fixture.wand_and_belt_profile, weights: Fixture.wand_and_belt_profile.weights.append({ stat: "Gain #% of Damage as Extra Fire Damage", weight: 1 }) }
	{ memory, .. } = look_in_stash(after_wand, Fixture.stash_tabs.runes)
	screen = screen_from(Fixture.full_bag)
	rune_area = Stash.find(Fixture.stash_tabs.runes, "Lesser Desert Rune")
	advice = |stash| {
		judged = judge_shown({ ..memory, worn: [Fixture.item(wand)] }, { ..screen, stash }, { ..usual_press, profile })
		{ text: texts(judged).last(), is_outlined: judged.card.outlines.any(|{ area, .. }| Ok(area) == rune_area) }
	}
	[Fixture.stash_tabs.runes, []].map(advice) == [
		{ text: Ok("Put the outlined Lesser Desert Rune in your wand: Gain 12% of Damage as Extra Fire Damage. You can't take it back out."), is_outlined: True },
		{ text: Ok("Put a Lesser Desert Rune from your stash in your wand: Gain 12% of Damage as Extra Fire Damage. You can't take it back out."), is_outlined: False },
	]
}

# Any other tab changes nothing that's remembered.
expect {
	{ memory, .. } = look_in_stash(look_in_stash(after_wand, Fixture.stash_tabs.currency).memory, Fixture.stash_tabs.runes)
	other_tab = look_in_stash(memory, Stash.slots.map(|_| List.repeat(0x101010, 20)))
	other_tab.memory == memory
}
expect {
	{ memory, .. } = look_in_stash(look_in_stash(after_wand, Fixture.stash_tabs.currency).memory, Fixture.stash_tabs.runes)
	other_tab = look_in_stash(memory, Stash.slots.map(|_| List.repeat(0x101010, 20)))
	texts(other_tab).take_first(2) == ["Nothing new in this tab", "Point at an item in it, or in your bag, to check it."]
}

# With everything in the tab used up, there's nothing to point at.
expect {
	no_orbs_left = List.map2(Stash.slots, Fixture.stash_tabs.currency, |{ dimmed, .. }, picture| dimmed.concat(picture.sublist({ start: 12, len: 8 })))
	after_none = look_in_stash(after_wand, no_orbs_left)
	after_none.memory.in_stash.is_counted
}
expect {
	asks = |judged| texts(judged).any(|text| text.starts_with("Point at your orbs"))
	asks(look(after_wand, Fixture.full_bag))
}
expect {
	no_orbs_left = List.map2(Stash.slots, Fixture.stash_tabs.currency, |{ dimmed, .. }, picture| dimmed.concat(picture.sublist({ start: 12, len: 8 })))
	after_none = look_in_stash(after_wand, no_orbs_left)
	asks = |judged| texts(judged).any(|text| text.starts_with("Point at your orbs"))
	!asks(look({ ..after_none.memory, worn: after_wand.worn }, Fixture.full_bag))
}

# It's judged afresh, against the belt that's worn now.
expect bag_outlines(look(wear(after_belt, Fixture.copied_belt).memory, Fixture.full_bag)) == [{ area: belt_area, color: 0x808080 }]

# The belt that was checked here is gone, and the one that was worn has its place, so they swapped.
expect {
	judged = look({ ..high_belt, worn: [Fixture.item(Fixture.worn_linen_belt)] }, Fixture.linen_belt)
	judged.memory.worn.map(|item| item.name) == ["Good Belt"]
}
expect {
	judged = look({ ..high_belt, worn: [Fixture.item(Fixture.worn_linen_belt)] }, Fixture.linen_belt)
	texts(judged).first() == Ok("Sell")
}

# A belt that's better is kept until there's enough of what it needs, and no orb is spent on it. It
# isn't worth keeping when it's no better.
expect {
	needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")
	judged = look(after_orb, needing_belt)
	texts(judged) == ["Stash", "Linen Belt", "It's better, but needs 9 Strength. Picking Strength on one more Attribute passive is enough.", "31% increased Mana Recovery from Flasks", "Score 3.1, yours 0", outline_reminder]
}
expect {
	needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")
	judged = look(after_orb, needing_belt)
	bag_outlines(judged) == [{ area: belt_area, color: 0xff3344 }]
}
expect {
	needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")
	judged = look(after_orb, needing_belt)
	in_bag = look_at_bag(judged.memory, { worn: [] })
	said(in_bag).contains("1 to stash")
}
expect {
	needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")
	judged = look(after_orb, needing_belt)
	in_bag = look_at_bag(judged.memory, { worn: [] })
	!texts(in_bag).any(|text| text.starts_with("Wear"))
}
expect {
	needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")
	screen = screen_from(needing_belt)
	for_sale = judge_shown(after_orb, { ..screen, lines: screen.lines.concat(sale_lines) }, usual_press)
	texts(for_sale).take_first(3) == ["Don't buy yet", "Linen Belt", "It's better, but needs 9 Strength. Picking Strength on one more Attribute passive is enough."]
}
expect {
	needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")
	texts(look(wear(after_wand, Fixture.copied_belt).memory, needing_belt)).first() == Ok("Sell")
}

# Without a sign of what replaced it, it can't be judged.
expect {
	dressed = { ..after_wand, worn: [Fixture.item(Fixture.worn_linen_belt)] }
	screen = screen_from(Fixture.linen_belt)
	first_text = |slots| texts(judge_shown({ ..dressed, pictures: slots }, { ..screen, slots }, usual_press)).first()
	first_text([]) == Ok("You last had this on")
}
expect {
	dressed = { ..after_wand, worn: [Fixture.item(Fixture.worn_linen_belt)] }
	screen = screen_from(Fixture.linen_belt)
	first_text = |slots| texts(judge_shown({ ..dressed, pictures: slots }, { ..screen, slots }, usual_press)).first()
	first_text(screen_from(Fixture.full_bag).slots) == Ok("Sell")
}

# The belt that was taken off can be in its place once it's worn.
expect bag_outlines(look(wear(after_belt, Fixture.worn_linen_belt).memory, Fixture.full_bag)) == []

## What's read when a line of text is on screen, besides what's in the fixture.
look_with : Memory, Str, { line : Str } -> Judge.Judged
look_with = |memory, text, { line }| {
	screen = screen_from(text)
	lines = screen.lines.append({ text: line, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff })
	judge_shown(memory, { ..screen, lines }, usual_press)
}

unchecked_warning : Str
unchecked_warning = "Some items aren't checked. Point at them first, because one could be an upgrade."

## The full bag in a window, with the belt in it checked and another one worn.
look_in_window : { title : Str, worn : List(Str) } -> Judge.Judged
look_in_window = |{ title, worn }| look_with({ ..after_belt, worn: worn.map(Fixture.item), pictures: screen_from(Fixture.full_bag).slots }, Fixture.full_bag, { line: title })

# A window's card and outlines are only about what it's for, or name what's for another one.
expect texts(look_in_window({ title: "BUY OR SELL", worn: [Fixture.copied_belt] })) == ["Sell the outlined item", unchecked_warning]
expect look_in_window({ title: "BUY OR SELL", worn: [Fixture.copied_belt] }).card.outlines == [{ area: belt_area, color: 0x808080 }]
expect texts(look_in_window({ title: "YOUR OFFER", worn: [Fixture.copied_belt] })) == ["Nothing to disenchant yet", "You have 1 to sell.", unchecked_warning]
expect look_in_window({ title: "YOUR OFFER", worn: [Fixture.copied_belt] }).card.outlines == []

unused_belt_profile : Verdict.Profile
unused_belt_profile = { ..Fixture.wand_and_belt_profile, slots: [{ class: "Wands", needs_energy_shield: False }] }

with_text : Sight.Screen, List(Str) -> Sight.Screen
with_text = |screen, added| { ..screen, lines: screen.lines.concat(added.map(|text| { text, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff })) }

## The full bag on the trip after the belt in it was read, for a build that has no use for belts.
look_at_unused_belt : Squares.Picture, { lines : List(Str), subject : Judge.Subject } -> Judge.Judged
look_at_unused_belt = |squares, { lines, subject }| {
	screen = screen_from(Fixture.full_bag)
	before = Memory.from_saved({ ..after_belt, worn: [], pictures: screen.slots }.to_saved())
	judge_shown(before, with_text({ ..screen, bag: { ..screen.bag, squares } }, lines), { subject, profile: unused_belt_profile, trip: "next", look: Look.defaults })
}

full_squares : Squares.Picture
full_squares = screen_from(Fixture.full_bag).bag.squares

only_belt : Squares.Picture
only_belt = full_squares.map_with_index(|color, index| if (index % 96 < 16 and index // 96 >= 24 and index // 96 < 32) color else 0x050505)

# It doesn't have to be checked again to know that it isn't for the build, but what's beside it
# does.
expect [InFocus, Status].all(
	|subject| {
		judged = look_at_unused_belt(only_belt, { lines: [], subject })
		texts(judged) == ["What to do next", "The one outlined in white isn't for this build. Point at it before you sell it."] and bag_outlines(judged) == [{ area: belt_area, color: 0xffffff }]
	},
)
expect {
	judged = look_at_unused_belt(full_squares, { lines: [], subject: InFocus })
	texts(judged).get(1) == Ok(unchecked_reminder)
}
expect {
	judged = look_at_unused_belt(full_squares, { lines: [], subject: InFocus })
	bag_outlines(judged) == [{ area: belt_area, color: 0xffffff }]
}

# A window's outlines are for what surely goes there.
expect ["BUY OR SELL", "YOUR OFFER"].map(|title| look_at_unused_belt(only_belt, { lines: [title], subject: InFocus })).map(|judged| (texts(judged), bag_outlines(judged))) == [
	(["Nothing to sell yet", "1 unchecked item isn't for this build. Point at it to see if it goes here."], []),
	(["Nothing to disenchant yet", "1 unchecked item isn't for this build. Point at it to see if it goes here."], []),
]

# It's the same while one of two belts that look the same is pointed at.
expect {
	screen = screen_from(Fixture.linen_belt)
	color_at = |across, down| screen.bag.squares.get(down * 96 + across) ?? 0
	squares = screen.bag.squares.map_with_index(|color, index| if (index % 96 >= 80 and index // 96 >= 32) color_at(index % 96 - 80, index // 96 - 8) else color)
	outlines_with = |lines| bag_outlines(judge_shown(after_wand, with_text({ ..screen, bag: { ..screen.bag, squares } }, lines), { ..usual_press, profile: unused_belt_profile }))
	other_area = Squares.frame({ column: 10, row: 4, columns: 2, rows: 1 }, 5120)
	outlines_with([]) == [belt_area, other_area].map(|area| { area, color: 0xffffff })
}
expect {
	screen = screen_from(Fixture.linen_belt)
	color_at = |across, down| screen.bag.squares.get(down * 96 + across) ?? 0
	squares = screen.bag.squares.map_with_index(|color, index| if (index % 96 >= 80 and index // 96 >= 32) color_at(index % 96 - 80, index // 96 - 8) else color)
	outlines_with = |lines| bag_outlines(judge_shown(after_wand, with_text({ ..screen, bag: { ..screen.bag, squares } }, lines), { ..usual_press, profile: unused_belt_profile }))
	outlines_with(["YOUR OFFER"]) == []
}

# The cursor can be on a quest item without it being what the card is about.
expect {
	screen = screen_from(Fixture.full_bag)
	tooltip = [
		{ text: "OLD KEY", left: 2786, top: 1568, right: 3677, bottom: 1622, color: 0x46e734 },
		{ text: "QUEST ITEM", left: 3089, top: 1687, right: 3370, bottom: 1738, color: 0xa3a3a3 },
	]
	first_text = |lines| texts(judge_shown(after_belt, { ..screen, lines: screen.lines.concat(lines) }, usual_press)).first()
	window = { text: "BUY OR SELL", left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff }
	[first_text(tooltip), first_text(tooltip.append(window))] == [first_text([]), first_text([window])]
}

# The belt is better than nothing, so it isn't for selling.
expect texts(look_in_window({ title: "BUY OR SELL", worn: [] })) == ["Nothing to sell yet", unchecked_warning]

# It could be better than what's worn by now, so that has to be pointed at first.
expect {
	pictures = screen_from(Fixture.full_bag).slots.map(|entry| if (entry.slot == Belt) { ..entry, picture: entry.picture.map(|_| 0xffffff) } else entry)
	changed = look_with({ ..wear(after_belt, Fixture.copied_belt).memory, pictures }, Fixture.full_bag, { line: "BUY OR SELL" })
	texts(changed) == ["Nothing to sell yet", unchecked_warning, outline_reminder]
}
expect {
	pictures = screen_from(Fixture.full_bag).slots.map(|entry| if (entry.slot == Belt) { ..entry, picture: entry.picture.map(|_| 0xffffff) } else entry)
	changed = look_with({ ..wear(after_belt, Fixture.copied_belt).memory, pictures }, Fixture.full_bag, { line: "BUY OR SELL" })
	bag_outlines(changed) == []
}

# With an orb to make it better than the one that's worn, the belt is kept for that, and outlined
# like the orb.
expect {
	about_belt = |title| {
		pictures = screen_from(Fixture.full_bag).slots
		look_with({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], pictures }, Fixture.full_bag, { line: title })
	}
	texts(about_belt("BUY OR SELL")) == ["Nothing to sell yet", unchecked_warning]
}
expect {
	about_belt = |title| {
		pictures = screen_from(Fixture.full_bag).slots
		look_with({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], pictures }, Fixture.full_bag, { line: title })
	}
	bag_outlines(about_belt("BUY OR SELL")) == []
}
expect {
	about_belt = |title| {
		pictures = screen_from(Fixture.full_bag).slots
		look_with({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], pictures }, Fixture.full_bag, { line: title })
	}
	advice = "Use the outlined Transmutation on the outlined Linen Belt, then point there again."
	texts(about_belt("")).contains(advice)
}
expect {
	about_belt = |title| {
		pictures = screen_from(Fixture.full_bag).slots
		look_with({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], pictures }, Fixture.full_bag, { line: title })
	}
	bag_outlines(about_belt("")) == [{ area: belt_area, color: 0x78b4ff }, { area: orb_area, color: 0x78b4ff }]
}
expect texts(look({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)] }, Fixture.linen_belt)).take_first(6) == [
	"Upgrade",
	"Linen Belt",
	"One more good stat would beat yours.",
	"31% increased Mana Recovery from Flasks",
	"Score 3.1, yours 4",
	"Use a Transmutation. You last had 1.",
]

# An item that's for the window reads differently from one for another.
expect ["BUY OR SELL", "YOUR OFFER", ""].map(|title| texts(look_with(wear(after_wand, Fixture.copied_belt).memory, Fixture.linen_belt, { line: title })).first()) == [Ok("Sell here"), Ok("Sell"), Ok("Sell")]

## The button that buys something, with the price.
sale_lines : List(Tooltip.Line)
sale_lines = ["2,000", "Y Buy Item"].map_with_index(|text, index| { text, left: 100, top: 600 + index.to_u32_wrap() * 100, right: 600, bottom: 640 + index.to_u32_wrap() * 100, color: 0xa3a3a3 })

# The belt is for sale here, though the cursor is still where it was.
expect {
	screen = screen_from(Fixture.linen_belt)
	judged = judge_shown(after_wand, { ..screen, lines: screen.lines.concat(sale_lines) }, usual_press)
	texts(judged).take_first(3) == ["Don't buy yet", "Linen Belt", "It's better, but you need 1477 more gold."]
}
expect {
	screen = screen_from(Fixture.linen_belt)
	judged = judge_shown(after_wand, { ..screen, lines: screen.lines.concat(sale_lines) }, usual_press)
	judged.memory.bag.checked == []
}
expect {
	screen = screen_from(Fixture.linen_belt)
	judged = judge_shown(after_wand, { ..screen, lines: screen.lines.concat(sale_lines) }, usual_press)
	judged.memory.worn == after_wand.worn
}

# With an orb for it, a cheap one is worth buying even if it's worse than the one that's worn. The
# orb isn't outlined, because it's only for later.
expect {
	screen = screen_from(Fixture.linen_belt)
	lines = screen.lines.map(|line| if (line.text == "523") { ..line, text: "8,001" } else line).concat(sale_lines)
	judged = judge_shown({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)] }, { ..screen, lines }, usual_press)
	texts(judged).take_first(3) == ["Buy to upgrade", "Linen Belt", "One more good stat would beat yours."]
}
expect {
	screen = screen_from(Fixture.linen_belt)
	lines = screen.lines.map(|line| if (line.text == "523") { ..line, text: "8,001" } else line).concat(sale_lines)
	judged = judge_shown({ ..after_orb, worn: [Fixture.item(Fixture.copied_belt)] }, { ..screen, lines }, usual_press)
	!judged.card.outlines.any(|outline| outline.color == 0x78b4ff)
}

after_bench : Memory
after_bench = look_with(after_belt, Fixture.full_bag, { line: "SALVAGE BENCH" }).memory

# It's only news the first time.
expect [after_belt, after_bench].map(|memory| texts(look_with(memory, Fixture.full_bag, { line: "Salvage Bench" })).contains("You can salvage, so I'll say when to.")) == [True, False]

# A checked item's outline follows, as well as the card.
expect {
	superior_belt = Ok(Item.parse("Item Class: Belts\nRarity: Normal\nSuperior Belt\n--------\nQuality: +5%")?)
	checked = Bag.sync(Bag.nothing, { seen: screen_from(Fixture.linen_belt).bag, covered: { areas: [], panel_side: Ok(5120) }, moment: { gold: "523", trip: "" }, read: superior_belt }).remembered
	colors = |can_salvage| bag_outlines(look({ ..after_wand, bag: checked, can_salvage }, Fixture.full_bag)).map(|outline| outline.color)
	colors(False) == [0xff3344]
}
expect {
	superior_belt = Ok(Item.parse("Item Class: Belts\nRarity: Normal\nSuperior Belt\n--------\nQuality: +5%")?)
	checked = Bag.sync(Bag.nothing, { seen: screen_from(Fixture.linen_belt).bag, covered: { areas: [], panel_side: Ok(5120) }, moment: { gold: "523", trip: "" }, read: superior_belt }).remembered
	colors = |can_salvage| bag_outlines(look({ ..after_wand, bag: checked, can_salvage }, Fixture.full_bag)).map(|outline| outline.color)
	colors(True) == [0x46dc5f]
}
expect {
	advice = |memory| texts(judge_copied(memory, "Item Class: Bows\nRarity: Normal\nCrude Bow\n--------\nSockets: S", { profile: Fixture.wand_and_belt_profile, puts_on: False, look: Look.defaults })).first()
	[after_belt, after_bench].map(advice) == [Ok("Stash"), Ok("Salvage")]
}

expect texts(look(after_wand, Fixture.regal_orb)) == ["Use it", "Regal Orb on Apprentice's Bone Wand of Excitement", "Both stats are good, and it adds a third."]

# After using an orb on the wand, a look at the crafting menu is enough for the next step to know.
expect {
	blue_wand = "Item Class: Wands\nRarity: Magic\nBone Wand of Excitement\n--------\nGrants Skill: Level 2 Bone Blast\n12% increased Mana Regeneration Rate"
	before = { ..new_memory, worn: [Fixture.item(blue_wand)], orbs: { ..Verdict.no_orbs, augmentation: 1 } }
	next_step = |memory| texts(ask_status(memory, Sight.unreadable)).get(1)
	next_step(before) == Ok("Use an Augmentation on your wand, then look at it again. You last had 1.")
}
expect {
	blue_wand = "Item Class: Wands\nRarity: Magic\nBone Wand of Excitement\n--------\nGrants Skill: Level 2 Bone Blast\n12% increased Mana Regeneration Rate"
	before = { ..new_memory, worn: [Fixture.item(blue_wand)], orbs: { ..Verdict.no_orbs, augmentation: 1 } }
	menu = screen_from(Fixture.regal_orb)
	framed_menu = { ..menu, slots: [{ slot: Weapon, picture: List.repeat(0x2e5460, 8) }] }
	next_step = |memory| texts(ask_status(memory, Sight.unreadable)).get(1)
	[InFocus, Status].all(|subject| next_step(judge_shown(before, framed_menu, { subject, profile: Fixture.wand_and_belt_profile, trip: "", look: Look.defaults }).memory) != next_step(before))
}
expect {
	blue_wand = "Item Class: Wands\nRarity: Magic\nBone Wand of Excitement\n--------\nGrants Skill: Level 2 Bone Blast\n12% increased Mana Regeneration Rate"
	before = { ..new_memory, worn: [Fixture.item(blue_wand)], orbs: { ..Verdict.no_orbs, augmentation: 1 } }
	menu = screen_from(Fixture.regal_orb)
	framed_menu = { ..menu, slots: [{ slot: Weapon, picture: List.repeat(0x2e5460, 8) }] }
	!texts(ask_status(before, framed_menu)).any(|text| text.contains("Augmentation"))
}
expect {
	blue_wand = "Item Class: Wands\nRarity: Magic\nBone Wand of Excitement\n--------\nGrants Skill: Level 2 Bone Blast\n12% increased Mana Regeneration Rate"
	before = { ..new_memory, worn: [Fixture.item(blue_wand)], orbs: { ..Verdict.no_orbs, augmentation: 1 } }
	menu = screen_from(Fixture.regal_orb)
	framed_menu = { ..menu, slots: [{ slot: Weapon, picture: List.repeat(0x2e5460, 8) }] }

	# With the stash open, the orb's tooltip isn't below the wand's, and the card is the same.
	orb_rows = ["REGAL ORB", "UPGRADES A MAGIC ITEM TO A RARE ITEM, ADDING 1", "MODIFIER"]
	orb_beside = { ..framed_menu, lines: framed_menu.lines.map(|line| if (orb_rows.contains(line.text)) { ..line, left: 600, right: 1200 } else line) }
	texts(judge_shown(before, orb_beside, usual_press)) == ["Use it", "Regal Orb on Apprentice's Bone Wand of Excitement", "Both stats are good, and it adds a third."]
}

expect texts(wear(new_memory, Fixture.copied_belt)).first() == Ok("Remembered as worn")
expect texts(wear(new_memory, "hello")) == ["That isn't an item", "Point at an item first."]

## A look at a screen for the status, whatever the cursor is on.
ask_status : Memory, Sight.Screen -> Judge.Judged
ask_status = |memory, screen| judge_shown(memory, screen, { ..usual_press, subject: Status })

# Asking for the status remembers as much as looking does, and leaves picking a modifier alone.
expect [Fixture.linen_belt, Fixture.worn_wand, Fixture.full_bag, Fixture.regal_orb, Fixture.forgemark_material, Fixture.picking_modifier].all(|text| ask_status(after_orb, screen_from(text)).memory == look(after_orb, text).memory)

# Nothing is said about what the tooltip hides here. The belt under the cursor counts as checked,
# and the stack behind the tooltip is still there.
expect {
	dressed = { ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], bag: after_stack("Orb of Transmutation\n--------\nStack Size: 1/40").bag }
	judged = ask_status({ ..dressed, orbs: Verdict.no_orbs }, screen_from(Fixture.linen_belt))
	texts(judged).first() == Ok("What to do next")
}
expect {
	dressed = { ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], bag: after_stack("Orb of Transmutation\n--------\nStack Size: 1/40").bag }
	judged = ask_status({ ..dressed, orbs: Verdict.no_orbs }, screen_from(Fixture.linen_belt))
	said(judged).last() == Ok("1 to sell")
}
expect {
	dressed = { ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], bag: after_stack("Orb of Transmutation\n--------\nStack Size: 1/40").bag }
	judged = ask_status({ ..dressed, orbs: Verdict.no_orbs }, screen_from(Fixture.linen_belt))
	bag_outlines(judged) == [{ area: belt_area, color: 0x808080 }]
}

# With the inventory closed, it goes by what was remembered, until that's from an earlier trip.
# Looking says the same when there's nothing else to look at.
expect {
	dressed = { ..after_belt, worn: [Fixture.item(Fixture.copied_belt)], in_stash: { ..after_belt.in_stash, is_counted: True } }
	card_on = |trip, subject| judge_shown(dressed, Sight.unreadable, { subject, profile: Fixture.wand_and_belt_profile, trip, look: Look.defaults })
	[card_on("", Status), card_on("", InFocus), card_on("next", Status)].map(said) == [
		["What to do next, from memory", "1 to sell"],
		["What to do next, from memory", "1 to sell"],
		["Nothing to do that I know of", "Look again with just your inventory open to be sure."],
	]
}

expect {
	judged = ask_status({ ..after_orb, worn: [Fixture.item(Fixture.worn_linen_belt)] }, { ..Sight.unreadable, width: 5120 })
	texts(judged).get(1) == Ok("Use a Transmutation on your belt, then look at it again. You last had 1.")
}
expect {
	judged = ask_status({ ..after_orb, worn: [Fixture.item(Fixture.worn_linen_belt)] }, { ..Sight.unreadable, width: 5120 })
	judged.card.outlines == []
}

# A window or stash tab doesn't change what the status is about.
expect {
	dressed = { ..after_belt, worn: [Fixture.item(Fixture.copied_belt)], pictures: screen_from(Fixture.full_bag).slots }
	full_bag = screen_from(Fixture.full_bag)
	titled = |title| { ..full_bag, lines: full_bag.lines.append({ text: title, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff }) }
	["YOUR OFFER", "Enter keywords here...", ""].map(|title| ask_status(dressed, titled(title)).card).all(|card| card == look(dressed, Fixture.full_bag).card)
}

# Back in town after levelling, sellers may have new things, until a seller's window is open.
expect {
	full_bag = screen_from(Fixture.full_bag)
	dressed = { ..after_belt, worn: [Fixture.item(Fixture.copied_belt)], pictures: full_bag.slots, in_stash: { ..after_belt.in_stash, is_counted: True } }
	in_town = { ..dressed, level: 12, area: Ok({ level: 10, is_there: False, deaths: 0 }), seller_seen_at: Ok(10) }
	says_sellers = |lines| texts(ask_status(in_town, with_text(full_bag, lines))).contains("Sellers may have new things. Look at what they sell.")
	[says_sellers([]), says_sellers(["BUY OR SELL"])] == [True, False]
}

## Wearing a yellow wand, which is what's in its slot on these screens.
with_yellow_wand : Str -> Memory
with_yellow_wand = |stats| { ..new_memory, worn: ["Item Class: Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n${stats}"].map(Fixture.item), pictures: screen_from(Fixture.forgemark_material).slots }

# A copied material isn't for a wand with a better one in the bag, just like one that's looked at.
expect {
	material = "Item Class: Stackable Currency\nRarity: Currency\nCrimson Copper\n--------\nMaximum Item Level: 35\nApply an Upgrading Forgemark to a modifier of your choice\non a Weapon or Quiver, allowing you to upgrade the tier of\nthe modifier at the Reforging Bench"
	worn = { ..with_yellow_wand("20% increased Mana Regeneration Rate"), level: 20 }
	better_wand = Item.parse("Item Class: Wands\nRarity: Rare\nGale Song\nBone Wand\n--------\n30% increased Mana Regeneration Rate")?
	checked = [better_wand].map(|item| { item, place: { column: 0, row: 0, columns: 1, rows: 3 }, picture: [], lookalikes: 1 })
	names_wand = |memory| texts(judge_copied(memory, material, { profile: Fixture.wand_and_belt_profile, puts_on: False, look: Look.defaults })).any(|line| line.contains("Doom Song"))
	[worn, { ..worn, bag: { ..worn.bag, checked } }].map(names_wand) == [True, False]
}

# The wand is outlined, and the material counts as checked from then on.
expect {
	judged = look(with_yellow_wand("20% increased Mana Regeneration Rate"), Fixture.forgemark_material)
	texts(judged) == ["Use it", "Crimson Copper on Doom Song", "Mark its 20% increased Mana Regeneration Rate. Reforging raises that a tier. An item can only be reforged once, so look again before you pick."]
}
expect {
	judged = look(with_yellow_wand("20% increased Mana Regeneration Rate"), Fixture.forgemark_material)
	judged.card.outlines == [{ area: { left: 3285, top: 524, right: 3608, bottom: 1138 }, color: 0x78b4ff }]
}
expect {
	judged = look(with_yellow_wand("20% increased Mana Regeneration Rate"), Fixture.forgemark_material)
	judged.memory.bag.checked.map(|entry| entry.item.name) == ["Crimson Copper"]
}

## A look at a screen of an unknown shape, where only the text can be read.
look_at_unknown_shape : Memory, Str -> Judge.Judged
look_at_unknown_shape = |memory, text| judge_shown(memory, { ..Sight.unreadable, width: 7644, lines: screen_from(text).lines }, usual_press)

# There's no telling where the wand is there, or whether the belt that's remembered is still worn.
expect {
	judged = look_at_unknown_shape(with_yellow_wand("20% increased Mana Regeneration Rate"), Fixture.forgemark_material)
	texts(judged).first() == Ok("Use it")
}
expect {
	judged = look_at_unknown_shape(with_yellow_wand("20% increased Mana Regeneration Rate"), Fixture.forgemark_material)
	judged.card.outlines == []
}
expect [look, look_at_unknown_shape].map(|look_at| texts(look_at(wear(after_wand, Fixture.copied_belt).memory, Fixture.linen_belt)).keep_if(|line| line.starts_with("Score"))) == [["Score 3.1, yours 4"], ["Score 3.1, yours 4 from memory"]]

# In the bag, it's outlined in the colour its card had.
expect {
	advice = |memory| {
		{ memory: after, .. } = look(memory, Fixture.forgemark_material)
		screen = screen_from(Fixture.forgemark_material)
		looked = judge_shown(after, { ..screen, lines: screen.lines.keep_if(|line| line.top > 2780) }, usual_press)
		bag_outlines(looked).map(|{ color, .. }| color)
	}
	[with_yellow_wand("20% increased Mana Regeneration Rate"), with_yellow_wand("+5 to Accuracy")].map(advice) == [[0x78b4ff], [0xff3344]]
}

# What's worn may have changed, so it isn't suggested.
expect {
	changed = with_yellow_wand("20% increased Mana Regeneration Rate")
	judged = look({ ..changed, pictures: changed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }) }, Fixture.forgemark_material)
	texts(judged).first() == Ok("Stash")
}
expect {
	changed = with_yellow_wand("20% increased Mana Regeneration Rate")
	judged = look({ ..changed, pictures: changed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }) }, Fixture.forgemark_material)
	texts(judged).last() == Ok(outline_reminder)
}

# Picking a modifier changes nothing that's remembered. The item scores the same as in its ordinary
# tooltip, where the two that regenerate mana are added up.
expect {
	worse = with_yellow_wand("26% increased Mana Regeneration Rate")
	better = with_yellow_wand("25% increased Mana Regeneration Rate")
	[worse, better].map(|memory| texts(look(memory, Fixture.picking_modifier))) == [
		["It's worse than yours", "Pain Cry", "Score 12.5, yours 13. An item can only be reforged once. If you still want to, pick 17% Increased Mana Regeneration Rate."],
		["Pick this", "Pain Cry", "17% Increased Mana Regeneration Rate. It's worth the most to this build."],
	]
}
expect {
	worse = with_yellow_wand("26% increased Mana Regeneration Rate")
	look(worse, Fixture.picking_modifier).memory == worse
}
expect texts(look(new_memory, Fixture.picking_modifier)).last() == Ok(outline_reminder)

## A seller's window with random items, next to the full bag with more gold, and maybe one that's
## pointed at.
look_at_random : Memory, { pointed_at : List(Str) } -> Judge.Judged
look_at_random = |memory, { pointed_at }| {
	screen = screen_from(Fixture.full_bag)
	with_gold = screen.lines.map(|line| if (line.text == "523") { ..line, text: "2,175" } else line)
	window = [("OBSCURITIES", 592), ("Enter keywords here...", 2594)].map(|(text, top)| { text, left: 917, top, right: 1265, bottom: top + 50, color: 0xedd58f })
	tooltip = pointed_at.map_with_index(|text, index| { text, left: 1547, top: 800 + index.to_u32_wrap() * 140, right: 1856, bottom: 847 + index.to_u32_wrap() * 140, color: 0xaca082 })
	judge_shown({ ..memory, pictures: screen.slots }, { ..screen, lines: with_gold.concat(window).concat(tooltip) }, usual_press)
}

with_plain_belt : Memory
with_plain_belt = { ..after_wand, worn: [Fixture.worn_linen_belt, "Item Class: Wands\nRarity: Magic\nThing\n--------\n9% more Spell Damage\n9% increased Mana Regeneration Rate"].map(Fixture.item) }

# A random item is judged by its price and what's worn in its place, not as something to sell.
expect ["543", "635"].map(|price| texts(look_at_random(with_plain_belt, { pointed_at: ["RANDOM BELT", price, "Y Buy Item"] }))) == [
	["Worth a try", "Random Belt", "What you're wearing there has no good stats."],
	["Don't buy yet", "Random Belt", "It could help, but it's too much gold to risk. Wait until you have 2540."],
]
expect ["RANDOM BOW", "RANDOM HAT"].map(|name| texts(look_at_random(with_plain_belt, { pointed_at: [name, "635", "Y Buy Item"] }))) == [
	["Don't buy", "Random Bow", "This build doesn't use it."],
	["Your call", "Random Hat", "I don't know this kind of item yet."],
]

# With nothing pointed at, it says what to look for. The window has a search box, but it isn't a
# stash.
expect texts(look_at_random(with_plain_belt, { pointed_at: [] })) == ["One thing is worth a try", "Buy a random belt if the price is 543 gold or less.", "What you're wearing there has no good stats.", unchecked_warning]
expect {
	copied = [Fixture.copied_belt, "Item Class: Wands\nRarity: Magic\nThing\n--------\n9% more Spell Damage\n9% increased Mana Regeneration Rate"].map(Fixture.item)
	good_belt = ["Item Class: Belts\nRarity: Rare\nGood Belt\n--------\n40% increased Mana Recovery from Flasks\n9% more Spell Damage"].map(Fixture.item)
	dressed = { ..with_plain_belt, worn: good_belt.concat(copied.drop_first(1)) }
	texts(look_at_random(dressed, { pointed_at: [] })).first() == Ok("Nothing is worth a try here")
}

# Until the changed belt has been read again, there's no telling.
expect {
	screen = screen_from(Fixture.full_bag)
	changed = { ..with_plain_belt, pictures: screen.slots.map(|entry| if (entry.slot == Belt) { ..entry, picture: entry.picture.map(|_| 0xffffff) } else entry) }
	lines = screen.lines.append({ text: "OBSCURITIES", left: 917, top: 592, right: 1265, bottom: 642, color: 0xedd58f })
	judged = judge_shown(changed, { ..screen, lines }, usual_press)
	texts(judged) == ["Nothing is worth a try yet", "I have to know what you're wearing first.", outline_reminder]
}

# Asking for the status there is still about what to do next.
expect texts(judge_shown(with_plain_belt, { ..Sight.unreadable, lines: ["RANDOM BELT", "635", "Y Buy Item"].map_with_index(|text, index| { text, left: 1547, top: 800 + index.to_u32_wrap() * 140, right: 1856, bottom: 847 + index.to_u32_wrap() * 140, color: 0xaca082 }) }, { ..usual_press, subject: Status })).first().map_ok(|text| text.contains("from memory")) == Ok(True)

## Body armour that the build has no use for and that looks the same as one read before, alone in
## the bag but for some squares of something unknown, with something drawn around its middle.
look_at_armour : Squares.Picture, { memory : Memory, shown : Str, lines : List(Str), unknown : List(Squares.Place) } -> Judge.Judged
look_at_armour = |middle, { memory, shown, lines, unknown }| {
	place = { column: 6, row: 0, columns: 2, rows: 3 }
	is_in = |index, { left, top, across, down }| index % 96 >= left and index % 96 < left + across and index // 96 >= top and index // 96 < top + down
	is_unknown = |index| unknown.any(|square| is_in(index, { left: square.column * 8, top: square.row * 8, across: 8, down: 8 }))
	plain = List.repeat(0x050505, 96 * 40).map_with_index(|empty, index| if (is_in(index, { left: 48, top: 0, across: 16, down: 24 })) 0x3a322b else if (is_unknown(index)) 0x806040 else empty)
	squares = plain.map_with_index(|color, index| if (is_in(index, { left: 54, top: 10, across: 4, down: 4 })) (middle.get((index // 96 - 10) * 4 + index % 96 - 54) ?? color) else color)
	known = { class: "Body Armours", is_unique: False, columns: 2, rows: 3, picture: Squares.without_background(Squares.picture_of(plain, place)) }
	screen = screen_from(Fixture.full_bag)
	before = { ..memory, worn: [], pictures: screen.slots, likenesses: [known], options: Options.from_lines(["always_show_sockets=${shown}"]) }
	judge_shown(before, with_text({ ..screen, bag: { ..screen.bag, squares } }, lines), { subject: InFocus, profile: unused_belt_profile, trip: "next", look: Look.defaults })
}

armour_area : Overlay.ScreenArea
armour_area = Squares.frame({ column: 6, row: 0, columns: 2, rows: 3 }, 5120)

# Gear that isn't for the build and shows an empty socket is for the salvage bench, as soon as
# that's unlocked, and counted as that.
expect [after_belt, after_bench].map(|memory| look_at_armour(Squares.empty_socket, { memory, shown: "true", lines: [], unknown: [] })).map(|judged| (texts(judged).first(), bag_outlines(judged), judged.card.row.map(|line| line.text))) == [
	(Ok("What to do next"), [{ area: armour_area, color: 0xff3344 }], ["1 to stash"]),
	(Ok("What to do next"), [{ area: armour_area, color: 0x46dc5f }], ["1 to salvage"]),
]

# Something in the socket, or a game that may hide sockets, leaves it to be pointed at.
expect {
	with_rune = Squares.empty_socket.map_with_index(|color, index| if (index == 5 or index == 6 or index == 9 or index == 10) 0x6a4a9c else color)
	[(with_rune, "true"), (Squares.empty_socket, "false"), (Squares.empty_socket, "")].all(|(middle, shown)| bag_outlines(look_at_armour(middle, { memory: after_bench, shown, lines: [], unknown: [] })) == [{ area: armour_area, color: 0xffffff }])
}

# A window that's for something else says it's there.
expect texts(look_at_armour(Squares.empty_socket, { memory: after_bench, shown: "true", lines: ["YOUR OFFER"], unknown: [] })).take_first(2) == ["Nothing left to disenchant", "You have 1 to salvage."]

# Beside something unknown, it's the only outlined one, and the rest is to point at.
expect texts(look_at_armour(Squares.empty_socket, { memory: after_bench, shown: "true", lines: [], unknown: [{ column: 0, row: 4, columns: 1, rows: 1 }] })).get(1) == Ok("Point at the bag items without an outline to check them.")

## What the card says about a screen with these lines on it.
shown_lines : Str -> List(Str)
shown_lines = |lines| texts(judge_shown(new_memory, { ..Sight.unreadable, width: 5120, lines: Fixture.lines(lines) }, usual_press))

# The ranges of an item's numbers have to be hidden before it can be read.
expect shown_lines(Fixture.wand_with_ranges) == ["I can't read roll ranges", "Hide those first."]

# An item that can't be read while a modifier is being picked has to be looked at again.
expect shown_lines(Fixture.picking_lines) == ["I can't read all of it", "Go back, then try again."]

# A press that had nothing to copy shows nothing, and changes nothing.
expect {
	worn = { ..new_memory, level: 8 }
	pressed = Judge.press(worn, NothingCopied({ puts_on: True }), { subject: InFocus, build: Ok(Fixture.profile), trip: "", look: Look.defaults })
	pressed == { memory: worn, card: Cards.nothing }
}

# The game's own reason an orb can't be used is the card's.
expect {
	screen = { ..Sight.unreadable, width: 5120, lines: Fixture.lines(Fixture.augmenting_lines) }
	texts(judge_shown(after_wand, screen, usual_press)) == ["Can't use it", "Orb of Augmentation on Apprentice's Bone Wand of Excitement", "Item has no space for more Mods."]
}
