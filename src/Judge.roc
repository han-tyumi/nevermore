import pf.Overlay

import Advice
import Age
import Bag
import Build
import Cards
import Charms
import Crafting
import Fixture
import Forgemark
import Gamble
import Gear
import GemTab
import Gems
import Item
import Kind
import Likeness
import Look
import Memory
import Next
import Options
import Owned
import Play
import Ready
import Resistances
import Resisted
import Runes
import Sight
import Skill
import Squares
import Start
import Stash
import Support
import Tooltip
import Trip
import Upgrade
import Verdict
import Window
import Worn

## Decides what a press is about, and which card and outlines to show for it.
Judge :: [].{

	## What one press read: the screen, an item the game copied, or that it had none to copy.
	Reading : [
		Showed(Sight.Screen),
		Copied({ text : Str, puts_on : Bool }),
		NothingCopied({ puts_on : Bool }),
	]

	## What the card is about: the item pointed at, or the window or stash tab that's open, unless
	## there's none of those, or what needs doing whatever is on screen.
	Subject : [InFocus, Status]

	## What's remembered next, and the card to show.
	Judged : { memory : Memory, card : Overlay.Card }

	## Judges whatever a press read.
	press :
		Memory,
		Reading,
		{
			subject : Subject,
			build : Try(Verdict.Profile, Build.Failure),
			trip : Trip.Known,
			look : Look.Choices,
		} -> Judged
	press = |before, reading, { subject, build, trip, look }|
		match (reading, build) {
			(NothingCopied(_), _) => {
				memory: before,
				card: Cards.finished(Cards.nothing, look),
			}
			(_, Err(failure)) => { memory: before, card: Cards.build_failure(failure) }
			(Showed(shown), Ok(profile)) =>
				judge_shown(before, shown, { subject, profile, trip, look })
			(Copied({ text, puts_on }), Ok(profile)) =>
				judge_copied(before, text, { profile, puts_on, look })
		}
}

## Brings everything remembered up to date with the screen, then makes the card. While a modifier
## is being picked, nothing has changed yet, so it's all left as it was. What the build wants goes
## by what was known of the character before the look, and the card by what's known after it.
judge_shown :
	Memory,
	Sight.Screen,
	{
		subject : Judge.Subject,
		profile : Verdict.Profile,
		trip : Trip.Known,
		look : Look.Choices,
	} -> Judge.Judged
judge_shown = |before, shown, { subject, profile: wanted, trip, look }| {
	seen = Sight.of(shown)
	wanted_before = Verdict.wanted_now(wanted, before.character())
	match seen.picking {
		Ok(_) if subject == Status =>
			judge_shown(before, Sight.unreadable, { subject, profile: wanted, trip, look })
		Ok(picking) => {
			gear_frames = seen.gear_frames
			about = { slots: shown.slots, gear_frames, profile: wanted_before }
			{ memory: before, card: Cards.finished(picking_card(before, picking, about), look) }
		}
		Err(NotPicking) => {
			looked = before.after_look(seen, { profile: wanted_before, trip })
			{ memory, unsure_of, .. } = looked
			profile = Verdict.wanted_now(wanted, memory.character())
			known = {
				before,
				seen,
				looked,
				bag: Advice.on_bag(memory, { unsure_of, profile }),
				profile,
				look,
			}
			on_death_screen = before.area.map_ok(|area| area.latest_death == OnDeathScreen) ?? False
			card = match topic(
				subject,
				seen,
				{ on_death_screen: on_death_screen },
			) {
				PointedAt => item_card(known) |> mark_unused_in_window(known)
				PointedAtRandom(random) => random_item_card(random, known)
				RandomItems => random_items_card(known)
				OpenWindow(action) => window_card(action, known) |> mark_unused_in_window(known)
				StashTab => stash_tab_card(known) |> mark_unused_in_window(known)
				Skills => skills_card(known)
				WhatToDo => to_do_card(known) |> with_resistances(known)
			}
			suggested = memory.suggested.concat(card.suggests)
			{ memory: { ..memory, suggested }, card: Cards.finished(card, look) }
		}
	}
}

## Says which modifier to pick, and asks for what's worn in the item's place if that has changed.
picking_card :
	Memory,
	Sight.Picking,
	{
		slots : List(Gear.SlotPicture),
		gear_frames : List({ slot : Kind.Slot, frame : Overlay.ScreenArea }),
		profile : Verdict.Profile,
	} -> Cards.Draft
picking_card = |memory, picking, { slots, gear_frames, profile }| {
	{ worn, pictures, rings, .. } = memory
	{ effect, item: picked_on, choices } = picking
	match picked_on {
		Err(_) => Cards.unreadable_to_pick
		Ok(item) => {
			seen = Gear.without_empty(slots)
			synced = Gear.sync(
				{ worn, pictures, rings },
				{ read: NothingRead, seen, near_tooltip: [], profile },
			)
			fitting = Kind.takes_up(item.class)
			is_in_doubt = |{ slot, .. }| synced.unsure_of.contains(slot) and fitting.contains(slot)
			unsure = gear_frames.keep_if(is_in_doubt)
			worn_score = Worn.score_to_beat(worn, { item, profile })
			picked = Forgemark.pick(item, { effect, choices, worn_score, profile })
			Cards.pick(item.name, picked) |> Cards.point_out(unsure)
		}
	}
}

## What the card is about, out of everything on screen. Someone who points at a quest item isn't
## asking about it, because the cursor is often there when the bag opens. On the screen after a
## death, text that can't be read as an item is taken to be about the death.
topic :
	Judge.Subject,
	Sight.Seen,
	{ on_death_screen : Bool } -> [
		PointedAt,
		PointedAtRandom(Tooltip.Random),
		RandomItems,
		OpenWindow(Verdict.Action),
		StashTab,
		Skills,
		WhatToDo,
	]
topic = |subject, seen, { on_death_screen }| {
	{ pointed_at, random_item, sells_random, purpose, .. } = seen
	{ is_gear_shown, is_stash_open, is_skills_open, .. } = seen
	is_quest_item = pointed_at.map_ok(Item.is_for_quest) ?? False
	is_unread = on_death_screen and pointed_at.is_err()
	is_item_pointed_at =
		subject == InFocus and pointed_at != Err(NoTooltip) and !is_quest_item and !is_unread
	match (random_item, purpose) {
		(Ok(random), _) if subject == InFocus => PointedAtRandom(random)
		_ if is_item_pointed_at => PointedAt
		_ if subject == InFocus and is_skills_open => Skills
		_ if subject == Status or !is_gear_shown => WhatToDo
		_ if sells_random => RandomItems
		(_, Ok(open)) => OpenWindow(window_action(open))
		_ if is_stash_open => StashTab
		_ => WhatToDo
	}
}

## Everything the card for a look at the screen can go by.
Known : {
	before : Memory,
	seen : Sight.Seen,
	looked : Memory.Looked,
	bag : List(Advice.InBag),
	profile : Verdict.Profile,
	look : Look.Choices,
}

## The card for the item that's pointed at. What to use, or to use it on, stands out when nothing
## else in the bag is outlined. An item to wear stands out among the others.
item_card : Known -> Cards.Draft
item_card = |known| {
	about = about_item(known)
	is_unnamed = known.seen.pointed_at.map_ok(Item.is_unnamed) ?? False
	named = if (is_unnamed) Cards.with_unread_name(about) else about
	card = with_news(named, known) |> Cards.point_out(unsure_beside(known))
	used = to_use_with_item(known)
	checked = checked_in_sight(known).map(
		|entry| {
			is_pointed_at = Ok(entry.place) == known.seen.place_in_bag
			if (is_pointed_at) entry |> to_wear_now else entry
		},
	)
	if !used.is_empty() {
		Cards.mark_use(card, used)
	} else if known.seen.purpose.is_err() {
		card
			|> mark_bag(checked, { look: known.look })
			|> mark_not_for_build(known)
	} else {
		# Whether these go in the window isn't known.
		mark_bag(card, checked, { look: known.look })
	}
}

about_item : Known -> Cards.Draft
about_item = |known| {
	{ before, seen, looked: { memory, unsure_of, .. }, profile, look, .. } = known

	# On a screen of an unknown shape, worn gear is only seen when it's shown next to the item.
	can_see_worn = seen.panel_side.is_ok() or seen.worn.is_ok()
	match (seen.support_to_pick, seen.pointed_at) {
		(Ok(shown), Ok(support)) => {
			picked = Support.pick(support.name, shown, Advice.about_supports(memory, profile))
			reason = match picked.best {
				Ok(making) => MakeSupport(making)
				Err(why) => NoSupportToMake(why)
			}
			is_too_weak = match picked.standing {
				TooWeakFor(_) => True
				Best(_) | After(_) | NotNow => False
			}
			card = Cards.pick_support(support.name, picked)
			return if is_too_weak or goes_by_room(reason) {
				Cards.with_room_age(card, Support.room_age(memory.support_room, memory.now()))
			} else {
				card
			}
		}
		_ => {}
	}
	match seen.planned_gem {
		Ok(gem) => return planned_gem_card(gem, known)
		Err(NoGem) => {}
	}
	match seen.pointed_at {
		Ok(item) if seen.is_reward => {
			resistances = Resistances.current(memory.resistances, memory.now())
			match Charms.choose(item, resistances) {
				Ok(choice) => return Cards.charm_offer(item.name, choice)
				Err(NotCompared) => {}
			}
			match Advice.on_rune_offer(item, memory, { unsure_of, profile }) {
				Ok(offer) => return Cards.rune_offer(item.name, offer)
				Err(NotCompared) => {}
			}
		}
		_ => {}
	}
	window = seen.purpose.map_ok(window_action)
	about_verdict = { memory, profile, look, window, can_see_worn }
	is_worn_from_bag = |item|
		seen.place_in_bag.is_ok() and Worn.holds(memory.worn, { item, profile })
	match (seen.pointed_at, seen.usable_orb) {
		(Err(NoTooltip), _) => Cards.nothing
		(Err(ShowsRanges), _) => Cards.unreadable(ShowsRanges)
		(Err(Unclear), _) => Cards.unreadable(Unclear)
		(Ok(item), Ok(orb)) => crafting_card(memory, item, { orb, profile })
		(Ok(item), Err(NoOrb)) if seen.price != NotForSale => sale_card(
			memory,
			item,
			{ price: seen.price, gold: seen.gold, profile, look, can_see_worn },
		)
		(Ok(item), Err(NoOrb)) if is_worn_from_bag(item) => {
			fitting = Kind.slots_for(item.class)
			is_fitting = |slot| fitting.contains(slot)
			is_shown_worn = seen.gear.any(|entry| is_fitting(entry.slot))

			# Two items rarely have all the same stats, and what took its place can look the same.
			is_still_worn =
				is_shown_worn and !unsure_of.any(is_fitting) and !item.has_own_stats()
			if is_still_worn {
				verdict_card(item, verdict_on(item, known), about_verdict)
			} else {
				Cards.last_worn
			}
		}
		(Ok(item), Err(NoOrb)) =>
			match Advice.on_material(item, memory, { unsure_of, profile }) {
				Ok(advice) => forgemark_card(item, advice)
				Err(NotAMaterial) if Worn.holds(memory.worn, { item, profile }) => {
					is_crafting = seen.crafting_on.is_ok()
					is_just_seen = seen.worn == seen.pointed_at or is_crafting
					is_newly_worn = memory.worn != before.worn and is_just_seen
					worn_card(memory, item, { profile, is_newly_worn, is_crafting })
				}
				Err(NotAMaterial) =>
					verdict_card(item, verdict_on(item, known), about_verdict)
			}
	}
}

## The card for a skill where an uncut gem is spent says whether it's the one to pick. When that gem
## can't make it, or there's none, it says which one can.
planned_gem_card : Tooltip.SkillGem, Known -> Cards.Draft
planned_gem_card = |{ name, level, reserves_spirit: is_spirit, .. }, known| {
	{ seen: { gem_offers: offers, .. }, looked: { memory, .. }, profile, .. } = known
	uncut_gem = Skill.uncut_gem(name, { reserves_spirit: is_spirit })
	match Gems.spent_on(offers) {
		Ok(spent) if spent.gem == uncut_gem => {
			use = Advice.on_uncut(spent, memory, { offers, profile })
			age = match use {
				Ok(Cut(_)) => Gems.window_age(memory.skill_levels, memory.now())
				_ => Fresh
			}
			Cards.pick_skill(name, { use, gem_level: spent.level }) |> Cards.with_skills_age(age)
		}
		_ => {
			planned = profile.skills.find_first(|skill| Skill.is_same(skill.name, name))
			note = match planned {
				Ok({ note: said, .. }) => said
				Err(_) => Err(NoNote)
			}
			Cards.planned_gem({ name, uncut_gem, level, note })
		}
	}
}

## What to do with an item that belongs in the open window.
window_action : Window.Purpose -> Verdict.Action
window_action = |purpose|
	match purpose {
		Disenchant => Disenchant
		Salvage => Salvage
		Sell => Sell
	}

crafting_card : Memory, Item, { orb : Str, profile : Verdict.Profile } -> Cards.Draft
crafting_card = |memory, item, { orb, profile }|
	Cards.crafting({
		orb,
		item: item.name,
		advice: Advice.on_orb(item, { orb: Upgrade.menu_orb(orb), memory, profile }),
	})

sale_card :
	Memory,
	Item,
	{
		price : [NotForSale, Unclear, Gold(U64)],
		gold : Try(U64, [Unclear]),
		profile : Verdict.Profile,
		look : Look.Choices,
		can_see_worn : Bool,
	} -> Cards.Draft
sale_card = |memory, item, { price, gold, profile, look, can_see_worn }| {
	cost = match price {
		Gold(amount) => Ok(amount)
		NotForSale | Unclear => Err(Unclear)
	}
	advice = Advice.on_sale(item, memory, { price: cost, gold, profile })
	count_age = tip_age(advice.orb_tip, memory)
	Cards.verdict(item, advice, { look, is_for_window: False, can_see_worn, count_age })
}

