import pf.Overlay
import Bag
import Build
import Cards
import Digits
import Forgemark
import Gear
import Item
import Kind
import Look
import Next
import Owned
import Panel
import Ready
import Stash
import Tooltip
import Upgrade
import Verdict
import Window
import Worn
import "screens/character.json" as character_text : Str
import "screens/forgemark_material.json" as forgemark_material_text : Str
import "screens/full_bag.json" as full_bag_text : Str
import "screens/linen_belt.json" as linen_belt_text : Str
import "screens/picking_modifier.json" as picking_modifier_text : Str
import "screens/regal_orb.json" as regal_orb_text : Str
import "screens/stash_tabs.json" as stash_tabs_text : Str
import "screens/worn_wand.json" as worn_wand_text : Str

## Decides what to say about an item, from what was read and what's remembered.
Judge := [].{

	## The level and area come from the game's log. The area isn't saved, because each press reads it again.
	Memory : { level : U64, area : Try(Ready.Area, [Unsure]), orbs : Verdict.Orbs, in_stash : Owned.InStash, worn : List(Item), pictures : List(Gear.SlotPicture), bag : Bag.Remembered, can_salvage : Bool }

	## Everything read from the screen for one press. The gear, bag and stash are empty if they
	## weren't showing. The stash is each of its slots in turn, as `Stash` compares them. If the
	## currency tab is open, the numbers on `orb_places` come after them.
	Screen : { width : U32, lines : List(Tooltip.Line), slots : List(Gear.SlotPicture), bag : Bag.Seen, stash : List(Bag.Picture) }

	## What's read from a screen that has no text, or can't be read.
	unreadable : Screen
	unreadable = { width: 0, lines: [], slots: [], bag: Bag.hidden, stash: [] }

	## What one press read: the screen, or an item the game copied, which is empty without one.
	Reading : [Showed(Screen), Copied({ text : Str, puts_on : Bool })]

	## What the card is about: the item pointed at, or the window or stash tab that's open, unless
	## there's none of those, or what needs doing whatever is on screen.
	Subject : [InFocus, Status]

	## What's remembered next, and the card to show.
	Judged : { memory : Memory, card : Overlay.Card }

	## Where the bag had stacks of orbs, which count along with the ones in the currency tab.
	orb_places : Memory -> List(Bag.Place)
	orb_places = |{ bag, .. }| Bag.stacks_of(bag, Verdict.orb_names)

	## Items are saved as the text they were read from, so they're read afresh each time.
	to_saved : Memory -> Str
	to_saved = |{ level, orbs, in_stash, worn, pictures, bag, can_salvage, .. }| {
		saved : Saved
		saved = { level, orbs, in_stash, worn: worn.map(|item| item.text), pictures, bag: { gold: bag.gold, trip: bag.trip, checked: bag.checked.map(|{ item, place, picture, lookalikes }| { text: item.text, place, picture, lookalikes }) }, can_salvage }
		Json.to_str(saved)
	}

	## Reads what was saved, or starts afresh.
	from_saved : Str -> Memory
	from_saved = |text| {
		gear : Try({ level : U64, orbs : Verdict.Orbs, worn : List(Str) }, [InvalidJson(Str)])
		gear = Json.parse(text)

		# Older files don't have the rest.
		with_pictures : Try({ pictures : List(Gear.SlotPicture) }, [InvalidJson(Str)])
		with_pictures = Json.parse(text)
		with_bag : Try({ bag : SavedBag }, [InvalidJson(Str)])
		with_bag = Json.parse(text)
		with_stash : Try({ in_stash : { orbs : Verdict.Orbs, runes : List(Str), is_counted : Bool } }, [InvalidJson(Str)])
		with_stash = Json.parse(text)
		with_seen_runes : Try({ in_stash : Owned.InStash }, [InvalidJson(Str)])
		with_seen_runes = Json.parse(text)
		with_salvaging : Try({ can_salvage : Bool }, [InvalidJson(Str)])
		with_salvaging = Json.parse(text)

		{ level, orbs, worn } = gear.ok_or({ level: Verdict.unknown_level, orbs: { transmutation: 0, augmentation: 0, regal: 0, exalted: 0 }, worn: [] })
		bag = match with_bag {
			Ok({ bag: { gold, trip, checked } }) => { gold, trip, checked: checked.map(|entry| Item.parse(entry.text).map_ok(|item| { item, place: entry.place, picture: entry.picture, lookalikes: entry.lookalikes })).keep_oks(|entry| entry) }
			Err(_) => Bag.nothing
		}

		# A count from before the two were told apart can be of the stack in the bag.
		others = bag.checked.fold(orbs, |counts, { item, .. }| Verdict.with_count(counts, item.name, 0))
		in_stash = match (with_seen_runes, with_stash) {
			(Ok(known), _) => known.in_stash
			(_, Ok({ in_stash: { orbs: stashed, runes, is_counted } })) => { orbs: stashed, runes, is_counted, has_seen_runes: !(runes.is_empty()) }
			_ => { ..Owned.nothing.in_stash, orbs: others }
		}
		{ level, area: Err(Unsure), orbs, in_stash, worn: worn.keep_oks(Item.parse), pictures: with_pictures.map_ok(|known| known.pictures).ok_or([]), bag, can_salvage: with_salvaging.map_ok(|known| known.can_salvage).ok_or(False) }
	}

	## Judges whatever a press read.
	press : Memory, Reading, { subject : Subject, build : Try(Verdict.Profile, Build.Failure), trip : Str, look : Look.Choices } -> Judged
	press = |before, reading, { subject, build, trip, look }|
		match (reading, build) {
			(Copied({ text: "", .. }), _) => { memory: before, card: Cards.nothing }
			(_, Err(failure)) => { memory: before, card: Cards.build_failure(failure) }
			(Showed(shown), Ok(profile)) => Judge.screen(before, shown, { subject, profile, trip, look })
			(Copied({ text, puts_on }), Ok(profile)) => Judge.copy(before, text, { profile, puts_on, look })
		}

	## Judges an item the game copied, which may be one that's being put on.
	copy : Memory, Str, { profile : Verdict.Profile, puts_on : Bool, look : Look.Choices } -> Judged
	copy = |before, text, { profile, puts_on, look }|
		match Item.parse(text) {
			Err(NotAnItem) => { memory: before, card: Cards.message("That isn't an item", "Point at an item first.") }
			Ok(item) => {
				wears = puts_on and Kind.is_gear(item.class)
				worn = if (wears) Worn.wear(before.worn, item, profile) else before.worn
				bag = before.bag.checked.map(|entry| entry.item)

				# Copied text doesn't say where the stack is.
				stack = Ok({ item, is_in_bag: bag.any(|other| other.name == item.name) })
				{ orbs, in_stash } = Owned.update({ orbs: before.orbs, in_stash: before.in_stash }, { tab: [], bag, stack, spent: if (wears) Verdict.spent_orb({ known: before.worn, now: item }) else "" })
				memory = { ..before, worn, orbs, in_stash }
				card = match Forgemark.material(item) {
					Ok(material) => forgemark_card(item, Forgemark.advise(material, { worn: memory.worn, level: memory.level }, profile))
					Err(NotAMaterial) if Worn.holds(worn, item, profile) => worn_card(memory, item, { profile, newly_worn: wears })
					Err(NotAMaterial) => verdict_card(item, decide(memory, item, profile), { look, purpose: "" })
				}
				{ memory, card }
			}
		}

	## Brings everything remembered up to date with the screen, then makes the card. While a modifier
	## is being picked, nothing has changed yet, so it's all left as it was.
	screen : Memory, Screen, { subject : Subject, profile : Verdict.Profile, trip : Str, look : Look.Choices } -> Judged
	screen = |before, { width, lines, slots, bag, stash }, { subject, profile, trip, look }| {
		match Tooltip.picking(lines) {
			Ok(_) if subject == Status => {
				return Judge.screen(before, Judge.unreadable, { subject, profile, trip, look })
			}
			Ok(picking) => {
				return { memory: before, card: picking_card(before, { width, lines, slots, bag, stash }, picking, profile) }
			}
			Err(NotPicking) => {}
		}
		panel_side = Panel.side(width)
		tooltips = Tooltip.read(lines)
		pointed_at = item_in(tooltips.pointed_at)
		worn = item_in(tooltips.worn)
		purpose = Window.purpose(lines)
		gold = Gear.gold(lines, panel_side)

		# Nothing is remembered about an item for sale. Comparing it can leave just the worn one to read.
		price = if (pointed_at == worn) NotForSale else Tooltip.price(lines)
		owned = if (price == NotForSale) pointed_at else Err(NoTooltip)

		# Disenchanting greys the gear out, which hides what's worn.
		is_disenchanting = purpose == "Disenchant"
		seen = if (is_disenchanting) [] else if (pointed_at == Err(NoTooltip)) slots else Gear.without_empty(slots)
		bag_in_sight = Bag.without_text(bag, lines, panel_side)
		checked = Bag.sync(before.bag, { seen: if (is_disenchanting) Bag.without_greyed_out(bag_in_sight, before.bag) else bag_in_sight, moment: { gold, trip }, read: if (owned == worn) Err(NothingRead) else owned.map_err(|_| NothingRead) })
		remembered_gear = { worn: before.worn, pictures: before.pictures }
		looked = Gear.sync(remembered_gear, { read: worn.map_err(|_| NothingRead), seen }, profile)
		in_bag_place = if (worn.is_ok()) Err(NotInBag) else Bag.pointed_at(bag)
		synced = match swapped_in(before.worn, { gone: checked.gone, pointed_at: owned, place: in_bag_place, unsure_of: looked.unsure_of }, profile) {
			Ok({ item, worn: others }) if worn.is_err() => Gear.sync({ ..remembered_gear, worn: others }, { read: Ok(item), seen }, profile)
			_ => looked
		}
		spent = match (worn, owned) {
			(Ok(item), _) if !(Worn.holds(before.worn, item, profile)) => Verdict.spent_orb({ known: before.worn, now: item })
			(Err(_), Ok(item)) => Verdict.spent_orb({ known: before.bag.checked.map(|entry| entry.item), now: item })
			_ => ""
		}
		numbers = List.map2(Judge.orb_places(before), stash.drop_first(Stash.slots.len()), |place, colors| Digits.read(colors).map_ok(|count| { place, count })).keep_oks(|number| number)
		remembered_bag = Bag.recount(checked.remembered, numbers.keep_if(|{ place, .. }| checked.in_sight.any(|entry| entry.place == place)))
		stack = owned.map_ok(|item| { item, is_in_bag: in_bag_place.is_ok() }).map_err(|_| NoStack)
		{ orbs, in_stash } = Owned.update({ orbs: before.orbs, in_stash: before.in_stash }, { tab: stash, bag: remembered_bag.checked.map(|entry| entry.item), stack, spent })
		memory = { ..before, orbs, in_stash, worn: synced.remembered.worn, pictures: synced.remembered.pictures, bag: remembered_bag, can_salvage: before.can_salvage or lines.any(is_salvage_bench) }
		visible_slots = Gear.visible_slots(panel_side, Tooltip.covered_areas(lines))
		unsure_frames = visible_slots.keep_if(|{ slot, .. }| synced.unsure_of.contains(slot)).map(|{ frame, .. }| frame)

		# When a checked item is put on, the old one takes its place in the bag and can look the same.
		found = memory.bag.checked.drop_if(|{ item, .. }| Worn.holds(memory.worn, item, profile))
		gear_judged = List.map2(found, Upgrade.judge(known_to(memory, found.map(|{ item, .. }| item)), profile), |{ item, place, .. }, verdict| { item, place, verdict })
		forgemark_on = |item| Forgemark.material(item).map_ok(|material| Forgemark.advise(material, { worn: staying_worn(memory.worn, gear_judged, synced.unsure_of), level: memory.level }, profile))
		judged = gear_judged.map(|entry| forgemark_on(entry.item).map_ok(|{ action, .. }| { ..entry, verdict: { ..entry.verdict, action } }).ok_or(entry))
		in_bag = judged
			.keep_if(|{ place, .. }| checked.in_sight.any(|entry| entry.place == place))
			.map(|{ item, place, verdict }| { item, area: Bag.frame(place, panel_side), verdict })
		verdict_on = |item|
			match judged.find_first(|entry| entry.item == item and Ok(entry.place) == in_bag_place) {
				Ok({ verdict, .. }) => verdict
				Err(_) => decide(memory, item, profile)
			}
		find = |name|
			match in_bag.find_first(|{ item, .. }| item.name == name) {
				Ok({ area, .. }) => Ok(area)
				Err(_) => Stash.find(stash, name)
			}
		mark_items = |card, items, used| {
			marks = items.map(|{ area, verdict, .. }| { area, action: verdict.action }).drop_if(|{ area, .. }| used.contains(area))
			Cards.mark_checked(card, marks, { look: look })
		}
		mark_bag = |card, used| mark_items(card, in_bag, used)
		with_news = |shown| if (memory.can_salvage and !(before.can_salvage)) Cards.note_salvaging(shown) else shown

		frame_of = |item| visible_slots.keep_if(|{ slot, .. }| Kind.slots_for(item.class) == [slot]).map(|{ frame, .. }| frame)

		# Until it's known what's worn in its place, an item only counts as one to sell if it would be anyway.
		is_settled = |{ item, verdict, .. }| !(Next.is_unsure(item, synced.unsure_of)) or Verdict.decide(item, 0, profile, { level: memory.level, can_salvage: memory.can_salvage }).action == verdict.action

		is_gear_shown = Gear.is_shown(lines, panel_side)
		shows_panel = subject == InFocus and pointed_at == Err(NoTooltip) and is_gear_shown
		card = if shows_panel and !(purpose.is_empty()) {
			for_window = in_bag.keep_if(|{ verdict, .. }| verdict.action == purpose)
			settled = for_window.keep_if(is_settled)
			is_waiting = settled.len() < for_window.len()

			# These can be greyed out here, so they don't have to be in sight.
			known = judged.map(|{ item, verdict, .. }| { item, verdict }).keep_if(is_settled)
			for_others = ["Sell", "Disenchant", "Salvage"]
				.drop_if(|action| action == purpose)
				.map(|action| { action, count: known.count_if(|{ verdict, .. }| verdict.action == action) })
			Cards.for_window({ action: purpose, count: settled.len(), for_others, has_more_to_check: is_waiting or checked.has_unchecked, has_unchecked: checked.has_unchecked, look })
				|> with_news
				|> Cards.point_out(if (is_waiting) unsure_frames else [])
				|> mark_items(settled, [])
		} else if subject == Status or pointed_at == Err(NoTooltip) {
			is_about_tab = shows_panel and Window.is_stash(lines)
			still_there = judged.keep_if(|{ place, .. }| checked.still_there.any(|entry| entry.place == place))
			steps = Next.steps(
				{
					worn: memory.worn,
					unsure_of: synced.unsure_of,
					checked: still_there.map(|{ item, place, verdict }| { item, verdict, is_in_sight: checked.in_sight.any(|entry| entry.place == place) }),

					# Someone who looks at a stash tab isn't asking about the bag, or another tab.
					has_unchecked: checked.has_unchecked and !(is_about_tab),
					has_seen_runes: memory.in_stash.has_seen_runes or is_about_tab,
					area: if (is_about_tab) Err(Unsure) else memory.area,
					level: memory.level,
					orbs: memory.orbs,
					has_counted_orbs: memory.in_stash.is_counted,
					orbs_in_sight: Verdict.orb_names.keep_if(|name| find(name).is_ok()),
					stashed_runes: Stash.runes.keep_if(|rune| memory.in_stash.runes.contains(rune.name)).map(|rune| { rune, is_in_sight: find(rune.name).is_ok() }),
				},
				profile,
			)
			with_target = |place, target|
				match place {
					Ok(area) => target.append(area)
					Err(_) => if (is_about_tab or !(is_gear_shown)) [] else target
				}
			used = steps.join_map(
				|step|
					match step {
						UseOrb({ orb, item, item_place, .. }) => {
							target = if (item_place == Worn) frame_of(item) else in_bag.keep_if(|entry| entry.item == item and entry.verdict.action == "Upgrade").map(|{ area, .. }| area)
							with_target(find(orb), target)
						}
						UseRune({ rune, item, .. }) => with_target(find(rune.name), frame_of(item))
						_ => []
					},
			)
			shown = if is_about_tab {
				Cards.stash_tab({ found: found_in_tab(stash, memory), is_new: orbs != before.orbs or in_stash != before.in_stash, steps, look })
			} else {
				settled = still_there.keep_if(is_settled)
				to_do = ["Identify", "Use", "Sell", "Disenchant", "Salvage", "Stash"].map(|action| { action, count: settled.count_if(|{ verdict, .. }| verdict.action == action) })
				seen_now = if (!(is_gear_shown)) Nothing else if (pointed_at == Err(NoTooltip)) Everything({ free_squares: Bag.count_free(bag) }) else Part
				Cards.status({ steps, to_do, seen_now, level: memory.level, orbs: memory.orbs, look })
			}
			shown
				|> with_news
				|> Cards.mark_gear(unsure_frames)
				|> mark_bag(used)
				|> Cards.mark_use(used)
		} else {
			forgemark = match (owned, Tooltip.picked_orb(lines)) {
				(Ok(item), Err(NotCrafting)) => forgemark_on(item)
				_ => Err(NotAMaterial)
			}
			shown = match (pointed_at, Tooltip.picked_orb(lines)) {
				(Err(NoTooltip), _) => Cards.nothing
				(Err(ShowsRanges), _) => Cards.message("I can't read roll ranges", "Hide those first.")
				(Err(Unclear), _) => Cards.message("I can't read all of it", "Move off it and back, then try again.")
				(Ok(item), Ok(orb)) => crafting_card(memory, item, orb, profile)
				(Ok(item), Err(NotCrafting)) if price != NotForSale => sale_card(memory, item, { price, gold, profile, look })
				(Ok(item), Err(NotCrafting)) if in_bag_place.is_ok() and Worn.holds(memory.worn, item, profile) => {
					fitting = Kind.slots_for(item.class)
					is_still_worn = seen.any(|entry| fitting.contains(entry.slot)) and !(synced.unsure_of.any(|slot| fitting.contains(slot)))
					if (is_still_worn) verdict_card(item, verdict_on(item), { look, purpose }) else Cards.message("You last had this on", "If you took it off, point at what you're wearing now.")
				}
				(Ok(item), Err(NotCrafting)) =>
					match forgemark {
						Ok(advice) => forgemark_card(item, advice)
						Err(NotAMaterial) if Worn.holds(memory.worn, item, profile) => worn_card(memory, item, { profile, newly_worn: memory.worn != before.worn and worn == pointed_at })
						Err(NotAMaterial) => verdict_card(item, verdict_on(item), { look, purpose })
					}
			}
			orb = match (owned, Tooltip.picked_orb(lines)) {
				(Ok(item), Err(NotCrafting)) if Worn.holds(memory.worn, item, profile) => Upgrade.improve(item, profile, memory.orbs).orb
				(Ok(item), Err(NotCrafting)) => verdict_on(item).orb_tip.orb
				_ => ""
			}
			with_gear = shown |> with_news |> Cards.point_out(unsure_frames)

			# What to use, or to use it on, stands out when nothing else in the bag is outlined.
			used = match forgemark {
				Ok({ target: Ok(item), .. }) => frame_of(item)
				_ => find(orb).map_ok(|area| [area]).ok_or([])
			}
			if (used.is_empty()) mark_bag(with_gear, []) else Cards.mark_use(with_gear, used)
		}
		{ memory, card }
	}
}

Saved : { level : U64, orbs : Verdict.Orbs, in_stash : Owned.InStash, worn : List(Str), pictures : List(Gear.SlotPicture), bag : SavedBag, can_salvage : Bool }

SavedBag : { gold : Str, trip : Str, checked : List({ text : Str, place : Bag.Place, picture : Bag.Picture, lookalikes : U64 }) }

found_in_tab : List(Bag.Picture), Judge.Memory -> Cards.Found
found_in_tab = |stash, { orbs, in_stash, .. }|
	if !(Stash.count_orbs(stash).is_empty()) {
		Orbs(orbs)
	} else if !(Stash.find_runes(stash).is_empty()) {
		Runes(in_stash.runes)
	} else {
		NothingKnown
	}

## The checked item that was put on since the last look, if that's clear, and what else is worn. The
## one it replaces goes where it was in the bag.
swapped_in : List(Item), { gone : List(Bag.Checked), pointed_at : Try(Item, Tooltip.Problem), place : Try(Bag.Place, [NotInBag]), unsure_of : List(Str) }, Verdict.Profile -> Try({ item : Item, worn : List(Item) }, [NoneSwapped])
swapped_in = |worn, { gone, pointed_at, place, unsure_of }, profile| {
	taken_off = match (pointed_at, place) {
		(Ok(item), Ok(_)) if Worn.holds(worn, item, profile) => Ok(item)
		_ => Err(NoneSwapped)
	}
	swapped = match (taken_off, place) {
		(Ok(old), Ok(now_at)) => gone.find_first(|entry| Bag.overlap(entry.place, now_at) and Kind.compete(entry.item.class, old.class) and !(Worn.holds([old], entry.item, profile)))
		_ => Err(NotFound)
	}
	match (swapped, taken_off) {
		(Ok({ item, .. }), Ok(old)) => Ok({ item, worn: worn.drop_if(|other| Worn.holds([old], other, profile)) })
		_ => {
			# Reading an item again can give different text.
			is_read_again = |entry| pointed_at.map_ok(|item| item.name.caseless_ascii_equals(entry.item.name)).ok_or(False)
			fits = |entry| Kind.slots_for(entry.item.class).any(|slot| unsure_of.contains(slot))
			match gone.keep_if(|entry| fits(entry) and !(is_read_again(entry))) {
				[{ item, .. }] => Ok({ item, worn })
				_ => Err(NoneSwapped)
			}
		}
	}
}