## Where the worn item is that a forgemark material goes on, the orb to use on any other item, or
## the row of the skill that a gem or an orb is for.
to_use_with_item : Known -> List(Overlay.ScreenArea)
to_use_with_item = |known| {
	{ seen, looked: { memory, unsure_of, .. }, profile, .. } = known
	match (seen.owned, seen.usable_orb) {
		(Ok(item), Err(NoOrb)) =>
			match Advice.on_material(item, memory, { unsure_of, profile }) {
				Ok({ target: Ok(target), .. }) => frames_of(target, known)
				_ => {
					tip = if Worn.holds(memory.worn, { item, profile }) {
						Advice.on_worn(item, { memory, profile })
					} else {
						verdict_on(item, known).orb_tip
					}
					match tip {
						Ok({ orb, .. }) =>
							find(Verdict.orb_name(orb), known).map_ok(|area| [area]) ?? []
						Err(NoOrb) => skill_row_for(item, known)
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

## Outlines the gear in a seller's window or a stash tab that this build never uses, as far as it's
## known without pointing at it.
mark_unused_in_window : Cards.Draft, Known -> Cards.Draft
mark_unused_in_window = |card, { seen, looked, profile, .. }|
	match seen.in_window {
		Ok({ grid, squares, uncovered }) => {
			likenesses = looked.memory.likenesses
			unused = Likeness.not_for_build(likenesses, { squares, unchecked: uncovered, profile })
			Cards.mark_unused(card, unused.map(|place| Window.frame(grid, place)))
		}
		Err(NoGrid) => card
	}

## The card for the random item that's pointed at.
random_item_card : Tooltip.Random, Known -> Cards.Draft
random_item_card = |{ name, class, defences }, known| {
	price = match known.seen.price {
		Gold(amount) => Ok(amount)
		NotForSale | Unclear => Err(Unclear)
	}
	advise = |kind| Gamble.advise(kind, { defences, price, known: known_for_gamble(known) })
	{ action, reason } = class.map_ok(advise) ?? { action: YourCall, reason: UnknownKind }
	unsure = class.map_ok(|kind| unsure_for(kind, known)) ?? []
	Cards.random_item(name, { action, reason, look: known.look })
		|> with_news(known)
		|> Cards.point_out(unsure)
}

## The card for a seller's random items, when none is pointed at.
random_items_card : Known -> Cards.Draft
random_items_card = |known| {
	{ looked: { unsure_of, has_unchecked, .. }, .. } = known
	about = known_for_gamble(known)
	most_gold = Upgrade.gold_to_risk(about.gold ?? 0)
	found = Gamble.best(about).map_ok(|weak| { weak, most_gold })
	card = Cards.random_items(found, { is_sure: unsure_of.is_empty(), has_unchecked })
	card
		|> with_news(known)
		|> Cards.point_out(unsure_gear(known))
}

known_for_gamble : Known -> Gamble.Known
known_for_gamble = |{ seen, looked: { memory, unsure_of, .. }, profile, .. }| {
	gear: Advice.known_to(memory, profile),
	gold: seen.gold,
	unsure_of,
	seen_slots: seen.gear.map(|{ slot, .. }| slot),
}

## The card for the window that's open, which is only about what it's for.
window_card : Verdict.Action, Known -> Cards.Draft
window_card = |action, known| {
	{ looked: { has_unchecked, not_for_build, .. }, bag, look, .. } = known
	with_socket = unchecked_with_socket(known)
	unchecked_for_window = with_socket.keep_if(|marked| marked.action == action)
	for_window = checked_in_sight(known).keep_if(|{ verdict, .. }| verdict.action == action)
	ready = for_window.drop_if(|{ is_waiting, .. }| is_waiting)
	has_waiting = ready.len() < for_window.len()

	# These can be greyed out here, so they don't have to be in sight.
	count_for = |other| {
		is_done = |{ verdict, is_settled, .. }| is_settled and verdict.action == other
		bag.count_if(is_done) + with_socket.count_if(|marked| marked.action == other)
	}
	for_others = [Sell, Disenchant, Salvage]
		.drop_if(|other| other == action)
		.map(|other| { action: other, count: count_for(other) })
	Cards.for_window({
		action,
		count: ready.len() + unchecked_for_window.len(),
		for_others,
		has_more_to_check: has_waiting or has_unchecked or !not_for_build.is_empty(),
		has_unchecked,
		not_for_build: not_for_build.len(),
		look,
	})
		|> with_news(known)
		|> Cards.point_out(if (has_waiting) unsure_gear(known) else [])
		|> mark_bag(ready, { look: known.look })
		|> Cards.mark_in_bag(unchecked_for_window, { look: known.look })
}

## The card for the stash tab that's open.
stash_tab_card : Known -> Cards.Draft
stash_tab_card = |known| {
	{ before, seen, looked: { memory, .. }, profile, look, .. } = known

	# Someone who looks at a stash tab isn't asking about the bag, or another tab.
	about_all = known_for_steps(known)
	is_gem = |{ item, .. }| item.class == UncutGems or item.class == SupportGems
	in_tab = {
		..about_all,
		checked: about_all.checked.drop_if(is_gem),
		has_unchecked: False,
		in_stash: { ..memory.in_stash, runes_seen_at: Ok(memory.now()) },
		stashed_gems: if (seen.gem_tab.is_ok()) about_all.stashed_gems else [],
		area: Err(Unsure),
	}
	steps = Next.steps(in_tab, profile)
	used = to_use_in_steps(steps, known, { needs_both: True })
	is_new = memory.orbs != before.orbs or memory.in_stash != before.in_stash
	Cards.stash_tab({ found: found_in_tab(seen.stash, memory), is_new, steps, look })
		|> with_news(known)
		|> suggest_sockets({ steps, memory })
		|> outline_steps({ steps, used, known })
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

## The card for the skills to use at the character's level, or what to do next when the build
## doesn't say. Either says what to do with a gem or an orb from the bag.
skills_card : Known -> Cards.Draft
skills_card = |known|
	match (planned_now(known), known.looked.memory.level) {
		(Ok(steps), Ok(level)) => {
			waits = waits_now(known)
			Cards.skills_to_use(steps, { level, waits })
				|> with_news(known)
				|> with_gem_to_use(known)
		}
		_ => {
			to_do = Next.steps(known_for_steps(known), known.profile)
			card = to_do_card(known)
			if (to_do.any(|step| gem_reason(step).is_ok())) card else with_gem_to_use(card, known)
		}
	}

## The card for what to do next, whatever is on screen.
to_do_card : Known -> Cards.Draft
to_do_card = |known| {
	{ seen, looked: { memory, still_there, not_for_build, .. }, bag, profile, look, .. } = known
	steps = Next.steps(known_for_steps(known), profile)
	used = to_use_in_steps(steps, known, { needs_both: !seen.is_gear_shown })
	in_use = checked_in_sight(known).keep_if(|{ area, .. }| used.contains(area))
	is_left = |{ place, .. }|
		still_there.contains(place) and !in_use.any(|entry| entry.place == place)
	to_count = |entry| { action: entry.verdict.action, standing: standing_of(entry, memory) }
	left = bag.keep_if(is_left).map(to_count)
	unchecked = unchecked_with_socket(known).map(|{ action, standing, .. }| { action, standing })
	outlined = left.concat(unchecked)
	count_for = |action|
		[Settled, MayChange, NotChecked].map(
			|standing| {
				action,
				standing,
				count: outlined.count_if(|entry| entry == { action, standing }),
			},
		)
	to_do = [Identify, Use, Sell, Disenchant, Salvage, Stash].join_map(count_for)
	seen_now = if !seen.is_gear_shown {
		Nothing
	} else if seen.pointed_at == Err(NoTooltip) or !seen.is_panel_covered {
		Everything({ free_squares: seen.free_squares })
	} else {
		Part
	}
	counted_orb = |orb| {
		orb,
		count: Verdict.count_of(memory.orbs, orb),
		age: Owned.count_age(memory.in_stash, { orbs: [orb], now: memory.now() }),
	}

	# The gear can't be seen on a screen of an unknown shape, so there's no use in asking to look.
	gear_age = if seen.panel_side.is_ok() {
		Gear.age(memory.gear_seen_at, memory.now())
	} else {
		Fresh
	}
	Cards.status({
		steps,
		to_do,
		not_for_build: not_for_build.len(),
		seen_now,
		gear_age,
		level: memory.level,
		orbs: Verdict.every_orb.map(counted_orb).keep_if(|{ count, .. }| count > 0),
		play: planned_now(known),
		waits: waits_now(known),
		look,
	})
		|> with_news(known)
		|> with_age_for_gem({ steps, memory })
		|> suggest_sockets({ steps, memory })
		|> outline_steps({ steps, used, known })
}

## Says how old what's known about the skills is, if a gem to use goes by that.
with_age_for_gem : Cards.Draft, { steps : List(Next.Step), memory : Memory } -> Cards.Draft
with_age_for_gem = |card, { steps, memory }|
	match steps.keep_oks(gem_reason) {
		[reason, ..] => with_ages(card, { reason, memory })
		[] => card
	}

gem_reason : Next.Step -> Try(Verdict.Reason, [NoGem])
gem_reason = |step|
	match step {
		UseGem({ reason, .. }) => Ok(reason)
		PointAtGear(_)
		| Wear(_)
		| CheckBag(_)
		| UseOrb(_)
		| UseRune(_)
		| UseMaterial(_)
		| LevelUp(_)
		| Died(_)
		| CountOrbs(_)
		| SeeRunes(_)
		| LookAtSellers(_) => Err(NoGem)
	}

known_for_steps : Known -> Next.Known
known_for_steps = |known| {
	{
		looked: {
			memory,
			unsure_of,
			still_there,
			in_sight: places,
			not_for_build,
			with_empty_socket,
			has_unchecked,
			..,
		},
		bag,
		profile,
		..,
	} = known
	to_checked = |{ item, place, verdict, .. }| {
		item,
		verdict,
		is_in_sight: places.contains(place),
	}
	is_stashed = |rune| memory.in_stash.runes.contains(rune.name)
	stashed_rune = |rune| { rune, is_in_sight: find(rune.name, known).is_ok() }
	stashed_gem = |{ gem, seen_at }|
		GemTab.item_for(gem).map_ok(
			|item| {
				gem: item,
				reason: Advice.on_item(item, memory, { unsure_of, profile }).reason,
				age: GemTab.age(seen_at, memory.now()),
			},
		)
	checked = bag.keep_if(|{ place, .. }| still_there.contains(place)).map(to_checked)
	owned_material = |material| {
		name = Verdict.material_name(material)
		is_in_sight = find(name, known).is_ok()
		if is_in_sight or checked.any(|{ item, .. }| item.name == name) {
			Ok({ material, is_in_sight })
		} else {
			Err(NotOwned)
		}
	}
	{
		worn: memory.worn,
		unsure_of,
		checked,
		has_unchecked,
		some_not_for_build: !not_for_build.is_empty() or !with_empty_socket.is_empty(),
		in_stash: memory.in_stash,
		now: memory.now(),
		seller_seen_at: memory.seller_seen_at,
		area: memory.area,
		resistances: Resistances.current(memory.resistances, memory.now()),
		level: memory.level,
		orbs: memory.orbs,
		refused: memory.refused,
		orbs_in_sight: Verdict.every_orb.keep_if(|orb| find(Verdict.orb_name(orb), known).is_ok()),
		stashed_runes: Stash.runes.keep_if(is_stashed).map(stashed_rune),
		stashed_gems: GemTab.best_first(memory.in_stash.gems).keep_oks(stashed_gem),
		materials: Verdict.every_material.keep_oks(owned_material),
	}
}

## Where the orb, rune or material to use is, and the item to use it on. The item can be left out
## when there's nothing in sight to use on it.
to_use_in_steps : List(Next.Step), Known, { needs_both : Bool } -> List(Overlay.ScreenArea)
to_use_in_steps = |steps, known, { needs_both }| {
	with_target = |name, target|
		match find(name, known) {
			Ok(area) => target.append(area)
			Err(_) => if (needs_both) [] else target
		}
	to_use = |step|
		match step {
			UseOrb({ orb, item, item_place, .. }) => {
				is_to_upgrade = |entry| entry.item == item and entry.verdict.action == Upgrade
				target = if item_place == Worn {
					frames_of(item, known)
				} else {
					checked_in_sight(known).keep_if(is_to_upgrade).map(|{ area, .. }| area)
				}
				with_target(Verdict.orb_name(orb), target)
			}
			UseRune({ rune, item, .. }) => with_target(rune.name, frames_of(item, known))
			UseMaterial({ material, gear, is_worn, .. }) => {
				in_bag = checked_in_sight(known).keep_if(|{ item, .. }| item == gear)
				target = if (is_worn) frames_of(gear, known) else in_bag.map(|{ area, .. }| area)
				with_target(Verdict.material_name(material), target)
			}
			UseGem({ gem, .. }) => with_target(gem.name, skill_row_for(gem, known))
			PointAtGear(_)
			| Wear(_)
			| CheckBag(_)
			| LevelUp(_)
			| Died(_)
			| CountOrbs(_)
			| SeeRunes(_)
			| LookAtSellers(_) => []
		}
	steps.join_map(to_use)
}

## Where an orb, rune or material can be seen, in the bag or the stash.
find : Str, Known -> Try(Overlay.ScreenArea, [NotInSight])
find = |name, known|
	checked_in_sight(known)
		.find_first(|{ item, .. }| item.name == name)
		.map_ok(|{ area, .. }| area)
		.on_err(|_| Stash.find(known.seen.stash, name))

## The slot a worn item is in, if it can only be in one and that can be seen.
frames_of : Item, Known -> List(Overlay.ScreenArea)
frames_of = |item, { seen, .. }|
	seen.gear_frames
		.keep_if(|{ slot, .. }| Kind.slots_for(item.class) == [slot])
		.map(|{ frame, .. }| frame)

planned_now : Known -> Try(Play.Rotation, [NothingPlanned])
planned_now = |{ looked: { memory, .. }, profile, .. }| Play.at(profile.play, memory.character())

## What the next change of play waits for, if that's for the player to bring about.
waits_now : Known -> List(Start.Need)
waits_now = |{ looked: { memory, .. }, profile, .. }|
	Play.waits_for(profile.play, memory.character())

with_news : Cards.Draft, Known -> Cards.Draft
with_news = |card, { before, looked, .. }|
	if (looked.memory.can_salvage and !before.can_salvage) Cards.note_salvaging(card) else card

## Once, when a rune is to go in a socket that may not be empty, and the game hides sockets.
suggest_sockets : Cards.Draft, { steps : List(Next.Step), memory : Memory } -> Cards.Draft
suggest_sockets = |card, { steps, memory: { options, suggested, .. } }| {
	is_left_to_you = |step|
		match step {
			UseRune({ item, .. }) => item.socket != Empty
			PointAtGear(_)
			| Wear(_)
			| CheckBag(_)
			| UseOrb(_)
			| UseMaterial(_)
			| UseGem(_)
			| LevelUp(_)
			| Died(_)
			| CountOrbs(_)
			| SeeRunes(_)
			| LookAtSellers(_) => False
		}
	can_suggest = options.sockets() == Hidden and !suggested.contains(Options.sockets_name)
	if (steps.any(is_left_to_you) and can_suggest) Cards.suggest_sockets(card) else card
}

## Outlines the gear to point at, what to wear or use, and the rest of the bag.
outline_steps :
	Cards.Draft,
	{
		steps : List(Next.Step),
		used : List(Overlay.ScreenArea),
		known : Known,
	} -> Cards.Draft
outline_steps = |card, { steps, used, known }| {
	worn_next = steps.join_map(to_wear_in)
	others = checked_in_sight(known).drop_if(|{ area, .. }| used.contains(area)).map(
		|entry| if (worn_next.contains(entry.item)) to_wear_now(entry) else entry,
	)
	card
		|> Cards.mark_gear(unsure_gear(known).map(|{ frame, .. }| frame))
		|> mark_bag(others, { look: known.look })
		|> mark_not_for_build(known)
		|> Cards.mark_use(used)
}

## The gear to ask for on the card of an item: what it's compared with or would be used on, or for
## one that's worn, all of it.
unsure_beside : Known -> List({ slot : Kind.Slot, frame : Overlay.ScreenArea })
unsure_beside = |known| {
	{ seen, looked: { memory, .. }, profile, .. } = known
	match seen.pointed_at {
		Ok(item) if Worn.holds(memory.worn, { item, profile }) => unsure_gear(known)
		Ok(item) =>
			match Advice.on_material(item, memory, { unsure_of: [], profile }) {
				Ok({ target: Ok({ class, .. }), .. }) => unsure_for(class, known)
				_ => unsure_for(item.class, known)
			}
		Err(_) => []
	}
}

## The gear to ask for where something of this class would go.
unsure_for : Kind.Class, Known -> List({ slot : Kind.Slot, frame : Overlay.ScreenArea })
unsure_for = |class, known|
	unsure_gear(known).keep_if(|{ slot, .. }| Kind.takes_up(class).contains(slot))

## The gear in sight that looks different from what's remembered.
unsure_gear : Known -> List({ slot : Kind.Slot, frame : Overlay.ScreenArea })
unsure_gear = |{ seen, looked, .. }|
	seen.gear_frames.keep_if(|{ slot, .. }| looked.unsure_of.contains(slot))

## A checked item that can be seen in the bag. It's waiting if something else has to be looked at
## before it's known what to do with it.
InSight : {
	item : Item,
	place : Squares.Place,
	area : Overlay.ScreenArea,
	verdict : Verdict,
	standing : Cards.Standing,
	is_waiting : Bool,
}

to_wear_in : Next.Step -> List(Item)
to_wear_in = |step|
	match step {
		Wear(items) => items.map(|{ item, .. }| item)
		PointAtGear(_)
		| CheckBag(_)
		| UseOrb(_)
		| UseRune(_)
		| UseMaterial(_)
		| UseGem(_)
		| LevelUp(_)
		| Died(_)
		| CountOrbs(_)
		| SeeRunes(_)
		| LookAtSellers(_) => []
	}

## An item the card says to put on, unless something else has to be looked at first or the card
## names a better one. One that's carried over counts too, because the card says so all the same.
to_wear_now : InSight -> InSight
to_wear_now = |entry| {
	{ verdict: { action, better_find, .. }, is_waiting, .. } = entry
	if action == Wear and !is_waiting and better_find.is_err() {
		{ ..entry, standing: DoNow }
	} else {
		entry
	}
}

mark_bag : Cards.Draft, List(InSight), { look : Look.Choices } -> Cards.Draft
mark_bag = |card, items, { look }|
	items.fold(
		card,
		|marked, { item, area, verdict, standing, .. }| if verdict.action == Wear
			and Kind.is_flask(item.class) {
			Cards.mark_to_equip(marked, area, { standing, look })
		} else {
			Cards.mark_in_bag(marked, [{ area, action: verdict.action, standing }], { look: look })
		},
	)

mark_not_for_build : Cards.Draft, Known -> Cards.Draft
mark_not_for_build = |card, known| {
	{ seen, looked, look, .. } = known
	Cards.mark_not_for_build(card, frames_in_bag(looked.not_for_build, seen))
		|> Cards.mark_in_bag(unchecked_with_socket(known), { look: look })
}

## The unchecked items that aren't for the build and show an empty socket. As with a checked one,
## they're salvaged, or kept until salvaging is unlocked.
unchecked_with_socket : Known -> List(Cards.InBag)
unchecked_with_socket = |{ seen, looked, .. }| {
	action = if (looked.memory.can_salvage) Salvage else Stash
	frames_in_bag(looked.with_empty_socket, seen).map(
		|area| { area, action, standing: NotChecked },
	)
}

## Where these places in the bag are on screen. The bag isn't looked at on a screen of an unknown
## shape, so nothing is found in it.
frames_in_bag : List(Squares.Place), Sight.Seen -> List(Overlay.ScreenArea)
frames_in_bag = |places, seen|
	match seen.panel_side {
		Ok(panel_side) => places.map(|place| Squares.frame(place, panel_side))
		Err(UnknownShape) => []
	}

## Says what to do with a gem or a Jeweller's Orb in the bag that's for a skill in sight, and
## outlines both.
with_gem_to_use : Cards.Draft, Known -> Cards.Draft
with_gem_to_use = |card, known| {
	row_of = |{ item, area, verdict, .. }|
		skill_row_for(item, known).first().map_ok(|row| { item, verdict, areas: [area, row] })
	with_row = checked_in_sight(known).keep_oks(row_of)
	match with_row.first() {
		Ok({ item, verdict, areas }) => Cards.mark_use(
			Cards.with_reason(card, { item: item.name, reason: verdict.reason }),
			areas,
		)
		Err(_) => card
	}
}

## The row of the skill that a gem levels or goes in, or that a Jeweller's Orb goes to, if the
## skills window shows it.
skill_row_for : Item, Known -> List(Overlay.ScreenArea)
skill_row_for = |item, { seen, looked: { memory, .. }, profile, .. }| {
	{ skill_levels: known, level, .. } = memory
	{ support_order, skills, .. } = profile
	row_of = |skill| Gems.row_for(skill, seen.skill_rows).map_ok(|area| [area]) ?? []
	use_on = |uncut| Advice.on_uncut(uncut, memory, { offers: [], profile })
	match Advice.on_support(item, memory, profile) {
		Ok({ reason: MakeSupport({ skill, .. }), .. })
		| Ok({ reason: PutSupport({ skill, .. }), .. }) => return row_of(skill)
		_ => {}
	}
	match Gems.uncut_in(item.name).map_ok(use_on) {
		Ok(Ok(Level({ skill, .. }))) => row_of(skill)
		Ok(_) => []
		Err(NotUncut) =>
			Gems.socket_on(item.name, { support_order, known, level, skills })
				.map_ok(|{ skill, .. }| row_of(skill)) ?? []
	}
}

## The checked items that can be seen in the bag.
checked_in_sight : Known -> List(InSight)
checked_in_sight = |{ seen, looked, bag, .. }|
	match seen.panel_side {
		Ok(panel_side) =>
			bag
				.keep_if(|{ place, .. }| looked.in_sight.contains(place))
				.map(
					|entry| {
						item: entry.item,
						place: entry.place,
						area: Squares.frame(entry.place, panel_side),
						verdict: entry.verdict,
						standing: standing_of(entry, looked.memory),
						is_waiting: is_waiting(entry, looked.memory),
					},
				)
		Err(UnknownShape) => []
	}

## Whether what to do with a checked item may change. That's so while it's waiting, and when it was
## carried over, because then it may be another item.
standing_of : Advice.InBag, Memory -> Cards.Standing
standing_of = |entry, memory|
	if (entry.is_carried_over or is_waiting(entry, memory)) MayChange else Settled

## Whether what to do with a checked item is about gear that has to be pointed at again, or goes by
## something so old that the card on the item asks to look again.
is_waiting : Advice.InBag, Memory -> Bool
is_waiting = |{ verdict, is_settled, .. }, memory| {
	of_room = if goes_by_room(verdict.reason) {
		Support.room_age(memory.support_room, memory.now())
	} else {
		Fresh
	}
	of_count = if (verdict.action == Upgrade) tip_age(verdict.orb_tip, memory) else Fresh
	is_out_of_date = |age|
		match age {
			Old(_) => True
			NeverRead | Fresh | Aged(_) => False
		}
	ages = [skills_age(verdict.reason, memory), of_room, of_count]
	!is_settled or ages.any(is_out_of_date)
}

## Adds the resistances, if the character screen shows them.
with_resistances : Cards.Draft, Known -> Cards.Draft
with_resistances = |card, { seen, looked: { memory, .. }, .. }|
	match seen.resistances {
		Err(NotShown) => card
		Ok(read) => {
			is_read = |damage| read.any(|entry| entry.damage == damage)
			unread = Resisted.every_damage.drop_if(is_read)
			target = memory.area.map_ok(|area| Resistances.target(area.level))
			{ known: remembered, age } = match memory.resistances {
				Read({ known, at }) => {
					known,
					age: Resistances.age(at, memory.now()),
				}
				NeverRead | GearChanged(_) => { known: [], age: NeverRead }
			}
			Cards.with_resistances(card, { known: remembered, unread, age, target })
		}
	}

## Judges an item the game copied, which may be one that's being put on.
judge_copied :
	Memory, Str, { profile : Verdict.Profile, puts_on : Bool, look : Look.Choices } -> Judge.Judged
judge_copied = |before, text, { profile: wanted, puts_on, look }|
	match Item.parse(text) {
		Err(NotAnItem) => { memory: before, card: Cards.finished(Cards.not_an_item, look) }
		Ok(item) => {
			wanted_before = Verdict.wanted_now(wanted, before.character())
			memory = before.after_copy(item, { profile: wanted_before, puts_on })
			profile = Verdict.wanted_now(wanted, memory.character())
			card = match Advice.on_material(item, memory, { unsure_of: [], profile }) {
				Ok(advice) => forgemark_card(item, advice)
				Err(NotAMaterial) if Worn.holds(memory.worn, { item, profile }) => {
					is_newly_worn = puts_on and Kind.is_gear(item.class)
					worn_card(memory, item, { profile, is_newly_worn, is_crafting: False })
				}
				Err(NotAMaterial) => {
					verdict = Advice.on_item(item, memory, { unsure_of: [], profile })
					verdict_card(
						item,
						verdict,
						{ memory, profile, look, window: Err(NoWindow), can_see_worn: True },
					)
				}
			}
			{ memory, card: Cards.finished(card, look) }
		}
	}

forgemark_card :
	Item,
	{
		target : Try(Item, [NoneFits]),
		action : Verdict.Action,
		reason : Forgemark.Reason,
	} -> Cards.Draft
forgemark_card = |material, { target, action, reason }|
	Cards.forgemark({
		material: material.name,
		target: target.map_ok(|item| item.name),
		action,
		reason,
	})

worn_card :
	Memory,
	Item,
	{
		profile : Verdict.Profile,
		is_newly_worn : Bool,
		is_crafting : Bool,
	} -> Cards.Draft
worn_card = |memory, item, { profile, is_newly_worn, is_crafting }| {
	orb_tip = Advice.on_worn(item, { memory, profile })
	card = Cards.worn({
		name: item.name,
		class: item.class,
		is_new: is_newly_worn,
		is_crafting,
		orb_tip,
		count_age: tip_age(orb_tip, memory),
	})
	with_rune_tip(card, Advice.rune_for_worn(item, { memory, profile }))
}

verdict_card :
	Item,
	Verdict,
	{
		memory : Memory,
		profile : Verdict.Profile,
		look : Look.Choices,
		window : Try(Verdict.Action, [NoWindow]),
		can_see_worn : Bool,
	} -> Cards.Draft
verdict_card = |item, verdict, { memory, profile, look, window, can_see_worn }| {
	is_for_window = window == Ok(verdict.action)
	count_age = tip_age(verdict.orb_tip, memory)
	about = Cards.verdict(item, verdict, { look, is_for_window, can_see_worn, count_age })
	card = with_ages(about, { reason: verdict.reason, memory })
	if verdict.action == Wear {
		with_rune_tip(card, Advice.rune_for(item, { memory, profile }))
	} else {
		card
	}
}

## How old the count of the orb to use is.
tip_age : Verdict.OrbTip, Memory -> Age.Known
tip_age = |orb_tip, memory|
	match orb_tip {
		Ok({ orb, .. }) =>
			Owned.count_age(memory.in_stash, { orbs: [orb], now: memory.now() })
		Err(NoOrb) => Fresh
	}

## Says how old what's known about the skills is, and the room for supports, if what to do goes by
## that. Both are in the same window, so when they're as old, once is enough.
with_ages : Cards.Draft, { reason : Verdict.Reason, memory : Memory } -> Cards.Draft
with_ages = |card, { reason, memory }| {
	of_skills = skills_age(reason, memory)
	of_room = Support.room_age(memory.support_room, memory.now())
	with_skills = Cards.with_skills_age(card, of_skills)
	if goes_by_room(reason) and of_room != of_skills {
		Cards.with_room_age(with_skills, of_room)
	} else {
		with_skills
	}
}

## Whether what to do with a support depends on the attributes there are to spare.
goes_by_room : Verdict.Reason -> Bool
goes_by_room = |reason|
	match reason {
		MakeSupport({ takes, first_short, .. }) => takes == Err(KnownToFit) or first_short.is_ok()
		PutSupport({ takes, .. }) => takes == Err(KnownToFit)
		NoSupportToMake(TooWeak(_)) | NoPlaceForSupport(Weak(_)) => True
		_ => False
	}

## How old what's known about the skills is, for what to do with an uncut gem.
skills_age : Verdict.Reason, Memory -> Age.Known
skills_age = |reason, memory| {
	known = memory.skill_levels
	match reason {
		LevelSkill({ skill, .. }) => Gems.level_age(known, { skill, now: memory.now() })
		CutSkill(_)
		| NoneBelow(_)
		| MakeSupport(_)
		| NoSupportToMake(_)
		| PutSupport(_)
		| NoPlaceForSupport(_) => Gems.window_age(known, memory.now())
		_ => Fresh
	}
}

with_rune_tip : Cards.Draft, Try(Runes.Tip, Runes.NoTip) -> Cards.Draft
with_rune_tip = |card, rune|
	match rune {
		Ok(tip) => Cards.with_rune(card, tip)
		Err(LookFirst(reason)) => Cards.look_before_rune(card, reason)
		Err(NoneFits) => card
	}

texts : Judge.Judged -> List(Str)
texts = |judged| judged.card.lines.map(|line| line.text)

look : Memory, Str -> Judge.Judged
look = |memory, text| judge_shown(memory, screen_from(text), usual_press)

screen_from : Str -> Sight.Screen
screen_from = Fixture.read

## How most tests press: pointing at something, with the build the saved screens are judged by.
usual_press : {
	subject : Judge.Subject,
	profile : Verdict.Profile,
	trip : Trip.Known,
	look : Look.Choices,
}
usual_press = {
	subject: InFocus,
	profile: Fixture.wand_and_belt_profile,
	trip: Err(Untold),
	look: Look.defaults,
}

new_memory : Memory
new_memory = Memory.fresh

outline_reminder : Str
outline_reminder = "Point at the outlined gear you're wearing so I can update it."

belt_reminder : Str
belt_reminder = "Point at your belt so I can update it."

weapon_reminder : Str
weapon_reminder = "Point at your weapon so I can update it."

expect texts(look(new_memory, Fixture.worn_wand)) == [
	"Remembered as worn",
	"Apprentice's Bone Wand of Excitement",
	outline_reminder,
]

after_wand : Memory
after_wand = look(new_memory, Fixture.worn_wand).memory

expect texts(look(after_wand, Fixture.worn_wand)) == [
	"You're wearing this",
	"Apprentice's Bone Wand of Excitement",
	outline_reminder,
]

# The wand's slot is recognized on another screen, so only the rest are outlined.
expect look(new_memory, Fixture.character).card.outlines.len() == 9
expect look(after_wand, Fixture.character).card.outlines.len() == 8

expect {
	dressed = { ..new_memory, level: Ok(8), pictures: screen_from(Fixture.character).slots }
	texts(look(dressed, Fixture.character)) == [
		"What to do next",
		"Point at the items in your bag to check them.",
		"Resistances: fire 6%, cold ?, lightning 0%, chaos 0%. Lowest: lightning."
			.concat(" For each ?, scroll the stats down to Resistances and look again."),
	]
}

# A card about an item is only about that.
expect {
	screen = screen_from(Fixture.worn_wand)
	label = { text: "RESISTANCES", left: 448, top: 1270, right: 706, bottom: 1305, color: 0xdaceb0 }
	shown = judge_shown(after_wand, { ..screen, lines: screen.lines.append(label) }, usual_press)
	texts(shown) == texts(look(after_wand, Fixture.worn_wand))
}

# The number for cold couldn't be read here. What to aim for depends on the area's level.
expect {
	dressed = {
		..new_memory,
		level: Ok(8),
		pictures: screen_from(Fixture.character).slots,
		resistances: Read({ known: [{ damage: Cold, percent: 18 }], at: new_memory.now() }),
	}
	in_area = |level| {
		area = Ok({ level, is_there: True, deaths: 0, latest_death: NotRecent })
		judged = look({ ..dressed, area }, Fixture.character)
		texts(judged).last()
	}
	shown = "Resistances: fire 6%, cold 18% last seen, lightning 0%, chaos 0%. Lowest: lightning."
	[in_area(14), in_area(70)] == [
		Ok("${shown} Aim for 30% in the campaign."),
		Ok("${shown} Aim for 75% in maps."),
	]
}

expect texts(look(after_wand, Fixture.linen_belt)) == [
	"Wear",
	"Linen Belt",
	"It's better than what you're wearing.",
	"31% increased Mana Recovery from Flasks",
	"Score 3.1, yours 0",
	belt_reminder,
]

wear : Memory, Str -> Judge.Judged
wear = |memory, text|
	judge_copied(
		memory,
		text,
		{ profile: Fixture.wand_and_belt_profile, puts_on: True, look: Look.defaults },
	)

expect {
	belted = wear(after_wand, Fixture.copied_belt).memory
	texts(look(belted, Fixture.linen_belt)).first() == Ok("Sell")
}

unidentified_belt_text : Str
unidentified_belt_text = Fixture.linen_belt.replace_each(
	"31% INCREASED MANA RECOVERY FROM FLASKS",
	"UNIDENTIFIED",
)

expect texts(look(wear(after_wand, Fixture.copied_belt).memory, unidentified_belt_text)) == [
	"Identify",
	"Linen Belt",
	"It could suit this build.",
]

# A flask has its own word for what's worn, and for what's to be worn in the bag.
expect {
	flask =
		\\Item Class: Mana Flasks
		\\Rarity: Normal
		\\Mana Flask
		\\--------
		\\Recovers 70 Mana over 3 Seconds
		\\Consumes 10 of 65 Charges on Use
	texts(wear(after_wand, flask)).first() == Ok("Remembered as equipped")
}
expect {
	marked = |class, (action, standing)| {
		item = Fixture.item("Item Class: ${class}\nRarity: Normal\nThis")
		decided = Verdict.decide(
			item,
			{
				worn_score: 0,
				profile: Fixture.profile,
				player: { level: Ok(8), can_salvage: False, gear: { kept: [], replaced: [] } },
			},
		)
		area = { left: 0, top: 0, right: 9, bottom: 9 }
		place = { column: 0, row: 0, columns: 1, rows: 1 }
		in_sight = {
			item,
			place,
			area,
			verdict: { ..decided, action },
			standing,
			is_waiting: False,
		}
		mark_bag(Cards.nothing, [in_sight], { look: Look.defaults })
			.outlines.map(|{ mark, .. }| mark)
	}
	[
		marked("Mana Flasks", (Wear, MayChange)),
		marked("Mana Flasks", (Keep, Settled)),
		marked("Belts", (Wear, DoNow)),
	] == [
		[{ meaning: ToEquip, standing: MayChange }],
		[{ meaning: ToKeep, standing: Settled }],
		[{ meaning: ToWear, standing: DoNow }],
	]
}

# A staff goes where both hands are.
expect {
	staff = Fixture.linen_belt.replace_first("\"BELT\"", "\"STAFF\"")
	texts(look(after_wand, staff)).last() == Ok("Point at your off hand so I can update it.")
}

# A card that can't judge an item asks for nothing else.
expect {
	screen = screen_from(Fixture.full_bag)
	lines = screen.lines.concat(Fixture.lines(Fixture.wand_with_ranges))
	texts(judge_shown(after_wand, { ..screen, lines }, usual_press)) == [
		"I can't read roll ranges",
		"Hide those first.",
	]
}

# An item that's worn, or to be worn, names the rune for its socket. One that's to be replaced,
# isn't worth wearing, or has just changed the resistances doesn't.
expect {
	helmet = |name, life|
		\\Item Class: Helmets
		\\Rarity: Rare
		\\${name}
		\\Circlet
		\\--------
		\\Sockets: S
		\\+${life} to maximum Life
		\\+5 to maximum Mana
	profile = {
		..Fixture.profile,
		slots: [{ class: Helmets, needs_energy_shield: False }],
		weights: [
			{ stat: "+# to maximum Life", weight: 1 },
			{ stat: "+# to maximum Mana", weight: 1 },
			{ stat: "+#% to Cold Resistance", weight: 1 },
		],
	}
	has_rune = |memory, text, puts_on| {
		judged = judge_copied(memory, text, { profile, puts_on, look: Look.defaults })
		texts(judged).contains(
			"If its socket is empty, put a Lesser Glacial Rune in it."
				.concat(" Cold is your lowest resistance."),
		)
	}
	worn = helmet("Worn", "20")
	better = helmet("Better", "40")
	memory = {
		..new_memory,
		level: Ok(8),
		worn: [Fixture.item(worn)],
		resistances: Read({
			known: [{ damage: Cold, percent: 6 }],
			at: { ..new_memory.now(), level: Ok(8) },
		}),
	}
	place = { column: 0, row: 0, columns: 2, rows: 2 }
	checked = [{ item: Fixture.item(better), place, picture: [], is_carried_over: False }]
	replaceable = { ..memory, bag: { ..memory.bag, checked } }
	[
		has_rune(memory, worn, False),
		has_rune(memory, better, False),
		has_rune(replaceable, worn, False),
		has_rune(memory, helmet("Worse", "10"), False),
		has_rune(memory, better, True),
		has_rune(memory, better.concat("\n+9% to Cold Resistance"), True),
	] == [True, True, False, False, True, False]
}

# Until the resistances can be gone by, that's what the card asks for.
expect {
	gloves =
		\\Item Class: Gloves
		\\Rarity: Rare
		\\Foe Grip
		\\Torn Gloves
		\\--------
		\\Sockets: S
		\\+9 to maximum Life
		\\+5 to maximum Mana
	profile = {
		..Fixture.profile,
		slots: [{ class: Gloves, needs_energy_shield: False }],
		weights: [
			{ stat: "+# to maximum Life", weight: 1 },
			{ stat: "+# to maximum Mana", weight: 1 },
			{ stat: "+#% to Cold Resistance", weight: 1 },
		],
	}
	wearing = { ..new_memory, level: Ok(8), worn: [Fixture.item(gloves)] }
	judged = judge_copied(wearing, gloves, { profile, puts_on: False, look: Look.defaults })
	texts(judged).last() == Ok(
		"Look once with the character screen open,"
			.concat(" so I can pick a rune for its socket if that's empty."),
	)
}

test_play : Play.Plan
test_play = {
	sources: [],
	stages: [
		{
			needs: [Level(1)],
			rule: Err(Unsaid),
			against: [
				{
					what: "Packs",
					seen_as: Ok("white and blue names"),
					use: [{ skill: "Contagion", how: Ok("First") }],
				},
			],
			others: [],
		},
	],
}

skills_window : Tooltip.Line
skills_window = {
	text: "SUPPORT GEM CAPACITY:",
	left: 793,
	top: 2603,
	right: 1300,
	bottom: 2640,
	color: 0xd0c0a0,
}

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
	profile = {
		..Fixture.wand_and_belt_profile,
		skills: [
			{
				name: "RavenousSwarm",
				note: Ok("Your first Spirit gem."),
				from_level: 10,
				is_cut: True,
			},
		],
		play: test_play,
	}
	shown = |shown_lines| {
		screen = { ..Sight.unreadable, width: Ok(5120), lines: shown_lines }
		texts(judge_shown({ ..new_memory, level: Ok(12) }, screen, { ..usual_press, profile }))
	}
	gem = lines.drop_first(1)

	# Elsewhere, as in the skills window, it's a gem like any other.
	[shown(lines), shown(gem.append(skills_window))] == [
		[
			"Uncut Spirit Gem",
			"Ravenous Swarm",
			"Cut it from one of level 4 or higher."
				.concat(" An Uncut Skill Gem lists it too, but can't make it."),
			"Your first Spirit gem.",
		],
		["Keep", "Ravenous Swarm", "This build uses it."],
	]
}

## A skill pointed at where an uncut gem of level 4 is spent, with the skills it can level and a
## spirit skill that it can't make.
spending_lines : { name : Str, levels : Str } -> Str
spending_lines = |{ name, levels }|
	\\3900|282|4223|324|233|233|191|UPGRADEABLE
	\\1576|911|1868|961|116|204|192|${name}
	\\1574|980|1672|1029|112|158|155|Spell
	\\1417|1167|1559|1207|113|159|156|LEVEL:
	\\1580|1172|1688|1212|194|216|226|${levels}
	\\3730|692|3920|727|228|206|152|UNEARTH
	\\3705|734|3947|764|156|156|226|Level 3 Level 4
	\\3954|1032|4182|1067|226|205|150|BONE CAGE
	\\3947|1074|4189|1104|156|156|226|Level 3 Level 4
	\\3878|1372|4258|1408|227|206|151|RAVENOUS SWARM
	\\4017|1414|4120|1443|167|167|167|Level 4

## What's on the card for these lines, once the skills window was seen with two levels from the gear
## in each skill's level. The build lists Unearth first, but uses Bone Cage.
shown_while_spending : Str -> List(Str)
shown_while_spending = |lines|
	shown_after_skills(lines, { seen: ["UNEARTH", "BONE CAGE"], at_level: 12 })

## The same once these skills were in the window, at a level.
shown_after_skills : Str, { seen : List(Str), at_level : U64 } -> List(Str)
shown_after_skills = |lines, { seen, at_level: seen_at_level }| {
	skill = |(name, from_level)| { name, note: Err(NoNote), from_level, is_cut: True }
	profile = {
		..Fixture.wand_and_belt_profile,
		skills: [("Unearth", 1), ("BoneCage", 6), ("RavenousSwarm", 1)].map(skill),
		play: {
			sources: [],
			stages: [
				{
					needs: [Level(6)],
					rule: Err(Unsaid),
					against: [
						{
							what: "Packs",
							seen_as: Err(Unsaid),
							use: [{ skill: "Bone Cage", how: Err(Unsaid) }],
						},
					],
					others: [],
				},
			],
		},
	}
	wand =
		\\Item Class: Wands
		\\Rarity: Rare
		\\Doom Song
		\\Bone Wand
		\\--------
		\\+2 to Level of All Physical Spell Skills (fractured)
	at_twelve = { ..new_memory, level: Ok(12), worn: [Fixture.item(wand)] }
	seen_at = { ..at_twelve, level: Ok(seen_at_level) }.now()
	row = |name| { name, level: 5, is_raised: True, seen_at }
	memory = { ..at_twelve, skill_levels: seen.map(row) }
	screen = { ..Sight.unreadable, width: Ok(5120), lines: Fixture.lines(lines) }
	texts(judge_shown(memory, screen, { ..usual_press, profile }))
}

# Where an uncut gem is spent, the card says which skill to pick, and so does the gem's own.
expect shown_while_spending(spending_lines({ name: "BON E CAGE", levels: "3>4" })) == [
	"Pick this",
	"Bone Cage",
	"You use it most.",
]
expect shown_while_spending(spending_lines({ name: "i UNEARTH", levels: "3>4" })) == [
	"Pick Bone Cage",
	"Not Unearth",
	"You use it most.",
]
expect shown_while_spending(
	"2283|575|2463|608|230|224|159|UNCUT\n1306|798|2090|862|173|160|131|UNCUT SKILL GEM (LEVEL 4)",
) == ["Use", "Uncut Skill Gem (level 4)", "Level Bone Cage to 4. You use it most."]

# The skill that's pointed at is offered even when the list beside it wasn't read.
expect {
	lines = spending_lines({ name: "BONE CAGE", levels: "3>4" })
	tooltip = lines.split_on("\n").take_first(5) |> Str.join_with("\n")
	shown_while_spending(tooltip).first() == Ok("Pick this")
}

# A skill the build needs by now comes first, with how old the look at the window is that it wasn't
# in.
expect {
	lines = spending_lines({ name: "UNEARTH", levels: "3>4" })
		.replace_each("3954|1032|4182|1067|226|205|150|BONE CAGE", "")
	shown_after_skills(lines, { seen: ["UNEARTH"], at_level: 11 }) == [
		"Pick Bone Cage",
		"Not Unearth",
		"You don't have it yet.",
		"I last saw your skills at level 11.",
	]
}

# A skill that another kind of uncut gem makes still says which one.
expect {
	plan = spending_lines({ name: "RAVENOUS SWARM", levels: "4" })
		.replace_each("UPGRADEABLE", "BUILD PLAN")
		.concat("\n1417|1297|1747|1337|113|158|155|RESERVATION:")
	shown_while_spending(plan).first() == Ok("Uncut Spirit Gem")
}

# One that can't be made yet isn't the one to pick either.
expect {
	plan = spending_lines({ name: "BONESTORM", levels: "5" })
		.replace_each("UPGRADEABLE", "BUILD PLAN")
	shown_while_spending(plan).take_first(2) == ["Pick Bone Cage", "Not Bonestorm"]
}

# With the skills window open, looking says which skills to use. The status shortcut still says what
# to do next, and so does a look when the build doesn't say, or the level isn't known yet.
expect {
	window = { ..Sight.unreadable, width: Ok(5120), lines: [skills_window] }
	shown = |memory, { subject, profile }|
		texts(judge_shown(memory, window, { ..usual_press, subject, profile }))
	at_twelve = { ..new_memory, level: Ok(12) }
	nothing_known = [
		"Nothing to do that I know of",
		"Look again with just your inventory open to be sure.",
	]
	with_play = { ..Fixture.wand_and_belt_profile, play: test_play }
	[
		shown(at_twelve, { subject: InFocus, profile: with_play }),
		shown(at_twelve, { subject: Status, profile: with_play }),
		shown(at_twelve, { subject: InFocus, profile: Fixture.wand_and_belt_profile }),
		shown(new_memory, { subject: InFocus, profile: with_play }),
	] == [
		["Skills to use at level 12", "Packs: white and blue names", "1. Contagion: First"],
		nothing_known,
		nothing_known,
		nothing_known,
	]
}

## A look at these lines at level 8.
look_at_gem : List(Tooltip.Line) -> Judge.Judged
look_at_gem = |lines|
	judge_shown(
		{ ..new_memory, level: Ok(8) },
		{ ..Sight.unreadable, width: Ok(5120), lines },
		{ ..usual_press, profile: bone_cage_profile },
	)

bone_cage_profile : Verdict.Profile
bone_cage_profile = {
	..Fixture.wand_and_belt_profile,
	skills: [{ name: "BoneCage", note: Err(NoNote), from_level: 1, is_cut: True }],
	support_order: ["Bone Cage"],
}

## An uncut gem's tooltip, as it's read on screen.
gem_lines : List(Tooltip.Line)
gem_lines = {
	at = |text, (left, top, right, bottom), color| { text, left, top, right, bottom, color }
	[
		at("UNCUT", (2283, 575, 2463, 608), 0xe6e09f),
		at("UNCUT SKILL GEM (LEVEL 2)", (1306, 798, 2090, 862), 0xada083),
		at(
			"CREATES A SKILL GEM OR LEVEL AN EXISTING GEM TO LEVEL 2",
			(968, 910, 2424, 952),
			0xa3a3f2,
		),
	]
}

## The row of a skill in the skills window.
bone_cage_row : Tooltip.Line
bone_cage_row = {
	text: "LVL:I BONE CAGE",
	left: 558,
	top: 1841,
	right: 981,
	bottom: 1880,
	color: 0xd9d4c0,
}

# Pointing at an uncut gem with the skills window open says which skill to level, and outlines its
# row.
expect texts(look_at_gem(gem_lines.concat([skills_window, bone_cage_row]))) == [
	"Use",
	"Uncut Skill Gem (level 2)",
	"Level Bone Cage to 2. It's next in your build.",
]
expect texts(look_at_gem(gem_lines)) == [
	"Use",
	"Uncut Skill Gem (level 2)",
	"Look once with the skills window open, so I can say which skill to level.",
]
expect {
	judged = look_at_gem(gem_lines.concat([skills_window, bone_cage_row]))
	judged.card.outlines.map(|outline| outline.area) == [
		{ left: 558, top: 1841, right: 981, bottom: 1880 },
	]
}
expect look_at_gem(gem_lines).card.outlines == []

## A Jeweller's Orb's tooltip, as a stack of other orbs is read on screen.
jeweller_lines : List(Tooltip.Line)
jeweller_lines = Fixture.lines(
	\\2000|500|2500|548|170|158|130|LESSER JEWELLER'S ORB
	\\2050|613|2450|653|163|163|163|STACK SIZE: 2/20
	\\1700|710|2800|752|163|163|242|SETS A SKILL GEM TO HAVE 3 SUPPORT GEM SOCKETS
)

# Pointing at a Jeweller's Orb names the skill to use it on, and outlines its row if that shows.
expect texts(look_at_gem(jeweller_lines)) == [
	"Keep",
	"Lesser Jeweller's Orb",
	"You have 2. Use one on Bone Cage, unless it has 3 sockets.",
]
expect {
	judged = look_at_gem(jeweller_lines.concat([skills_window, bone_cage_row]))
	judged.card.outlines.map(|outline| outline.area) == [
		{ left: 558, top: 1841, right: 981, bottom: 1880 },
	]
}

# A build that doesn't say which skills come first leaves the card as it is.
expect {
	profile = { ..bone_cage_profile, support_order: [] }
	screen = { ..Sight.unreadable, width: Ok(5120), lines: jeweller_lines }
	judged = judge_shown({ ..new_memory, level: Ok(8) }, screen, { ..usual_press, profile })
	texts(judged) == ["Keep", "Lesser Jeweller's Orb", "You have 2."]
}

level_cage : Str
level_cage = "Level Bone Cage to 2. It's next in your build."

## The card once an uncut gem with this name is in the bag, in sight, with the skills window open.
card_with_gem : Str -> Cards.Draft
card_with_gem = |name| card_with("Item Class: Uncut Gems\nRarity: Currency\n${name}")

## The card once this item is in the bag, in sight, with the skills window open.
card_with : Str -> Cards.Draft
card_with = |text| {
	at_eight = { ..new_memory, level: Ok(8) }
	looked = at_eight.after_look(skills_in_sight, { profile: bone_cage_profile, trip: Err(Untold) })
	item = Fixture.item(text)
	verdict = Advice.on_item(item, looked.memory, { unsure_of: [], profile: bone_cage_profile })
	known = {
		before: new_memory,
		seen: skills_in_sight,
		looked: { ..looked, in_sight: [gem_place] },
		bag: [{ item, place: gem_place, verdict, is_settled: True, is_carried_over: False }],
		profile: bone_cage_profile,
		look: Look.defaults,
	}
	with_gem_to_use(Cards.nothing, known)
}

skills_in_sight : Sight.Seen
skills_in_sight = Sight.of({
	..Sight.unreadable,
	width: Ok(5120),
	lines: [skills_window, bone_cage_row],
})

## Where the item is in the bag.
gem_place : Squares.Place
gem_place = { column: 0, row: 0, columns: 1, rows: 1 }

# With the skills window open, an uncut gem in the bag that levels a skill in sight is outlined,
# with its row.
expect {
	last_line = card_with_gem("Uncut Skill Gem (level 2)").lines.last()
	last_line.map_ok(|line| line.text) == Ok("Uncut Skill Gem (level 2): ${level_cage}")
}
expect {
	panel_side = skills_in_sight.panel_side?
	card_with_gem("Uncut Skill Gem (level 2)").outlines.map(|outline| outline.area) == [
		Squares.frame(gem_place, panel_side),
		{ left: 558, top: 1841, right: 981, bottom: 1880 },
	]
}
expect card_with_gem("Uncut Skill Gem (level 1)") == Cards.nothing

# Pointing at an uncut support gem says which support to make, what to make when that's there
# already, and where the skill is.
expect {
	judged = look_at_support(uncut_support.concat([skills_window, bone_cage_row]), [])
	(texts(judged), judged.card.outlines.map(|outline| outline.area)) == (
		[
			"Use",
			"Uncut Support Gem (level 1)",
			"Make Tempo I for Bone Cage, unless it has that. It takes 5 Intelligence.",
		],
		[{ left: 558, top: 1841, right: 981, bottom: 1880 }],
	)
}

# Without the skills window in sight, what the build uses by now is taken to be there. An attribute
# that's short passes the supports that take it by.
expect texts(look_at_support(uncut_support, [])).drop_first(2) == [
	"Make Tempo I for Bone Cage, unless it has that. It takes 5 Intelligence.",
	"I can't see what's in your skills. Make the first of these that's missing,"
		.concat(" in a skill with a free socket:"),
	"Bone Cage: Tempo I",
	"Bonestorm: Brutality I, Burgeon I",
]
expect texts(look_at_support(uncut_support, no_intelligence_left)) == [
	"Use",
	"Uncut Support Gem (level 1)",
	"Make Brutality I for Bonestorm, unless it has that."
		.concat(" Tempo I for Bone Cage comes first, but needs up to 5 more Intelligence."),
]

# Where one is picked, the best one for that skill is named, or the one that's pointed at is right.
expect {
	picking = |text, room| texts(look_at_support(Fixture.lines(text), room))
	pointing_at = |name| Fixture.picking_support.replace_each("193|BURGEON I", "193|${name}")
	no_strength_left = [{ attribute: Strength, used: 2, holds: 2 }]
	[
		picking(pointing_at("BURGEON I"), []),
		picking(pointing_at("BRUTALITY I"), []),
		picking(pointing_at("BRUTALITY I"), no_strength_left),
		picking(pointing_at("CHAIN I"), []),
	] == [
		["Pick Brutality I", "Not Burgeon I", "If Bonestorm has Brutality I, pick Burgeon I."],
		[
			"Pick this",
			"Brutality I",
			"It comes first in Bonestorm. If it's in there already, pick Burgeon I."
				.concat(" It takes 5 Strength."),
		],
		[
			"Pick Burgeon I",
			"Not Brutality I",
			"It comes first in Bonestorm. Brutality I needs up to 5 more Strength.",
		],
		["Pick Brutality I", "Not Chain I", "It comes first in Bonestorm."],
	]
}

# One that's already made says which skill to put it in, or that the build has no use for it.
expect {
	made = Fixture.picking_support.replace_each("Search/Select Build", "Back")
	shown = |name|
		texts(look_at_support(Fixture.lines(made.replace_each("193|BURGEON I", name)), []))
	[shown("193|BURGEON I"), shown("193|CHAIN I")] == [
		[
			"Use",
			"Burgeon I",
			"Put it in Bonestorm, unless that has it already. It takes 5 Intelligence.",
		],
		["Stash", "Chain I", "This build doesn't use it."],
	]
}

# With nothing pointed at, an uncut gem that was checked in the bag says what to make with it. One
# that's for a skill comes first.
expect {
	support = "Item Class: Uncut Gems\nRarity: Currency\nUncut Support Gem (level 1)"
	memory = {
		..after_reading(support),
		level: Ok(8),
		worn: [Fixture.item(Fixture.worn_linen_belt)],
		pictures: screen_from(Fixture.full_bag).slots,
	}
	judged = judge_shown(
		memory,
		screen_from(Fixture.full_bag),
		{ ..usual_press, profile: Fixture.supported_profile },
	)
	texts(judged).contains(
		"The outlined Uncut Support Gem (level 1): Make Tempo I for Bone Cage, unless it has that."
			.concat(" It takes 5 Intelligence. Point at it to see what comes next."),
	) and judged.card.outlines.any(|outline| outline.area == orb_area)
}

uncut_support : List(Tooltip.Line)
uncut_support = Fixture.lines(
	\\3346|1868|4238|1931|172|160|131|UNCUT SUPPORT GEM (LEVEL 1)
	\\3490|1980|4086|2022|161|161|240|CREATES A SUPPORT GEM
)

no_intelligence_left : Support.Room
no_intelligence_left = [
	{ attribute: Strength, used: 0, holds: 2 },
	{ attribute: Intelligence, used: 3, holds: 3 },
]

## A look at these lines at level 8, with room for these supports.
look_at_support : List(Tooltip.Line), Support.Room -> Judge.Judged
look_at_support = |lines, support_room|
	judge_shown(
		{
			..new_memory,
			level: Ok(8),
			support_room: Ok({
				room: support_room,
				seen_at: { ..new_memory.now(), level: Ok(8) },
			}),
		},
		{ ..Sight.unreadable, width: Ok(5120), lines },
		{ ..usual_press, profile: Fixture.supported_profile },
	)

# So is a Jeweller's Orb that goes to a skill in sight.
expect {
	orb = "Item Class: Stackable Currency\nRarity: Currency\nGreater Jeweller's Orb"
	card_with(orb).lines.last().map_ok(|line| line.text) == Ok(
		"Greater Jeweller's Orb: You have 1. Use one on Bone Cage, unless it has 4 sockets.",
	)
}

## The outlines in the bag, which are all below the gear.
bag_outlines : Judge.Judged -> List(Overlay.Outline)
bag_outlines = |judged|
	judged.card.outlines.keep_if(|outline| outline.area.top >= Squares.area(5120).top)

belt_area : Overlay.ScreenArea
belt_area = { left: 3070, top: 2436, right: 3390, bottom: 2596 }

## An outline of something that's checked and doesn't have to be done now.
outlined : Overlay.ScreenArea, U32 -> Overlay.Outline
outlined = |area, color| { area, color, style: Plain }

outlined_now : Overlay.ScreenArea, U32 -> Overlay.Outline
outlined_now = |area, color| { area, color, style: FilledCorner }

outlined_loosely : Overlay.ScreenArea, U32 -> Overlay.Outline
outlined_loosely = |area, color| { area, color, style: Dashed }

outlined_unchecked : Overlay.ScreenArea, U32 -> Overlay.Outline
outlined_unchecked = |area, color| { area, color, style: CornerMarks }

# Once it's checked, the belt is outlined in the colour of its verdict on the next press too. What
# to do with it may change, because the belt that's worn has to be pointed at.
expect bag_outlines(look(after_wand, Fixture.linen_belt)) == [
	outlined_loosely(belt_area, 0xcd5aff),
]

after_belt : Memory
after_belt = look(after_wand, Fixture.linen_belt).memory

# The card is about the tooltip that's shown, not about what was last read at that square.
expect texts(look(after_belt, unidentified_belt_text)).take_first(2) == ["Identify", "Linen Belt"]

expect bag_outlines(look(after_belt, Fixture.full_bag)) == [outlined_loosely(belt_area, 0xcd5aff)]
expect bag_outlines(look(after_wand, Fixture.full_bag)) == []

## The cards for a seller's window, a stash tab, and the seller's window while the belt is pointed
## at, once gear like what's in them was read in the bag.
cards_with_unused_gear : List(Overlay.Card)
cards_with_unused_gear = {
	in_bag = { column: 3, row: 0, columns: 2, rows: 2 }
	item = Fixture.item("Item Class: Bucklers\nRarity: Normal\nLeather Buckler")
	bag_squares = squares_with(Fixture.boots.unusable, { place: in_bag, rows: 5 })
	read = {
		item,
		place: in_bag,
		picture: Squares.picture_of(bag_squares, in_bag),
		is_carried_over: False,
	}
	memory = { ..after_wand, likenesses: Likeness.remember([], read) }
	in_window = { column: 3, row: 8, columns: 2, rows: 2 }
	judged = |title, { rows, shown }| {
		screen = screen_from(shown)
		lines = screen.lines.append({
			text: title,
			left: 922,
			top: 592,
			right: 1300,
			bottom: 640,
			color: 0xaca082,
		})
		window_squares = squares_with(Fixture.boots.usable, { place: in_window, rows })
		judge_shown(memory, { ..screen, lines, window_squares }, usual_press).card
	}
	[
		judged("BUY OR SELL", { rows: 11, shown: Fixture.full_bag }),
		judged("Enter keywords here...", { rows: 12, shown: Fixture.full_bag }),
		judged("BUY OR SELL", { rows: 11, shown: Fixture.linen_belt }),
	]
}

## A grid of squares that is empty but for these colours on two by two of them.
squares_with : Squares.Picture, { place : Squares.Place, rows : U64 } -> Squares.Picture
squares_with = |colors, { place: { column, row, .. }, rows }| {
	color_at = |empty, index| {
		across = index % 96
		down = index // 96
		is_in_columns = across >= column * 8 and across < column * 8 + 16
		is_in_rows = down >= row * 8 and down < row * 8 + 16
		if is_in_columns and is_in_rows {
			colors.get((down - row * 8) * 16 + across - column * 8) ?? empty
		} else {
			empty
		}
	}
	List.repeat(0x050505, 96 * rows * 8).map_with_index(color_at)
}

# Gear the build never uses is outlined in grey in a seller's window and a stash tab, once one like
# it was read in the bag, also while something else is pointed at. The key says what grey means
# there.
expect {
	in_seller = { left: 610, top: 2050, right: 930, bottom: 2370 }
	in_stash = { left: 1180, top: 1778, right: 1500, bottom: 2098 }
	grey = |card|
		card.outlines.keep_if(|outline| outline.color == 0x808080).map(|outline| outline.area)
	cards_with_unused_gear.map(grey) == [[in_seller], [in_stash], [in_seller]]
}
expect cards_with_unused_gear.take_first(2).map(|card| card.rows.join().map(|line| line.text)) == [
	["1 not for your build, not checked"],
	["1 not for your build, not checked"],
]

# Once it's known what's worn, a belt to wear stands out on its own card, but not when there's a
# better one in the bag. On the card for what to do next, the one it names does.
expect {
	purple = |judged| bag_outlines(judged).keep_if(|outline| outline.color == 0xcd5aff)
	only_linen = { ..after_belt, worn: [], pictures: two_belts.pictures }
	[
		purple(look(only_linen, Fixture.linen_belt)),
		purple(look(two_belts, Fixture.linen_belt)),
		purple(look(two_belts, Fixture.full_bag)),
	] == [
		[outlined_now(belt_area, 0xcd5aff)],
		[outlined(belt_area, 0xcd5aff)],
		[outlined(belt_area, 0xcd5aff), outlined_now(orb_area, 0xcd5aff)],
	]
}

# The one to wear stands out even if it was checked on an earlier trip, but not while the belt
# that's worn has to be looked at first.
expect {
	styles = |memory, text| bag_outlines(look(memory, text)).map(
		|{ area, style, .. }| (area == orb_area, style),
	)
	carried_over = two_belts.bag.checked.map(|entry| { ..entry, is_carried_over: True })
	from_earlier = { ..two_belts, bag: { ..two_belts.bag, checked: carried_over } }
	unlike = two_belts.pictures.map(
		|entry| if (entry.slot == Belt) {
			..entry,
			picture: entry.picture.map(|_| 0xffffff),
		} else {
			entry
		},
	)
	[
		styles(from_earlier, Fixture.full_bag),
		styles({ ..from_earlier, pictures: unlike }, Fixture.full_bag),
		styles({ ..two_belts, pictures: unlike }, Fixture.linen_belt),
	] == [
		[(False, Dashed), (True, FilledCorner)],
		[(False, Dashed), (True, Dashed)],
		[(False, Dashed)],
	]
}

# Its headline and the step say so already. What else is purple is still counted.
expect {
	only_linen = { ..after_belt, worn: [], pictures: two_belts.pictures }
	row = |judged| judged.card.rows.join().map(|line| line.text)
	[row(look(only_linen, Fixture.linen_belt)), row(look(two_belts, Fixture.full_bag))] == [
		[],
		["1 to wear"],
	]
}

# Only the item that's pointed at stands out on its card, and only if it's to be worn.
expect {
	twins = { ..after_reading(Fixture.worn_linen_belt), worn: [], pictures: two_belts.pictures }
	beaten = { ..twins, worn: [Fixture.item(Fixture.copied_belt)] }
	outlines = |memory| bag_outlines(judge_shown(memory, tooltip_beside_bag, usual_press))
	[outlines(twins), outlines(beaten)] == [
		[outlined(orb_area, 0xcd5aff), outlined_now(belt_area, 0xcd5aff)],
		[outlined(orb_area, 0x808080), outlined(belt_area, 0x808080)],
	]
}

## The belt in the bag is pointed at, and its tooltip is further left than usual, so that the whole
## bag can be seen.
tooltip_beside_bag : Sight.Screen
tooltip_beside_bag = {
	screen = screen_from(Fixture.linen_belt)
	moved_left = |line| {
		..line,
		left: line.left.minus_saturated(1500),
		right: line.right.minus_saturated(1500),
	}
	lines = screen.lines.map(|line| if (line.top > 2780) line else moved_left(line))
	bag = { ..screen_from(Fixture.full_bag).bag, edges: screen.bag.edges }
	{ ..screen, lines, bag }
}

## What's remembered once two belts in the bag were checked, with none worn. The better one is where
## the orb is.
two_belts : Memory
two_belts = {
	..after_reading(good_belt),
	worn: [],
	pictures: screen_from(Fixture.full_bag).slots,
}

## Where an item stands that's to do this with, after the skills, the room for supports and an orb
## were seen at these levels. It's level 12 now.
standing_after :
	Verdict.Action, Verdict.Reason, { skills : U64, room : U64, orb : U64 } -> Cards.Standing
standing_after = |action, reason, { skills, room, orb }| {
	item = Fixture.item(good_belt)
	place = { column: 0, row: 0, columns: 1, rows: 1 }
	player = { level: Ok(12), can_salvage: True, gear: { kept: [], replaced: [] } }
	decided = Verdict.decide(item, { worn_score: 0, profile: Fixture.profile, player })
	orb_tip = Ok({ orb: Transmutation, last_count: 1 })
	counts = [{ orb: Transmutation, at: at_level(orb) }]
	memory = at_twelve({
		..new_memory,
		in_stash: { ..new_memory.in_stash, counts },
		skill_levels: [
			{ name: "BONE CAGE", level: 1, is_raised: False, seen_at: at_level(skills) },
		],
		support_room: Ok({ room: no_intelligence_left, seen_at: at_level(room) }),
	})
	verdict = { ..decided, action, reason, orb_tip }
	standing_of({ item, place, verdict, is_settled: True, is_carried_over: False }, memory)
}

# What to do may change when it goes by the skills, the room for supports or the count of an orb,
# and that's likely out of date. A level later, it can still be relied on.
expect {
	put_in = |takes| PutSupport({ skill: "BoneCage", next: Err(NoneNext), takes })
	seen_before = [
		{ skills: 12, room: 12, orb: 12 },
		{ skills: 11, room: 11, orb: 11 },
		{ skills: 10, room: 12, orb: 12 },
		{ skills: 12, room: 10, orb: 12 },
		{ skills: 12, room: 12, orb: 10 },
	]
	standings = |(action, reason)| seen_before.map(|seen| standing_after(action, reason, seen))
	[
		(Use, CutSkill("BoneCage")),
		(Use, put_in(Err(KnownToFit))),
		(Use, put_in(Err(Unsaid))),
		(Upgrade, Better),
		(Wear, Better),
	].map(standings) == [
		[Settled, Settled, MayChange, Settled, Settled],
		[Settled, Settled, MayChange, MayChange, Settled],
		[Settled, Settled, MayChange, Settled, Settled],
		[Settled, Settled, Settled, Settled, MayChange],
		[Settled, Settled, Settled, Settled, Settled],
	]
}

orange_belt : Judge.Judged
orange_belt = judge_shown(
	after_wand,
	screen_from(Fixture.linen_belt),
	{ ..usual_press, look: orange_look },
)

# Choosing the colour of gear worth trying changes the card and the outline in the bag with it.
orange_look : Look.Choices
orange_look = { ..Look.defaults, try_color: 0xff8800 }

expect bag_outlines(orange_belt) == [outlined_loosely(belt_area, 0xff8800)]
expect {
	usual = look(after_wand, Fixture.linen_belt)
	orange_color = orange_belt.card.lines.first().map_ok(|line| line.color)
	orange_color == usual.card.lines.first().map_ok(|_| 0xff8800)
}

# At 16:9, the panel and everything outlined in it are further right, but not by as much as the
# screen is wider.
expect {
	screen = screen_from(Fixture.linen_belt)
	further_right = |area| { ..area, left: area.left + 348, right: area.right + 348 }
	wide_screen = { ..screen, width: Ok(5688), lines: screen.lines.map(further_right) }
	outlines = |shown| judge_shown(after_wand, shown, usual_press).card.outlines
	moved = |outline| { ..outline, area: further_right(outline.area) }
	outlines(wide_screen) == outlines(screen).map(moved)
}

## A look at the full bag with nothing pointed at, after reading some worn items. The gear on screen
## is taken to be what was read.
look_at_bag : Memory, { worn : List(Str) } -> Judge.Judged
look_at_bag = |memory, { worn }| {
	pictures = screen_from(Fixture.full_bag).slots
	look({ ..memory, worn: worn.map(Fixture.item), pictures }, Fixture.full_bag)
}

# A belt that was checked below its level is the first thing to do once the level is reached.
high_belt : Memory
high_belt = {
	belt = Ok(
		Fixture.item(
			\\Item Class: Belts
			\\Rarity: Magic
			\\Good Belt
			\\--------
			\\Requires: Level 9
			\\40% increased Mana Recovery from Flasks
		),
	)
	looked = {
		seen: screen_from(Fixture.linen_belt).bag,
		covered: { areas: [], panel_side: Ok(5120) },
		moment: { gold: Ok(523), trip: Err(Untold) },
		read: belt,
	}
	{ ..after_wand, bag: Bag.sync(Bag.nothing, looked).remembered }
}

## Everything the card says, with its row last.
said : Judge.Judged -> List(Str)
said = |judged| texts(judged).concat(judged.card.rows.join().map(|line| line.text))

unchecked_reminder : Str
unchecked_reminder = "Point at the bag items without an outline to check them."

expect {
	said_at = |level| {
		judged = look_at_bag({ ..high_belt, level }, { worn: [Fixture.worn_linen_belt] })
		said(judged).drop_first(1)
	}
	[Ok(8), Ok(9), Err(UnknownLevel)].map(said_at) == [
		[unchecked_reminder, "1 to stash"],
		["Wear Good Belt. It's better than yours.", unchecked_reminder],
		["Wear Good Belt if you're level 9. It's better than yours.", unchecked_reminder],
	]
}

## A look at the full bag with the skills window open and nothing pointed at, once an uncut gem was
## checked in the bag.
gem_beside_skills : Judge.Judged
gem_beside_skills = {
	memory = {
		..after_reading("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)"),
		level: Ok(8),
		worn: [Fixture.item(Fixture.worn_linen_belt)],
		pictures: screen_from(Fixture.full_bag).slots,
	}
	screen = screen_from(Fixture.full_bag)
	with_skills = { ..screen, lines: screen.lines.concat([skills_window, bone_cage_row]) }
	judge_shown(memory, with_skills, { ..usual_press, profile: bone_cage_profile })
}

## What's remembered once this item, in the bag's second square, has been checked too.
after_reading : Str -> Memory
after_reading = |text| {
	bag = screen_from(Fixture.full_bag).bag
	edges = bag.edges.map_with_index(
		|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color,
	)
	looked = {
		seen: { ..bag, edges },
		covered: { areas: [], panel_side: Ok(5120) },
		moment: { gold: Ok(523), trip: Err(Untold) },
		read: Ok(Fixture.item(text)),
	}
	{ ..after_belt, bag: Bag.sync(after_belt.bag, looked).remembered }
}

# From memory, a gem is counted as one that may change once the skills are likely out of date.
expect {
	gem = "Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 2)"
	row_after = |seen_at| {
		skill_levels = [{ name: "BONE CAGE", level: 1, is_raised: False, seen_at }]
		memory = at_twelve({ ..after_reading(gem), skill_levels })
		press = { ..usual_press, profile: bone_cage_profile }
		judge_shown(memory, Sight.unreadable, press).card.rows.join().map(|line| line.text)
	}
	[at_level(12), at_level(10)].map(row_after).map(|row| row.take_first(1)) == [
		["1 to use"],
		["1 to use, may change"],
	]
}

# The step says what to do with the gem, so it isn't counted too.
expect gem_beside_skills.card.rows == []

# With the skills window open and nothing pointed at, the uncut gem in the bag and the row of the
# skill it levels are outlined.
expect texts(gem_beside_skills).contains("The outlined Uncut Skill Gem (level 2): ${level_cage}")

orb_area : Overlay.ScreenArea
orb_area = { left: 3230, top: 1956, right: 3390, bottom: 2116 }

expect {
	is_outlined = |area| gem_beside_skills.card.outlines.any(|outline| outline.area == area)
	[orb_area, { left: 558, top: 1841, right: 981, bottom: 1880 }].all(is_outlined)
}

after_orb : Memory
after_orb = {
	..after_stack("Orb of Transmutation\n--------\nStack Size: 1/40"),
	orbs: { ..after_belt.orbs, transmutation: 1 },
}

## What's remembered once a stack in the bag has been checked too.
after_stack : Str -> Memory
after_stack = |text| after_reading("Item Class: Stackable Currency\nRarity: Currency\n${text}")

# The orb to use is outlined instead, once its stack has been read in the bag.
expect texts(look(after_orb, Fixture.linen_belt)).contains("Use a Transmutation. You last had 1.")
expect bag_outlines(judge_shown(after_orb, tooltip_beside_bag, usual_press)) == [
	outlined_now(orb_area, 0x78b4ff),
]

look_at_belt : Memory, { bag : Squares.Seen, stash : List(Squares.Picture) } -> Judge.Judged
look_at_belt = |memory, { bag, stash }|
	judge_shown(memory, { ..screen_from(Fixture.linen_belt), bag, stash }, usual_press)

tooltip_over_orb : Squares.Seen
tooltip_over_orb = screen_from(Fixture.linen_belt).bag

expect bag_outlines(look_at_belt(after_orb, { bag: tooltip_over_orb, stash: [] })) == [
	outlined_loosely(belt_area, 0xcd5aff),
]

# With nothing pointed at, the belt to use it on is outlined too.
expect {
	judged = look_at_bag(after_orb, { worn: [Fixture.worn_linen_belt] })
	texts(judged).contains("Use the outlined Transmutation on your belt, then look at it again.")
}
expect {
	judged = look_at_bag(after_orb, { worn: [Fixture.worn_linen_belt] })
	blue = judged.card.outlines
		.keep_if(|outline| outline.color == 0x78b4ff)
		.map(|outline| outline.area)
	blue == [{ left: 3856, top: 1323, right: 4180, bottom: 1507 }, orb_area]
}
expect {
	judged = look_at_bag({ ..after_orb, bag: Bag.nothing }, { worn: [Fixture.worn_linen_belt] })
	texts(judged).contains(
		"Use a Transmutation on your belt, then look at it again. You last had 1.",
	)
}
expect {
	judged = look_at_bag({ ..after_orb, bag: Bag.nothing }, { worn: [Fixture.worn_linen_belt] })
	judged.card.outlines == [
		outlined_now({ left: 3856, top: 1323, right: 4180, bottom: 1507 }, 0x78b4ff),
	]
}

## What's remembered once an Orb of Alchemy in the bag has been checked.
after_alchemy : Memory
after_alchemy = { ..after_stack("Orb of Alchemy\n--------\nStack Size: 1/20"), level: Ok(8) }

white_wand : Str
white_wand =
	\\Item Class: Wands
	\\Rarity: Normal
	\\White Wand
	\\--------
	\\4% increased Mana Regeneration Rate (implicit)

# An Orb of Alchemy in the bag is for a white wand that's worn, whether or not either is in sight.
expect {
	judged = look_at_bag(after_alchemy, { worn: [white_wand] })
	outlines = judged.card.outlines.count_if(|outline| outline.color == 0x78b4ff)
	(texts(judged).last(), outlines) == (
		Ok("Use the outlined Orb of Alchemy on your wand, for four random stats."),
		2,
	)
}
expect {
	judged = ask_status(
		{ ..after_alchemy, worn: [Fixture.item(white_wand)] },
		Sight.unreadable,
	)
	texts(judged).contains(
		"Use the Orb of Alchemy from your bag on your wand, for four random stats.",
	)
}

# A white wand in the bag is outlined with it when one good stat would beat what's worn.
expect {
	blue_wand =
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand of Excitement
		\\--------
		\\12% increased Mana Regeneration Rate
	is_belt = |item| item.class == Belts
	with_wand = after_alchemy.bag.checked.map(
		|entry| if is_belt(entry.item) {
			{ ..entry, item: Fixture.item(white_wand) }
		} else {
			entry
		},
	)
	memory = { ..after_alchemy, bag: { ..after_alchemy.bag, checked: with_wand } }
	judged = look_at_bag(memory, { worn: [blue_wand] })
	blue = judged.card.outlines.keep_if(|outline| outline.color == 0x78b4ff)
	advice = "Use the outlined Orb of Alchemy on the White Wand in your bag, for four random stats."
	(texts(judged).get(2), blue.map(|outline| outline.area)) == (Ok(advice), [belt_area, orb_area])
}

# So is the wand for a rune that was read in the bag.
expect {
	after_rune = after_stack(
		\\Lesser Rune
		\\--------
		\\Wand or Staff: 12% more Spell Damage
		\\Armour: +10% to Fire Resistance
	)
	wand =
		\\Item Class: Wands
		\\Rarity: Rare
		\\Foe Song
		\\Bone Wand
		\\--------
		\\Sockets: S
		\\--------
		\\15% increased Mana Regeneration Rate
		\\20% increased Mana Recovery from Flasks
	advice = |worn| {
		judged = look_at_bag(after_rune, { worn: [worn] })
		{
			text: texts(judged).last(),
			outlines: judged.card.outlines.count_if(|outline| outline.color == 0x78b4ff),
		}
	}
	rune = "12% more Spell Damage. You can't take it back out."
	unsure = "If the socket in your wand is empty, put the outlined Lesser Rune in it: ${rune}"
	sure = "Put the outlined Lesser Rune in your wand: ${rune}"
	[wand, "${wand}\n--------\nItem Level: 5"].map(advice) == [
		{ text: Ok(unsure), outlines: 2 },
		{ text: Ok(sure), outlines: 2 },
	]
}

# When that's left to you and the game hides sockets, the card says once how to show them.
expect {
	after_rune = after_stack(
		\\Lesser Rune
		\\--------
		\\Wand or Staff: 12% more Spell Damage
		\\Armour: +10% to Fire Resistance
	)
	wand =
		\\Item Class: Wands
		\\Rarity: Rare
		\\Foe Song
		\\Bone Wand
		\\--------
		\\Sockets: S
		\\--------
		\\15% increased Mana Regeneration Rate
		\\20% increased Mana Recovery from Flasks
	look_with = |memory, { shown, worn }|
		look_at_bag(
			{ ..memory, options: Options.from_lines(["always_show_sockets=${shown}"]) },
			{ worn: [worn] },
		)
	suggests = |memory, seen|
		texts(look_with(memory, seen)).any(|text| text.contains("Always Show Sockets"))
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
	press = { ..usual_press, profile: { ..Fixture.wand_and_belt_profile, play: test_play } }
	emptied = { ..screen, bag: empty_bag }
	shown = |memory| texts(judge_shown({ ..memory, pictures: screen.slots }, emptied, press))
	at = |level| shown({ ..new_memory, level })
	[at(Err(UnknownLevel)), at(Ok(12)), at(Ok(100)).drop_last(1)] == [
		[
			"Nothing to do right now",
			"I'll know your level once you level up, 60 of 60 bag squares free",
			"Resistances: fire 6%, cold ?, lightning 0%, chaos 0%. Lowest: lightning."
				.concat(" For each ?, scroll the stats down to Resistances and look again."),
		],
		[
			"Nothing to do right now",
			"Level 12, 60 of 60 bag squares free",
			"Packs: Contagion",
			"Resistances: fire 6%, cold ?, lightning 0%, chaos 0%. Lowest: lightning."
				.concat(" For each ?, scroll the stats down to Resistances and look again."),
		],
		[
			"Nothing to do right now",
			"Level 100, 60 of 60 bag squares free",
			"Packs: Contagion",
		],
	]
}

orbs_in_stash : List(Squares.Picture)
orbs_in_stash = Stash.slots.map(|{ owned, .. }| owned)

# It can be in the stash instead.
expect bag_outlines(look_at_belt(after_orb, { bag: tooltip_over_orb, stash: orbs_in_stash })) == []
expect {
	judged = look_at_belt(after_orb, { bag: tooltip_over_orb, stash: orbs_in_stash })
	outlines = judged.card.outlines
	outlines.contains(outlined_now({ left: 782, top: 578, right: 938, bottom: 734 }, 0x78b4ff))
}

# No orb is suggested without one.
expect bag_outlines(look_at_belt(after_belt, { bag: tooltip_over_orb, stash: orbs_in_stash })) == [
	outlined_loosely(belt_area, 0xcd5aff),
]

## Looks at a tab of the stash with the full bag beside it, and a belt on that an orb can be used
## on.
look_in_stash : Memory, List(Squares.Picture) -> Judge.Judged
look_in_stash = |memory, stash| {
	screen = screen_from(Fixture.full_bag)
	lines = screen.lines.append({
		text: "Enter keywords here...",
		left: 1388,
		top: 2862,
		right: 1947,
		bottom: 2921,
		color: 0x827663,
	})
	worn = [Fixture.item(Fixture.worn_linen_belt)]
	judge_shown({ ..memory, worn, pictures: screen.slots }, { ..screen, lines, stash }, usual_press)
}

# Looking at the tab is enough, without pointing at the orbs in it.
expect texts(look_in_stash(after_wand, Fixture.stash_tabs.currency)) == [
	"I've counted your orbs",
	"11 Transmutation, 12 Augmentation",
	"Use the outlined Transmutation on your belt, then look at it again.",
]

# An Orb of Alchemy in the tab is outlined with the white weapon to use it on.
expect {
	wand = Fixture.item("Item Class: Wands\nRarity: Normal\nWhite Wand")
	screen = screen_from(Fixture.full_bag)
	dressed = { ..after_wand, level: Ok(8), worn: [wand], pictures: screen.slots }
	judged = judge_shown(dressed, { ..screen, stash: orbs_in_stash }, usual_press)
	(texts(judged).get(2), judged.card.outlines.map(|{ area, .. }| area)) == (
		Ok("Use the outlined Orb of Alchemy on your wand, for four random stats."),
		[
			{ left: 3285, top: 524, right: 3608, bottom: 1138 },
			{ left: 1382, top: 578, right: 1538, bottom: 734 },
		],
	)
}

# The same counts are news again at another level, because they were getting old.
expect {
	counted = look_in_stash(after_wand, Fixture.stash_tabs.currency).memory
	again = |memory| texts(look_in_stash(memory, Fixture.stash_tabs.currency)).first()
	[again(counted), again(at_twelve(counted))] == [
		Ok("Nothing new in this tab"),
		Ok("I've counted your orbs"),
	]
}

expect texts(look_in_stash(after_wand, Fixture.stash_tabs.runes)).take_first(2) == [
	"I've seen your runes",
	"Lesser Desert, Lesser Storm, Lesser Robust and Lesser Resolve",
]

# A rune that was never pointed at is suggested, and outlined while its tab is open.
expect {
	wand =
		\\Item Class: Wands
		\\Rarity: Rare
		\\Foe Song
		\\Bone Wand
		\\--------
		\\Sockets: S
		\\--------
		\\15% increased Mana Regeneration Rate
		\\20% increased Mana Recovery from Flasks
		\\--------
		\\Item Level: 5
	profile = {
		..Fixture.wand_and_belt_profile,
		weights: Fixture.wand_and_belt_profile.weights.append({
			stat: "Gain #% of Damage as Extra Fire Damage",
			weight: 1,
		}),
	}
	{ memory, .. } = look_in_stash(after_wand, Fixture.stash_tabs.runes)
	screen = screen_from(Fixture.full_bag)
	rune_area = Stash.find(Fixture.stash_tabs.runes, "Lesser Desert Rune")
	advice = |stash| {
		judged = judge_shown(
			{ ..memory, worn: [Fixture.item(wand)] },
			{ ..screen, stash },
			{ ..usual_press, profile },
		)
		{
			text: texts(judged).last(),
			is_outlined: judged.card.outlines.any(|{ area, .. }| Ok(area) == rune_area),
		}
	}
	in_wand = "in your wand: Gain 12% of Damage as Extra Fire Damage. You can't take it back out."
	[Fixture.stash_tabs.runes, []].map(advice) == [
		{ text: Ok("Put the outlined Lesser Desert Rune ${in_wand}"), is_outlined: True },
		{ text: Ok("Put a Lesser Desert Rune from your stash ${in_wand}"), is_outlined: False },
	]
}

## A look at a tab with nothing known in it.
other_tab : Judge.Judged
other_tab = look_in_stash(after_both_tabs, Stash.slots.map(|_| List.repeat(0x101010, 20)))

## What's remembered once both the currency and the rune tab were looked at.
after_both_tabs : Memory
after_both_tabs = {
	counted = look_in_stash(after_wand, Fixture.stash_tabs.currency).memory
	look_in_stash(counted, Fixture.stash_tabs.runes).memory
}

# Any other tab changes nothing that's remembered.
expect other_tab.memory == after_both_tabs
expect texts(other_tab).take_first(2) == [
	"Nothing new in this tab",
	"Point at an item in it, or in your bag, to check it.",
]

## The currency tab once every orb in it is used up.
no_orbs_left : List(Squares.Picture)
no_orbs_left = Stash.slots.map2(
	Fixture.stash_tabs.currency,
	|{ dimmed, .. }, picture| dimmed.concat(picture.sublist({ start: 12, len: 8 })),
)

# With everything in the tab used up, there's nothing to point at.
expect look_in_stash(after_wand, no_orbs_left).memory.in_stash.is_counted

asks_for_orbs : Judge.Judged -> Bool
asks_for_orbs = |judged| texts(judged).any(|text| text.starts_with("Point at your orbs"))

expect asks_for_orbs(look(after_wand, Fixture.full_bag))
expect {
	after_none = look_in_stash(after_wand, no_orbs_left).memory
	!asks_for_orbs(look({ ..after_none, worn: after_wand.worn }, Fixture.full_bag))
}

# It's judged afresh, against the belt that's worn now.
expect bag_outlines(look(wear(after_belt, Fixture.copied_belt).memory, Fixture.full_bag)) == [
	outlined(belt_area, 0x808080),
]

## A look at the belt that was checked below its level, once the one that was worn is in its place.
swapped_belts : Judge.Judged
swapped_belts = {
	dressed = { ..high_belt, worn: [Fixture.item(Fixture.worn_linen_belt)] }
	look(dressed, Fixture.linen_belt)
}

# The belt that was checked here is gone, and the one that was worn has its place, so they swapped.
expect swapped_belts.memory.worn.map(|item| item.name) == ["Good Belt"]
expect texts(swapped_belts).first() == Ok("Sell")

## A look at the belt that needs Strength, once an orb was read in the bag.
needing_look : Judge.Judged
needing_look = look(after_orb, needing_belt)

## The belt, needing more Strength than the character has.
needing_belt : Str
needing_belt = Fixture.linen_belt.replace_first("HAS 1 CHARM SLOT", "REQUIRES: 9 (UNMET) STRENGTH")

needs_strength : Str
needs_strength =
	"It's better, but needs 9 Strength. Picking Strength on one more Attribute passive is enough."

# A belt that's better is kept until there's enough of what it needs, and no orb is spent on it. It
# isn't worth keeping when it's no better.
expect texts(needing_look) == [
	"Stash",
	"Linen Belt",
	needs_strength,
	"31% increased Mana Recovery from Flasks",
	"Score 3.1, yours 0",
	belt_reminder,
]
expect bag_outlines(needing_look) == [outlined_loosely(belt_area, 0xff3344)]

# One that's read without its own name this time hasn't been put on either. The card says that the
# name is missing.
expect {
	screen = screen_from(needing_belt)
	lines = screen.lines.map(
		|line| if (line.text == "LINEN BELT") { ..line, color: 0xf3de53 } else line,
	)
	named = Fixture.worn_linen_belt.replace_first("Normal\nLinen", "Rare\nGood Belt\nLinen")
	checked = after_orb.bag.checked.map(
		|entry|
			if entry.item.name == "Linen Belt" {
				{ ..entry, item: Fixture.item(named) }
			} else {
				entry
			},
	)
	after_yellow = { ..after_orb, bag: { ..after_orb.bag, checked } }
	shown = texts(judge_shown(after_yellow, { ..screen, lines }, usual_press))
	(shown.first(), shown.contains(unread_name)) == (Ok("Stash"), True)
}
expect !texts(needing_look).contains(unread_name)

unread_name : Str
unread_name = "I couldn't read its own name, so I went by the rest of it."

expect said(look_at_bag(needing_look.memory, { worn: [] })).contains("1 to stash")
expect {
	in_bag = look_at_bag(needing_look.memory, { worn: [] })
	!texts(in_bag).any(|text| text.starts_with("Wear"))
}

## A look at a charm with this button under it, with these resistances known.
look_at_charm : Resistances.Remembered, { price : List(Str), button : Str } -> Judge.Judged
look_at_charm = |resistances, { price, button }| {
	texts_shown = ["SAPPHIRE CHARM", "CHARM", "LASTS 4 SECONDS", "+25% TO COLD RESISTANCE"]
	charm_lines = texts_shown.concat(price).append(button).map_with_index(
		|text, row| {
			top = 686 + row.to_u32_wrap() * 66
			{ text, left: 842, top, right: 1336, bottom: top + 40, color: 0xcbcbcb }
		},
	)
	shown = { ..Sight.unreadable, lines: charm_lines }
	wanting = { ..Fixture.profile, weights: [{ stat: "+#% to Cold Resistance", weight: 1 }] }
	memory = { ..after_wand, resistances }
	judge_shown(memory, shown, { ..usual_press, profile: wanting })
}

# A charm from a reward goes by the lowest resistance, and by none that can have changed. Any other
# one isn't compared with anything, so it has no score.
expect {
	known = [
		{ damage: Fire, percent: 18 },
		{ damage: Cold, percent: 16 },
		{ damage: Lightning, percent: 38 },
	]
	read = Read({ known, at: after_wand.now() })
	reward = { price: [], button: "X Take Item" }
	charm_use = "It goes in a charm slot on your belt, and is used by itself."
	cold_stat = "+25% to Cold Resistance"
	[
		look_at_charm(read, reward),
		look_at_charm(GearChanged(Belts), reward),
		look_at_charm(read, { price: [], button: "X Equip" }),
		look_at_charm(read, { price: ["66"], button: "Y Buy Item" }),
	].map(texts) == [
		["Pick this", "Sapphire Charm", "Cold is your lowest resistance.", charm_use],
		[
			"Look again",
			"Sapphire Charm",
			"Your belt may have changed since I read your resistances."
				.concat(" Look again with the character screen open,")
				.concat(" so I can say which charm to take."),
		],
		["Keep", "Sapphire Charm", charm_use, cold_stat],
		["Your call", "Sapphire Charm", charm_use, cold_stat],
	]
}

# A rune from a reward is compared with the others. One that's already there isn't.
expect {
	at_button = |button| {
		rune =
			\\1282|778|1801|825|171|159|130|LESSER IRON RUNE
			\\1642|890|1736|944|221|219|208|1/10
			\\1347|891|1619|931|164|164|164|STACK SIZE:
			\\1477|957|1604|997|166|166|165|RUNE
			\\888|1048|2193|1094|163|163|242|MARTIAL WEAPON: 14% INCREASED PHYSICAL DAMAGE
			\\956|1114|2121|1160|162|162|241|WAND OR STAFF: 25% INCREASED SPELL DAMAGE
			\\832|1272|2260|1313|162|162|162|PLACE INTO AN EMPTY AUGMENT SOCKET A WEAPON OR
			\\1393|1580|1726|1626|67|115|224|${button}
		weights = [
			{ stat: "#% more Spell Damage", weight: 1 },
			{ stat: "#% increased Spell Damage", weight: 1 },
			{ stat: "#% increased Mana Regeneration Rate", weight: 1 },
		]
		profile = { ..Fixture.wand_and_belt_profile, weights }
		memory = { ..after_wand, worn: [Fixture.item(plain_wand)] }
		shown = { ..Sight.unreadable, lines: Fixture.lines(rune) }
		texts(judge_shown(memory, shown, { ..usual_press, profile })).first()
	}
	["X Take Item", "A Pick Up"].map(at_button) == [Ok("Pick this"), Ok("Keep")]
}

## The button that buys something, with the price.
sale_lines : List(Tooltip.Line)
sale_lines = ["2,000", "Y Buy Item"].map_with_index(
	|text, index| {
		text,
		left: 100,
		top: 600 + index.to_u32_wrap() * 100,
		right: 600,
		bottom: 640 + index.to_u32_wrap() * 100,
		color: 0xa3a3a3,
	},
)

expect {
	screen = screen_from(needing_belt)
	with_sale = { ..screen, lines: screen.lines.concat(sale_lines) }
	for_sale = judge_shown(after_orb, with_sale, usual_press)
	texts(for_sale).take_first(3) == ["Don't buy yet", "Linen Belt", needs_strength]
}
expect texts(look(wear(after_wand, Fixture.copied_belt).memory, needing_belt)).first() == Ok("Sell")

## What the card first says about the belt, once the other one is worn, with these slots on screen.
first_text_with : List(Gear.SlotPicture) -> Try(Str, [ListWasEmpty])
first_text_with = |slots| {
	dressed = { ..after_wand, worn: [Fixture.item(Fixture.worn_linen_belt)], pictures: slots }
	screen = screen_from(Fixture.linen_belt)
	texts(judge_shown(dressed, { ..screen, slots }, usual_press)).first()
}

# Without a sign of what replaced it, it can't be judged.
expect first_text_with([]) == Ok("You last had this on")
expect first_text_with(screen_from(Fixture.full_bag).slots) == Ok("Sell")

# What took its place can look the same, so one in the bag with stats of its own isn't worn anymore.
expect {
	screen = screen_from(Fixture.linen_belt)
	{ slots, .. } = screen_from(Fixture.full_bag)
	lines = screen.lines.map(
		|line| if line.text == "LINEN BELT" {
			{ ..line, text: "HALE LINEN BELT", color: 0x7895f3 }
		} else line,
	)
	belt = Fixture.worn_linen_belt.replace_first("Rarity: Normal\n", "Rarity: Magic\nHale ")
	dressed = { ..after_wand, worn: [Fixture.item(belt)], pictures: slots }
	texts(judge_shown(dressed, { ..screen, lines, slots }, usual_press)).first()
		== Ok("You last had this on")
}

# The belt that was taken off can be in its place once it's worn.
expect bag_outlines(look(wear(after_belt, Fixture.worn_linen_belt).memory, Fixture.full_bag)) == []

## The full bag in a window, with the belt in it checked and another one worn.
look_in_window : { title : Str, worn : List(Str) } -> Judge.Judged
look_in_window = |{ title, worn }|
	look_with(
		{
			..after_belt,
			worn: worn.map(Fixture.item),
			pictures: screen_from(Fixture.full_bag).slots,
		},
		Fixture.full_bag,
		{ line: title },
	)

## What's read when a line of text is on screen, besides what's in the fixture.
look_with : Memory, Str, { line : Str } -> Judge.Judged
look_with = |memory, text, { line }| {
	screen = screen_from(text)
	lines = screen.lines.append({
		text: line,
		left: 100,
		top: 1500,
		right: 400,
		bottom: 1540,
		color: 0xffffff,
	})
	judge_shown(memory, { ..screen, lines }, usual_press)
}

unchecked_warning : Str
unchecked_warning =
	"Some items aren't checked. Point at them first, because one could be an upgrade."

# A window's card and outlines are only about what it's for, or name what's for another one.
expect texts(look_in_window({ title: "BUY OR SELL", worn: [Fixture.copied_belt] })) == [
	"Sell the outlined item",
	unchecked_warning,
]
expect look_in_window({ title: "BUY OR SELL", worn: [Fixture.copied_belt] }).card.outlines == [
	outlined(belt_area, 0x808080),
]
expect texts(look_in_window({ title: "YOUR OFFER", worn: [Fixture.copied_belt] })) == [
	"Nothing to disenchant yet",
	"You have 1 to sell.",
	unchecked_warning,
]
expect look_in_window({ title: "YOUR OFFER", worn: [Fixture.copied_belt] }).card.outlines == []

## The full bag after a belt that looks like the one in it was read, for a build that has no use for
## belts.
look_at_unused_belt :
	Squares.Picture, { lines : List(Str), subject : Judge.Subject } -> Judge.Judged
look_at_unused_belt = |squares, { lines, subject }| {
	screen = screen_from(Fixture.full_bag)
	known = { ..after_belt, worn: [], bag: Bag.nothing, pictures: screen.slots }
	before = Memory.from_saved(known.to_saved())
	judge_shown(
		before,
		with_text({ ..screen, bag: { ..screen.bag, squares } }, lines),
		{ subject, profile: unused_belt_profile, trip: Ok("next"), look: Look.defaults },
	)
}

with_text : Sight.Screen, List(Str) -> Sight.Screen
with_text = |screen, added| {
	line_of = |text| { text, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff }
	{ ..screen, lines: screen.lines.concat(added.map(line_of)) }
}

unused_belt_profile : Verdict.Profile
unused_belt_profile = {
	..Fixture.wand_and_belt_profile,
	slots: [{ class: Wands, needs_energy_shield: False }],
}

only_belt : Squares.Picture
only_belt = {
	is_belt = |index| index % 96 < 16 and index // 96 >= 24 and index // 96 < 32
	full_squares.map_with_index(|color, index| if (is_belt(index)) color else 0x050505)
}

full_squares : Squares.Picture
full_squares = screen_from(Fixture.full_bag).bag.squares

# It doesn't have to be checked again to know that it isn't for the build, but what's beside it
# does.
expect {
	is_outlined_grey = |subject| {
		judged = look_at_unused_belt(only_belt, { lines: [], subject })
		is_said = texts(judged) == [
			"What to do next",
			"The one with grey corners isn't for this build. Point at it before you sell it.",
		]
		is_said and judged.card.rows == []
			and bag_outlines(judged) == [outlined_unchecked(belt_area, 0x808080)]
	}
	[InFocus, Status].all(is_outlined_grey)
}
expect {
	judged = look_at_unused_belt(full_squares, { lines: [], subject: InFocus })
	texts(judged).get(1) == Ok(unchecked_reminder)
}
expect {
	judged = look_at_unused_belt(full_squares, { lines: [], subject: InFocus })
	bag_outlines(judged) == [outlined_unchecked(belt_area, 0x808080)]
}

# A window's outlines are for what surely goes there.
expect ["BUY OR SELL", "YOUR OFFER"]
	.map(|title| look_at_unused_belt(only_belt, { lines: [title], subject: InFocus }))
	.map(|judged| (texts(judged), bag_outlines(judged))) == [
	(
		[
			"Nothing to sell yet",
			"1 unchecked item isn't for this build. Point at it to see if it goes here.",
		],
		[],
	),
	(
		[
			"Nothing to disenchant yet",
			"1 unchecked item isn't for this build. Point at it to see if it goes here.",
		],
		[],
	),
]

## The outlines in the bag, with these lines on screen, while the belt is pointed at and another
## that looks the same is in the bag's last column.
outlines_with_twin : List(Str) -> List(Overlay.Outline)
outlines_with_twin = |lines| {
	screen = screen_from(Fixture.linen_belt)
	squares = with_twin(screen.bag.squares)
	shown = with_text({ ..screen, bag: { ..screen.bag, squares } }, lines)
	bag_outlines(judge_shown(after_wand, shown, { ..usual_press, profile: unused_belt_profile }))
}

## The belt that's in the bag is in its last column too.
with_twin : Squares.Picture -> Squares.Picture
with_twin = |squares| {
	color_at = |across, down| squares.get(down * 96 + across) ?? 0
	is_twin = |index| index % 96 >= 80 and index // 96 >= 32
	squares.map_with_index(
		|color, index| if (is_twin(index)) color_at(index % 96 - 80, index // 96 - 8) else color,
	)
}

# While one of two belts that look the same is pointed at, only the other isn't checked.
expect {
	other_area = Squares.frame({ column: 10, row: 4, columns: 2, rows: 1 }, 5120)
	outlines_with_twin([]) == [
		outlined(belt_area, 0x808080),
		outlined_unchecked(other_area, 0x808080),
	]
}
expect outlines_with_twin(["YOUR OFFER"]) == [outlined(belt_area, 0x808080)]

# On the next trip, a belt that was checked may be another, so it's outlined as one that may change,
# though the card doesn't ask to point at it. In a window it's for, it's counted too.
expect {
	screen = screen_from(Fixture.full_bag)
	before = {
		..after_belt,
		worn: [],
		pictures: screen.slots,
		bag: { ..after_belt.bag, trip: Ok("first") },
	}
	judged = |lines| {
		bag = { ..screen.bag, squares: only_belt }
		press = { ..usual_press, profile: unused_belt_profile, trip: Ok("next") }
		judge_shown(before, with_text({ ..screen, bag }, lines), press)
	}
	cards = [[], ["BUY OR SELL"], ["YOUR OFFER"]].map(judged)
	cards.map(|shown| (texts(shown), bag_outlines(shown))) == [
		(["What to do next"], [outlined_loosely(belt_area, 0x808080)]),
		(["Sell the outlined item"], [outlined_loosely(belt_area, 0x808080)]),
		(["Nothing left to disenchant", "You have 1 to sell."], []),
	]
}

# The cursor can be on a quest item without it being what the card is about.
expect {
	screen = screen_from(Fixture.full_bag)
	tooltip = [
		{ text: "OLD KEY", left: 2786, top: 1568, right: 3677, bottom: 1622, color: 0x46e734 },
		{ text: "QUEST ITEM", left: 3089, top: 1687, right: 3370, bottom: 1738, color: 0xa3a3a3 },
	]
	first_text = |lines| {
		shown = { ..screen, lines: screen.lines.concat(lines) }
		texts(judge_shown(after_belt, shown, usual_press)).first()
	}
	window = {
		text: "BUY OR SELL",
		left: 100,
		top: 1500,
		right: 400,
		bottom: 1540,
		color: 0xffffff,
	}
	[first_text(tooltip), first_text(tooltip.append(window))] == [
		first_text([]),
		first_text([window]),
	]
}

# The belt is better than nothing, so it isn't for selling.
expect texts(look_in_window({ title: "BUY OR SELL", worn: [] })) == [
	"Nothing to sell yet",
	unchecked_warning,
]

## The full bag in a seller's window, once another belt is worn that the one on screen doesn't
## look like.
changed_belt : Judge.Judged
changed_belt = {
	slots = screen_from(Fixture.full_bag).slots
	pictures = slots.map(|entry| if (entry.slot == Belt) whitened(entry) else entry)
	memory = { ..wear(after_belt, Fixture.copied_belt).memory, pictures }
	look_with(memory, Fixture.full_bag, { line: "BUY OR SELL" })
}

## A slot picture that isn't what it was.
whitened : Gear.SlotPicture -> Gear.SlotPicture
whitened = |entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }

# It could be better than what's worn by now, so that has to be pointed at first.
expect texts(changed_belt) == [
	"Nothing to sell yet",
	unchecked_warning,
	belt_reminder,
]
expect bag_outlines(changed_belt) == []

## The full bag with this line on screen, once an orb was read and another belt is worn.
about_belt : Str -> Judge.Judged
about_belt = |title| {
	pictures = screen_from(Fixture.full_bag).slots
	memory = { ..after_orb, worn: [Fixture.item(Fixture.copied_belt)], pictures }
	look_with(memory, Fixture.full_bag, { line: title })
}

# With an orb to make it better than the one that's worn, the belt is kept for that, and outlined
# like the orb.
expect texts(about_belt("BUY OR SELL")) == ["Nothing to sell yet", unchecked_warning]
expect bag_outlines(about_belt("BUY OR SELL")) == []
expect {
	advice = "Use the outlined Transmutation on the outlined Linen Belt, then point there again."
	texts(about_belt("")).contains(advice)
}
expect bag_outlines(about_belt("")) == [
	outlined_now(belt_area, 0x78b4ff),
	outlined_now(orb_area, 0x78b4ff),
]
expect {
	dressed = { ..after_orb, worn: [Fixture.item(Fixture.copied_belt)] }
	texts(look(dressed, Fixture.linen_belt)).take_first(6) == [
		"Upgrade",
		"Linen Belt",
		"One more good stat would beat yours.",
		"31% increased Mana Recovery from Flasks",
		"Score 3.1, yours 4",
		"Use a Transmutation. You last had 1.",
	]
}

# An item that's for the window reads differently from one for another.
expect {
	belted = wear(after_wand, Fixture.copied_belt).memory
	first_text = |title| texts(look_with(belted, Fixture.linen_belt, { line: title })).first()
	["BUY OR SELL", "YOUR OFFER", ""].map(first_text) == [Ok("Sell here"), Ok("Sell"), Ok("Sell")]
}

## A look at the belt while it's for sale.
belt_for_sale : Judge.Judged
belt_for_sale = {
	screen = screen_from(Fixture.linen_belt)
	judge_shown(after_wand, { ..screen, lines: screen.lines.concat(sale_lines) }, usual_press)
}

# The belt is for sale here, though the cursor is still where it was.
expect texts(belt_for_sale).take_first(3) == [
	"Don't buy yet",
	"Linen Belt",
	"It's better, but you need 1477 more gold.",
]
expect belt_for_sale.memory.bag.checked == []
expect belt_for_sale.memory.worn == after_wand.worn

## A look at the belt for sale with gold enough, once an orb was read and another belt is worn.
cheap_belt : Judge.Judged
cheap_belt = {
	screen = screen_from(Fixture.linen_belt)
	with_gold = |line| if (line.text == "523") { ..line, text: "8,001" } else line
	lines = screen.lines.map(with_gold).concat(sale_lines)
	dressed = { ..after_orb, worn: [Fixture.item(Fixture.copied_belt)] }
	judge_shown(dressed, { ..screen, lines }, usual_press)
}

# With an orb for it, a cheap one is worth buying even if it's worse than the one that's worn. The
# orb isn't outlined, because it's only for later.
expect texts(cheap_belt).take_first(3) == [
	"Buy to upgrade",
	"Linen Belt",
	"One more good stat would beat yours.",
]
expect !cheap_belt.card.outlines.any(|outline| outline.style == FilledCorner)

after_bench : Memory
after_bench = look_with(after_belt, Fixture.full_bag, { line: "SALVAGE BENCH" }).memory

# It's only news the first time.
expect {
	is_news = |memory| {
		judged = look_with(memory, Fixture.full_bag, { line: "Salvage Bench" })
		texts(judged).contains("You can salvage, so I'll say when to.")
	}
	[after_belt, after_bench].map(is_news) == [True, False]
}

## The colours of the outlines in the bag once a plain belt with quality was checked in it.
superior_colors : Bool -> List(U32)
superior_colors = |can_salvage| {
	belt = Fixture.item("Item Class: Belts\nRarity: Normal\nSuperior Belt\n--------\nQuality: +5%")
	looked = {
		seen: screen_from(Fixture.linen_belt).bag,
		covered: { areas: [], panel_side: Ok(5120) },
		moment: { gold: Ok(523), trip: Err(Untold) },
		read: Ok(belt),
	}
	checked = Bag.sync(Bag.nothing, looked).remembered
	judged = look({ ..after_wand, bag: checked, can_salvage }, Fixture.full_bag)
	bag_outlines(judged).map(|outline| outline.color)
}

# A checked item's outline follows, as well as the card.
expect superior_colors(False) == [0xff3344]
expect superior_colors(True) == [0x46dc5f]
expect {
	bow = "Item Class: Bows\nRarity: Normal\nCrude Bow\n--------\nSockets: S"
	copying = { profile: Fixture.wand_and_belt_profile, puts_on: False, look: Look.defaults }
	advice = |memory| texts(judge_copied(memory, bow, copying)).first()
	[after_belt, after_bench].map(advice) == [Ok("Stash"), Ok("Salvage")]
}

expect texts(look(after_wand, Fixture.regal_orb)) == [
	"Use it",
	"Regal Orb on Apprentice's Bone Wand of Excitement",
	"Both stats are good, and it adds a third.",
]

## What the status says to do first.
next_step : Memory -> Try(Str, [OutOfBounds])
next_step = |memory| texts(ask_status(memory, Sight.unreadable)).get(1)

## A look at a screen for the status, whatever the cursor is on.
ask_status : Memory, Sight.Screen -> Judge.Judged
ask_status = |memory, screen| judge_shown(memory, screen, { ..usual_press, subject: Status })

## Remembered with a magic wand worn and an Augmentation to use on it.
with_blue_wand : Memory
with_blue_wand = {
	blue_wand =
		\\Item Class: Wands
		\\Rarity: Magic
		\\Bone Wand of Excitement
		\\--------
		\\Grants Skill: Level 2 Bone Blast
		\\12% increased Mana Regeneration Rate
	{ ..new_memory, worn: [Fixture.item(blue_wand)], orbs: { ..Verdict.no_orbs, augmentation: 1 } }
}

# After using an orb on the wand, a look at the crafting menu is enough for the next step to know.
expect {
	advice = "Use an Augmentation on your wand, then look at it again. You last had 1."
	next_step(with_blue_wand) == Ok(advice)
}

## The crafting menu, with the wand's slot shown.
framed_menu : Sight.Screen
framed_menu = {
	menu = screen_from(Fixture.regal_orb)
	{ ..menu, slots: [{ slot: Weapon, picture: List.repeat(0x2e5460, 8) }] }
}

expect {
	is_changed = |subject| {
		after = judge_shown(with_blue_wand, framed_menu, { ..usual_press, subject }).memory
		next_step(after) != next_step(with_blue_wand)
	}
	[InFocus, Status].all(is_changed)
}
expect !texts(ask_status(with_blue_wand, framed_menu)).any(|text| text.contains("Augmentation"))
expect {
	# With the stash open, the orb's tooltip isn't below the wand's, and the card is the same.
	orb_rows = ["REGAL ORB", "UPGRADES A MAGIC ITEM TO A RARE ITEM, ADDING 1", "MODIFIER"]
	beside = |line| if (orb_rows.contains(line.text)) { ..line, left: 600, right: 1200 } else line
	orb_beside = { ..framed_menu, lines: framed_menu.lines.map(beside) }
	texts(judge_shown(with_blue_wand, orb_beside, usual_press)) == [
		"Use it",
		"Regal Orb on Apprentice's Bone Wand of Excitement",
		"Both stats are good, and it adds a third.",
	]
}

expect texts(wear(new_memory, Fixture.copied_belt)).first() == Ok("Remembered as worn")
expect texts(wear(new_memory, "hello")) == ["That isn't an item", "Point at an item first."]

# Asking for the status remembers as much as looking does, and leaves picking a modifier alone.
expect {
	screens = [
		Fixture.linen_belt,
		Fixture.worn_wand,
		Fixture.full_bag,
		Fixture.regal_orb,
		Fixture.forgemark_material,
		Fixture.picking_modifier,
	]
	is_same = |text|
		ask_status(after_orb, screen_from(text)).memory == look(after_orb, text).memory
	screens.all(is_same)
}

## The status while the belt is pointed at, once the stack behind the tooltip was read.
status_over_belt : Judge.Judged
status_over_belt = {
	dressed = {
		..after_orb,
		worn: [Fixture.item(Fixture.copied_belt)],
		bag: after_stack("Orb of Transmutation\n--------\nStack Size: 1/40").bag,
	}
	ask_status({ ..dressed, orbs: Verdict.no_orbs }, screen_from(Fixture.linen_belt))
}

# Nothing is said about what the tooltip hides here. The belt under the cursor counts as checked,
# and the stack behind the tooltip is still there.
expect texts(status_over_belt).first() == Ok("What to do next")
expect said(status_over_belt).last() == Ok("1 to sell")
expect bag_outlines(status_over_belt) == [outlined(belt_area, 0x808080)]

# With the inventory closed, it goes by what was remembered, until that's from an earlier trip.
# Looking says the same when there's nothing else to look at.
expect {
	dressed = {
		..after_belt,
		worn: [Fixture.item(Fixture.copied_belt)],
		in_stash: counted_stash(new_memory.now()),
	}
	card_on = |trip, subject|
		judge_shown(dressed, Sight.unreadable, { ..usual_press, subject, trip })
	cards = [
		card_on(Err(Untold), Status),
		card_on(Err(Untold), InFocus),
		card_on(Ok("next"), Status),
	]
	cards.map(said) == [
		["What to do next, from memory", "1 to sell"],
		["What to do next, from memory", "1 to sell"],
		["Nothing to do that I know of", "Look again with just your inventory open to be sure."],
	]
}

## A stash whose orbs were all counted at some time.
counted_stash : Age.Moment -> Owned.InStash
counted_stash = |at| {
	..after_belt.in_stash,
	is_counted: True,
	counts: Verdict.every_orb.map(|orb| { orb, at }),
}

## Level 12, or an earlier one, on one day.
at_level : U64 -> Age.Moment
at_level = |level| { level: Ok(level), area_level: Ok(4), day: Ok("2026-12-15") }

at_twelve : Memory -> Memory
at_twelve = |memory| { ..memory, level: Ok(12), area_level: Ok(4), today: Ok("2026-12-15") }

# The cards say how old the count of an orb to use is, wherever they name one.
expect {
	counted = at_twelve({ ..with_blue_wand, in_stash: counted_stash(at_level(11)) })
	had = "You last had 1, at level 11."
	next_step(counted) == Ok("Use an Augmentation on your wand, then look at it again. ${had}")
}
expect {
	counted = at_twelve({
		..after_orb,
		in_stash: counted_stash(at_level(10)),
	})
	better_belt = { ..counted, worn: [Fixture.item(Fixture.copied_belt)] }
	screen = screen_from(Fixture.linen_belt)
	with_gold = |line| if (line.text == "523") { ..line, text: "8,001" } else line
	for_sale = { ..screen, lines: screen.lines.map(with_gold).concat(sale_lines) }
	tip = "Use a Transmutation. You last had 1, at level 10. Point at them again to be sure."
	[
		wear(counted, Fixture.worn_linen_belt),
		look(better_belt, Fixture.linen_belt),
		judge_shown(better_belt, for_sale, usual_press),
	].map(|judged| (texts(judged).first(), texts(judged).contains(tip))) == [
		(Ok("Remembered as worn"), True),
		(Ok("Upgrade"), True),
		(Ok("Buy to upgrade"), True),
	]
}

# From memory, the card says how old the gear is, unless the gear can't be seen on this screen.
expect {
	dressed = at_twelve({ ..with_blue_wand, gear_seen_at: Ok(at_level(10)) })
	advice = "I last saw your gear at level 10. Look again with just your inventory open."
	says_so = |width| texts(ask_status(dressed, { ..Sight.unreadable, width })).contains(advice)
	[says_so(Ok(5120)), says_so(Err(UnknownLayout))] == [True, False]
}

# With nothing to do, each orb there are some of says how old its count is.
expect {
	counts = [
		{ orb: Regal, at: at_level(8) },
		{ orb: Exalted, at: at_level(11) },
		{ orb: Transmutation, at: at_level(12) },
	]
	dressed = at_twelve({
		..new_memory,
		worn: [Fixture.item(Fixture.copied_belt)],
		pictures: screen_from(Fixture.full_bag).slots,
		orbs: { ..Verdict.no_orbs, exalted: 1, transmutation: 6 },
		in_stash: { ..after_belt.in_stash, is_counted: True, counts },
		seller_seen_at: Ok(12),
	})
	all_checked = { ..screen_from(Fixture.full_bag), bag: Squares.hidden }
	texts(ask_status(dressed, all_checked)).contains(
		"Orbs last counted: 6 Transmutation, 1 Exalted (at level 11)",
	)
}

# An uncut gem says how old what's known about the skills is: the one to level, or the window when
# the skill isn't in it or none is below the gem.
expect {
	row = |name, level, seen_at| { name, level, is_raised: False, seen_at }
	about_gem = |skill_levels| {
		gem = "Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 3)"
		skill = |name, from_level| { name, note: Err(NoNote), from_level, is_cut: True }
		profile = {
			..Fixture.wand_and_belt_profile,
			skills: [skill("Unearth", 1), skill("BoneCage", 6)],
		}
		press = { profile, puts_on: False, look: Look.defaults }
		memory = at_twelve({ ..new_memory, skill_levels })
		texts(judge_copied(memory, gem, press)).drop_first(2)
	}
	cage = |level, at| row("BONE CAGE", level, at_level(at))
	[
		about_gem([row("UNEARTH", 2, at_level(11)), cage(5, 12)]),
		about_gem([row("UNEARTH", 5, at_level(10))]),
		about_gem([row("UNEARTH", 5, at_level(10)), cage(5, 11)]),
		about_gem([row("UNEARTH", 2, at_level(12)), cage(5, 12)]),
	] == [
		["Level Unearth to 3. It's next in your build.", "I last saw your skills at level 11."],
		[
			"Cut Bone Cage from it. You don't have it yet.",
			"I last saw your skills at level 10. Look again with the skills window open.",
		],
		[
			"None of your build's skills is below level 3. Save it for later.",
			"I last saw your skills at level 11.",
		],
		["Level Unearth to 3. It's next in your build."],
	]
}

## The status with nothing on screen, once an orb was read for the belt that's worn.
orb_for_belt : Judge.Judged
orb_for_belt = {
	dressed = { ..after_orb, worn: [Fixture.item(Fixture.worn_linen_belt)] }
	ask_status(dressed, { ..Sight.unreadable, width: Ok(5120) })
}

expect {
	advice = "Use a Transmutation on your belt, then look at it again. You last had 1."
	texts(orb_for_belt).get(1) == Ok(advice)
}
expect orb_for_belt.card.outlines == []

## What's known at level 12, with the skills window and the room for supports last seen at some
## levels.
seen_at_levels : { skills : U64, room : U64 } -> Memory
seen_at_levels = |{ skills, room }| {
	row = |name| { name, level: 1, is_raised: False, seen_at: at_level(skills) }
	at_twelve({
		..new_memory,
		skill_levels: [row("BONE CAGE"), row("BONESTORM")],
		support_room: Ok({ room: no_intelligence_left, seen_at: at_level(room) }),
	})
}

## The card for these lines, by the build with supports.
supported_card : Memory, List(Tooltip.Line) -> List(Str)
supported_card = |memory, lines|
	texts(
		judge_shown(
			memory,
			{ ..Sight.unreadable, width: Ok(5120), lines },
			{ ..usual_press, profile: Fixture.supported_profile },
		),
	)

# A support's card goes by the room there was, and says how old that is. The skills were seen in the
# same window, so it's said once unless one of them is older.
expect {
	last_lines = |known| supported_card(seen_at_levels(known), uncut_support).drop_first(3)
	[
		last_lines({ skills: 12, room: 12 }),
		last_lines({ skills: 11, room: 11 }),
		last_lines({ skills: 12, room: 11 }),
		last_lines({ skills: 11, room: 10 }),
	] == [
		[],
		["I last saw your skills at level 11."],
		["I last saw your room for supports at level 11."],
		[
			"I last saw your skills at level 11.",
			"I last saw your room for supports at level 10."
				.concat(" Look again with the skills window open."),
		],
	]
}

# After a restart, the saved room is as good as before.
expect {
	known = seen_at_levels({ skills: 12, room: 12 })
	supported_card(at_twelve(Memory.from_saved(known.to_saved())), uncut_support)
		== supported_card(known, uncut_support)
}

# A card that doesn't go by the room says nothing about it.
expect {
	about_age = |reason| {
		memory = seen_at_levels({ skills: 12, room: 11 })
		with_age = with_ages(Cards.nothing, { reason, memory })
		card = Cards.finished(with_age, Look.defaults)
		texts({ memory, card }).contains("I last saw your room for supports at level 11.")
	}
	short = { support: "Heft", skill: "BoneCage", attribute: Strength, missing: 5 }
	make = |takes, first_short|
		MakeSupport({ support: "Heft", skill: "BoneCage", takes, first_short, options: [] })
	put_in = |takes| PutSupport({ skill: "BoneCage", next: Err(NoneNext), takes })
	[
		make(Err(KnownToFit), Err(NoneShort)),
		make(Err(Unsaid), Ok(short)),
		put_in(Err(KnownToFit)),
		NoSupportToMake(TooWeak(short)),
		NoPlaceForSupport(Weak(short)),
		make(Ok(Strength), Err(NoneShort)),
		put_in(Ok(Strength)),
		NoSupportToMake(NothingWanted),
		NoPlaceForSupport(Replaced),
		CutSkill("BoneCage"),
	].map(about_age) == [True, True, True, True, True, False, False, False, False, False]
}

# Where a support is picked, the card says how old the room is that it goes by.
expect {
	picking = |name, room| {
		memory = { ..seen_at_levels({ skills: 12, room: 11 }), support_room: room }
		pointing = Fixture.picking_support.replace_each("193|BURGEON I", "193|${name}")
		supported_card(memory, Fixture.lines(pointing)).last()
	}
	room_of = |room| Ok({ room, seen_at: at_level(11) })
	age = Ok("I last saw your room for supports at level 11.")
	no_room = no_intelligence_left.append({ attribute: Dexterity, used: 0, holds: 0 })
	no_strength = [{ attribute: Strength, used: 0, holds: 0 }]
	[
		picking("BRUTALITY I", room_of(no_room)),
		picking("BURGEON I", room_of([{ attribute: Intelligence, used: 3, holds: 3 }])),
		picking("BRUTALITY I", room_of(no_strength)),
		picking("CHAIN I", Err(NotKnown)),
		picking("CHAIN I", room_of([{ attribute: Dexterity, used: 0, holds: 1 }])),
	] == [
		age,
		age,
		age,
		Ok("It comes first in Bonestorm."),
		Ok("It comes first in Bonestorm."),
	]
}

## What to do next at level 12, once a gem of level 4 was pointed at in the stash at some level and
## the skills window was seen at another, with Bone Cage at some level.
stash_gem_step : { seen : U64, window : U64, cage : U64 } -> List(Str)
stash_gem_step = |{ seen, window, cage }| {
	in_tab = {
		..Sight.unreadable,
		width: Ok(5120),
		lines: Fixture.lines(Fixture.pointed_in_gem_tab),
	}
	press = { ..usual_press, profile: bone_cage_profile }
	{ memory, .. } = judge_shown({ ..at_twelve(new_memory), level: Ok(seen) }, in_tab, press)
	row = { name: "BONE CAGE", level: cage, is_raised: False, seen_at: at_level(window) }
	known = at_twelve({ ..memory, skill_levels: [row] })
	texts(judge_shown(known, Sight.unreadable, { ..press, subject: Status }))
}

# What to do next names a gem seen in the stash, with its age, until the skill it's for is at its
# level.
expect {
	fetch = |seen, ending|
		"Fetch the Uncut Skill Gem (level 4)${seen}: Level Bone Cage to 4. It's next in your build."
			.concat(ending)
	[
		stash_gem_step({ seen: 12, window: 12, cage: 3 }),
		stash_gem_step({ seen: 11, window: 12, cage: 3 }),
		stash_gem_step({ seen: 10, window: 12, cage: 3 }),
	].map(|lines| lines.get(1)) == [
		Ok(fetch(" from your stash", "")),
		Ok(fetch(", seen in your stash at level 11", "")),
		Ok(fetch(", seen in your stash at level 10", " Point at it there again to be sure.")),
	]
}
expect stash_gem_step({ seen: 12, window: 12, cage: 4 }).first()
	== Ok("Nothing to do that I know of")

# It goes by the skills, so it says how old those are too.
expect [11, 12].map(
	|window| stash_gem_step({ seen: 12, window, cage: 3 }).contains(
		"I last saw your skills at level 11.",
	),
) == [True, False]

# While a stash tab is open, only the gem tab's card names a gem in it.
expect {
	known = at_twelve({
		..after_wand,
		in_stash: {
			..after_wand.in_stash,
			gems: [
				{ gem: UncutSkill(2), seen_at: at_level(12) },
				{ gem: UncutSkill(3), seen_at: at_level(12) },
			],
		},
		skill_levels: [
			{ name: "BONE CAGE", level: 1, is_raised: False, seen_at: at_level(12) },
		],
	})
	screen = screen_from(Fixture.full_bag)
	fetched_from = |rows| {
		lines = screen.lines.concat(Fixture.lines(rows))
		press = { ..usual_press, profile: bone_cage_profile }
		texts(judge_shown(known, { ..screen, lines }, press)).keep_oks(
			|text|
				match text {
					"Fetch the ${name} from your stash${_}" => Ok(name)
					_ => Err(NoGem)
				},
		)
	}
	flask_tab = Fixture.gem_tab_lines.replace_each("RESERVE", "")
	[fetched_from(Fixture.gem_tab_lines), fetched_from(flask_tab), fetched_from("")] == [
		["Uncut Skill Gem (level 3)"],
		[],
		["Uncut Skill Gem (level 3)"],
	]
}

# A tooltip on something in the stash only keeps the status from saying how much room there is when
# it's over the gear or bag.
expect {
	full_bag = screen_from(Fixture.full_bag)
	dressed = {
		..new_memory,
		worn: [Fixture.item(Fixture.copied_belt)],
		pictures: full_bag.slots,
		in_stash: counted_stash(new_memory.now()),
	}
	titles_at = |left| {
		from = |offset| (left + offset).to_str()
		tooltip = Fixture.lines(
			\\${from(0)}|1400|${from(546)}|1448|201|201|201|SANCTUARY SWORD
			\\${from(0)}|1513|${from(546)}|1553|165|165|165|ONE HAND SWORD
			\\${from(0)}|1580|${from(546)}|1625|221|218|208|ATTACKS PER SECOND: 1.45
		)
		screen = { ..full_bag, lines: full_bag.lines.concat(tooltip), bag: Squares.hidden }
		texts(ask_status(dressed, screen)).first()
	}
	[1868.U32, 3600].map(titles_at) == [
		Ok("Nothing to do right now"),
		Ok("Nothing to do that I can see"),
	]
}

# A window or stash tab doesn't change what the status is about.
expect {
	dressed = {
		..after_belt,
		worn: [Fixture.item(Fixture.copied_belt)],
		pictures: screen_from(Fixture.full_bag).slots,
	}
	full_bag = screen_from(Fixture.full_bag)
	looked = look(dressed, Fixture.full_bag).card
	["YOUR OFFER", "Enter keywords here...", ""]
		.map(|title| ask_status(dressed, with_text(full_bag, [title])).card)
		.all(|card| card == looked)
}

# Back in town after levelling, sellers may have new things, until a seller's window is open.
expect {
	full_bag = screen_from(Fixture.full_bag)
	dressed = {
		..after_belt,
		worn: [Fixture.item(Fixture.copied_belt)],
		pictures: full_bag.slots,
		in_stash: counted_stash(new_memory.now()),
	}
	in_town = {
		..dressed,
		level: Ok(12),
		area: Ok({ level: 10, is_there: False, deaths: 0, latest_death: NotRecent }),
		seller_seen_at: Ok(10),
	}
	says_sellers = |lines| {
		judged = ask_status(in_town, with_text(full_bag, lines))
		new_things = "Sellers may have new things since level 10. Look at what they sell."
		texts(judged).contains(new_things)
	}
	[says_sellers([]), says_sellers(["BUY OR SELL"])] == [True, False]
}

## Wearing a yellow wand, which is what's in its slot on these screens.
with_yellow_wand : Str -> Memory
with_yellow_wand = |stats| {
	wand = Fixture.item("Item Class: Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n${stats}")
	{ ..new_memory, worn: [wand], pictures: screen_from(Fixture.forgemark_material).slots }
}

# A copied material isn't for a wand with a better one in the bag, just like one that's looked at.
expect {
	material =
		\\Item Class: Stackable Currency
		\\Rarity: Currency
		\\Crimson Copper
		\\--------
		\\Maximum Item Level: 35
		\\Apply an Upgrading Forgemark to a modifier of your choice
		\\on a Weapon or Quiver, allowing you to upgrade the tier of
		\\the modifier at the Reforging Bench
	worn = { ..with_yellow_wand("20% increased Mana Regeneration Rate"), level: Ok(20) }
	better_wand = Item.parse(
		\\Item Class: Wands
		\\Rarity: Rare
		\\Gale Song
		\\Bone Wand
		\\--------
		\\30% increased Mana Regeneration Rate
	)?
	place = { column: 0, row: 0, columns: 1, rows: 3 }
	checked = [{ item: better_wand, place, picture: [], is_carried_over: False }]
	copying = { profile: Fixture.wand_and_belt_profile, puts_on: False, look: Look.defaults }
	names_wand = |memory|
		texts(judge_copied(memory, material, copying)).any(|line| line.contains("Doom Song"))
	[worn, { ..worn, bag: { ..worn.bag, checked } }].map(names_wand) == [True, False]
}

## A look at a material for the wand in [mana_wand].
material_for_wand : Judge.Judged
material_for_wand = look(mana_wand, Fixture.forgemark_material)

## Wearing a yellow wand with a stat that a material can upgrade.
mana_wand : Memory
mana_wand = with_yellow_wand("20% increased Mana Regeneration Rate")

# The wand is outlined, and the material counts as checked from then on.
expect texts(material_for_wand) == [
	"Use it",
	"Crimson Copper on Doom Song",
	"Mark its 20% increased Mana Regeneration Rate. Reforging raises that a tier."
		.concat(" An item can only be reforged once, so look again before you pick."),
]
expect material_for_wand.card.outlines == [
	outlined_now({ left: 3285, top: 524, right: 3608, bottom: 1138 }, 0x78b4ff),
]
expect material_for_wand.memory.bag.checked.map(|entry| entry.item.name) == ["Crimson Copper"]

## A look at the material for the wand on a screen of an unknown shape.
material_unplaced : Judge.Judged
material_unplaced = look_at_unknown_shape(mana_wand, Fixture.forgemark_material)

## A look at a screen of an unknown shape, where only the text can be read.
look_at_unknown_shape : Memory, Str -> Judge.Judged
look_at_unknown_shape = |memory, text|
	judge_shown(
		memory,
		{ ..Sight.unreadable, width: Ok(7644), lines: screen_from(text).lines },
		usual_press,
	)

# There's no telling where the wand is there, or whether the belt that's remembered is still worn.
expect texts(material_unplaced).first() == Ok("Use it")
expect material_unplaced.card.outlines == []
expect {
	belted = wear(after_wand, Fixture.copied_belt).memory
	scores = |look_at|
		texts(look_at(belted, Fixture.linen_belt)).keep_if(|line| line.starts_with("Score"))
	[look, look_at_unknown_shape].map(scores) == [
		["Score 3.1, yours 4"],
		["Score 3.1, yours 4 from memory"],
	]
}

# In the bag, it's outlined in the colour its card had.
expect {
	advice = |memory| {
		{ memory: after, .. } = look(memory, Fixture.forgemark_material)
		screen = screen_from(Fixture.forgemark_material)
		bag_only = { ..screen, lines: screen.lines.keep_if(|line| line.top > 2780) }
		bag_outlines(judge_shown(after, bag_only, usual_press)).map(|{ color, .. }| color)
	}
	[mana_wand, with_yellow_wand("+5 to Accuracy")].map(advice) == [[0x78b4ff], [0xff3344]]
}

## A look at the material once the wand's slot shows something else.
changed_wand : Judge.Judged
changed_wand = {
	pictures = mana_wand.pictures.map(whitened)
	look({ ..mana_wand, pictures }, Fixture.forgemark_material)
}

# What's worn may have changed, so it isn't suggested.
expect texts(changed_wand).first() == Ok("Stash")
expect texts(changed_wand).last() == Ok(weapon_reminder)

# Picking a modifier changes nothing that's remembered. The item scores the same as in its ordinary
# tooltip, where the two that regenerate mana are added up.
expect {
	worse = with_yellow_wand("26% increased Mana Regeneration Rate")
	better = with_yellow_wand("25% increased Mana Regeneration Rate")
	[worse, better].map(|memory| texts(look(memory, Fixture.picking_modifier))) == [
		[
			"It's worse than yours",
			"Pain Cry",
			"Score 12.5, yours 13. An item can only be reforged once."
				.concat(" If you still want to, pick 17% Increased Mana Regeneration Rate."),
		],
		[
			"Pick this",
			"Pain Cry",
			"17% Increased Mana Regeneration Rate. It's worth the most to this build.",
		],
	]
}
expect {
	worse = with_yellow_wand("26% increased Mana Regeneration Rate")
	look(worse, Fixture.picking_modifier).memory == worse
}
expect texts(look(new_memory, Fixture.picking_modifier)).last() == Ok(weapon_reminder)

## A seller's window with random items, next to the full bag with more gold, and maybe one that's
## pointed at.
look_at_random : Memory, { pointed_at : List(Str) } -> Judge.Judged
look_at_random = |memory, { pointed_at }| {
	screen = screen_from(Fixture.full_bag)
	with_gold = screen.lines.map(|line| if (line.text == "523") { ..line, text: "2,175" } else line)
	window = [("OBSCURITIES", 592), ("Enter keywords here...", 2594)].map(
		|(text, top)| { text, left: 917, top, right: 1265, bottom: top + 50, color: 0xedd58f },
	)
	lines = with_gold.concat(window).concat(random_tooltip(pointed_at))
	judge_shown({ ..memory, pictures: screen.slots }, { ..screen, lines }, usual_press)
}

## The lines of a random item's tooltip in a seller's window.
random_tooltip : List(Str) -> List(Tooltip.Line)
random_tooltip = |shown|
	shown.map_with_index(
		|text, index| {
			text,
			left: 1547,
			top: 800 + index.to_u32_wrap() * 140,
			right: 1856,
			bottom: 847 + index.to_u32_wrap() * 140,
			color: 0xaca082,
		},
	)

with_plain_belt : Memory
with_plain_belt = { ..after_wand, worn: [Fixture.worn_linen_belt, plain_wand].map(Fixture.item) }

## A magic wand with two good stats.
plain_wand : Str
plain_wand =
	\\Item Class: Wands
	\\Rarity: Magic
	\\Thing
	\\--------
	\\9% more Spell Damage
	\\9% increased Mana Regeneration Rate

# A random item is judged by its price and what's worn in its place, not as something to sell.
expect {
	at_price = |price|
		texts(look_at_random(with_plain_belt, { pointed_at: ["RANDOM BELT", price, "Y Buy Item"] }))
	["543", "635"].map(at_price) == [
		["Worth a try", "Random Belt", "What you're wearing there has no good stats."],
		[
			"Don't buy yet",
			"Random Belt",
			"It could help, but it's too much gold to risk. Wait until you have 2540.",
		],
	]
}
expect {
	named = |name|
		texts(look_at_random(with_plain_belt, { pointed_at: [name, "635", "Y Buy Item"] }))
	["RANDOM BOW", "RANDOM HAT"].map(named) == [
		["Don't buy", "Random Bow", "This build doesn't use it."],
		["Your call", "Random Hat", "I don't know this kind of item yet."],
	]
}

# Only what it would replace has to be known.
expect {
	screen = screen_from(Fixture.full_bag)
	lines = screen.lines.concat(random_tooltip(["RANDOM BELT", "635", "Y Buy Item"]))
	changed = { ..with_plain_belt, pictures: screen.slots.map(whitened) }
	texts(judge_shown(changed, { ..screen, lines }, usual_press)).last() == Ok(belt_reminder)
}

# With nothing pointed at, it says what to look for. The window has a search box, but it isn't a
# stash.
expect texts(look_at_random(with_plain_belt, { pointed_at: [] })) == [
	"One thing is worth a try",
	"Buy a random belt if the price is 543 gold or less.",
	"What you're wearing there has no good stats.",
	unchecked_warning,
]
expect {
	dressed = { ..with_plain_belt, worn: [good_belt, plain_wand].map(Fixture.item) }
	texts(look_at_random(dressed, { pointed_at: [] })).first() == Ok("Nothing is worth a try here")
}

good_belt : Str
good_belt =
	\\Item Class: Belts
	\\Rarity: Rare
	\\Good Belt
	\\--------
	\\40% increased Mana Recovery from Flasks
	\\9% more Spell Damage

# Until the changed belt has been read again, there's no telling.
expect {
	screen = screen_from(Fixture.full_bag)
	pictures = screen.slots.map(|entry| if (entry.slot == Belt) whitened(entry) else entry)
	changed = { ..with_plain_belt, pictures }
	lines = screen.lines.append({
		text: "OBSCURITIES",
		left: 917,
		top: 592,
		right: 1265,
		bottom: 642,
		color: 0xedd58f,
	})
	judged = judge_shown(changed, { ..screen, lines }, usual_press)
	texts(judged) == [
		"Nothing is worth a try yet",
		"I have to know what you're wearing first.",
		belt_reminder,
	]
}

# Asking for the status there is still about what to do next.
expect {
	shown = { ..Sight.unreadable, lines: random_tooltip(["RANDOM BELT", "635", "Y Buy Item"]) }
	first_line = texts(ask_status(with_plain_belt, shown)).first()
	first_line.map_ok(|text| text.contains("from memory")) == Ok(True)
}

## Body armour that the build has no use for and that looks the same as one read before, alone in
## the bag but for some squares of something unknown, with something drawn around its middle.
look_at_armour :
	Squares.Picture,
	{
		memory : Memory,
		shown : Str,
		lines : List(Str),
		unknown : List(Squares.Place),
	} -> Judge.Judged
look_at_armour = |middle, { memory, shown, lines, unknown }|
	judge_armour(middle, { memory, shown, lines, unknown, look: Look.defaults })

judge_armour :
	Squares.Picture,
	{
		memory : Memory,
		shown : Str,
		lines : List(Str),
		unknown : List(Squares.Place),
		look : Look.Choices,
	} -> Judge.Judged
judge_armour = |middle, { memory, shown, lines, unknown, look: chosen }| {
	place = { column: 6, row: 0, columns: 2, rows: 3 }
	is_in = |index, { left, top, across, down }| {
		at_across = index % 96
		at_down = index // 96
		at_across >= left and at_across < left + across and at_down >= top and at_down < top + down
	}
	square_area = |square| { left: square.column * 8, top: square.row * 8, across: 8, down: 8 }
	is_unknown = |index| unknown.any(|square| is_in(index, square_area(square)))
	base_color = |empty, index|
		if is_in(index, { left: 48, top: 0, across: 16, down: 24 }) {
			0x3a322b
		} else if is_unknown(index) {
			0x806040
		} else {
			empty
		}
	plain = List.repeat(0x050505, 96 * 40).map_with_index(base_color)
	is_middle = |index| is_in(index, { left: 54, top: 10, across: 4, down: 4 })
	with_middle = |color, index|
		if is_middle(index) {
			middle.get((index // 96 - 10) * 4 + index % 96 - 54) ?? color
		} else {
			color
		}
	squares = plain.map_with_index(with_middle)
	known = {
		class: BodyArmours,
		is_unique: False,
		columns: 2,
		rows: 3,
		picture: Squares.without_background(Squares.picture_of(plain, place)),
	}
	screen = screen_from(Fixture.full_bag)
	before = {
		..memory,
		worn: [],
		pictures: screen.slots,
		likenesses: [known],
		options: Options.from_lines(["always_show_sockets=${shown}"]),
	}
	shown_bag = with_text({ ..screen, bag: { ..screen.bag, squares } }, lines)
	press = { ..usual_press, profile: unused_belt_profile, trip: Ok("next"), look: chosen }
	judge_shown(before, shown_bag, press)
}

armour_area : Overlay.ScreenArea
armour_area = Squares.frame({ column: 6, row: 0, columns: 2, rows: 3 }, 5120)

# Gear that isn't for the build and shows an empty socket is for the salvage bench, as soon as
# that's unlocked, and counted as that.
expect {
	with_socket = |memory| {
		seen = { memory, shown: "true", lines: [], unknown: [] }
		judged = look_at_armour(Squares.empty_socket, seen)
		(bag_outlines(judged), judged.card.rows.join().map(|line| line.text))
	}
	[after_belt, after_bench].map(with_socket) == [
		([outlined_unchecked(armour_area, 0xff3344)], ["1 to stash, not checked"]),
		([outlined_unchecked(armour_area, 0x46dc5f)], ["1 to salvage, not checked"]),
	]
}

# Without the key, a sentence counts it.
expect {
	without_key = { ..Look.defaults, shows_color_key: False }
	seen = { memory: after_bench, shown: "true", lines: [], unknown: [], look: without_key }
	texts(judge_armour(Squares.empty_socket, seen)) == ["What to do next", "You have 1 to salvage."]
}

# Something in the socket, or a game that may hide sockets, leaves it to be pointed at.
expect {
	is_rune = |index| index == 5 or index == 6 or index == 9 or index == 10
	rune_color = |color, index| if (is_rune(index)) 0x6a4a9c else color
	with_rune = Squares.empty_socket.map_with_index(rune_color)
	is_to_point_at = |(middle, shown)| {
		judged = look_at_armour(middle, { memory: after_bench, shown, lines: [], unknown: [] })
		bag_outlines(judged) == [outlined_unchecked(armour_area, 0x808080)]
	}
	sockets = [(with_rune, "true"), (Squares.empty_socket, "false"), (Squares.empty_socket, "")]
	sockets.all(is_to_point_at)
}

# A window that's for something else says it's there.
expect {
	seen = { memory: after_bench, shown: "true", lines: ["YOUR OFFER"], unknown: [] }
	texts(look_at_armour(Squares.empty_socket, seen)).take_first(2) == [
		"Nothing left to disenchant",
		"You have 1 to salvage.",
	]
}

# The bench has a window too.
expect {
	seen = { memory: after_bench, shown: "true", lines: ["Exit Salvage Bench"], unknown: [] }
	judged = look_at_armour(Squares.empty_socket, seen)
	(texts(judged).first(), bag_outlines(judged)) == (
		Ok("Salvage the outlined item"),
		[outlined_unchecked(armour_area, 0x46dc5f)],
	)
}

# Beside something unknown, it's the only outlined one, and the rest is to point at.
expect {
	unknown = [{ column: 0, row: 4, columns: 1, rows: 1 }]
	seen = { memory: after_bench, shown: "true", lines: [], unknown }
	texts(look_at_armour(Squares.empty_socket, seen)).get(1) == Ok(unchecked_reminder)
}

## What the card says about a screen with these lines on it.
shown_lines : Str -> List(Str)
shown_lines = |lines| {
	screen = { ..Sight.unreadable, width: Ok(5120), lines: Fixture.lines(lines) }
	texts(judge_shown(new_memory, screen, usual_press))
}

# The ranges of an item's numbers have to be hidden before it can be read.
expect shown_lines(Fixture.wand_with_ranges) == ["I can't read roll ranges", "Hide those first."]

# An item that can't be read while a modifier is being picked has to be looked at again.
expect shown_lines(Fixture.picking_lines) == ["I can't read all of it", "Go back, then try again."]

## Dead or just back, at level 12 in an area of level 10.
after_death : Ready.LatestDeath -> Memory
after_death = |latest_death| {
	..new_memory,
	level: Ok(12),
	area: Ok({ level: 10, is_there: True, deaths: 1, latest_death }),
}

# On the screen after a death, text that can't be read as an item is about the death.
expect {
	shown_with = |memory| {
		lines = Fixture.lines(Fixture.wand_with_ranges)
		screen = { ..Sight.unreadable, width: Ok(5120), lines }
		texts(judge_shown(memory, screen, usual_press)).take_first(2)
	}
	[shown_with(after_death(OnDeathScreen)), shown_with(after_death(JustRevived))] == [
		[
			"What to do next, from memory",
			"You died in this area. Look once with the character screen open,"
				.concat(" so I can say if one is too low."),
		],
		["I can't read roll ranges", "Hide those first."],
	]
}

# An item that can be read is what the card is about, even then.
expect {
	dead = { ..after_wand, area: after_death(OnDeathScreen).area }
	first_line = |memory| texts(look(memory, Fixture.worn_wand)).first()
	first_line(dead) == first_line(after_wand)
}

# A press that had nothing to copy shows nothing, and changes nothing.
expect {
	worn = { ..new_memory, level: Ok(8) }
	pressed = Judge.press(
		worn,
		NothingCopied({ puts_on: True }),
		{ subject: InFocus, build: Ok(Fixture.profile), trip: Err(Untold), look: Look.defaults },
	)
	pressed == { memory: worn, card: Cards.finished(Cards.nothing, Look.defaults) }
}

# The orb that was just used is still the picked one, so the card is about what it made, and the
# orb to use on that. It's never the one that's refused.
expect {
	after_using = |name| {
		used = |line|
			match line.text {
				"MODIFIER" => { ..line, text: "No Items found to use.", color: 0xd15b5b }
				"REGAL ORB" => { ..line, text: name }
				_ => line
			}
		before = { ..with_blue_wand, orbs: { ..with_blue_wand.orbs, regal: 3 } }
		just_used = { ..framed_menu, lines: framed_menu.lines.map(used) }
		texts(judge_shown(before, just_used, usual_press))
	}
	[after_using("REGAL ORB"), after_using("ORB OF AUGMENTATION")] == [
		[
			"Remembered as worn",
			"Apprentice's Bone Wand of Excitement",
			"Nothing more to use on its stats for now.",
		],
		[
			"Remembered as worn",
			"Apprentice's Bone Wand of Excitement",
			"Use a Regal. You last had 3.",
		],
	]
}

## A yellow amulet with these stats in the crafting menu, with an Exalted Orb that can't be used.
refused_on_amulet : List(Str) -> Sight.Screen
refused_on_amulet = |stats| {
	at = |text, (left, right), { top, color }| { text, left, top, right, bottom: top + 42, color }
	rows = stats.map_with_index(
		|stat, index|
			at(stat, (2634, 3298), { top: 1024 + index.to_u32_wrap() * 66, color: 0xa2a2f1 }),
	)
	{
		..Sight.unreadable,
		width: Ok(5120),
		lines: [
			at("DOOM LOCKET", (2774, 3160), { top: 754, color: 0xf2dc53 }),
			at("AZURE AMULET", (2750, 3180), { top: 822, color: 0xf3de53 }),
			at("AMULET", (2868, 3063), { top: 932, color: 0xa3a3a3 }),
			at("CRAFTING TARGET", (2776, 3156), { top: 1538, color: 0xdec580 }),
			at("EXALTED ORB", (2955, 3320), { top: 1636, color: 0xaca082 }),
			at("Item has no space for more Mods.", (2703, 3580), { top: 1832, color: 0xd55d5d }),
		].concat(rows),
	}
}

## Remembered with that amulet worn, having three stats, and some Exalted Orbs.
with_amulet : Memory
with_amulet = {
	amulet =
		\\Item Class: Amulets
		\\Rarity: Rare
		\\Doom Locket
		\\Azure Amulet
		\\--------
		\\+12 to maximum Life
		\\12% increased Cast Speed
		\\+9% to Fire Resistance
	{ ..new_memory, worn: [Fixture.item(amulet)], orbs: { ..Verdict.no_orbs, exalted: 4 } }
}

amulet_press : {
	subject : Judge.Subject,
	profile : Verdict.Profile,
	trip : Trip.Known,
	look : Look.Choices,
}
amulet_press = {
	..usual_press,
	profile: {
		..Fixture.profile,
		slots: [{ class: Amulets, needs_energy_shield: False }],
		weights: [
			{ stat: "+# to maximum Life", weight: 1 },
			{ stat: "#% increased Cast Speed", weight: 1 },
			{ stat: "+#% to Fire Resistance", weight: 1 },
		],
	},
}

# An orb that added a stat the build has no use for was spent, and the item has that stat now.
expect {
	stats = [
		"13% INCREASED EVASION RATING",
		"+12 TO MAXIMUM LIFE",
		"12% INCREASED CAST SPEED",
		"+9% TO FIRE RESISTANCE",
	]
	{ memory, .. } = judge_shown(with_amulet, refused_on_amulet(stats), amulet_press)
	(memory.orbs.exalted, memory.worn.map(|item| item.modifier_lines)) == (3, [4])
}

# While the game refuses an orb on an item, no card says to use it, whatever room the item seems to
# have.
expect {
	screen = refused_on_amulet(
		["+12 TO MAXIMUM LIFE", "12% INCREASED CAST SPEED", "+9% TO FIRE RESISTANCE"],
	)
	not_refused = { ..screen, lines: screen.lines.drop_if(|line| line.text.starts_with("Item")) }
	says_exalted = |shown, press|
		texts(judge_shown(with_amulet, shown, press)).any(|text| text.contains("Exalted"))
	presses = [amulet_press, { ..amulet_press, subject: Status }]
	[not_refused, screen].map(|shown| presses.map(|press| says_exalted(shown, press))) == [
		[True, True],
		[False, False],
	]
}

## A build that changes to staves at level 31, with a skill it wants from its wand.
staves_later : Verdict.Profile
staves_later = {
	..Fixture.wand_and_belt_profile,
	later_slots: [{ slot: { class: Staves, needs_energy_shield: False }, needs: [Level(31)] }],
	weights: [
		{ stat: "Level # Bone Blast", weight: 1 },
		{ stat: "#% more Spell Damage", weight: 1 },
	],
}

# Each press goes by the level the character has then.
expect {
	staff =
		\\Item Class: Staves
		\\Rarity: Rare
		\\Doom Song
		\\Voltaic Staff
		\\--------
		\\Grants Skill: Level 3 Lightning Bolt
		\\--------
		\\50% more Spell Damage
	says_at = |level| {
		pressed = Judge.press(
			{ ..after_wand, level },
			Copied({ text: staff, puts_on: False }),
			{ subject: InFocus, build: Ok(staves_later), trip: Err(Untold), look: Look.defaults },
		)
		[0, 2, 3].keep_oks(|line| texts(pressed).get(line))
	}
	later = [
		"Stash",
		"It's better, but this build only uses it from level 31.",
		"50% more Spell Damage",
	]
	[Err(UnknownLevel), Ok(30), Ok(31)].map(says_at) == [
		later,
		later,
		[
			"Wear",
			"It's better than what you're wearing.",
			"It takes the place of your wand, so you'd lose Bone Blast.",
		],
	]
}

# A staff that waits for a skill is worn once the skills window has shown it, whatever the level.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	first_line = |skills| {
		seen_at = after_wand.now()
		rows = skills.map(|name| { name, level: 1, is_raised: False, seen_at })
		staff_reason([exsanguinate], { ..after_wand, level: Ok(40), skill_levels: rows })
	}
	[first_line([]), first_line(["EXSANGUINATE"])] == [
		"It's better, but this build only uses it once you have Exsanguinate."
			.concat(" Look with the skills window open then."),
		"It's better than what you're wearing.",
	]
}

# A skill's level is the one the skills window last showed.
expect {
	needs = [Skill({ skill: "Exsanguinate", level: Ok(5) })]
	at_skill_level = |level| {
		rows = [{ name: "EXSANGUINATE", level, is_raised: False, seen_at: after_wand.now() }]
		staff_reason(needs, { ..after_wand, level: Ok(40), skill_levels: rows })
	}
	[4, 5].map(at_skill_level) == [
		"It's better, but this build only uses it once Exsanguinate is level 5."
			.concat(" Look with the skills window open then."),
		"It's better than what you're wearing.",
	]
}

# Gear that waits for other gear goes by what's remembered as worn.
expect staff_reason([Gear(Wands)], { ..after_wand, level: Ok(40) })
	== "It's better than what you're wearing."

## The reason given for a copied staff, by a build that wears one once it has what it needs.
staff_reason : List(Start.Need), Memory -> Str
staff_reason = |needs, memory| {
	slot = { class: Staves, needs_energy_shield: False }
	waiting = { ..staves_later, later_slots: [{ slot, needs }] }
	staff =
		\\Item Class: Staves
		\\Rarity: Rare
		\\Doom Song
		\\Voltaic Staff
		\\--------
		\\50% more Spell Damage
	pressed = Judge.press(
		memory,
		Copied({ text: staff, puts_on: False }),
		{ subject: InFocus, build: Ok(waiting), trip: Err(Untold), look: Look.defaults },
	)
	texts(pressed).get(2) ?? ""
}

# Gear that waits for a skill counts on the press that shows the skill, as the next thing to do.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	slot = { class: Staves, needs_energy_shield: False }
	waiting = { ..staves_later, later_slots: [{ slot, needs: [exsanguinate] }] }
	staff =
		\\Item Class: Staves
		\\Rarity: Rare
		\\Doom Song
		\\Voltaic Staff
		\\--------
		\\50% more Spell Damage
	entry = {
		item: Fixture.item(staff),
		place: { column: 0, row: 0, columns: 2, rows: 4 },
		picture: [],
		is_carried_over: False,
	}
	memory = { ..after_wand, level: Ok(40), bag: { ..after_wand.bag, checked: [entry] } }
	row = { ..skills_window, text: "LVL:1 EXSANGUINATE", top: 625, bottom: 670 }
	steps_after = |lines| {
		window = { ..Sight.unreadable, width: Ok(5120), lines }
		press = { ..usual_press, subject: Status, profile: waiting }
		texts(judge_shown(memory, window, press)).any(|line| line.starts_with("Wear Doom Song"))
	}
	[steps_after([skills_window]), steps_after([skills_window, row])] == [False, True]
}

# The skills window starts a stage of play that waits for a skill on the press that shows it, and
# until then the card says what the next stage waits for.
expect {
	profile = { ..Fixture.wand_and_belt_profile, play: bonestorm_next }
	row = { ..skills_window, text: "LVL:7 BONESTORM", top: 625, bottom: 670 }
	shown = |lines| {
		window = { ..Sight.unreadable, width: Ok(5120), lines }
		texts(judge_shown({ ..new_memory, level: Ok(15) }, window, { ..usual_press, profile }))
	}
	[shown([skills_window]), shown([skills_window, row])] == [
		[
			"Skills to use at level 15",
			"Packs: white and blue names",
			"1. Contagion: First",
			"How you play changes once you have Bonestorm. Look with the skills window open then.",
		],
		["Skills to use at level 15", "Bosses", "1. Bonestorm"],
	]
}

# With nothing to do, the status says what the next stage waits for too.
expect {
	screen = screen_from(Fixture.character)
	empty_bag = { ..screen.bag, squares: screen.bag.squares.map(|_| 0x060606) }
	press = { ..usual_press, profile: { ..Fixture.wand_and_belt_profile, play: bonestorm_next } }
	memory = { ..new_memory, level: Ok(12), pictures: screen.slots }
	texts(judge_shown(memory, { ..screen, bag: empty_bag }, press)).take_first(4) == [
		"Nothing to do right now",
		"Level 12, 60 of 60 bag squares free",
		"Packs: Contagion",
		"How you play changes once you have Bonestorm. Look with the skills window open then.",
	]
}

## The test play, with a stage after it that waits for Bonestorm.
bonestorm_next : Play.Plan
bonestorm_next = {
	sources: [],
	stages: test_play.stages.append({
		needs: [Skill({ skill: "Bonestorm", level: Err(AnyLevel) })],
		rule: Err(Unsaid),
		against: [
			{
				what: "Bosses",
				seen_as: Err(Unsaid),
				use: [{ skill: "Bonestorm", how: Err(Unsaid) }],
			},
		],
		others: [],
	}),
}

# What's in the other hand has to be known before a modifier is picked on a staff.
expect {
	screen = screen_from(Fixture.picking_modifier)
	picks_on = |kind| {
		lines = screen.lines.map(
			|line| { ..line, text: line.text.replace_first("WAND: ", "${kind}: ") },
		)
		slots = [{ slot: OffHand, picture: List.repeat(0x606060, 36) }]
		texts(judge_shown(new_memory, { ..screen, lines, slots }, usual_press)).last()
	}
	asks = "Point at your off hand so I can update it."
	["STAFF", "WAND"].map(|kind| picks_on(kind) == Ok(asks)) == [True, False]
}