## The name over the bench. It's taken to show only once the bench can be used.
is_salvage_bench : Tooltip.Line -> Bool
is_salvage_bench = |line| line.text.caseless_ascii_equals("Salvage Bench")

item_in : Try(Str, Tooltip.Problem) -> Try(Item, Tooltip.Problem)
item_in = |tooltip|
	match tooltip {
		Ok(text) => Item.parse(text).map_err(|_| Unclear)
		Err(problem) => Err(problem)
	}

worn_card : Judge.Memory, Item, { profile : Verdict.Profile, newly_worn : Bool } -> Overlay.Card
worn_card = |{ orbs, .. }, item, { profile, newly_worn }| Cards.worn({ name: item.name, is_new: newly_worn, orb_tip: Upgrade.improve(item, profile, orbs) })

verdict_card : Item, Verdict, { look : Look.Choices, purpose : Str } -> Overlay.Card
verdict_card = |item, verdict, { look, purpose }| Cards.verdict(item, verdict, { look, is_for_window: verdict.action == purpose })

sale_card : Judge.Memory, Item, { price : [NotForSale, Unclear, Gold(U64)], gold : Str, profile : Verdict.Profile, look : Look.Choices } -> Overlay.Card
sale_card = |memory, item, { price, gold, profile, look }| {
	cost = match price {
		Gold(amount) => Ok(amount)
		_ => Err(Unclear)
	}
	advice = Upgrade.buy(item, { price: cost, gold: U64.from_str(gold).map_err(|_| Unclear) }, known_to(memory, others_found(memory, item, profile)), profile)
	Cards.verdict(item, advice, { look, is_for_window: False })
}

## What's worn and can be relied on to stay, without what's outlined or has something better in the bag.
staying_worn : List(Item), List({ item : Item, verdict : Verdict, .. }), List(Str) -> List(Item)
staying_worn = |worn, in_bag, unsure_of| worn.drop_if(|item| Next.is_unsure(item, unsure_of) or in_bag.any(|{ item: other, verdict, .. }| verdict.action == "Wear" and Kind.compete(item.class, other.class)))

forgemark_card : Item, { target : Try(Item, [NoneFits]), action : Str, reason : Str } -> Overlay.Card
forgemark_card = |material, { target, action, reason }|
	match target {
		Ok(item) => Cards.crafting({ orb: material.name, item: item.name, advice: { action, reason } })
		Err(NoneFits) => Cards.advise(material.name, { action, reason })
	}

## Says which modifier to pick, and asks for what's worn in the item's place if that has changed.
picking_card : Judge.Memory, Judge.Screen, { effect : [Upgrades, Swaps, Unknown], item : Try(Str, Tooltip.Problem), choices : List(Str) }, Verdict.Profile -> Overlay.Card
picking_card = |{ worn, pictures, .. }, { width, lines, slots, .. }, { effect, item: tooltip, choices }, profile|
	match item_in(tooltip) {
		Err(_) => Cards.message("I can't read all of it", "Go back, then try again.")
		Ok(item) => {
			unsure_of = Gear.sync({ worn, pictures }, { read: Err(NothingRead), seen: Gear.without_empty(slots) }, profile).unsure_of
			frames = Gear.visible_slots(Panel.side(width), Tooltip.covered_areas(lines))
				.keep_if(|{ slot, .. }| unsure_of.contains(slot) and Kind.slots_for(item.class).contains(slot))
				.map(|{ frame, .. }| frame)
			Cards.advise(item.name, Forgemark.pick({ effect, choices, worn_score: Worn.score_to_beat(worn, item, profile) }, item, profile)) |> Cards.point_out(frames)
		}
	}

## What `Upgrade` has to know about what's remembered.
known_to : Judge.Memory, List(Item) -> Upgrade.Known
known_to = |{ level, orbs, worn, can_salvage, .. }, found| { worn, found, level, can_salvage, orbs }

## What to do with an item that isn't one of the checked ones, next to those.
decide : Judge.Memory, Item, Verdict.Profile -> Verdict
decide = |memory, item, profile| Upgrade.decide(item, known_to(memory, others_found(memory, item, profile)), profile)

others_found : Judge.Memory, Item, Verdict.Profile -> List(Item)
others_found = |{ worn, bag, .. }, item, profile| bag.checked.map(|entry| entry.item).drop_if(|other| Worn.holds(worn.append(item), other, profile))

## The game already says when an orb can't be used at all.
crafting_card : Judge.Memory, Item, { name : Str, refusal : Str }, Verdict.Profile -> Overlay.Card
crafting_card = |memory, item, orb, profile| {
	advice = if (orb.refusal.is_empty()) Upgrade.craft(orb.name, item, known_to(memory, others_found(memory, item, profile)), profile) else { action: "Can't use it", reason: orb.refusal }
	Cards.crafting({ orb: orb.name, item: item.name, advice })
}

test_profile : Verdict.Profile
test_profile = {
	slots: [{ class: "Wands", needs_energy_shield: False }, { class: "Belts", needs_energy_shield: False }],
	granted_skills: [],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "#% more Spell Damage", weight: 1 }, { stat: "#% increased Mana Regeneration Rate", weight: 0.5 }, { stat: "#% increased Mana Recovery from Flasks", weight: 0.1 }],
	skills: [],
}

new_memory : Judge.Memory
new_memory = Judge.from_saved("")

screen_from : Str -> Judge.Screen
screen_from = |text| {
	screen : Try(Judge.Screen, [InvalidJson(Str)])
	screen = Json.parse(text)
	screen.ok_or(Judge.unreadable)
}

look : Judge.Memory, Str -> Judge.Judged
look = |memory, text| Judge.screen(memory, screen_from(text), { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })

texts : Judge.Judged -> List(Str)
texts = |judged| judged.card.lines.map(|line| line.text)

outline_reminder = "Point at the outlined gear you're wearing so I can update it."

after_wand : Judge.Memory
after_wand = look(new_memory, worn_wand_text).memory

copied_belt = "Item Class: Belts\nRarity: Magic\nThing\n--------\n40% increased Mana Recovery from Flasks"

worn_linen_belt = "Item Class: Belts\nRarity: Normal\nLinen Belt\n--------\n31% increased Mana Recovery from Flasks"

copied_orbs = "Item Class: Stackable Currency\nRarity: Currency\nRegal Orb\n--------\nStack Size: 3/20"

wear : Judge.Memory, Str -> Judge.Judged
wear = |memory, text| Judge.copy(memory, text, { profile: test_profile, puts_on: True, look: Look.defaults })

expect texts(look(new_memory, worn_wand_text)) == ["Remembered as worn", "Apprentice's Bone Wand of Excitement", outline_reminder]
expect texts(look(after_wand, worn_wand_text)) == ["You're wearing this", "Apprentice's Bone Wand of Excitement", outline_reminder]

# The wand's slot is recognized on another screen, so only the rest are outlined.
expect look(new_memory, character_text).card.outlines.len() == 9
expect look(after_wand, character_text).card.outlines.len() == 8
expect look(after_wand, character_text).memory == after_wand

expect texts(look({ ..new_memory, level: 8, pictures: screen_from(character_text).slots }, character_text)) == [
	"What to do next",
	"Point at the items in your bag to check them.",
]

expect texts(look(after_wand, linen_belt_text)) == [
	"Wear",
	"Linen Belt",
	"It's better than what you're wearing.",
	"31% increased Mana Recovery from Flasks",
	"Score 3.1, yours 0",
	outline_reminder,
]
expect texts(look(wear(after_wand, copied_belt).memory, linen_belt_text)).first() == Ok("Sell")

unidentified_belt_text : Str
unidentified_belt_text = linen_belt_text.replace_each("31% INCREASED MANA RECOVERY FROM FLASKS", "UNIDENTIFIED")

expect texts(look(wear(after_wand, copied_belt).memory, unidentified_belt_text)) == [
	"Identify",
	"Linen Belt",
	"It could suit this build.",
	outline_reminder,
]

## The outlines in the bag, which are all below the gear.
bag_outlines : Judge.Judged -> List(Overlay.Outline)
bag_outlines = |judged| judged.card.outlines.keep_if(|outline| outline.area.top >= Bag.area(5120).top)

after_belt : Judge.Memory
after_belt = look(after_wand, linen_belt_text).memory

belt_area : Overlay.ScreenArea
belt_area = { left: 3070, top: 2436, right: 3390, bottom: 2596 }

# Once it's checked, the belt is outlined in the colour of its verdict on the next press too.
expect bag_outlines(look(after_wand, linen_belt_text)) == [{ area: belt_area, color: 0xcd5aff }]
expect bag_outlines(look(after_belt, full_bag_text)) == [{ area: belt_area, color: 0xcd5aff }]
expect bag_outlines(look(after_wand, full_bag_text)) == []

# Choosing the colour of gear worth trying changes the card and the outline in the bag with it.
orange_look = { ..Look.defaults, try_color: 0xff8800 }

orange_belt = Judge.screen(after_wand, screen_from(linen_belt_text), { subject: InFocus, profile: test_profile, trip: "", look: orange_look })
expect bag_outlines(orange_belt) == [{ area: belt_area, color: 0xff8800 }]
expect orange_belt.card.lines.first().map_ok(|line| line.color) == look(after_wand, linen_belt_text).card.lines.first().map_ok(|_| 0xff8800)

# At 16:9, the panel and everything outlined in it are further right, but not by as much as the
# screen is wider.
expect {
	screen = screen_from(linen_belt_text)
	further_right = |area| { ..area, left: area.left + 348, right: area.right + 348 }
	wide_screen = { ..screen, width: 5688, lines: screen.lines.map(further_right) }
	outlines = |shown| Judge.screen(after_wand, shown, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults }).card.outlines
	outlines(wide_screen) == outlines(screen).map(|outline| { ..outline, area: further_right(outline.area) })
}

## A look at the full bag with nothing pointed at, after reading some worn items. The gear on screen
## is taken to be what was read.
look_at_bag : Judge.Memory, { worn : List(Str) } -> Judge.Judged
look_at_bag = |memory, { worn }| look({ ..memory, worn: worn.keep_oks(Item.parse), pictures: screen_from(full_bag_text).slots }, full_bag_text)

unchecked_reminder = "Point at the bag items without an outline to check them."

# A belt that was checked below its level is the first thing to do once the level is reached.
high_belt : Judge.Memory
high_belt = {
	belt = Item.parse("Item Class: Belts\nRarity: Magic\nGood Belt\n--------\nRequires: Level 9\n40% increased Mana Recovery from Flasks").map_err(|_| NothingRead)
	{ ..after_wand, bag: Bag.sync(Bag.nothing, { seen: screen_from(linen_belt_text).bag, moment: { gold: "523", trip: "" }, read: belt }).remembered }
}

expect [8, 9, Verdict.unknown_level].map(|level| texts(look_at_bag({ ..high_belt, level }, { worn: [worn_linen_belt] })).drop_first(1)) == [
	[unchecked_reminder, "Point at your orbs once, so I can say where to use them.", "You have 1 to stash."],
	["Wear Good Belt. It's better than yours.", unchecked_reminder],
	["Wear Good Belt if you're level 9. It's better than yours.", unchecked_reminder],
]

# The orb to use is outlined instead, once its stack has been read in the bag.
after_orb : Judge.Memory
after_orb = { ..after_stack("Orb of Transmutation\n--------\nStack Size: 1/40"), orbs: { ..after_belt.orbs, transmutation: 1 } }

## What's remembered once a stack in the bag has been checked too.
after_stack : Str -> Judge.Memory
after_stack = |text| {
	stack = Item.parse("Item Class: Stackable Currency\nRarity: Currency\n${text}").map_err(|_| NothingRead)
	bag = screen_from(full_bag_text).bag
	edges = bag.edges.map_with_index(|color, index| if (index // 20 // 2 == 1 and index % 20 < 4) 0xebd37f else color)
	checked = Bag.sync(after_belt.bag, { seen: { ..bag, edges }, moment: { gold: "523", trip: "" }, read: stack })
	{ ..after_belt, bag: checked.remembered }
}

look_at_belt : Judge.Memory, { bag : Bag.Seen, stash : List(Bag.Picture) } -> Judge.Judged
look_at_belt = |memory, { bag, stash }| Judge.screen(memory, { ..screen_from(linen_belt_text), bag, stash }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })

tooltip_over_orb = screen_from(linen_belt_text).bag

orbs_in_stash = Stash.slots.map(|{ owned, .. }| owned)

expect texts(look(after_orb, linen_belt_text)).contains("Use a Transmutation. You last had 1.")
expect {
	screen = screen_from(linen_belt_text)

	# The tooltip is further left here, beside the bag.
	lines = screen.lines.map(|line| if (line.top > 2780) line else { ..line, left: line.left.minus_saturated(1500), right: line.right.minus_saturated(1500) })
	judged = Judge.screen(after_orb, { ..screen, lines, bag: screen_from(full_bag_text).bag }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
	bag_outlines(judged) == [{ area: orb_area, color: 0x78b4ff }]
}
expect bag_outlines(look_at_belt(after_orb, { bag: tooltip_over_orb, stash: [] })) == [{ area: belt_area, color: 0xcd5aff }]

# With nothing pointed at, the belt to use it on is outlined too.
orb_area : Overlay.ScreenArea
orb_area = { left: 3230, top: 1956, right: 3390, bottom: 2116 }

expect {
	judged = look_at_bag(after_orb, { worn: [worn_linen_belt] })
	blue = judged.card.outlines.keep_if(|outline| outline.color == 0x78b4ff).map(|outline| outline.area)
	texts(judged).contains("Use the outlined Transmutation on your belt, then point there again.") and blue == [{ left: 3856, top: 1323, right: 4180, bottom: 1507 }, orb_area]
}
expect {
	judged = look_at_bag({ ..after_orb, bag: Bag.nothing }, { worn: [worn_linen_belt] })
	texts(judged).contains("Use a Transmutation on your belt, then point there again. You last had 1.") and judged.card.outlines == [{ area: { left: 3856, top: 1323, right: 4180, bottom: 1507 }, color: 0x78b4ff }]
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
		{ text: Ok("If the socket in your wand is empty, fill it for good with the outlined Lesser Rune: 12% more Spell Damage."), outlines: 2 },
		{ text: Ok("Put the outlined Lesser Rune in your wand for good: 12% more Spell Damage."), outlines: 2 },
	]
}

# With nothing to do, it says how things are.
expect {
	screen = screen_from(character_text)
	empty_bag = { ..screen.bag, squares: screen.bag.squares.map(|_| 0x060606) }
	judged = Judge.screen({ ..new_memory, pictures: screen.slots }, { ..screen, bag: empty_bag }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
	texts(judged) == ["Nothing to do right now", "I'll know your level once you level up, 60 of 60 bag squares free"]
}

# It can be in the stash instead.
expect {
	outlines = look_at_belt(after_orb, { bag: tooltip_over_orb, stash: orbs_in_stash }).card.outlines
	bag_outlines(look_at_belt(after_orb, { bag: tooltip_over_orb, stash: orbs_in_stash })) == [] and outlines.contains({ area: { left: 782, top: 578, right: 938, bottom: 734 }, color: 0x78b4ff })
}

# No orb is suggested without one.
expect bag_outlines(look_at_belt(after_belt, { bag: tooltip_over_orb, stash: orbs_in_stash })) == [{ area: belt_area, color: 0xcd5aff }]

## The currency tab has 11 Transmutation, 12 Augmentation and nothing else, and the other tab has runes.
tabs : { currency : List(Bag.Picture), runes : List(Bag.Picture) }
tabs = {
	parsed : Try({ currency : List(Bag.Picture), runes : List(Bag.Picture) }, [InvalidJson(Str)])
	parsed = Json.parse(stash_tabs_text)
	parsed.ok_or({ currency: [], runes: [] })
}

## Looks at a tab of the stash with the full bag beside it, and a belt on that an orb can be used on.
look_in_stash : Judge.Memory, List(Bag.Picture) -> Judge.Judged
look_in_stash = |memory, stash| {
	screen = screen_from(full_bag_text)
	lines = screen.lines.append({ text: "Enter keywords here...", left: 1388, top: 2862, right: 1947, bottom: 2921, color: 0x827663 })
	Judge.screen({ ..memory, worn: [worn_linen_belt].keep_oks(Item.parse), pictures: screen.slots }, { ..screen, lines, stash }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
}

# Looking at the tab is enough, without pointing at the orbs in it.
expect texts(look_in_stash(after_wand, tabs.currency)) == ["I've counted your orbs", "11 Transmutation, 12 Augmentation", "Use the outlined Transmutation on your belt, then point there again."]
expect texts(look_in_stash(look_in_stash(after_wand, tabs.currency).memory, tabs.currency)).first() == Ok("Nothing new in this tab")

# The number on a checked stack in the bag, which is 12 now, adds to the one in the tab.
expect {
	number = tabs.currency.get(1).ok_or([]).drop_first(20)
	{ memory, .. } = look_in_stash(after_orb, tabs.currency.append(number))
	stacks = memory.bag.checked.keep_if(|{ item, .. }| item.name == "Orb of Transmutation").map(|{ item, .. }| item.stack_size)
	Judge.orb_places(after_orb).len() == 1 and memory.orbs.transmutation == 23 and stacks == [12]
}

# If it can't be read, the stack is still as big as it was.
expect look_in_stash(after_orb, tabs.currency.append([])).memory.orbs.transmutation == 12

expect texts(look_in_stash(after_wand, tabs.runes)).take_first(2) == ["I've seen your runes", "Lesser Desert, Lesser Storm, Lesser Robust and Lesser Resolve"]

# A rune that was never pointed at is suggested, and outlined while its tab is open.
expect {
	wand = "Item Class: Wands\nRarity: Rare\nFoe Song\nBone Wand\n--------\nSockets: S\n--------\n15% increased Mana Regeneration Rate\n20% increased Mana Recovery from Flasks\n--------\nItem Level: 5"
	profile = { ..test_profile, weights: test_profile.weights.append({ stat: "Gain #% of Damage as Extra Fire Damage", weight: 1 }) }
	{ memory, .. } = look_in_stash(after_wand, tabs.runes)
	screen = screen_from(full_bag_text)
	rune_area = Stash.find(tabs.runes, "Lesser Desert Rune")
	advice = |stash| {
		judged = Judge.screen({ ..memory, worn: [wand].keep_oks(Item.parse) }, { ..screen, stash }, { subject: InFocus, profile, trip: "", look: Look.defaults })
		{ text: texts(judged).last(), is_outlined: judged.card.outlines.any(|{ area, .. }| Ok(area) == rune_area) }
	}
	[tabs.runes, []].map(advice) == [
		{ text: Ok("Put the outlined Lesser Desert Rune in your wand for good: Gain 12% of Damage as Extra Fire Damage."), is_outlined: True },
		{ text: Ok("Put a Lesser Desert Rune from your stash in your wand for good: Gain 12% of Damage as Extra Fire Damage."), is_outlined: False },
	]
}

# Any other tab changes nothing that's remembered.
expect {
	{ memory, .. } = look_in_stash(look_in_stash(after_wand, tabs.currency).memory, tabs.runes)
	other_tab = look_in_stash(memory, Stash.slots.map(|_| List.repeat(0x101010, 20)))
	other_tab.memory == memory and texts(other_tab).take_first(2) == ["Nothing new in this tab", "Point at an item in it, or in your bag, to check it."]
}

# With everything in the tab used up, there's nothing to point at.
expect {
	no_orbs_left = List.map2(Stash.slots, tabs.currency, |{ dimmed, .. }, picture| dimmed.concat(picture.sublist({ start: 12, len: 8 })))
	after_none = look_in_stash(after_wand, no_orbs_left)
	asks = |judged| texts(judged).any(|text| text.starts_with("Point at your orbs"))
	after_none.memory.in_stash.is_counted and asks(look(after_wand, full_bag_text)) and !(asks(look({ ..after_none.memory, worn: after_wand.worn }, full_bag_text)))
}

# It's judged afresh, against the belt that's worn now.
expect bag_outlines(look(wear(after_belt, copied_belt).memory, full_bag_text)) == [{ area: belt_area, color: 0xdcbfb3 }]

# The belt that was checked here is gone, and the one that was worn has its place, so they swapped.
expect {
	judged = look({ ..high_belt, worn: [worn_linen_belt].keep_oks(Item.parse) }, linen_belt_text)
	judged.memory.worn.map(|item| item.name) == ["Good Belt"] and texts(judged).first() == Ok("Sell")
}

# Without a sign of what replaced it, it can't be judged.
expect {
	dressed = { ..after_wand, worn: [worn_linen_belt].keep_oks(Item.parse) }
	screen = screen_from(linen_belt_text)
	first_text = |slots| texts(Judge.screen({ ..dressed, pictures: slots }, { ..screen, slots }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })).first()
	first_text([]) == Ok("You last had this on") and first_text(screen_from(full_bag_text).slots) == Ok("Sell")
}

# With nothing pointed at, a checked belt that left the bag is the one in the slot that changed.
expect {
	screen = screen_from(full_bag_text)
	looked_different = screen.slots.map(|entry| if (entry.slot == "belt") { ..entry, picture: entry.picture.map(|_| 0xffffff) } else entry)
	left_the_bag = { ..high_belt.bag, checked: high_belt.bag.checked.map(|entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }) }
	worn_after = |pictures| look({ ..high_belt, worn: [worn_linen_belt].keep_oks(Item.parse), pictures, bag: left_the_bag }, full_bag_text).memory.worn.map(|item| item.name)
	worn_after(looked_different) == ["Good Belt"] and worn_after(screen.slots) == ["Linen Belt"]
}

# The belt that was taken off can be in its place once it's worn.
expect bag_outlines(look(wear(after_belt, worn_linen_belt).memory, full_bag_text)) == []

# There was less gold here, and the belt is gone.
expect look(after_belt, character_text).memory.bag.checked == []

## What's read when a line of text is on screen, besides what's in the fixture.
look_with : Judge.Memory, Str, { line : Str } -> Judge.Judged
look_with = |memory, text, { line }| {
	screen = screen_from(text)
	lines = screen.lines.append({ text: line, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff })
	Judge.screen(memory, { ..screen, lines }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
}

unchecked_warning = "Some items aren't checked. Point at them first, because one could be an upgrade."

## The full bag in a window, with the belt in it checked and another one worn.
look_in_window : { title : Str, worn : Str } -> Judge.Judged
look_in_window = |{ title, worn }| look_with({ ..after_belt, worn: [worn].keep_oks(Item.parse), pictures: screen_from(full_bag_text).slots }, full_bag_text, { line: title })

# A window's card and outlines are only about what it's for, or name what's for another one.
expect texts(look_in_window({ title: "BUY OR SELL", worn: copied_belt })) == ["Sell the outlined item", unchecked_warning]
expect look_in_window({ title: "BUY OR SELL", worn: copied_belt }).card.outlines == [{ area: belt_area, color: 0xdcbfb3 }]
expect texts(look_in_window({ title: "YOUR OFFER", worn: copied_belt })) == ["Nothing to disenchant yet", "You have 1 to sell.", unchecked_warning]
expect look_in_window({ title: "YOUR OFFER", worn: copied_belt }).card.outlines == []

# The belt is better than nothing, so it isn't for selling.
expect texts(look_in_window({ title: "BUY OR SELL", worn: "" })) == ["Nothing to sell yet", unchecked_warning]

# It could be better than what's worn by now, so that has to be pointed at first.
expect {
	pictures = screen_from(full_bag_text).slots.map(|entry| if (entry.slot == "belt") { ..entry, picture: entry.picture.map(|_| 0xffffff) } else entry)
	changed = look_with({ ..wear(after_belt, copied_belt).memory, pictures }, full_bag_text, { line: "BUY OR SELL" })
	texts(changed) == ["Nothing to sell yet", unchecked_warning, outline_reminder] and bag_outlines(changed) == []
}

# With an orb to make it better than the one that's worn, the belt is kept for that, and outlined like
# the orb.
expect {
	about_belt = |title| {
		pictures = screen_from(full_bag_text).slots
		look_with({ ..after_orb, worn: [copied_belt].keep_oks(Item.parse), pictures }, full_bag_text, { line: title })
	}
	advice = "Use the outlined Transmutation on the outlined Linen Belt, then point there again."
	texts(about_belt("BUY OR SELL")) == ["Nothing to sell yet", unchecked_warning]
		and bag_outlines(about_belt("BUY OR SELL")) == []
		and texts(about_belt("")).contains(advice)
		and bag_outlines(about_belt("")) == [{ area: belt_area, color: 0x78b4ff }, { area: orb_area, color: 0x78b4ff }]
}
expect texts(look({ ..after_orb, worn: [copied_belt].keep_oks(Item.parse) }, linen_belt_text)).take_first(6) == [
	"Upgrade",
	"Linen Belt",
	"One more good stat would beat yours.",
	"31% increased Mana Recovery from Flasks",
	"Score 3.1, yours 4",
	"Use a Transmutation. You last had 1.",
]

# An item that's for the window reads differently from one for another.
expect ["BUY OR SELL", "YOUR OFFER", ""].map(|title| texts(look_with(wear(after_wand, copied_belt).memory, linen_belt_text, { line: title })).first()) == [Ok("Sell here"), Ok("Sell"), Ok("Sell")]

## Lines above a button that buys something, with the price.
sale_lines : List(Str) -> List(Tooltip.Line)
sale_lines = |shown| shown.concat(["2,000", "Y Buy Item"]).map_with_index(|text, index| { text, left: 100, top: 600 + index.to_u32_wrap() * 100, right: 600, bottom: 640 + index.to_u32_wrap() * 100, color: 0xa3a3a3 })

# The belt is for sale here, though the cursor is still where it was.
expect {
	screen = screen_from(linen_belt_text)
	judged = Judge.screen(after_wand, { ..screen, lines: screen.lines.concat(sale_lines([])) }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
	texts(judged).take_first(3) == ["Don't buy yet", "Linen Belt", "It's better, but you need 1477 more gold."] and judged.memory.bag.checked == [] and judged.memory.worn == after_wand.worn
}

# With an orb for it, a cheap one is worth buying even if it's worse than the one that's worn. The orb
# isn't outlined, because it's only for later.
expect {
	screen = screen_from(linen_belt_text)
	lines = screen.lines.map(|line| if (line.text == "523") { ..line, text: "8,001" } else line).concat(sale_lines([]))
	judged = Judge.screen({ ..after_orb, worn: [copied_belt].keep_oks(Item.parse) }, { ..screen, lines }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
	texts(judged).take_first(3) == ["Buy to upgrade", "Linen Belt", "One more good stat would beat yours."] and !(judged.card.outlines.any(|outline| outline.color == 0x78b4ff))
}

# Orbs for sale aren't owned.
expect {
	orbs_for_sale = { ..screen_from(""), lines: sale_lines(["REGAL ORB", "STACK SIZE: 3/20"]) }
	Judge.screen(after_wand, orbs_for_sale, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults }).memory == after_wand
}

after_bench : Judge.Memory
after_bench = look_with(after_belt, full_bag_text, { line: "SALVAGE BENCH" }).memory

expect after_bench == { ..after_belt, can_salvage: True }
expect Judge.from_saved(Judge.to_saved(after_bench)) == after_bench
expect look(after_bench, full_bag_text).memory.can_salvage

# It's only news the first time, and other text about salvaging isn't it.
expect [after_belt, after_bench].map(|memory| texts(look_with(memory, full_bag_text, { line: "Salvage Bench" })).contains("You can salvage, so I'll say when to.")) == [True, False]
expect !(look_with(after_belt, full_bag_text, { line: "Salvage it at the Salvage Bench" }).memory.can_salvage)

# A checked item's outline follows, as well as the card.
expect {
	superior_belt = Item.parse("Item Class: Belts\nRarity: Normal\nSuperior Belt\n--------\nQuality: +5%").map_err(|_| NothingRead)
	checked = Bag.sync(Bag.nothing, { seen: screen_from(linen_belt_text).bag, moment: { gold: "523", trip: "" }, read: superior_belt }).remembered
	colors = |can_salvage| bag_outlines(look({ ..after_wand, bag: checked, can_salvage }, full_bag_text)).map(|outline| outline.color)
	colors(False) == [0x14f0f0] and colors(True) == [0x46dc5f]
}
expect {
	advice = |memory| texts(Judge.copy(memory, "Item Class: Bows\nRarity: Normal\nCrude Bow\n--------\nSockets: S", { profile: test_profile, puts_on: False, look: Look.defaults })).first()
	[after_belt, after_bench].map(advice) == [Ok("Stash"), Ok("Salvage")]
}

expect texts(look(after_wand, regal_orb_text)) == ["Use it", "Regal Orb on Apprentice's Bone Wand of Excitement", "Both stats are good, and it adds a third."]

expect texts(wear(new_memory, copied_belt)).first() == Ok("Remembered as worn")
expect Judge.copy(new_memory, copied_belt, { profile: test_profile, puts_on: False, look: Look.defaults }).memory == new_memory
expect wear(new_memory, copied_orbs).memory.orbs == { ..Verdict.no_orbs, regal: 3 }
expect wear(new_memory, "Item Class: Jewels\nRarity: Magic\nEmerald").memory == new_memory
expect texts(wear(new_memory, "hello")) == ["That isn't an item", "Point at an item first."]

expect Judge.from_saved(Judge.to_saved(after_belt)) == after_belt

# Disenchanting greys the gear out, which says nothing about what's worn.
expect {
	dressed = { ..after_belt, pictures: screen_from(character_text).slots }
	grey = { ..screen_from(character_text), slots: dressed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0x202020) }) }
	disenchanting = { ..grey, lines: grey.lines.append({ text: "YOUR OFFER", left: 946, top: 1646, right: 1234, bottom: 1684, color: 0x735d36 }) }
	after = |screen| Judge.screen(dressed, screen, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults }).memory
	after(disenchanting).worn == dressed.worn and after(disenchanting).pictures == dressed.pictures and after(grey).worn != dressed.worn
}

# The last orb went into the wand, so there's no stack left to point at and count.
expect {
	one_orb = { ..after_wand, worn: wear(new_memory, "Item Class: Wands\nRarity: Normal\nBone Wand\n--------\nGrants Skill: Level 2 Bone Blast").memory.worn, orbs: { ..after_wand.orbs, transmutation: 1 } }
	look(one_orb, worn_wand_text).memory.orbs.transmutation == 0 and look(look(one_orb, worn_wand_text).memory, worn_wand_text).memory.orbs == look(one_orb, worn_wand_text).memory.orbs
}

# Files from before the bag was remembered, from before the visit to a town was, and from before the
# trip was.
expect {
	text = Judge.to_saved(after_belt)
	after_bag = text.split_first(",\"level\":").map_ok(|parts| parts.after).ok_or("")
	without_bag = "{\"level\":${after_bag}"
	without_visit = text.replace_first(",\"trip\":\"\"", "")
	without_trip = text.replace_first("\"trip\":\"\"", "\"town_visit\":\"2026/12/15 21:06:10 30892781 2caa05ff\"")
	[without_bag, without_visit, without_trip].all(|older| older != text and Judge.from_saved(older) == { ..after_belt, bag: Bag.nothing })
}

# A file from before salvaging was remembered.
expect {
	text = Judge.to_saved(after_belt)
	older = text.replace_first("\"can_salvage\":false,", "")
	older != text and Judge.from_saved(older) == after_belt
}

# A file from before the orbs in the stash were told apart from the ones in the bag, which add up to
# the same.
expect {
	in_stash = "\"in_stash\":{\"has_seen_runes\":false,\"is_counted\":false,\"orbs\":{\"augmentation\":0,\"exalted\":0,\"regal\":0,\"transmutation\":0},\"runes\":[]},"
	text = Judge.to_saved(after_orb)
	older = text.replace_first(in_stash, "")
	older != text and Judge.from_saved(older) == after_orb
}

# What's known about the stash is kept, even from before it was remembered that its runes were seen.
expect {
	{ memory, .. } = look_in_stash(look_in_stash(after_wand, tabs.currency).memory, tabs.runes)
	text = Judge.to_saved(memory)
	older = text.replace_first("\"has_seen_runes\":true,", "")
	older != text and [text, older].map(Judge.from_saved) == [memory, memory]
}

## A look at a screen for the status, whatever the cursor is on.
ask_status : Judge.Memory, Judge.Screen -> Judge.Judged
ask_status = |memory, screen| Judge.screen(memory, screen, { subject: Status, profile: test_profile, trip: "", look: Look.defaults })

# Asking for the status remembers as much as looking does, and leaves picking a modifier alone.
expect [linen_belt_text, worn_wand_text, full_bag_text, regal_orb_text, forgemark_material_text, picking_modifier_text].all(|text| ask_status(after_orb, screen_from(text)).memory == look(after_orb, text).memory)

# Nothing is said about what the tooltip hides here. The belt under the cursor counts as checked, and the
# stack behind the tooltip is still there.
expect {
	dressed = { ..after_orb, worn: [copied_belt].keep_oks(Item.parse), bag: after_stack("Orb of Transmutation\n--------\nStack Size: 1/40").bag }
	judged = ask_status({ ..dressed, orbs: Verdict.no_orbs }, screen_from(linen_belt_text))
	texts(judged).first() == Ok("What to do next") and texts(judged).last() == Ok("You have 1 to sell.") and bag_outlines(judged) == [{ area: belt_area, color: 0xdcbfb3 }]
}

# With the inventory closed, it goes by what was remembered, until that's from an earlier trip. Looking
# says the same when there's nothing else to look at.
expect {
	dressed = { ..after_belt, worn: [copied_belt].keep_oks(Item.parse), in_stash: { ..after_belt.in_stash, is_counted: True } }
	card_on = |trip, subject| Judge.screen(dressed, Judge.unreadable, { subject, profile: test_profile, trip, look: Look.defaults })
	[card_on("", Status), card_on("", InFocus), card_on("next", Status)].map(texts) == [
		["What to do next, from memory", "You have 1 to sell."],
		["What to do next, from memory", "You have 1 to sell."],
		["Nothing to do that I know of", "Look again with just your inventory open to be sure."],
	]
}

expect {
	judged = ask_status({ ..after_orb, worn: [worn_linen_belt].keep_oks(Item.parse) }, { ..Judge.unreadable, width: 5120 })
	texts(judged).get(1) == Ok("Use a Transmutation on your belt, then point there again. You last had 1.") and judged.card.outlines == []
}

# A window or stash tab doesn't change what the status is about.
expect {
	dressed = { ..after_belt, worn: [copied_belt].keep_oks(Item.parse), pictures: screen_from(full_bag_text).slots }
	full_bag = screen_from(full_bag_text)
	titled = |title| { ..full_bag, lines: full_bag.lines.append({ text: title, left: 100, top: 1500, right: 400, bottom: 1540, color: 0xffffff }) }
	["YOUR OFFER", "Enter keywords here...", ""].map(|title| ask_status(dressed, titled(title)).card).all(|card| card == look(dressed, full_bag_text).card)
}

# A file from before gear pictures were kept.
expect Judge.from_saved("{\"level\":8,\"orbs\":{\"augmentation\":1,\"exalted\":0,\"regal\":0,\"transmutation\":2},\"worn\":[\"${copied_belt.replace_each("\n", "\\n")}\"]}") == {
	level: 8,
	area: Err(Unsure),
	orbs: { transmutation: 2, augmentation: 1, regal: 0, exalted: 0 },
	in_stash: { orbs: { transmutation: 2, augmentation: 1, regal: 0, exalted: 0 }, runes: [], is_counted: False, has_seen_runes: False },
	worn: wear(new_memory, copied_belt).memory.worn,
	pictures: [],
	bag: Bag.nothing,
	can_salvage: False,
}

## Wearing a yellow wand, which is what's in its slot on these screens.
with_yellow_wand : Str -> Judge.Memory
with_yellow_wand = |stats| { ..new_memory, worn: ["Item Class: Wands\nRarity: Rare\nDoom Song\nBone Wand\n--------\n${stats}"].keep_oks(Item.parse), pictures: screen_from(forgemark_material_text).slots }

# The wand is outlined, and the material counts as checked from then on.
expect {
	judged = look(with_yellow_wand("20% increased Mana Regeneration Rate"), forgemark_material_text)
	texts(judged) == ["Use it", "Crimson Copper on Doom Song", "Mark its 20% increased Mana Regeneration Rate. Reforging raises that a tier. An item can only be reforged once, so look again before you pick."] and judged.card.outlines == [{ area: { left: 3285, top: 524, right: 3608, bottom: 1138 }, color: 0x78b4ff }] and judged.memory.bag.checked.map(|entry| entry.item.name) == ["Crimson Copper"]
}

# In the bag, it's outlined in the colour its card had.
expect {
	advice = |memory| {
		{ memory: after, .. } = look(memory, forgemark_material_text)
		screen = screen_from(forgemark_material_text)
		looked = Judge.screen(after, { ..screen, lines: screen.lines.keep_if(|line| line.top > 2780) }, { subject: InFocus, profile: test_profile, trip: "", look: Look.defaults })
		bag_outlines(looked).map(|{ color, .. }| color)
	}
	[with_yellow_wand("20% increased Mana Regeneration Rate"), with_yellow_wand("+5 to Accuracy")].map(advice) == [[0x78b4ff], [0x14f0f0]]
}

# What's worn may have changed, so it isn't suggested.
expect {
	changed = with_yellow_wand("20% increased Mana Regeneration Rate")
	judged = look({ ..changed, pictures: changed.pictures.map(|entry| { ..entry, picture: entry.picture.map(|_| 0xffffff) }) }, forgemark_material_text)
	texts(judged).first() == Ok("Stash") and texts(judged).last() == Ok(outline_reminder)
}

# Picking a modifier changes nothing that's remembered. The item scores the same as in its ordinary
# tooltip, where the two that regenerate mana are added up.
expect {
	worse = with_yellow_wand("26% increased Mana Regeneration Rate")
	better = with_yellow_wand("25% increased Mana Regeneration Rate")
	[worse, better].map(|memory| texts(look(memory, picking_modifier_text))) == [
		["It's worse than yours", "Pain Cry", "Score 12.5, yours 13. An item can only be reforged once. If you still want to, pick 17% Increased Mana Regeneration Rate."],
		["Pick this", "Pain Cry", "17% Increased Mana Regeneration Rate. It's worth the most to this build."],
	] and look(worse, picking_modifier_text).memory == worse
}
expect texts(look(new_memory, picking_modifier_text)).last() == Ok(outline_reminder)
