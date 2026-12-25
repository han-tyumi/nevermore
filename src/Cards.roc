import pf.Overlay

import Age
import Build
import Charms
import Color
import Fixture
import Flask
import Forgemark
import Gamble
import Gems
import Item
import Kind
import Level
import Look
import Next
import Options
import Play
import Resistances
import Resisted
import Runes
import Settings
import Skill
import Start
import Support
import Upgrade
import Verdict
import Worn

## The wording and colours of the cards.
Cards :: [].{

	## Says why no build can be used, in a way that shows how to fix it.
	build_failure : Build.Failure -> Overlay.Card
	build_failure = |failure|
		match failure {
			NoBuildPicked => message("No build picked", "Pick one in the game's build planner.")
			Unusable({ file, problem }) =>
				match problem {
					NoFile => message("I can't find your build file", file)
					NoSection => message(
						"I don't know your build",
						"Pick one in the game that has a \"nevermore\" section.",
					)
					NotJson => message(
						"Your build file isn't valid JSON",
						"Check ${file} for a missing comma, quote or bracket.",
					)
					Missing(_)
					| WrongType(_)
					| UnknownClass(_)
					| UnknownField(_)
					| UnweightedStat(_)
					| UnknownSupport(_)
					| UnknownSkill(_)
					| OldPlay(_) =>
						message("Fix the nevermore section of ${file}", describe(problem))
				}
		}

	## For starting Nevermore a second time.
	already_running : Overlay.Card
	already_running = message(
		"Nevermore is already running",
		"To close it, use its icon near the clock. It may be behind the arrow there.",
	)

	## Says what's wrong with settings.json, and what to do once it's fixed. Nevermore doesn't start
	## until it's right, because a shortcut that isn't there can't be pressed to find out. Once it's
	## running, it carries on with the settings from before.
	settings_failure : Settings.Problem, Str -> Overlay.Card
	settings_failure = |problem, then_do|
		match problem {
			NotJson => message(
				"Your settings file isn't valid JSON",
				"Check settings.json for a missing comma, quote or bracket, then ${then_do}.",
			)
			Missing(_)
			| WrongType(_)
			| UnknownField(_)
			| UnknownKeys(_)
			| NeededElsewhere(_)
			| SpoilsPaste(_)
			| KeysUsedTwice(_)
			| NotAColor(_)
			| NotAGameColor(_)
			| OutOfRange(_) =>
				card([
					heading("Fix settings.json"),
					body(describe_setting(problem), muted),
					body("Then ${then_do}.", muted),
				])
		}

	## For a shortcut another program has. The second text says what to do once it's changed.
	shortcut_taken : Str, Str -> Overlay.Card
	shortcut_taken = |keys, then_do| {
		advice = "Another program has this shortcut."
			.concat(" Choose a different one in settings.json, then ${then_do}.")
		message("${keys} is taken", advice)
	}

	## For when settings.json can't be opened to edit.
	settings_not_opened : Overlay.Card
	settings_not_opened = message(
		"I couldn't open your settings file",
		"It belongs at %LOCALAPPDATA%/Nevermore/settings.json.",
	)

	## The item filter only changes when it's updated, so a new look isn't in it yet.
	settings_used : { look_changed : Bool } -> Overlay.Card
	settings_used = |{ look_changed }|
		message(
			"Your settings are in use",
			if (look_changed) "Update your item filter too, so it matches." else "",
		)

	## Shown briefly once the last card is marked to look at later.
	marked : Overlay.Card
	marked = { ..card([heading("Marked to look at later")]), seconds: 2 }

	## Why the last card can't be marked.
	Unmarkable : [RecordingIsOff, NoCardYet, NotRecorded]

	## Why the last card couldn't be marked, and how to make it work.
	mark_failure : Unmarkable -> Overlay.Card
	mark_failure = |problem|
		match problem {
			RecordingIsOff => message(
				"Recording is off",
				"Set record_presses to true in settings.json, and save it.",
			)
			NoCardYet => message(
				"No card to mark yet",
				"Press this after a card that looks wrong, or that you aren't sure about.",
			)
			NotRecorded => message(
				"I can't mark that card",
				"Its recording is gone, or couldn't be saved. The disk may be full.",
			)
		}

	## What a copied search looks for, given the stats in it, most valuable first.
	search_copied : List(Str) -> Overlay.Card
	search_copied = |stats|
		card([
			heading("Search copied"),
			body(what_search_finds(stats), muted),
			tip("Paste it where a seller or your stash says \"Enter keywords here\"."),
		])

	## The card after a try at pasting a search with the given stats. A pasted one says what it
	## looks for, as [Cards.search_copied] does. Nothing tells whether the cursor was in a search
	## box, so the card says where it has to be.
	paste_result : Try({}, [NotInFront]), List(Str) -> Overlay.Card
	paste_result = |pasted, stats|
		match pasted {
			Ok({}) =>
				card([
					heading("Search pasted"),
					body(what_search_finds(stats), muted),
					tip("Nothing there? Put the cursor in the game's search box and press again."),
				])
			Err(NotInFront) => Cards.search_failure(NotInFront)
		}

	## Why no search was copied or pasted.
	SearchFailure : [NoGear, NotCopied, NotInFront]

	## Why no search was copied or pasted, and what to do about it.
	search_failure : SearchFailure -> Overlay.Card
	search_failure = |problem|
		match problem {
			NoGear =>
				message("Your build names no gear", "Add the kinds it wears to its build file.")
			NotCopied =>
				message("I couldn't copy the search", "The clipboard may be busy. Try again.")
			NotInFront => message(
				"Open the game's search box first",
				"Put the cursor in it, then press again to paste the search.",
			)
		}

	## What the colour of an outline stands for.
	Meaning : [
		ToWear,
		ToEquip,
		ToKeep,
		ToIdentify,
		ToUse,
		ToUpgrade,
		ToSell,
		ToDisenchant,
		ToSalvage,
		ToStash,
		ToDecide,
		ToPointAt,
		NotForBuild,
	]

	## Where an outlined item stands, which is what the style of an outline stands for. What a card
	## says to do now is said in its text too. A verdict may change when it goes by something that
	## has to be looked at again. What isn't checked only goes by a picture, or by nothing at all.
	Standing : [DoNow, Settled, MayChange, NotChecked]

	## What an outline stands for.
	Mark : { meaning : Meaning, standing : Standing }

	## How many there are of what an outline stands for.
	Count : { meaning : Meaning, standing : Standing, count : U64, color : U32 }

	## How many checked items there are to do something with.
	ToDo : { action : Verdict.Action, standing : Standing, count : U64 }

	## An item in the bag to outline for what to do with it.
	InBag : { area : Overlay.ScreenArea, action : Verdict.Action, standing : Standing }

	## A card while it's made, for [Cards.finished] to turn into the one to show. It knows what its
	## lines explain, what it outlines and which of the game's options it suggests, so nothing has
	## to be found by its words. The counts are said even when nothing in sight is outlined for
	## them.
	Draft : {
		lines : List(Overlay.Line),
		explains : List(Mark),
		counts : List(Count),
		outlines : List({ area : Overlay.ScreenArea, mark : Mark, color : U32 }),
		suggests : List(Str),
	}

	## For a press with nothing pointed at, and nothing else to say.
	nothing : Draft
	nothing = draft_message("Nothing to judge", "Point at an item first.")

	## HDR changes the colours in a picture of the game, and those tell how rare an item is.
	hdr_is_on : Overlay.Card
	hdr_is_on = message(
		"I can't read the game with HDR on",
		"Turn HDR off in the game's options, or use a shortcut that copies the item.",
	)

	## For copied text that isn't an item.
	not_an_item : Draft
	not_an_item = draft_message("That isn't an item", "Point at an item first.")

	## Why the item pointed at can't be read, and what to do about it.
	unreadable : [ShowsRanges, Unclear] -> Draft
	unreadable = |problem|
		match problem {
			ShowsRanges => draft_message("I can't read roll ranges", "Hide those first.")
			Unclear => draft_message(
				"I can't read all of it",
				"Move off it and back, then try again.",
			)
		}

	## For an item in the crafting menu, while a modifier is being picked, that can't be read.
	unreadable_to_pick : Draft
	unreadable_to_pick = draft_message("I can't read all of it", "Go back, then try again.")

	## For an item in the bag that was last seen worn, when the gear in sight can't say if it still
	## is.
	last_worn : Draft
	last_worn = draft_message(
		"You last had this on",
		"If you took it off, point at what you're wearing now.",
	)

	## For a start without what was remembered, because it couldn't be read. It's kept under the
	## name it was given, if it could be.
	started_afresh : Try(Str, [NotKept]) -> Overlay.Card
	started_afresh = |kept|
		match kept {
			Ok(name) => message(
				"I've started afresh",
				"I couldn't read what I remembered. It's kept as ${name}.",
			)
			Err(NotKept) => {
				why = "I couldn't read what I remembered, so I'm leaving it alone."
					.concat(" What I learn now is forgotten when Nevermore closes.")
				message("I've started afresh", why)
			}
		}

	## How bringing the item filter up to date went. The name is the filter's.
	FilterUpdate : [NotFound, NoMarkers, AlreadyMatched(Str), Updated, NotWritten(Str)]

	## Says how bringing the item filter up to date went, and what to do next.
	filter_update : FilterUpdate -> Overlay.Card
	filter_update = |update|
		match update {
			NotFound => message(
				"I can't find your item filter",
				"Pick one in the game's options that's on this computer.",
			)
			NoMarkers => message(
				"I can't change this filter",
				"It needs lines that mark where my rules go.",
			)
			AlreadyMatched(name) => message(
				"Your filter already matches your build and settings",
				name,
			)
			Updated => message(
				"Your filter now matches your build and settings",
				"Reload it in the game's options.",
			)
			NotWritten(name) => message("I couldn't save your filter", name)
		}

	## For an item that's worn. A new one is remembered as worn from now on. The orb to use on it
	## comes with how old its count is. The crafting menu is where to say that there's none.
	worn : {
		name : Str,
		class : Kind.Class,
		is_new : Bool,
		is_crafting : Bool,
		orb_tip : Verdict.OrbTip,
		count_age : Age.Known,
	} -> Draft
	worn = |{ name, class, is_new, is_crafting, orb_tip, count_age }| {
		is_done = is_crafting and orb_tip.is_err()
		title = match (is_new, Kind.is_flask(class)) {
			(True, False) => "Remembered as worn"
			(True, True) => "Remembered as equipped"
			(False, False) => "You're wearing this"
			(False, True) => "You have this equipped"
		}
		draft(
			[
				heading(title),
				body(name, muted),
				tip(
					if is_done {
						"Nothing more to use on its stats for now."
					} else {
						use_orb(orb_tip, count_age)
					},
				),
			],
			explained_by_tip(orb_tip),
		)
	}

	## Adds the resistances to a card, and which of fire, cold and lightning is lowest. One that
	## couldn't be read now is the one last seen, with the same gear, and how long ago that was. For
	## one that isn't known at all, it says where else on the character screen it is.
	with_resistances :
		Draft,
		{
			known : Resisted.Known,
			unread : List(Resisted.Damage),
			age : Age.Known,
			target : Try({ percent : I64, place : Str }, [Unsure]),
		} -> Draft
	with_resistances = |shown, { known, unread, age, target }| {
		last_seen = passed(age).map_ok(|when| " last seen ${when_words(when)}") ?? " last seen"
		percents = Resisted.every_damage.map(
			|damage| {
				name = damage_word(damage)
				match known.find_first(|entry| entry.damage == damage) {
					Ok({ percent, .. }) if unread.contains(damage) =>
						"${name} ${percent.to_str()}%${last_seen}"
					Ok({ percent, .. }) => "${name} ${percent.to_str()}%"
					Err(_) => "${name} ?"
				}
			},
		)
		lowest = match Resisted.lowest(known) {
			Err(NoneKnown) => ""
			Ok({ damages, percent }) => {
				aim = match target {
					Ok(least) if percent < least.percent =>
						" Aim for ${least.percent.to_str()}% ${least.place}."
					_ => ""
				}
				" Lowest: ${joined(damages.map(damage_word))}.${aim}"
			}
		}
		missing = if known.len() == Resisted.every_damage.len() {
			""
		} else {
			" For each ?, scroll the stats down to Resistances and look again."
		}
		{
			..shown,
			lines: shown.lines.append(
				body("Resistances: ${Str.join_with(percents, ", ")}.${lowest}${missing}", plain),
			),
		}
	}

	## Adds the rune to put in the item that the card is about.
	with_rune : Draft, Runes.Tip -> Draft
	with_rune = |shown, { rune, damage, age, is_surely_empty }| {
		put_in = if is_surely_empty {
			"Put a ${rune} in its socket"
		} else {
			"If its socket is empty, put a ${rune} in it"
		}
		lowest = lowest_words([damage])
		{ ..shown, lines: shown.lines.append(tip("${put_in}. ${lowest}${read_resistances(age)}")) }
	}

	## Says why to look at the resistances before putting a rune in the item that the card is about.
	look_before_rune :
		Draft, { why : Resistances.WhyLook, is_surely_empty : Bool } -> Draft
	look_before_rune = |shown, { why, is_surely_empty }| {
		socket = if (is_surely_empty) "its socket" else "its socket if that's empty"
		said = "${look_at_resistances(why)}, so I can pick a rune for ${socket}."
		{ ..shown, lines: shown.lines.append(tip(said)) }
	}

	## Adds how long ago the skills that the card goes by were seen, unless that was just now.
	with_skills_age : Draft, Age.Known -> Draft
	with_skills_age = |shown, age| {
		said = age_words(
			age,
			{ read: "I last saw your skills", look_again: skills_open },
		)
		{ ..shown, lines: shown.lines.concat(card([body(said, plain)]).lines) }
	}

	## Adds how long ago the room for supports was read, for a card that goes by that.
	with_room_age : Draft, Age.Known -> Draft
	with_room_age = |shown, age| {
		said = age_words(
			age,
			{ read: "I last saw your room for supports", look_again: skills_open },
		)
		{ ..shown, lines: shown.lines.concat(card([body(said, plain)]).lines) }
	}

	## Says that an item goes by the name of its base.
	with_unread_name : Draft -> Draft
	with_unread_name = |shown| {
		said = "I couldn't read its own name, so I went by the rest of it."
		{ ..shown, lines: shown.lines.append(tip(said)) }
	}

	## Adds a line on why to use another item on screen.
	with_reason : Draft, { item : Str, reason : Verdict.Reason } -> Draft
	with_reason = |shown, { item, reason }|
		{
			..shown,
			lines: shown.lines
				.append(body("${item}: ${reason_words(reason)}", plain))
				.concat(to_choose_from(reason)),
		}

	## How much of the gear and bag is on screen. A tooltip can hide part of it.
	SeenNow : [Everything({ free_squares : U64 }), Part, Nothing]

	## How many of an orb there are, and how old that count is.
	CountedOrb : { orb : Verdict.Orb, count : U64, age : Age.Known }

	## Says what to do next and what the checked items are for, or how things are when there's
	## nothing to do. The items that aren't for this build were never checked, so it isn't known
	## what else to do with them. From memory, it says how long ago the gear was seen, if what it
	## says depends on that.
	status : {
		steps : List(Next.Step),
		to_do : List(ToDo),
		not_for_build : U64,
		seen_now : SeenNow,
		gear_age : Age.Known,
		level : Level.Known,
		orbs : List(CountedOrb),
		play : Try(Play.Rotation, [NothingPlanned]),
		waits : List(Start.Need),
		look : Look.Choices,
	} -> Draft
	status = |about| {
		{ steps, to_do, not_for_build, seen_now, gear_age, .. } = about
		{ level, orbs, play, waits, look, .. } = about
		in_bag = said_to_do(to_do)
		if !steps.is_empty() or !in_bag.is_empty() or not_for_build > 0 {
			title = if (seen_now == Nothing) "What to do next, from memory" else "What to do next"
			goes_by_gear = !in_bag.is_empty() or steps.any(is_about_gear)
			gear_seen = if seen_now == Nothing and goes_by_gear {
				gear_age_words(gear_age)
			} else {
				""
			}
			to_count = |{ action, standing, count }|
				meaning_of(action).map_ok(
					|meaning| { meaning, standing, count, color: action_color(action, look) },
				)
			shown = draft(
				[heading(title)]
					.concat(steps.map(|step| step_line(step, look)))
					.append(body(gear_seen, muted))
					.append(body(if (look.shows_color_key) "" else in_bag, plain))
					.append(body(outlined_to_check(not_for_build), sell_color)),
				steps.join_map(explained_by_step)
					.concat(if (not_for_build > 0) [likely_to_sell] else []),
			)
			{ ..shown, counts: to_do.drop_if(|{ count, .. }| count == 0).keep_oks(to_count) }
		} else {
			known_level = match level {
				Ok(known) => "Level ${known.to_str()}"
				Err(UnknownLevel) => "I'll know your level once you level up"
			}
			how_things_are = |title, seen|
				draft(
					[heading(title)]
						.concat(seen.map(|text| body(text, muted)))
						.append(body(last_counted(orbs), muted))
						.concat(play.map_ok(skills_in_short) ?? [])
						.append(body(play_changes(waits), muted)),
					[],
				)
			match seen_now {
				Everything({ free_squares }) => how_things_are(
					"Nothing to do right now",
					["${known_level}, ${free_squares.to_str()} of 60 bag squares free"],
				)
				Part => how_things_are(
					"Nothing to do that I can see",
					["The tooltip is over some of your gear or bag.", known_level],
				)
				Nothing => draft_message(
					"Nothing to do that I know of",
					"Look again with just your inventory open to be sure.",
				)
			}
		}
	}

	## Says how to play: the rule first, if the build has one, then what each case is and how to
	## tell it, with its skills in order and how to use them, and then what the others are for.
	## Last, what the next change of play waits for, if it isn't a level.
	skills_to_use : Play.Rotation, { level : U64, waits : List(Start.Need) } -> Draft
	skills_to_use = |{ rule, against, others }, { level, waits }| {
		said = |{ skill, how }| how.map_ok(|words| "${skill}: ${words}") ?? skill
		numbered_step = |step, index| body("${(index + 1).to_str()}. ${said(step)}", plain)
		case_lines = |{ what, seen_as, use }| {
			told_by = seen_as.map_ok(|words| ": ${words}") ?? ""
			[subheading("${what}${told_by}")].concat(use.map_with_index(numbered_step))
		}
		other_lines =
			if others.is_empty() {
				[]
			} else {
				[subheading("Other skills")].concat(others.map(|step| body(said(step), plain)))
			}
		draft(
			[heading("Skills to use at level ${level.to_str()}"), body(rule ?? "", plain)]
				.concat(against.join_map(case_lines))
				.concat(other_lines)
				.append(body(play_changes(waits), muted)),
			[],
		)
	}

	## What can be told from a stash tab.
	Found : [Orbs(Verdict.Orbs), Runes(List(Str)), NothingKnown]

	## Says what the open stash tab showed, and what to do with it.
	stash_tab : {
		found : Found,
		is_new : Bool,
		steps : List(Next.Step),
		look : Look.Choices,
	} -> Draft
	stash_tab = |{ found, is_new, steps, look }| {
		unless_empty = |list, otherwise| if (list.is_empty()) otherwise else list
		{ title, detail } = match found {
			Orbs(orbs) => {
				title: Ok("I've counted your orbs"),
				detail: unless_empty(counted(orbs), "You have none that I use."),
			}
			Runes(runes) => {
				title: Ok("I've seen your runes"),
				detail: unless_empty(
					joined(runes.map(|rune| rune.drop_suffix(" Rune"))),
					"You have none that I know.",
				),
			}
			NothingKnown => {
				title: Err(NothingFound),
				detail: "Point at an item in it, or in your bag, to check it.",
			}
		}
		headings = match title {
			_ if !is_new => [heading("Nothing new in this tab")]
			Ok(found_title) => [heading(found_title)]
			Err(NothingFound) => []
		}
		draft(
			headings.append(body(detail, muted)).concat(steps.map(|step| step_line(step, look))),
			steps.join_map(explained_by_step),
		)
	}

	## Says how many checked items are for the window that's open, or which other one to go to. The
	## ones that aren't for this build could be for either.
	for_window : {
		action : Verdict.Action,
		count : U64,
		for_others : List({ action : Verdict.Action, count : U64 }),
		has_more_to_check : Bool,
		has_unchecked : Bool,
		not_for_build : U64,
		look : Look.Choices,
	} -> Draft
	for_window = |window| {
		{ action, count, for_others, has_more_to_check, .. } = window
		{ has_unchecked, not_for_build, look, .. } = window
		lowercase = action_word(action).with_ascii_lowercased()
		title = if count == 1 {
			"${action_word(action)} the outlined item"
		} else if count > 1 {
			"${action_word(action)} the ${count.to_str()} outlined items"
		} else if has_more_to_check {
			"Nothing to ${lowercase} yet"
		} else {
			"Nothing left to ${lowercase}"
		}
		others = you_have(for_others)
		draft(
			[
				{ ..heading(title), color: if (count > 0) action_color(action, look) else plain },
				body(if (count > 0) "" else others, plain),
				body(if (has_unchecked) unchecked_warning else could_go_here(not_for_build), plain),
			],
			if (count > 0) explained_by(action) else [],
		)
	}

	## An item that's for the window that's open has to read differently from one for another. An
	## unidentified item has no score, because its stats aren't known yet. Neither has anything but
	## gear, because it isn't compared. The score of what's worn can be out of date when it can't be
	## seen, and so can the count of the orb to use.
	verdict :
		Item,
		Verdict,
		{
			look : Look.Choices,
			is_for_window : Bool,
			can_see_worn : Bool,
			count_age : Age.Known,
		} -> Draft
	verdict = |item, verdict_on_it, { look, is_for_window, can_see_worn, count_age }| {
		{ action, score, worn_score, .. } = verdict_on_it
		meaning = meaning_for(action, item.class)
		word = if (meaning == Ok(ToEquip)) "Equip" else action_word(action)
		title = if (is_for_window) "${word} here" else word
		yours = if (Kind.is_flask(item.class)) "yours" else "what you're wearing"
		is_compared = item.is_identified and Kind.is_gear(item.class)
		is_scored = is_compared and (score > 0 or worn_score > 0)
		from = if (can_see_worn) "" else " from memory"
		scores = match item.flask {
			Ok(flask) if is_scored =>
				flask_words(flask, { worn: verdict_on_it.worn_flask, class: item.class, from })
			_ if is_scored => "Score ${short(score)}, yours ${short(worn_score)}${from}"
			_ => ""
		}
		better_find =
			verdict_on_it.better_find.map_ok(|name| "${name} in your bag is better still.") ?? ""
		said = [
			headline(title, action_color(action, look)),
			body(item.name, muted),
			body(reason_beside(verdict_on_it.reason, { yours: yours }), plain),
		].concat(to_choose_from(verdict_on_it.reason)).concat([
			body(verdict_on_it.resistance.map_ok(change_words) ?? "", plain),
			body(better_find, plain),
			body(taking_off(verdict_on_it.takes_off), plain),
		])
		stats = verdict_on_it.good_stats.map(|stat| body(stat, stat_color))
		orb_tip = tip(use_orb(verdict_on_it.orb_tip, count_age))
		draft(
			said.concat(stats).append(body(scores, muted)).append(orb_tip),
			(meaning.map_ok(said_to_do_so) ?? []).concat(explained_by_tip(verdict_on_it.orb_tip)),
		)
	}

	## Says which uncut gem makes a skill in the build plan. When a skill gem is cut, the game lists
	## the skills of spirit gems too, but picking one does nothing.
	planned_gem : {
		name : Str,
		uncut_gem : [SkillGem, SpiritGem],
		level : U64,
		note : Try(Str, [NoNote]),
	} -> Draft
	planned_gem = |{ name, uncut_gem, level, note }| {
		{ title, warning } = match uncut_gem {
			SkillGem => { title: "Uncut Skill Gem", warning: "" }
			SpiritGem => {
				title: "Uncut Spirit Gem",
				warning: " An Uncut Skill Gem lists it too, but can't make it.",
			}
		}
		draft(
			[
				headline(title, other_action_color(Use)),
				body(name, muted),
				body("Cut it from one of level ${level.to_str()} or higher.${warning}", plain),
			].concat(note.map_ok(|said| [body(said, plain)]) ?? []),
			[],
		)
	}

	## Says whether the skill that's pointed at is the one to spend an uncut gem on, or else which
	## one is.
	pick_skill : Str, { use : Try(Gems.Use, [NotSeen, NoneBelow]), gem_level : U64 } -> Draft
	pick_skill = |name, { use, gem_level }| {
		say = |skill, why|
			if Skill.is_same(skill, name) {
				advise(name, { action: PickThis, reason: why })
			} else {
				pick_another(Skill.readable(skill), { instead_of: name, why })
			}
		match use {
			Ok(Cut(skill)) => say(skill, not_had)
			Ok(Level({ skill, why, .. })) => say(skill, why_level(why))
			Err(NoneBelow) => advise(
				name,
				{ action: DontPickOne, reason: reason_words(NoneBelow(gem_level)) },
			)
			Err(NotSeen) => advise(name, { action: LookAgain, reason: reason_words(SeeSkills) })
		}
	}

	## Says whether the support that's pointed at is the one to pick for a skill, or else which one
	## is.
	pick_support : Str, Support.Picked -> Draft
	pick_support = |name, { best, standing }|
		match best {
			Err(why) =>
				advise(name, { action: DontPickOne, reason: reason_words(NoSupportToMake(why)) })
			Ok({ support, skill, takes, .. }) => {
				named = Skill.readable(skill)
				comes_first = "It comes first in ${named}."
				say = |why| pick_another(support, { instead_of: name, why: why })
				match standing {
					Best({ next }) => {
						then = match next {
							Ok(other) => " If it's in there already, pick ${other}."
							Err(NoneNext) => ""
						}
						reason = "${comes_first}${then}${takes_words(takes)}"
						advise(name, { action: PickThis, reason })
					}
					After(others) =>
						say("If ${named} has ${joined(others)}, pick ${name}.")
					TooWeakFor(lacking) =>
						say("${comes_first} ${name} needs ${short_words(lacking)}.")
					NotNow => say(comes_first)
				}
			}
		}

	## Whether to take the charm that's pointed at from a reward, or which one to take instead. Only
	## the one that's pointed at can be read.
	charm_offer : Str, Charms.Choice -> Draft
	charm_offer = |name, choice|
		match choice {
			TakeIt({ lowest, age }) => {
				why = "${lowest_words(lowest)}${read_resistances(age)}"
				shown = advise(name, { action: PickThis, reason: why })
				{ ..shown, lines: shown.lines.append(body(charm_use, plain)) }
			}
			TakeAnother({ lowest, age }) => {
				wanted = "${Str.join_with(lowest.map(damage_word), " or ")} resistance charm"
				draft(
					[
						headline("Pick the ${wanted}", other_action_color(PickThis)),
						body("Not ${name}", muted),
						body("${lowest_words(lowest)}${read_resistances(age)}", plain),
						body("If there's none for that, this one will do.", plain),
					],
					[],
				)
			}
			LookFirst(why) => {
				reason = "${look_at_resistances(why)}, so I can say which charm to take."
				advise(name, { action: LookAgain, reason })
			}
		}

	## Whether to take the rune that's pointed at from a reward, or which one to take instead.
	rune_offer : Str, { choice : Runes.Choice, needs_socket : Bool } -> Draft
	rune_offer = |name, { choice, needs_socket }| {
		{ use, title, about, fallback } = match choice {
			TakeIt(best) => {
				use: best,
				title: action_word(PickThis),
				about: name,
				fallback: "",
			}
			TakeAnother({ better, has_use }) => {
				then = if (has_use) "this one will do" else "look at the others"
				{
					use: better,
					title: "Pick the ${better.rune}",
					about: "Not ${name}",
					fallback: "If it isn't there, ${then}.",
				}
			}
		}
		for_gear = "${Worn.your(use.gear)}: ${use.stat}."
		{ place, add_socket } = if needs_socket {
			{
				place: "For a socket in ${for_gear}",
				add_socket: "An Artificer's Orb adds one. Keep the rune until then.",
			}
		} else {
			{ place: "For ${for_gear}", add_socket: "" }
		}
		lowest = Runes.raised_by(use.stat).map_ok(|damage| lowest_words([damage])) ?? ""
		said = |went_by|
			draft(
				[headline(title, other_action_color(PickThis)), body(about, muted)].concat(
					[place, went_by, add_socket, fallback].map(|text| body(text, plain)),
				),
				[],
			)
		match use.basis {
			NoResistance => said("")
			Lowest(age) => said("${lowest}${read_resistances(age)}")
			LookFirst(why) => {
				reason = "${look_at_resistances(why)}, so I can say which rune to take."
				advise(name, { action: LookAgain, reason })
			}
		}
	}

	## Whether to use the orb picked in the crafting menu on the item in it.
	crafting : {
		orb : Str,
		item : Str,
		advice : { action : Verdict.Action, reason : Upgrade.Reason },
	} -> Draft
	crafting = |{ orb, item, advice }|
		advise("${orb} on ${item}", { action: advice.action, reason: craft_words(advice.reason) })

	## Where to use a forgemark material, or what to keep it for.
	forgemark : {
		material : Str,
		target : Try(Str, [NoneFits]),
		action : Verdict.Action,
		reason : Forgemark.Reason,
	} -> Draft
	forgemark = |{ material, target, action, reason }|
		advise(
			target.map_ok(|item| "${material} on ${item}") ?? material,
			{ action, reason: forgemark_words(reason) },
		)

	## Which modifier to mark on an item, if any.
	pick : Str, { action : Verdict.Action, reason : Forgemark.PickReason } -> Draft
	pick = |item, { action, reason }| advise(item, { action, reason: pick_words(reason) })

	## Says whether a random item that's for sale is worth the gold.
	random_item :
		Str,
		{
			action : Verdict.Action,
			reason : Gamble.Reason,
			look : Look.Choices,
		} -> Draft
	random_item = |name, { action, reason, look }|
		draft(
			[
				headline(action_word(action), action_color(action, look)),
				body(name, muted),
				body(gamble_words(reason), plain),
			],
			explained_by(action),
		)

	## Says which of a seller's random items is worth a try, if any. The prices can't be seen until
	## one is pointed at.
	random_items :
		Try({ weak : Gamble.Weak, most_gold : U64 }, [NoneWeak]),
		{
			is_sure : Bool,
			has_unchecked : Bool,
		} -> Draft
	random_items = |found, { is_sure, has_unchecked }|
		match found {
			Ok({ weak, most_gold }) => {
				price = "${most_gold.to_str()} gold or less"
				draft(
					[
						heading("One thing is worth a try"),
						body("Buy ${a_random(weak.class)} if the price is ${price}.", plain),
						body(worth_a_try(weak), muted),
						body(if (has_unchecked) unchecked_warning else "", plain),
					],
					[],
				)
			}
			Err(NoneWeak) if is_sure => draft_message(
				"Nothing is worth a try here",
				"A random item isn't likely to beat what you're wearing.",
			)
			Err(NoneWeak) =>
				draft_message(
					"Nothing is worth a try yet",
					"I have to know what you're wearing first.",
				)
		}

	## Adds that salvaging is something the cards will suggest.
	note_salvaging : Draft -> Draft
	note_salvaging = |shown|
		{ ..shown, lines: shown.lines.append(tip("You can salvage, so I'll say when to.")) }

	## For a card that leaves it to you whether a socket is empty, while the game hides sockets.
	suggest_sockets : Draft -> Draft
	suggest_sockets = |shown| {
		..shown,
		lines: shown.lines.append(show_sockets),
		suggests: shown.suggests.append(Options.sockets_name),
	}

	## Asks for gear to be pointed at too, on a card about something else.
	point_out : Draft, List({ slot : Kind.Slot, frame : Overlay.ScreenArea }) -> Draft
	point_out = |shown, gear| {
		pointed = {
			..shown,
			lines: shown.lines.append(point_at_gear(gear.map(|{ slot, .. }| slot))),
			explains: shown.explains.append(to_point_at),
		}
		if (gear.is_empty()) shown else Cards.mark_gear(pointed, gear.map(|{ frame, .. }| frame))
	}

	## Outlines the gear that needs to be pointed at.
	mark_gear : Draft, List(Overlay.ScreenArea) -> Draft
	mark_gear = |shown, frames|
		with_outlines(shown, frames, { mark: to_point_at, color: point_at_color })

	## Outlines something to use now, and what to use it on.
	mark_use : Draft, List(Overlay.ScreenArea) -> Draft
	mark_use = |shown, areas| {
		mark = { meaning: ToUse, standing: DoNow }
		with_outlines(shown, areas, { mark, color: tip_color })
	}

	## Outlines what isn't for this build going by its picture. Most of that is to sell, but only
	## its text says for sure.
	mark_not_for_build : Draft, List(Overlay.ScreenArea) -> Draft
	mark_not_for_build = |shown, areas|
		with_outlines(shown, areas, { mark: likely_to_sell, color: sell_color })

	## Outlines gear in a seller's window or a stash tab that this build never uses, going by its
	## picture. Grey there doesn't mean to sell it.
	mark_unused : Draft, List(Overlay.ScreenArea) -> Draft
	mark_unused = |shown, areas| {
		mark = { meaning: NotForBuild, standing: NotChecked }
		with_outlines(shown, areas, { mark, color: sell_color })
	}

	## Outlines the items in the bag in the colour of what to do with them.
	mark_in_bag : Draft, List(InBag), { look : Look.Choices } -> Draft
	mark_in_bag = |shown, items, { look }| {
		outline = |{ area, action, standing }|
			meaning_of(action).map_ok(
				|meaning| {
					area,
					mark: { meaning, standing },
					color: outline_color(action, look),
				},
			)
		{ ..shown, outlines: shown.outlines.concat(items.keep_oks(outline)) }
	}

	## Outlines a flask in the bag that's better than what's equipped.
	mark_to_equip :
		Draft, Overlay.ScreenArea, { standing : Standing, look : Look.Choices } -> Draft
	mark_to_equip = |shown, area, { standing, look }| {
		mark = { meaning: ToEquip, standing }
		with_outlines(shown, [area], { mark, color: action_color(Wear, look) })
	}

	## The card to show. Its key says how many outlines there are of each colour and what they stand
	## for, such as "2 to sell" in grey, in the same order every time, and what their styles stand
	## for. What the card already explains isn't said again.
	finished : Draft, Look.Choices -> Overlay.Card
	finished = |{ lines, explains, counts, outlines, .. }, look| {
		to_count = |mark| {
			{ meaning, standing } = mark
			is_counted = |count| count.meaning == meaning and count.standing == standing
			match counts.find_first(is_counted) {
				Ok(count) => Ok(count)
				Err(NotFound) if explains.contains(mark) => Err(NothingToSay)
				Err(NotFound) => {
					outlined = outlines.keep_if(|outline| outline.mark == mark)
					outlined.first()
						.map_ok(|{ color, .. }| { meaning, standing, count: outlined.len(), color })
						.map_err(|_| NothingToSay)
				}
			}
		}
		{
			..card(lines),
			rows: if (look.shows_color_key) key_to(every_mark.keep_oks(to_count)) else [],
			outlines: outlines.map(
				|{ area, mark, color }| { area, color, style: style_of(mark.standing) },
			),
		}
	}
}

describe_setting : Settings.Problem -> Str
describe_setting = |problem|
	match problem {
		NotJson => ""
		Missing(gap) => describe(Missing(gap))
		WrongType(mismatch) => describe(WrongType(mismatch))
		UnknownField(field) => describe(UnknownField(field))
		UnknownKeys({ place, keys }) =>
			"${place}: I don't know the shortcut \"${keys}\". The README lists the keys."
		NeededElsewhere({ place, keys }) =>
			"${place}: \"${keys}\" is needed to type, copy or paste. Try it with Ctrl+Alt."
		SpoilsPaste({ place, keys }) =>
			"${place}: holding \"${keys}\" would spoil the paste."
				.concat(" Choose a key that isn't V, and add Ctrl to Alt or Shift.")
		KeysUsedTwice({ keys, first, second }) =>
			"shortcuts: \"${keys}\" is used twice, for ${first} and for ${second}"
		NotAColor({ place, text }) =>
			"${place}: \"${text}\" isn't a colour. Write it like \"#CD5AFF\"."
		NotAGameColor({ place, text }) =>
			"${place}: \"${text}\" isn't one of the game's colours. The README lists them."
		OutOfRange({ place, found, least, most }) => {
			range = "from ${least.to_str()} to ${most.to_str()}"
			"${place} is ${found.to_str()}, but it has to be ${range}"
		}
	}

describe : Build.Problem -> Str
describe = |problem|
	match problem {
		Missing({ place, found_instead: Ok(found) }) =>
			"${place} is missing. Is \"${found}\" a typo?"
		Missing({ place, .. }) => "${place} is missing"
		WrongType({ place, should_be }) => "${place} should be ${should_be}"
		UnknownClass({ place, class, meant: Ok(meant) }) =>
			"${place}: \"${class}\" isn't an item class. Did you mean \"${meant.name()}\"?"
		UnknownClass({ place, class, .. }) =>
			"${place}: \"${class}\" isn't an item class. The README lists them."
		UnknownField(field) => "I don't know the field \"${field}\". The README lists them."
		UnweightedStat({ place, stat }) =>
			"${place}: \"${stat}\" isn't a stat in weights. Copy it from there."
		UnknownSupport({ place, id }) =>
			"${place}: none of your build's skills gets \"${id}\". Copy its id from the skill."
		UnknownSkill({ place, skill }) =>
			"${place}: your build has no skill \"${skill}\"."
				.concat(" Write it as the game does, like \"Bone Cage\".")
		OldPlay(place) =>
			"${place}: \"pack\" and \"boss\" are gone. Write each as a case in \"against\","
				.concat(" with \"what\" it is and the skills to \"use\".")
				.concat(" The README has an example.")
		NoFile | NotJson | NoSection => ""
	}

## A heading, and a line under it in a quieter colour.
## The stats a search looks for, most valuable first. Only the first three are named.
what_search_finds : List(Str) -> Str
what_search_finds = |stats| {
	named = stats.take_first(3).map(|stat| "\"${stat}\"")
	with_stats = match named {
		[] => ""
		[only] if stats.len() == 1 => " with ${only}"
		[.. as first, last] if stats.len() == named.len() => {
			" with ${Str.join_with(first, ", ")} or ${last}"
		}
		_ => " with ${Str.join_with(named, ", ")} or another stat your build wants"
	}
	"It finds the kinds of gear you wear${with_stats}."
}

message : Str, Str -> Overlay.Card
message = |title, detail| card([heading(title), body(detail, muted)])

## Leaves open what the outlined items are worth, because that takes pointing at them.
outlined_to_check : U64 -> Str
outlined_to_check = |count|
	match count {
		0 => ""
		1 => "The one with grey corners isn't for this build. Point at it before you sell it."
		_ =>
			"The ${count.to_str()} with grey corners aren't for this build."
				.concat(" Point at each before you sell it.")
	}

## The skills to use against each case, by name only.
## What the next change of play waits for, unless it's nothing.
play_changes : List(Start.Need) -> Str
play_changes = |waits| if (waits.is_empty()) "" else "How you play changes ${starts_words(waits)}"

skills_in_short : Play.Rotation -> List(Overlay.Line)
skills_in_short = |{ against, .. }|
	against.map(
		|{ what, use, .. }| {
			skills = use.map(|step| step.skill) |> Str.join_with(", then ")
			body("${what}: ${skills}", muted)
		},
	)

## Every orb there's at least one of, such as "16 Transmutation, 13 Augmentation".
counted : Verdict.Orbs -> Str
counted = |orbs|
	Verdict.every_orb
		.map(|orb| { orb, count: Verdict.count_of(orbs, orb) })
		.keep_if(|{ count, .. }| count > 0)
		.map(|{ orb, count }| "${count.to_str()} ${short_orb(orb)}")
		|> Str.join_with(", ")

## The orbs there are some of, and how old the counts are. When only some were counted just now, or
## each at another time, each says its own.
last_counted : List(Cards.CountedOrb) -> Str
last_counted = |orbs| {
	named = |{ orb, count, .. }| "${count.to_str()} ${short_orb(orb)}"
	in_words = |when| " ${when_words(when)}"
	match orbs {
		[] => ""
		[{ age, .. }, ..] if orbs.all(|counted_orb| counted_orb.age == age) => {
			names = orbs.map(named) |> Str.join_with(", ")
			again = match age {
				Old(_) => ". Point at them again to count them."
				NeverRead | Fresh | Aged(_) => ""
			}
			"Orbs last counted${passed(age).map_ok(in_words) ?? ""}: ${names}${again}"
		}
		_ => {
			in_brackets = |when| " (${when_words(when)})"
			with_age = |counted_orb|
				"${named(counted_orb)}${passed(counted_orb.age).map_ok(in_brackets) ?? ""}"
			"Orbs last counted: ${orbs.map(with_age) |> Str.join_with(", ")}"
		}
	}
}

step_line : Next.Step, Look.Choices -> Overlay.Line
step_line = |step, look|
	match step {
		PointAtGear(slots) => point_at_gear(slots)
		Wear(items) => {
			they = if (items.len() == 1) "It's" else "They're"
			is_flask = |{ item, .. }| Kind.is_flask(item.class)
			gear = joined(items.drop_if(is_flask).map(name_to_wear))
			flasks = joined(items.keep_if(is_flask).map(name_to_wear))
			to_do = if flasks.is_empty() {
				"Wear ${gear}"
			} else if gear.is_empty() {
				"Equip ${flasks}"
			} else {
				"Wear ${gear} and equip ${flasks}"
			}
			body("${to_do}. ${they} better than yours.", action_color(Wear, look))
		}
		CheckBag({ some_are_outlined }) => {
			check = if some_are_outlined {
				"Point at the bag items without an outline to check them."
			} else {
				"Point at the items in your bag to check them."
			}
			body(check, plain)
		}
		UseOrb({ orb, item, item_place, last_count, count_age, is_in_sight }) => {
			which = if (is_in_sight) "the outlined ${short_orb(orb)}" else an_orb(orb)
			count = if (is_in_sight) "" else " ${last_had(last_count, count_age)}"
			target = match item_place {
				Worn => Worn.your(item)
				InSight => "the outlined ${item.name}"
				InBag => "the ${item.name} in your bag"
			}

			# The crafting menu shows it too, but a white item in the bag looks like any other of
			# its base there.
			then = if item_place == Worn or item.has_own_stats() {
				"look at it again"
			} else {
				"point there again"
			}
			tip("Use ${which} on ${target}, then ${then}.${count}")
		}
		UseRune({ rune, item, stat, rune_place, basis }) => {
			{ which, seen } = match rune_place {
				InSight => { which: "the outlined ${rune.name}", seen: "" }
				InBag => { which: "the ${rune.name} from your bag", seen: "" }
				InStash(age) => {
					which: "a ${rune.name} from your stash",
					seen: passed(age).map_ok(|when| " You had one ${when_words(when)}.") ?? "",
				}
			}
			resistances = match basis {
				NoResistance => ""
				Lowest(age) => read_resistances(age)
				LookFirst(why) => " ${look_at_resistances(why)} first, to see which is lowest."
			}
			put_in = if item.socket == Empty {
				"Put ${which} in ${Worn.your(item)}"
			} else {
				"If the socket in ${Worn.your(item)} is empty, put ${which} in it"
			}
			tip("${put_in}: ${stat}. You can't take it back out.${seen}${resistances}")
		}
		UseMaterial({ material, gear, is_worn, is_in_sight }) => {
			name = Verdict.material_name(material)
			which = if (is_in_sight) "the outlined ${name}" else "the ${name} from your bag"
			tip("Use ${which} ${on_gear(material, { gear, is_worn })}")
		}
		UseGem({ gem, reason, gem_place }) => {
			{ which, then } = match gem_place {
				InSight => { which: "The outlined ${gem.name}", then: more_to_choose(reason) }
				InBag => { which: "The ${gem.name} in your bag", then: more_to_choose(reason) }
				InStash(age) => in_stash(gem.name, { reason, age })
			}
			tip("${which}: ${reason_words(reason)}${then}")
		}
		LevelUp({ level, area, level_to_reach }) => {
			area_level = if area.is_there {
				"this area is level ${area.level.to_str()}"
			} else {
				"the last area was level ${area.level.to_str()}"
			}
			then = if (area.is_there) "going on" else "going back"
			reach = "Reach level ${level_to_reach.to_str()} in lower-level areas before ${then}."
			body("You're level ${level.to_str()} and ${area_level}. ${reach}", plain)
		}
		Died({ area, fixes }) => {
			which_area = if (area.is_there) "this area" else "the last area"
			died = if area.deaths == 1 {
				"You died in ${which_area}."
			} else {
				"You've died ${area.deaths.to_str()} times in ${which_area}."
			}
			what_to_do = if fixes.is_empty() {
				["I can't tell why."]
			} else {
				fixes.map(|fix| fix_words(fix, { is_there: area.is_there }))
			}
			body([died].concat(what_to_do) |> Str.join_with(" "), plain)
		}
		CountOrbs(age) => body(
			match passed(age) {
				Ok(when) =>
					"You had no orbs ${when_words(when)}. Look again with your currency tab open."
				Err(JustNow) => "Point at your orbs once, so I can say where to use them."
			},
			plain,
		)
		SeeRunes(age) => body(
			match passed(age) {
				Ok(when) =>
					"I last saw your runes ${when_words(when)}."
						.concat(" Look again with the rune tab of your stash open.")
				Err(JustNow) =>
					"Look once with the rune tab of your stash open, so I can say where to use one."
			},
			plain,
		)
		LookAtSellers({ last_seen_at }) => {
			since = last_seen_at.map_ok(|level| " since level ${level.to_str()}") ?? ""
			body("Sellers may have new things${since}. Look at what they sell.", plain)
		}
	}

## What could make another death less likely, in a sentence.
fix_words : Next.DeathFix, { is_there : Bool } -> Str
fix_words = |fix, { is_there }| {
	then = if (is_there) "going on" else "going back"
	match fix {
		ReachLevel(level) => "Reach level ${level.to_str()} in lower-level areas before ${then}."
		RaiseResistance({ damages, percent, target, age }) => {
			names = joined(damages.map(damage_word))
			resistances = if (damages.len() > 1) "resistances" else "resistance"
			"Raise your ${names} ${resistances} from ${percent.to_str()}%"
				.concat(" to ${target.to_str()}% before ${then}.${read_resistances(age)}")
		}
		AddDefence(items) =>
			"There's nothing on ${joined(items.map(your_gear))} that keeps you alive,"
				.concat(" such as life or a resistance.")
		AddEnergyShield(items) =>
			"Your build wants energy shield on ${joined(items.map(your_gear))}, and there's none."
		SeeResistances(why) => "${look_at_resistances(why)}, so I can say if one is too low."
	}
}

## What to call a worn item after "on", such as "your belt" or "your Blue Ring".
your_gear : Item -> Str
your_gear = |item| {
	called = Worn.your(item)
	if (called.starts_with("your ")) called else "your ${called}"
}

## What to call a gem in the stash, and what to add to why it's for something. It isn't worth
## fetching until it's known what for.
in_stash : Str, { reason : Verdict.Reason, age : Age.Known } -> { which : Str, then : Str }
in_stash = |name, { reason, age }| {
	named = if (reason == SeeSkills) "The ${name}" else "Fetch the ${name}"
	at_hand = if (reason == SeeSkills) "${named} in your stash" else "${named} from your stash"
	seen = |when| "${named}, seen in your stash ${when_words(when)}"
	match age {
		NeverRead | Fresh => { which: at_hand, then: more_to_choose(reason) }
		Aged(when) => { which: seen(when), then: more_to_choose(reason) }
		Old(when) => { which: seen(when), then: " Point at it there again to be sure." }
	}
}

## Why to look at the resistances, and where they are.
look_at_resistances : Resistances.WhyLook -> Str
look_at_resistances = |why| {
	again = "Look again with the character screen open"
	match why {
		NeverRead => "Look once with the character screen open"
		GearChanged(class) =>
			"Your ${Kind.called(class)} may have changed since I read your resistances. ${again}"
		GameLowered => "The game has lowered your resistances since I read them. ${again}"
		LongAgo(when) => "I read your resistances ${when_words(when)}. ${again}"
	}
}

## What an item would do to the resistances. What the gear adds up to leaves out passives and
## rewards, so it's only about right.
change_words : Resisted.Change -> Str
change_words = |change| {
	percent = |to, source|
		match source {
			Screen(_) => "${to.to_str()}%"
			Gear => "about ${to.to_str()}%"
		}
	when_read = |source|
		match source {
			Screen(age) => read_resistances(age)
			Gear => ""
		}
	match change {
		Raises({ lowest, source: Screen(age) }) => "${lowest_words(lowest)}${read_resistances(age)}"
		Raises({ lowest, source: Gear }) =>
			"${lowest_words(lowest).drop_suffix(".")}, going by your gear."
		Drops({ damage, to, source }) => {
			dropped = "Your ${damage_word(damage)} resistance would drop to ${percent(to, source)}."
			"${dropped}${when_read(source)}"
		}
		Overshoots({ damage, to, enough, source }) => {
			raised = "It takes your ${damage_word(damage)} resistance to ${percent(to, source)}"
			"${raised}, but ${enough.to_str()}% is enough for now.${when_read(source)}"
		}
	}
}

## Such as "Fire and cold are your lowest resistances."
lowest_words : List(Resisted.Damage) -> Str
lowest_words = |lowest|
	match lowest {
		[only] => "${Resisted.damage_name(only)} is your lowest resistance."
		[first, .. as rest] => {
			names = [Resisted.damage_name(first)].concat(rest.map(damage_word))
			"${joined(names)} are your lowest resistances."
		}
		[] => ""
	}

damage_word : Resisted.Damage -> Str
damage_word = |damage| Resisted.damage_name(damage).with_ascii_lowercased()

## Follows what goes by the resistances, unless they were read just now.
read_resistances : Age.Known -> Str
read_resistances = |age|
	passed(age).map_ok(|when| " I read your resistances ${when_words(when)}.") ?? ""

name_to_wear : { item : Item, level_to_check : Try(U64, [LevelIsFine]) } -> Str
name_to_wear = |{ item, level_to_check }|
	match level_to_check {
		Ok(level) => "${item.name} if you're level ${level.to_str()}"
		Err(LevelIsFine) => item.name
	}

explained_by_step : Next.Step -> List(Cards.Mark)
explained_by_step = |step|
	match step {
		PointAtGear(_) => [to_point_at]
		Wear(items) =>
			items.map(
				|{ item, .. }| {
					meaning: if (Kind.is_flask(item.class)) ToEquip else ToWear,
					standing: DoNow,
				},
			)
		UseOrb(_) | UseMaterial(_) | UseGem(_) => [{ meaning: ToUse, standing: DoNow }]
		CheckBag(_)
		| UseRune(_)
		| LevelUp(_)
		| Died(_)
		| CountOrbs(_)
		| SeeRunes(_)
		| LookAtSellers(_) => []
	}

## Whether a step is only right for the gear that was seen.
is_about_gear : Next.Step -> Bool
is_about_gear = |step|
	match step {
		Wear(_) | UseOrb(_) | UseRune(_) | UseMaterial(_) => True
		PointAtGear(_)
		| CheckBag(_)
		| UseGem(_)
		| LevelUp(_)
		| Died(_)
		| CountOrbs(_)
		| SeeRunes(_)
		| LookAtSellers(_) => False
	}

gear_age_words : Age.Known -> Str
gear_age_words = |age| {
	look_again = "with just your inventory open"
	if age == NeverRead {
		"I haven't seen all of your gear yet. Look once ${look_again}."
	} else {
		age_words(age, { read: "I last saw your gear", look_again })
	}
}

## Where to see both the skills and the room for supports.
skills_open : Str
skills_open = "with the skills window open"

## How long ago something was read, and how to read it again once it's old.
age_words : Age.Known, { read : Str, look_again : Str } -> Str
age_words = |age, { read, look_again }|
	match age {
		NeverRead | Fresh => ""
		Aged(when) => "${read} ${when_words(when)}."
		Old(when) => "${read} ${when_words(when)}. Look again ${look_again}."
	}

## When something was read, if that wasn't just now.
passed : Age.Known -> Try(Age.When, [JustNow])
passed = |age|
	match age {
		NeverRead | Fresh => Err(JustNow)
		Aged(when) | Old(when) => Ok(when)
	}

## How many checked items there are to do something with. The ones that may change aren't said to
## be for anything yet.
said_to_do : List(Cards.ToDo) -> Str
said_to_do = |to_do| {
	may_change = to_do.keep_if(|{ standing, .. }| standing == MayChange)
	known = to_do.drop_if(|{ standing, .. }| standing == MayChange)
	count_all = |action|
		known.keep_if(|entry| entry.action == action).map(|{ count, .. }| count).sum()
	add_new = |actions, { action, .. }|
		if (actions.contains(action)) actions else actions.append(action)
	settled = you_have(
		known.fold([], add_new).map(|action| { action, count: count_all(action) }),
	)
	others = match may_change.map(|{ count, .. }| count).sum() {
		0 => ""
		1 => "What to do with 1 may change."
		count => "What to do with ${count.to_str()} may change."
	}
	Str.join_with([settled, others].drop_if(Str.is_empty), " ")
}

## Such as "You have 2 to sell and 1 to stash."
you_have : List({ action : Verdict.Action, count : U64 }) -> Str
you_have = |to_do| {
	count_words = |{ action, count }| {
		word = action_word(action).with_ascii_lowercased()
		"${count.to_str()} to ${word}"
	}
	counts = to_do.drop_if(|{ count, .. }| count == 0).map(count_words)
	if (counts.is_empty()) "" else "You have ${joined(counts)}."
}

could_go_here : U64 -> Str
could_go_here = |count|
	match count {
		0 => ""
		1 => "1 unchecked item isn't for this build. Point at it to see if it goes here."
		_ =>
			"${count.to_str()} unchecked items aren't for this build."
				.concat(" Point at each to see if it goes here.")
	}

## What comes off for an item that takes the place of another kind, or of one of two rings.
taking_off : Verdict.TakesOff -> Str
taking_off = |{ gear, skills, one_of_two }| {
	replaced = "It takes the place of your ${joined(gear.map(Kind.called))}"
	if !one_of_two.is_empty() {
		"In place of ${joined(one_of_two)}."
	} else if gear.is_empty() {
		""
	} else if skills.is_empty() {
		"${replaced}."
	} else {
		"${replaced}, so you'd lose ${joined(skills)}."
	}
}

stat_color : U32
stat_color = 0xe39a63

use_orb : Verdict.OrbTip, Age.Known -> Str
use_orb = |orb_tip, count_age|
	match orb_tip {
		Ok({ orb, last_count }) => "Use ${an_orb(orb)}. ${last_had(last_count, count_age)}"
		Err(NoOrb) => ""
	}

## How many orbs of a kind there were, and when, unless that was just now.
last_had : U64, Age.Known -> Str
last_had = |count, age| {
	had = "You last had ${count.to_str()}"
	match age {
		NeverRead | Fresh => "${had}."
		Aged(when) => "${had}, ${when_words(when)}."
		Old(when) => "${had}, ${when_words(when)}. Point at them again to be sure."
	}
}

when_words : Age.When -> Str
when_words = |when|
	match when {
		AtLevel(level) => "at level ${level.to_str()}"
		BeforeToday => "before today"
	}

an_orb : Verdict.Orb -> Str
an_orb = |orb|
	match orb {
		Augmentation | Exalted => "an ${short_orb(orb)}"
		Transmutation | Regal => "a ${short_orb(orb)}"
	}

## What the cards call an orb.
short_orb : Verdict.Orb -> Str
short_orb = |orb|
	match orb {
		Transmutation => "Transmutation"
		Augmentation => "Augmentation"
		Regal => "Regal"
		Exalted => "Exalted"
	}

explained_by_tip : Verdict.OrbTip -> List(Cards.Mark)
explained_by_tip = |orb_tip|
	if (orb_tip.is_ok()) [{ meaning: ToUse, standing: DoNow }] else []

## Why to use an orb in the crafting menu or not.
craft_words : Upgrade.Reason -> Str
craft_words = |reason|
	match reason {
		NotForBuild => "This build doesn't use the item."
		UsedFrom(waits) => "This build only uses it ${starts_words(waits)}"
		UnknownOrb => "I don't know this one yet."
		Adds({ orb, good_stats }) => adds_words(orb, good_stats)
		WouldBeat(beaten) => would_beat_words(beaten)
		LastOne => "It's your last one."
		TooFewGoodStats => "The item has too few good stats."
		FlasksWaitUntil(level) => "Flasks can wait until level ${level.to_str()}."
		RoomForAugmentation => "The item still has room for an Augmentation."
		BetterInBag => "There's a better one in your bag."
		NeedsItMore(other) => "${needs(other)} it more."
		NeedsTwoGoodStats => "Use it on an item with two good stats."
		AddsSocket => "It adds a socket for a rune."
		MaterialFor({ material, use }) => material_words(material, use)
		AsItIs(as_it_is) => reason_words(as_it_is)
	}

adds_words : Verdict.Orb, U64 -> Str
adds_words = |orb, good_stats|
	match orb {
		Transmutation => "It adds a first stat."
		Augmentation => "It adds a second stat."
		Regal if good_stats == 2 => "Both stats are good, and it adds a third."
		Regal | Exalted => {
			stats = if (good_stats == 1) "stat" else "stats"
			"It has ${good_stats.to_str()} good ${stats}, and this adds another."
		}
	}

## Calls an item that's worn by its slot, when it has only one.
needs : { name : Str, class : Kind.Class, is_worn : Bool } -> Str
needs = |{ name, class, is_worn }| {
	called = Kind.called(class)
	if !is_worn or Kind.slots_for(class).len() != 1 {
		"${name} needs"
	} else {
		"Your ${called} ${if (class.name().caseless_ascii_equals(called)) "need" else "needs"}"
	}
}

## Why to do what a verdict says.
reason_words : Verdict.Reason -> Str
reason_words = |reason| reason_beside(reason, { yours: "what you're wearing" })

## Why to do what a verdict says, with what to call the gear that it's compared with.
reason_beside : Verdict.Reason, { yours : Str } -> Str
reason_beside = |reason, { yours }|
	match reason {
		UsesSkill => "This build uses it."
		NotForBuild => "This build doesn't use it."
		ForQuest => "Keep it until its quest is done."
		UnknownKind => "I can't judge this kind of item yet."
		CharmForBelt => charm_use
		CouldSuit => "It could suit this build."
		Recycle(waste) => waste_words(waste, { yours: yours })
		SalvageLater(waste) =>
			"${waste_words(waste, { yours: yours })} Salvage it once that's unlocked."
		TooPlainToDisenchant(waste) =>
			"${waste_words(waste, { yours: yours })} White items can't be disenchanted."
		Needs({ missing, near }) =>
			"It's better, but needs ${joined(missing.map(missing_words))}.${passive_words(near)}"
		Better => "It's better than ${yours}."
		BetterFrom(waits) => "It's better, but this build only uses it ${starts_words(waits)}"
		WouldBeat(beaten) => would_beat_words(beaten)
		BetterIfYouKeep(attributes) => {
			kept = joined(attributes.map(attribute_words))
			"It's better, if you still have ${kept} without yours."
		}
		BetterButLoses({ attributes, is_needed_by_gear }) => {
			lost = joined(attributes.map(attribute_words))
			gear = if (is_needed_by_gear) "and other gear " else ""
			"It's better, but you'd lose ${lost}. Check that your gems ${gear}still work."
		}
		UniqueToIdentify => "Uniques are always worth a look."
		UniqueWithStats =>
			"It's unique and has stats this build wants. Read its other effects before you wear it."
		UniqueWithoutStats =>
			"It's unique, but has no stats this build wants. Keep it for another character."
		UncutSupport => "Make a support gem from your build."
		UncutSkill => "Make or level up a skill from your build."
		Shard(count) => "You have ${count.to_str()}. A full stack turns into an orb."
		Stack({ name, count }) => "You have ${count.to_str()}. ${use_of(name)}".trim()
		UselessRune => "It has no stats this build wants."
		UnknownSkill => "I don't know a gem by this name, and don't see it in your build."
		Rune(effects) => {
			added = effects.map(|{ gear, stat }| "${gear}: ${stat}.") |> Str.join_with(" ")
			"${added} It can't be taken back out, so use it on gear you'll keep."
		}
		NeedsGold(gold) => "It's better, but you need ${gold.to_str()} more gold."
		BetterAtLevel(level) =>
			"It's better than ${yours} if you're level ${level.to_str()}."
		CantTellWorth => "I can't tell if it's worth the gold."
		CutSkill(skill) => "Cut ${Skill.readable(skill)} from it. ${not_had}"
		LevelSkill({ skill, to, why }) =>
			"Level ${Skill.readable(skill)} to ${to.to_str()}. ${why_level(why)}"
		SeeSkills => "Look once with the skills window open, so I can say which skill to level."
		NoneBelow(level) =>
			"None of your build's skills is below level ${level.to_str()}. Save it for later."
		MakeSupport({ support, skill, takes, first_short, .. }) => {
			before = match first_short {
				Ok(lacking) =>
					" ${support_in(lacking)} comes first, but needs ${short_words(lacking)}."
				Err(NoneShort) => ""
			}
			made = support_in({ support, skill })
			"Make ${made}, unless it has that.${takes_words(takes)}${before}"
		}
		NoSupportToMake(why) => no_making_words(why)
		PutSupport({ skill, next, takes }) => {
			named = Skill.readable(skill)
			into = match next {
				Ok(other) => "${named}, or in ${Skill.readable(other)} if ${named} has it already"
				Err(NoneNext) => "${named}, unless that has it already"
			}
			"Put it in ${into}.${takes_words(takes)}"
		}
		NoPlaceForSupport(why) => no_placing_words(why)
		ArtificerFor({ count, gear, is_worn }) => {
			named = if (is_worn) Worn.your(gear) else gear.name
			"You have ${count.to_str()}. Use one on ${named}, for a rune."
		}
		MaterialFor({ count, material, use }) =>
			"You have ${count.to_str()}. ${material_words(material, use)}"
		JewellerFor({ count, skill, next, sockets }) => {
			named = Skill.readable(skill)
			has_enough = "has ${sockets.to_str()} sockets"
			target = match next {
				Ok(other) => "${named}, or on ${Skill.readable(other)} if ${named} ${has_enough}."
				Err(NoneNext) => "${named}, unless it ${has_enough}."
			}
			"You have ${count.to_str()}. Use one on ${target}"
		}
	}

## What else to make from an uncut support gem, by skill, for the player to compare with what each
## one has.
to_choose_from : Verdict.Reason -> List(Overlay.Line)
to_choose_from = |reason|
	match reason {
		MakeSupport({ options, .. }) if has_more(options) => {
			ask = "I can't see what's in your skills. Make the first of these that's missing,"
				.concat(" in a skill with a free socket:")
			named = |{ skill, supports }|
				body("${Skill.readable(skill)}: ${Str.join_with(supports, ", ")}", plain)
			[body(ask, muted)].concat(options.map(named))
		}
		_ => []
	}

## Where the rest of the choice is, on a card that only has room for the first.
more_to_choose : Verdict.Reason -> Str
more_to_choose = |reason|
	match reason {
		MakeSupport({ options, .. }) if has_more(options) => " Point at it to see what comes next."
		_ => ""
	}

has_more : List({ supports : List(Str), ..others }) -> Bool
has_more = |options| options.map(|{ supports, .. }| supports.len()).sum() > 1

no_making_words : Support.NoMaking -> Str
no_making_words = |why|
	match why {
		TooWeak(lacking) =>
			"${support_in(lacking)} needs ${short_words(lacking)}. Save it for later."
		GemTooLow({ support, skill, gem_level }) => {
			next = support_in({ support, skill })
			"It can't make what your build needs now."
				.concat(" ${next} takes an uncut gem of level ${gem_level.to_str()}.")
		}
		NothingWanted => "Your build needs no support for your skills now. Save it for later."
	}

no_placing_words : Support.NoPlacing -> Str
no_placing_words = |why|
	match why {
		Weak(lacking) =>
			"It's for ${Skill.readable(lacking.skill)}, but needs ${short_words(lacking)}."
		FromLevel({ skill, level }) =>
			"Your build uses it in ${Skill.readable(skill)} from level ${level.to_str()}."
		SkillNotHad(skill) => "It's for ${Skill.readable(skill)}, which you don't have yet."
		Replaced => "Your build doesn't use it any more."
		NotInBuild => reason_words(NotForBuild)
	}

## Such as "Spell Cascade for Bone Cage".
support_in : { support : Str, skill : Str, ..others } -> Str
support_in = |{ support, skill, .. }| "${support} for ${Skill.readable(skill)}"

## How much of an attribute is missing for a support, of which only the most it can be is known.
short_words : Support.Short -> Str
short_words = |{ attribute, missing, .. }|
	"up to ${missing.to_str()} more ${Item.attribute_name(attribute)}"

## What a support takes, when that has to be compared by eye.
takes_words : Support.Takes -> Str
takes_words = |takes|
	match takes {
		Ok(attribute) => {
			amount = Support.attribute_each.to_str()
			" It takes ${amount} ${Item.attribute_name(attribute)}."
		}
		Err(KnownToFit) | Err(Unsaid) => ""
	}

## Why to cut a new skill.
not_had : Str
not_had = "You don't have it yet."

why_level : Gems.Why -> Str
why_level = |why|
	match why {
		UsedMost => "You use it most."
		UsedNow => "You use it now."
		NextInBuild => "It's next in your build."
	}

## What a charm is for, as its own text has it.
charm_use : Str
charm_use = "It goes in a charm slot on your belt, and is used by itself."

waste_words : Verdict.Waste, { yours : Str } -> Str
waste_words = |waste, { yours }|
	match waste {
		NotForBuild => "This build doesn't use it."
		WantsSkill(skill) => "This build wants one with ${skill}."
		Unreachable(attributes) =>
			"This build won't reach ${joined(attributes.map(attribute_words))}."
		Outgrown => "This build only wants pure energy shield armour by now."
		SkillBeaten => "This build doesn't use its skill, and its stats are unlikely to beat yours."
		NoBetter => "It's no better than ${yours}."
	}

## What a flask does next to the one that's equipped, such as "90 mana in 2.5 s, yours 70 in 3 s. 7
## drinks, yours 6. It refills faster."
flask_words :
	Flask.Facts, { worn : Try(Flask.Facts, [NotAFlask]), class : Kind.Class, from : Str } -> Str
flask_words = |flask, { worn, class, from }| {
	what = if (class == LifeFlasks) "life" else "mana"
	in_time = |{ seconds, .. }| if (seconds > 0) " in ${short(seconds)} s" else " at once"
	recovers = |{ amount, .. }| "${short(amount)} ${what}"
	drinks = |count| if (count == 1) "1 drink" else "${count.to_str()} drinks"
	match worn {
		Ok(yours) => {
			gives = "${recovers(flask)}${in_time(flask)}"
			is_alike = flask.amount == yours.amount and flask.seconds == yours.seconds
			given = if is_alike {
				"Both ${gives}${from}."
			} else {
				"${gives}, yours ${short(yours.amount)}${in_time(yours)}${from}."
			}
			held = match (Flask.drinks(flask), Flask.drinks(yours)) {
				(Ok(count), Ok(other)) if count == other => " ${drinks(count)} each."
				(Ok(count), Ok(other)) => " ${drinks(count)}, yours ${other.to_str()}."
				_ => ""
			}
			refills = if flask.refill > yours.refill {
				" It refills faster."
			} else if flask.refill < yours.refill {
				" Yours refills faster."
			} else {
				""
			}
			"${given}${held}${refills}"
		}
		Err(NotAFlask) => {
			held = Flask.drinks(flask).map_ok(|count| " ${drinks(count)}.") ?? ""
			"${recovers(flask)}${in_time(flask)}.${held}"
		}
	}
}

## A number with at most one decimal.
short : Dec -> Str
short = |number| ((number * 10).round() / 10).to_str().drop_suffix(".0")

missing_words : Verdict.Missing -> Str
missing_words = |missing|
	match missing {
		Level(level) => "level ${level.to_str()}"
		Attribute(attribute) => attribute_words(attribute)
	}

attribute_words : Item.AttributeNeeded -> Str
attribute_words = |{ name, amount, .. }| "${amount.to_str()} ${Item.attribute_name(name)}"

## What would be enough when that's a passive or two, worded after the game's "+5 to any Attribute".
## Whether it's worth it is up to the player, since the build may want another attribute there.
passive_words : List({ name : Item.Attribute, passives : U64 }) -> Str
passive_words = |ways|
	match ways {
		[{ name, passives: 1 }] =>
			" Picking ${Item.attribute_name(name)} on one more Attribute passive is enough."
		[{ name, .. }] =>
			" Picking ${Item.attribute_name(name)} on two more Attribute passives is enough."
		[first, second] =>
			" Picking ${Item.attribute_name(first.name)} on one more Attribute passive"
				.concat(" and ${Item.attribute_name(second.name)} on another is enough.")
		_ => ""
	}

would_beat_words : { missing_stats : U64, level_to_check : Try(U64, [LevelIsFine]) } -> Str
would_beat_words = |{ missing_stats, level_to_check }| {
	stats = if (missing_stats == 1) "One more good stat" else "Two more good stats"
	match level_to_check {
		Ok(level) => "${stats} would beat yours if you're level ${level.to_str()}."
		Err(LevelIsFine) => "${stats} would beat yours."
	}
}

## What a stack of currency is for, when it's one that the cards know.
use_of : Str -> Str
use_of = |name|
	match name {
		"Orb of Transmutation" => "Use them on white gear you'd wear."
		"Orb of Augmentation" => "Use them on blue gear with room for another stat."
		"Regal Orb" => "Use them on blue gear with two good stats."
		"Exalted Orb" => "Save them for yellow gear with three good stats."
		"Artificer's Orb" => "Save them for gear with two good stats."
		"Glassblower's Bauble" => "They improve a flask. Save them for level 60 ones."
		"Gemcutter's Prism" => "They improve a skill gem. Use them on one you'll keep using."
		"Scroll of Wisdom" => "They identify items."
		_ => ""
	}

## What to use an Orb of Alchemy or a quality material on, or why to save it.
material_words : Verdict.Material, Verdict.MaterialUse -> Str
material_words = |material, use| {
	purpose = match material {
		Alchemy => "They add four random stats."
		Scrap => "They improve armour."
		Whetstone => "They only improve martial weapons."
		Etcher => "They only improve the skill a wand, staff or sceptre grants."
	}
	match use {
		UseOn(target) => {
			some = if (material == Alchemy) "one" else "them"
			"Use ${some} ${on_gear(material, target)}"
		}
		SaveUntil(level) =>
			"${purpose} Save them until level ${level.to_str()}. You replace gear too soon before."
		NoneGoodEnough => {
			good_enough = match material {
				Alchemy => "a white weapon or amulet close to your level"
				Scrap => "energy shield armour with two good stats"
				Whetstone => "a weapon with two good stats"
				Etcher => "one with two good stats and a skill you use"
			}
			"${purpose} Save them for ${good_enough}."
		}
		NothingTakesIt => {
			why = if material == Scrap {
				"That isn't worth it for this build while you level."
			} else {
				"Nothing you wear takes them."
			}
			"${purpose} ${why}"
		}
	}
}

## Which gear to use a material on, and what for.
on_gear : Verdict.Material, { gear : Item, is_worn : Bool } -> Str
on_gear = |material, { gear, is_worn }| {
	named = if (is_worn) Worn.your(gear) else "the ${gear.name} in your bag"
	gain = match material {
		Alchemy => ", for four random stats"
		Scrap => " up to 20% quality, for more energy shield"
		Whetstone => " up to 20% quality, for more damage"
		Etcher => " up to 20% quality, to improve the skill it grants"
	}
	"on ${named}${gain}."
}

## Why to use a forgemark material on an item, or what to keep it for.
forgemark_words : Forgemark.Reason -> Str
forgemark_words = |reason|
	match reason {
		Mark({ effect: Upgrades, modifier }) =>
			"Mark its ${modifier}. Reforging raises that a tier. ${reforged_once}"
		Mark({ effect: Swaps, modifier }) =>
			"Mark its ${modifier}, which this build has no use for."
				.concat(" Reforging swaps it for a random one. ${reforged_once}")
		PastLimit({ effect, limit }) =>
			"${forgemark_purpose(effect)} It only works up to item level ${limit.to_str()},"
				.concat(" and what you find by now is likely higher.")
		KeepFor({ effect, goes_on, limit }) => {
			wanted = match effect {
				Upgrades => "a stat this build wants"
				Swaps => "two good stats and one to lose"
			}
			up_to = limit.map_ok(|level| ", up to item level ${level.to_str()}") ?? ""
			"${forgemark_purpose(effect)} Keep it for a yellow ${goes_on} with ${wanted}${up_to}."
		}
	}

reforged_once : Str
reforged_once = "An item can only be reforged once, so look again before you pick."

forgemark_purpose : Forgemark.Effect -> Str
forgemark_purpose = |effect|
	match effect {
		Upgrades => "It raises one modifier a tier when you reforge the item."
		Swaps => "It swaps one modifier for a random one when you reforge the item."
	}

advise : Str, { action : Verdict.Action, reason : Str, .. } -> Cards.Draft
advise = |about, { action, reason, .. }|
	draft(
		[
			headline(action_word(action), other_action_color(action)),
			body(about, muted),
			body(reason, plain),
		],
		explained_by(action),
	)

## Says to pick something other than what's pointed at.
pick_another : Str, { instead_of : Str, why : Str } -> Cards.Draft
pick_another = |better, { instead_of, why }|
	draft(
		[
			headline("Pick ${better}", other_action_color(PickThis)),
			body("Not ${instead_of}", muted),
			body(why, plain),
		],
		[],
	)

## Why to pick a modifier to mark, or none.
pick_words : Forgemark.PickReason -> Str
pick_words = |reason|
	match reason {
		Pick({ modifier, why: MostWorth }) => "${modifier}. It's worth the most to this build."
		Pick({ modifier, why: Useless({ may_take_another: False }) }) =>
			"${modifier}. This build has no use for it."
		Pick({ modifier, why: Useless({ may_take_another: True }) }) =>
			"${modifier}. This build has no use for it."
				.concat(" If it shares its tier with the line above or below, they go together.")
		PickAnyway({ modifier, scores }) =>
			"${scores_words(scores)}An item can only be reforged once."
				.concat(" If you still want to, pick ${modifier}.")
		UseElsewhere(scores) => "${scores_words(scores)}Go back and use this on another item."
		NoUseForAny =>
			"This build has no use for any of these. Go back and use this on another item."
		WantsAll => "This build wants all of these. Go back and use this on another item."
		UnknownEffect({ most_wanted }) => {
			wanted = most_wanted.map_ok(|modifier| " This build wants ${modifier} most.") ?? ""
			"I don't know what happens to the one you pick.${wanted}"
		}
	}

## The scores, when they're shown.
scores_words : Forgemark.Scores -> Str
scores_words = |scores|
	match scores {
		Ok({ score, worn_score }) => {
			shown = |number| number.to_str().drop_suffix(".0")
			"Score ${shown(score)}, yours ${shown(worn_score)}. "
		}
		Err(NotShown) => ""
	}

headline : Str, U32 -> Overlay.Line
headline = |text, color| { text, color, size: 26, bold: True }

action_word : Verdict.Action -> Str
action_word = |action|
	match action {
		Wear => "Wear"
		Keep => "Keep"
		Identify => "Identify"
		Use => "Use"
		Upgrade => "Upgrade"
		Sell => "Sell"
		Disenchant => "Disenchant"
		Salvage => "Salvage"
		Stash => "Stash"
		QuestItem => "Quest item"
		Buy => "Buy"
		BuyToUpgrade => "Buy to upgrade"
		DontBuy => "Don't buy"
		DontBuyYet => "Don't buy yet"
		YourCall => "Your call"
		UseIt => "Use it"
		SaveIt => "Save it"
		PickThis => "Pick this"
		DontPickOne => "Don't pick one"
		NotForThisBuild => "This build doesn't use it"
		WorseThanYours => "It's worse than yours"
		WorthATry => "Worth a try"
		TryAnotherFirst => "Try another first"
		LookAgain => "Look again"
		CantTellYet => "Can't tell yet"
	}

## Why to buy a random item or not.
gamble_words : Gamble.Reason -> Str
gamble_words = |reason|
	match reason {
		NotUsed => "This build doesn't use it."
		UsedFrom(waits) => "This build only uses it ${starts_words(waits)}"
		NeedsSkill(skill) =>
			"This build wants one with ${skill}, and a random one can come with another skill."
		LosesSkills(skills) => "You'd lose ${joined(skills)}, which come with what you're wearing."
		HasBetter => "There's a better one in your bag."
		WearsUnique => "I can't compare it with the unique item you're wearing there."
		Unsure => "Point at what you're wearing there first, so I can compare."
		Good(count) => "What you're wearing there already has ${count.to_str()} good stats."
		UnreadDefences => "I couldn't read if it has energy shield."
		NotOnlyEnergyShield =>
			"Look for the one with only Energy Shield. The others need Strength or Dexterity."
		TooMuchGold({ needed }) =>
			"It could help, but it's too much gold to risk. Wait until you have ${needed.to_str()}."
		TryFirst({ class, most_gold }) => {
			price = "more than ${most_gold.to_str()} gold"
			"Look at ${a_random(class)} first. If that costs ${price}, this one is worth a try."
		}
		Weak(weak) => weakness_words(weak)
		UnreadPrice => "I couldn't read the price or your gold."
		UnknownKind => "I don't know this kind of item yet."
	}

## When a change in the build starts, to end a sentence, such as "from level 31." or "once you have
## Exsanguinate." A skill is only known once the skills window has shown it, so that says to look.
starts_words : List(Start.Need) -> Str
starts_words = |waits|
	match Start.only_level(waits) {
		Ok(level) => "from level ${level.to_str()}."
		Err(NotOnlyLevel) => {
			look = if (waits.any(is_skill)) " Look with the skills window open then." else ""
			"once ${joined(waits.map(need_words))}.${look}"
		}
	}

need_words : Start.Need -> Str
need_words = |need|
	match need {
		Level(level) => "you reach level ${level.to_str()}"
		Skill({ skill, level: Err(AnyLevel) }) => "you have ${Skill.readable(skill)}"
		Skill({ skill, level: Ok(level) }) => "${Skill.readable(skill)} is level ${level.to_str()}"
		Gear(class) => "you wear ${one_of(class)}"
	}

is_skill : Start.Need -> Bool
is_skill = |need|
	match need {
		Skill(_) => True
		Level(_) | Gear(_) => False
	}

## One item of a kind in a sentence, such as "a staff", "an amulet" or "boots".
one_of : Kind.Class -> Str
one_of = |class| {
	called = Kind.called(class)
	if called.ends_with("s") {
		called
	} else if ["a", "e", "i", "o", "u"].any(|vowel| called.starts_with(vowel)) {
		"an ${called}"
	} else {
		"a ${called}"
	}
}

## Why a kind of random item is worth a try, and which one to get when there are several.
worth_a_try : Gamble.Weak -> Str
worth_a_try = |weak| if weak.needs_only_energy_shield {
	"${weakness_words(weak)} Get the one with only Energy Shield."
} else {
	weakness_words(weak)
}

weakness_words : Gamble.Weak -> Str
weakness_words = |{ good_stats, .. }|
	match good_stats {
		Err(EmptySlot) => "You have an empty slot for it."
		Ok(0) => "What you're wearing there has no good stats."
		Ok(_) => "What you're wearing there has just one good stat."
	}

unchecked_warning : Str
unchecked_warning =
	"Some items aren't checked. Point at them first, because one could be an upgrade."

draft_message : Str, Str -> Cards.Draft
draft_message = |title, detail| draft([heading(title), body(detail, muted)], [])

## A card with these lines, which explain these outlines.
draft : List(Overlay.Line), List(Cards.Mark) -> Cards.Draft
draft = |lines, explains| {
	lines: card(lines).lines,
	explains,
	counts: [],
	outlines: [],
	suggests: [],
}

heading : Str -> Overlay.Line
heading = |text| { text, color: plain, size: 18, bold: True }

## Starts a short block of lines under a heading.
subheading : Str -> Overlay.Line
subheading = |text| { text, color: plain, size: 14, bold: True }

plain : U32
plain = 0xf6e9df

body : Str, U32 -> Overlay.Line
body = |text, color| { text, color, size: 14, bold: False }

show_sockets : Overlay.Line
show_sockets = tip(
	"To see if a socket is empty, turn on Always Show Sockets in the game's options.",
)

tip : Str -> Overlay.Line
tip = |text| { text, color: tip_color, size: 14, bold: True }

## Names a few slots. A longer list is harder to read than the outlines are to find.
point_at_gear : List(Kind.Slot) -> Overlay.Line
point_at_gear = |slots| {
	has_both_rings = [LeftRing, RightRing].all(|ring| slots.contains(ring))
	others = slots.drop_if(|slot| has_both_rings and [LeftRing, RightRing].contains(slot))
	names = others.map(|slot| "your ${slot.name()}")
		.concat(if (has_both_rings) ["both rings"] else [])
	asks = match slots {
		_ if names.len() > 3 => "the outlined gear you're wearing so I can update it"
		[_] if slots != [Gloves] and slots != [Boots] => "${joined(names)} so I can update it"
		_ => "${joined(names)} so I can update them"
	}
	{ text: "Point at ${asks}.", color: point_at_color, size: 14, bold: True }
}

## Names in a list, such as "level 8, 9 Strength and 12 Dexterity".
joined : List(Str) -> Str
joined = |names|
	match names {
		[.. as others, last] if !others.is_empty() => "${others |> Str.join_with(", ")} and ${last}"
		_ => names |> Str.join_with(", ")
	}

## What a headline that says what to do explains.
explained_by : Verdict.Action -> List(Cards.Mark)
explained_by = |action| meaning_of(action).map_ok(said_to_do_so) ?? []

## What a headline explains that says to do this with an item, which is outlined for that too.
said_to_do_so : Cards.Meaning -> List(Cards.Mark)
said_to_do_so = |meaning| [Settled, DoNow].map(|standing| { meaning, standing })

## Such as "a random belt" or "random boots".
a_random : Kind.Class -> Str
a_random = |class| {
	called = Kind.called(class)
	"${if (class.name().caseless_ascii_equals(called)) "" else "a "}random ${called}"
}

point_at_color : U32
point_at_color = 0xffffff

## Gear that nothing is known about until it's pointed at.
to_point_at : Cards.Mark
to_point_at = { meaning: ToPointAt, standing: NotChecked }

likely_to_sell : Cards.Mark
likely_to_sell = { meaning: ToSell, standing: NotChecked }

with_outlines :
	Cards.Draft, List(Overlay.ScreenArea), { mark : Cards.Mark, color : U32 } -> Cards.Draft
with_outlines = |shown, areas, { mark, color }| {
	..shown,
	outlines: shown.outlines.concat(areas.map(|area| { area, mark, color })),
}

## What an item is outlined for. The game has another word than "wear" for a flask.
meaning_for : Verdict.Action, Kind.Class -> Try(Cards.Meaning, [NotOutlined])
meaning_for = |action, class|
	if (action == Wear and Kind.is_flask(class)) Ok(ToEquip) else meaning_of(action)

## What an item is outlined for, going by what to do with it. Advice on what's for sale or in the
## crafting menu isn't about an item in the bag.
meaning_of : Verdict.Action -> Try(Cards.Meaning, [NotOutlined])
meaning_of = |action|
	match action {
		Wear => Ok(ToWear)
		Keep | QuestItem => Ok(ToKeep)
		Identify => Ok(ToIdentify)
		Use | UseIt => Ok(ToUse)
		Upgrade => Ok(ToUpgrade)
		Sell => Ok(ToSell)
		Disenchant => Ok(ToDisenchant)
		Salvage => Ok(ToSalvage)
		Stash => Ok(ToStash)
		YourCall => Ok(ToDecide)
		Buy
		| BuyToUpgrade
		| DontBuy
		| DontBuyYet
		| SaveIt
		| PickThis
		| DontPickOne
		| NotForThisBuild
		| WorseThanYours
		| WorthATry
		| TryAnotherFirst
		| LookAgain
		| CantTellYet => Err(NotOutlined)
	}

## An item in the bag that's yours to decide on is a material to use if you like, so it's outlined
## like one to use.
outline_color : Verdict.Action, Look.Choices -> U32
outline_color = |action, look| if (action == YourCall) tip_color else action_color(action, look)

## What to do with an item is in the colour the filter gives gear worth trying and gear to salvage.
## An item to identify is gear worth trying too.
action_color : Verdict.Action, Look.Choices -> U32
action_color = |action, look|
	match action {
		Wear | Keep | QuestItem | Identify | Buy | BuyToUpgrade | WorthATry => look.try_color
		Salvage => look.salvage_color
		Use
		| Upgrade
		| Sell
		| Disenchant
		| Stash
		| DontBuy
		| DontBuyYet
		| YourCall
		| UseIt
		| SaveIt
		| PickThis
		| DontPickOne
		| NotForThisBuild
		| WorseThanYours
		| TryAnotherFirst
		| LookAgain
		| CantTellYet => other_action_color(action)
	}

other_action_color : Verdict.Action -> U32
other_action_color = |action|
	match action {
		Disenchant | WorseThanYours | NotForThisBuild => disenchant_color
		Use | UseIt | Upgrade | PickThis => tip_color
		Stash | SaveIt => save_color
		Sell => sell_color
		Wear
		| Keep
		| Identify
		| Salvage
		| QuestItem
		| Buy
		| BuyToUpgrade
		| DontBuy
		| DontBuyYet
		| YourCall
		| DontPickOne
		| WorthATry
		| TryAnotherFirst
		| LookAgain
		| CantTellYet => muted
	}

## The item filter's amber for gear to disenchant.
disenchant_color : U32
disenchant_color = 0xffb400

## The item filter's blue for orbs to spend.
tip_color : U32
tip_color = 0x78b4ff

## The item filter's red for orbs to save.
save_color : U32
save_color = 0xff3344

sell_color : U32
sell_color = 0x808080

card : List(Overlay.Line) -> Overlay.Card
card = |lines| {
	lines: lines.drop_if(|line| line.text.is_empty()),
	rows: [],
	outlines: [],
	background: 0x17060a,
	border: 0x6b2a38,
	seconds: 8,
}

## Everything an outline can stand for, in the order the key says it.
every_mark : List(Cards.Mark)
every_mark = {
	standings = [DoNow, Settled, MayChange, NotChecked]
	meanings.join_map(|meaning| standings.map(|standing| { meaning, standing }))
}

meanings : List(Cards.Meaning)
meanings = [
	ToWear,
	ToEquip,
	ToKeep,
	ToIdentify,
	ToUse,
	ToUpgrade,
	ToSell,
	ToDisenchant,
	ToSalvage,
	ToStash,
	ToDecide,
	ToPointAt,
	NotForBuild,
]

## The rows of the key: the colours, then a footnote to the styles that no colour's entry says in
## words. The entry of a colour does if all of its outlines have that style, and no other colour's
## have. White says it in any case, because "to point at" is enough for that.
key_to : List(Cards.Count) -> List(List(Overlay.KeyLine))
key_to = |counts| {
	entries = counts.fold([], add_to_key)
	is_white = |{ stands_for, .. }| stands_for == [ToPointAt]
	said_for = |entry|
		match entry.standings {
			_ if is_white(entry) => NotChecked
			[only] => {
				has_it = |other| !is_white(other) and other.standings.contains(only)
				if (entries.count_if(has_it) == 1) only else Settled
			}
			_ => Settled
		}
	is_left_out = |{ standing, .. }|
		entries.any(|entry| entry.standings.contains(standing) and said_for(entry) != standing)
	[
		entries.map(|entry| color_line(entry, said_for(entry))),
		standings_in_words.keep_if(is_left_out).map(footnote),
	].drop_if(|row| row.is_empty())
}

## What the outlines of one colour stand for.
InColor : {
	color : U32,
	stands_for : List(Cards.Meaning),
	standings : List(Cards.Standing),
	count : U64,
}

add_to_key : List(InColor), Cards.Count -> List(InColor)
add_to_key = |entries, { meaning, standing, count, color }| {
	add_new = |known, one| if (known.contains(one)) known else known.append(one)
	if entries.any(|entry| entry.color == color) {
		entries.map(
			|entry| if entry.color == color {
				{
					..entry,
					stands_for: add_new(entry.stands_for, meaning),
					standings: add_new(entry.standings, standing),
					count: entry.count + count,
				}
			} else {
				entry
			},
		)
	} else {
		entries.append({ color, stands_for: [meaning], standings: [standing], count })
	}
}

## An entry for a colour, such as "2 to sell", "3 to wear or keep" or "1 to use now". Its mark is
## drawn like the outlines, or is a dot when those aren't all drawn the same.
color_line : InColor, Cards.Standing -> Overlay.KeyLine
color_line = |{ stands_for, standings, count, color }, standing| {
	verbs = stands_for.keep_oks(verb_for)

	# This is true of everything that's outlined like it.
	what_for = if verbs.len() < stands_for.len() {
		"not for your build"
	} else {
		"to ${either(verbs)}"
	}
	how_sure = match standing {
		DoNow => " now"
		Settled => ""
		MayChange => ", may change"
		NotChecked => if (stands_for == [ToPointAt]) "" else ", not checked"
	}
	mark = match standings {
		[only] => Frame(style_of(only))
		_ => Dot
	}
	{ text: "${count.to_str()} ${what_for}${how_sure}", color, size: 14, bold: True, mark }
}

## What the styles stand for that a colour's entry may leave out. Plain isn't one of them, because
## nothing has to be known about those outlines but their colour.
standings_in_words : List({ standing : Cards.Standing, words : Str })
standings_in_words = [
	{ standing: DoNow, words: "do now" },
	{ standing: MayChange, words: "may change" },
	{ standing: NotChecked, words: "not checked" },
]

## What a style stands for, such as "= not checked" after the top edge of such an outline. It looks
## like the rest of the card's plain text and not like an entry, because its colour stands for
## nothing.
footnote : { standing : Cards.Standing, words : Str } -> Overlay.KeyLine
footnote = |{ standing, words }| {
	text: "= ${words}",
	color: muted,
	size: 14,
	bold: False,
	mark: TopEdge(style_of(standing)),
}

muted : U32
muted = 0xdcbfb3

## What to do with what's outlined for this, as far as that's known.
verb_for : Cards.Meaning -> Try(Str, [NotKnown])
verb_for = |meaning|
	match meaning {
		ToWear => Ok("wear")
		ToEquip => Ok("equip")
		ToKeep => Ok("keep")
		ToIdentify => Ok("identify")
		ToUse => Ok("use")
		ToUpgrade => Ok("upgrade")
		ToSell => Ok("sell")
		ToDisenchant => Ok("disenchant")
		ToSalvage => Ok("salvage")
		ToStash => Ok("stash")
		ToDecide => Ok("decide on")
		ToPointAt => Ok("point at")
		NotForBuild => Err(NotKnown)
	}

## Words in a list to choose from, such as "wear, keep or identify".
either : List(Str) -> Str
either = |words|
	match words {
		[.. as others, last] if !others.is_empty() => "${others |> Str.join_with(", ")} or ${last}"
		_ => words |> Str.join_with(", ")
	}

## How an outline is drawn. The less there is of it, the less is known about what's in it, and what
## to do now has the most to it.
style_of : Cards.Standing -> Overlay.Style
style_of = |standing|
	match standing {
		DoNow => FilledCorner
		Settled => Plain
		MayChange => Dashed
		NotChecked => CornerMarks
	}

expect Verdict.every_orb.map(an_orb) == [
	"a Transmutation",
	"an Augmentation",
	"a Regal",
	"an Exalted",
]

expect [103.333333333333333333, 14.55, 87.5, 12, 0].map(short) == [
	"103.3",
	"14.6",
	"87.5",
	"12",
	"0",
]

# Each action is said in its own words, which the player reads first.
expect {
	actions = [
		Wear,
		Keep,
		Identify,
		Use,
		Upgrade,
		Sell,
		Disenchant,
		Salvage,
		Stash,
		QuestItem,
		Buy,
		BuyToUpgrade,
		DontBuy,
		DontBuyYet,
		YourCall,
	]
	actions.map(action_word) == [
		"Wear",
		"Keep",
		"Identify",
		"Use",
		"Upgrade",
		"Sell",
		"Disenchant",
		"Salvage",
		"Stash",
		"Quest item",
		"Buy",
		"Buy to upgrade",
		"Don't buy",
		"Don't buy yet",
		"Your call",
	]
}
expect {
	actions = [
		UseIt,
		SaveIt,
		PickThis,
		DontPickOne,
		NotForThisBuild,
		WorseThanYours,
		WorthATry,
		TryAnotherFirst,
		LookAgain,
		CantTellYet,
	]
	actions.map(action_word) == [
		"Use it",
		"Save it",
		"Pick this",
		"Don't pick one",
		"This build doesn't use it",
		"It's worse than yours",
		"Worth a try",
		"Try another first",
		"Look again",
		"Can't tell yet",
	]
}

# Where to use an uncut gem or an Artificer's Orb reads as its card says it.
expect [
	CutSkill("BoneCage"),
	LevelSkill({ skill: "BoneCage", to: 3, why: UsedMost }),
	LevelSkill({ skill: "BoneCage", to: 3, why: NextInBuild }),
	SeeSkills,
	NoneBelow(3),
].map(reason_words) == [
	"Cut Bone Cage from it. You don't have it yet.",
	"Level Bone Cage to 3. You use it most.",
	"Level Bone Cage to 3. It's next in your build.",
	"Look once with the skills window open, so I can say which skill to level.",
	"None of your build's skills is below level 3. Save it for later.",
]
expect {
	wand = Item.parse("Item Class: Wands\nRarity: Rare\nDoom Song\nBone Wand")
	for_wand = |is_worn| wand.map_ok(|gear| reason_words(ArtificerFor({ count: 2, gear, is_worn })))
	[True, False].map(for_wand) == [
		Ok("You have 2. Use one on your wand, for a rune."),
		Ok("You have 2. Use one on Doom Song, for a rune."),
	]
}

# A material names the gear to use it on, or says why to save it.
expect {
	gear = Fixture.item("Item Class: Wands\nRarity: Normal\nBone Wand")
	words = |material, use| reason_words(MaterialFor({ count: 2, material, use }))
	worn = UseOn({ gear, is_worn: True })
	[
		words(Alchemy, worn),
		words(Alchemy, UseOn({ gear, is_worn: False })),
		words(Scrap, worn),
		words(Whetstone, worn),
		words(Etcher, worn),
	] == [
		"You have 2. Use one on your wand, for four random stats.",
		"You have 2. Use one on the Bone Wand in your bag, for four random stats.",
		"You have 2. Use them on your wand up to 20% quality, for more energy shield.",
		"You have 2. Use them on your wand up to 20% quality, for more damage.",
		"You have 2. Use them on your wand up to 20% quality, to improve the skill it grants.",
	]
}
expect Verdict.every_material.map(|material| material_words(material, NoneGoodEnough)) == [
	"They add four random stats. Save them for a white weapon or amulet close to your level.",
	"They improve armour. Save them for energy shield armour with two good stats.",
	"They only improve martial weapons. Save them for a weapon with two good stats.",
	"They only improve the skill a wand, staff or sceptre grants. Save them for one with two good"
		.concat(" stats and a skill you use."),
]
expect [
	material_words(Scrap, SaveUntil(30)),
	material_words(Scrap, NothingTakesIt),
	material_words(Whetstone, NothingTakesIt),
] == [
	"They improve armour. Save them until level 30. You replace gear too soon before.",
	"They improve armour. That isn't worth it for this build while you level.",
	"They only improve martial weapons. Nothing you wear takes them.",
]

# The next step says where the material is too.
expect {
	gear = Fixture.item("Item Class: Wands\nRarity: Normal\nBone Wand")
	use = |is_in_sight|
		step_line(
			UseMaterial({ material: Alchemy, gear, is_worn: True, is_in_sight }),
			Look.defaults,
		).text
	[True, False].map(use) == [
		"Use the outlined Orb of Alchemy on your wand, for four random stats.",
		"Use the Orb of Alchemy from your bag on your wand, for four random stats.",
	]
}

# It's only right for the gear that was seen, and its outlines are explained.
expect {
	gear = Fixture.item("Item Class: Wands\nRarity: Normal\nBone Wand")
	step = UseMaterial({ material: Alchemy, gear, is_worn: True, is_in_sight: True })
	is_about_gear(step) and explained_by_step(step) == [{ meaning: ToUse, standing: DoNow }]
}

# A gem for a support names the skill it's for, and only says what's known about its attribute.
expect {
	options = [{ skill: "BoneCage", supports: ["Chain I"] }]
	make = |takes, first_short|
		MakeSupport({ support: "Chain I", skill: "BoneCage", takes, first_short, options })
	lacking = { support: "Heft", skill: "Bonestorm", attribute: Strength, missing: 5 }
	put_in = |next, takes| PutSupport({ skill: "BoneCage", next, takes })
	[
		make(Err(KnownToFit), Err(NoneShort)),
		make(Ok(Dexterity), Err(NoneShort)),
		make(Err(Unsaid), Ok(lacking)),
		NoSupportToMake(TooWeak(lacking)),
		NoSupportToMake(GemTooLow({ support: "Heft", skill: "Bonestorm", gem_level: 5 })),
		NoSupportToMake(NothingWanted),
		put_in(Ok("RavenousSwarm"), Err(Unsaid)),
		put_in(Err(NoneNext), Ok(Strength)),
		NoPlaceForSupport(Weak(lacking)),
		NoPlaceForSupport(FromLevel({ skill: "BoneCage", level: 32 })),
		NoPlaceForSupport(SkillNotHad("BoneCage")),
		NoPlaceForSupport(Replaced),
		NoPlaceForSupport(NotInBuild),
	].map(reason_words) == [
		"Make Chain I for Bone Cage, unless it has that.",
		"Make Chain I for Bone Cage, unless it has that. It takes 5 Dexterity.",
		"Make Chain I for Bone Cage, unless it has that."
			.concat(" Heft for Bonestorm comes first, but needs up to 5 more Strength."),
		"Heft for Bonestorm needs up to 5 more Strength. Save it for later.",
		"It can't make what your build needs now."
			.concat(" Heft for Bonestorm takes an uncut gem of level 5."),
		"Your build needs no support for your skills now. Save it for later.",
		"Put it in Bone Cage, or in Ravenous Swarm if Bone Cage has it already.",
		"Put it in Bone Cage, unless that has it already. It takes 5 Strength.",
		"It's for Bonestorm, but needs up to 5 more Strength.",
		"Your build uses it in Bone Cage from level 32.",
		"It's for Bone Cage, which you don't have yet.",
		"Your build doesn't use it any more.",
		"This build doesn't use it.",
	]
}

# With nothing to pick, the card for picking a support says why.
expect texts_of(
	Cards.pick_support("Heft", { best: Err(NothingWanted), standing: NotNow }),
) == [
	"Don't pick one",
	"Heft",
	"Your build needs no support for your skills now. Save it for later.",
]

# A Jeweller's Orb names the skill it's for, and what to do when that has no use for it.
expect [Ok("BoneCage"), Err(NoneNext)]
	.map(|next| JewellerFor({ count: 2, skill: "RavenousSwarm", next, sockets: 3 }))
	.map(reason_words) == [
	"You have 2. Use one on Ravenous Swarm, or on Bone Cage if Ravenous Swarm has 3 sockets.",
	"You have 2. Use one on Ravenous Swarm, unless it has 3 sockets.",
]

# Each reason a verdict gives reads as the card says it.
expect {
	unmet = |amount, name| Attribute({ name, amount, is_unmet: True })
	lost = |amount, name| { name, amount, is_unmet: False }
	strength = { name: Strength, passives: 1 }
	[
		Better,
		Needs({ missing: [unmet(9, Strength)], near: [strength] }),
		Needs({
			missing: [unmet(9, Strength), unmet(8, Dexterity)],
			near: [strength, { name: Dexterity, passives: 1 }],
		}),
		Needs({ missing: [Level(20), unmet(9, Strength)], near: [strength] }),
		Needs({ missing: [unmet(16, Strength)], near: [{ name: Strength, passives: 2 }] }),
		Needs({ missing: [unmet(30, Strength)], near: [] }),
		BetterIfYouKeep([lost(20, Intelligence), lost(9, Strength)]),
		BetterButLoses({
			attributes: [lost(5, Dexterity), lost(12, Intelligence)],
			is_needed_by_gear: False,
		}),
		BetterButLoses({ attributes: [lost(12, Intelligence)], is_needed_by_gear: True }),
		NeedsGold(340),
		BetterAtLevel(8),
		BetterFrom([Level(31)]),
		CantTellWorth,
	].map(reason_words) == [
		"It's better than what you're wearing.",
		"It's better, but needs 9 Strength."
			.concat(" Picking Strength on one more Attribute passive is enough."),
		"It's better, but needs 9 Strength and 8 Dexterity."
			.concat(" Picking Strength on one more Attribute passive")
			.concat(" and Dexterity on another is enough."),
		"It's better, but needs level 20 and 9 Strength."
			.concat(" Picking Strength on one more Attribute passive is enough."),
		"It's better, but needs 16 Strength."
			.concat(" Picking Strength on two more Attribute passives is enough."),
		"It's better, but needs 30 Strength.",
		"It's better, if you still have 20 Intelligence and 9 Strength without yours.",
		"It's better, but you'd lose 5 Dexterity and 12 Intelligence."
			.concat(" Check that your gems still work."),
		"It's better, but you'd lose 12 Intelligence."
			.concat(" Check that your gems and other gear still work."),
		"It's better, but you need 340 more gold.",
		"It's better than what you're wearing if you're level 8.",
		"It's better, but this build only uses it from level 31.",
		"I can't tell if it's worth the gold.",
	]
}

# Something to get rid of says why, and to wait when it can't be salvaged yet.
expect {
	reasons = [
		Recycle(NoBetter),
		Recycle(Unreachable([{ name: Strength, amount: 60, is_unmet: True }])),
		SalvageLater(WantsSkill("Skeletal Warrior")),
		TooPlainToDisenchant(NotForBuild),
		Recycle(NotForBuild),
		Recycle(Outgrown),
		Recycle(SkillBeaten),
	]
	reasons.map(reason_words) == [
		"It's no better than what you're wearing.",
		"This build won't reach 60 Strength.",
		"This build wants one with Skeletal Warrior. Salvage it once that's unlocked.",
		"This build doesn't use it. White items can't be disenchanted.",
		"This build doesn't use it.",
		"This build only wants pure energy shield armour by now.",
		"This build doesn't use its skill, and its stats are unlikely to beat yours.",
	]
}

# Currency says how many there are and what they're for, when that's known.
expect {
	reasons = [
		UncutSupport,
		UncutSkill,
		Shard(3),
		Stack({ name: "Orb of Transmutation", count: 10 }),
		Stack({ name: "Chaos Orb", count: 2 }),
		UselessRune,
		Rune([
			{ gear: "Wand or Staff", stat: "25% Increased Spell Damage" },
			{ gear: "Armour", stat: "+10% to Fire Resistance" },
		]),
	]
	reasons.map(reason_words) == [
		"Make a support gem from your build.",
		"Make or level up a skill from your build.",
		"You have 3. A full stack turns into an orb.",
		"You have 10. Use them on white gear you'd wear.",
		"You have 2.",
		"It has no stats this build wants.",
		"Wand or Staff: 25% Increased Spell Damage. Armour: +10% to Fire Resistance."
			.concat(" It can't be taken back out, so use it on gear you'll keep."),
	]
}

# Each reason the crafting menu gives reads as its card says it.
expect {
	beat = |missing_stats| WouldBeat({ missing_stats, level_to_check: Err(LevelIsFine) })
	[
		beat(1),
		beat(2),
		TooFewGoodStats,
		FlasksWaitUntil(26),
		Adds({ orb: Regal, good_stats: 1 }),
		Adds({ orb: Exalted, good_stats: 3 }),
		Adds({ orb: Regal, good_stats: 2 }),
		Adds({ orb: Augmentation, good_stats: 1 }),
		Adds({ orb: Transmutation, good_stats: 0 }),
		LastOne,
		RoomForAugmentation,
		BetterInBag,
		NeedsItMore({ name: "Thing of Skill", class: Boots, is_worn: True }),
		NeedsItMore({ name: "Thing of Skill", class: Belts, is_worn: True }),
		NeedsItMore({ name: "Thing of Skill", class: Rings, is_worn: True }),
		NeedsItMore({ name: "Thing of Skill", class: Boots, is_worn: False }),
		AddsSocket,
		NeedsTwoGoodStats,
		NotForBuild,
		UsedFrom([Level(31)]),
		UnknownOrb,
		AsItIs(
			Needs({
				missing: [Attribute({ name: Strength, amount: 9, is_unmet: True })],
				near: [{ name: Strength, passives: 1 }],
			}),
		),
	].map(craft_words) == [
		"One more good stat would beat yours.",
		"Two more good stats would beat yours.",
		"The item has too few good stats.",
		"Flasks can wait until level 26.",
		"It has 1 good stat, and this adds another.",
		"It has 3 good stats, and this adds another.",
		"Both stats are good, and it adds a third.",
		"It adds a second stat.",
		"It adds a first stat.",
		"It's your last one.",
		"The item still has room for an Augmentation.",
		"There's a better one in your bag.",
		"Your boots need it more.",
		"Your belt needs it more.",
		"Thing of Skill needs it more.",
		"Thing of Skill needs it more.",
		"It adds a socket for a rune.",
		"Use it on an item with two good stats.",
		"This build doesn't use the item.",
		"This build only uses it from level 31.",
		"I don't know this one yet.",
		"It's better, but needs 9 Strength."
			.concat(" Picking Strength on one more Attribute passive is enough."),
	]
}

# Buying to upgrade says when the level has to be checked.
expect reason_words(
	WouldBeat({ missing_stats: 1, level_to_check: Ok(8) }),
) == "One more good stat would beat yours if you're level 8."

# Each reason to buy a random item or not reads as its card says it.
expect {
	weak = |good_stats| Weak({ class: Boots, good_stats, needs_only_energy_shield: False })
	reasons = [
		NotUsed,
		UsedFrom([Level(31)]),
		NeedsSkill("Skeletal Warrior"),
		LosesSkills(["Bone Blast", "Skeletal Warrior"]),
		HasBetter,
		WearsUnique,
		Unsure,
		Good(2),
		UnreadDefences,
		NotOnlyEnergyShield,
		TooMuchGold({ needed: 2540 }),
		TryFirst({ class: Boots, most_gold: 500 }),
		TryFirst({ class: Rings, most_gold: 500 }),
		weak(Err(EmptySlot)),
		weak(Ok(0)),
		weak(Ok(1)),
		UnreadPrice,
		UnknownKind,
	]
	reasons.map(gamble_words) == [
		"This build doesn't use it.",
		"This build only uses it from level 31.",
		"This build wants one with Skeletal Warrior, and a random one can come with another skill.",
		"You'd lose Bone Blast and Skeletal Warrior, which come with what you're wearing.",
		"There's a better one in your bag.",
		"I can't compare it with the unique item you're wearing there.",
		"Point at what you're wearing there first, so I can compare.",
		"What you're wearing there already has 2 good stats.",
		"I couldn't read if it has energy shield.",
		"Look for the one with only Energy Shield. The others need Strength or Dexterity.",
		"It could help, but it's too much gold to risk. Wait until you have 2540.",
		"Look at random boots first. If that costs more than 500 gold, this one is worth a try.",
		"Look at a random ring first. If that costs more than 500 gold, this one is worth a try.",
		"You have an empty slot for it.",
		"What you're wearing there has no good stats.",
		"What you're wearing there has just one good stat.",
		"I couldn't read the price or your gold.",
		"I don't know this kind of item yet.",
	]
}

texts_of : { lines : List(Overlay.Line), .. } -> List(Str)
texts_of = |shown| shown.lines.map(|line| line.text)

# The seller's card names the kind to buy, and which one of it.
expect {
	gloves = { class: Gloves, good_stats: Ok(0), needs_only_energy_shield: True }
	sure = { is_sure: True, has_unchecked: False }
	texts_of(Cards.random_items(Ok({ weak: gloves, most_gold: 500 }), sure)) == [
		"One thing is worth a try",
		"Buy random gloves if the price is 500 gold or less.",
		"What you're wearing there has no good stats. Get the one with only Energy Shield.",
	]
}

# Each reason to use a forgemark material reads as its card says it.
expect {
	marked = |effect| Mark({ effect, modifier: "9% increased Cast Speed" })
	reasons = [
		marked(Upgrades),
		marked(Swaps),
		PastLimit({ effect: Upgrades, limit: 35 }),
		KeepFor({ effect: Upgrades, goes_on: "weapon or quiver", limit: Ok(35) }),
		KeepFor({ effect: Swaps, goes_on: "jewel", limit: Err(AnyLevel) }),
	]
	reasons.map(forgemark_words) == [
		"Mark its 9% increased Cast Speed. Reforging raises that a tier."
			.concat(" An item can only be reforged once, so look again before you pick."),
		"Mark its 9% increased Cast Speed, which this build has no use for."
			.concat(" Reforging swaps it for a random one. An item can only be reforged once,")
			.concat(" so look again before you pick."),
		"It raises one modifier a tier when you reforge the item."
			.concat(" It only works up to item level 35,")
			.concat(" and what you find by now is likely higher."),
		"It raises one modifier a tier when you reforge the item."
			.concat(" Keep it for a yellow weapon or quiver with a stat this build wants,")
			.concat(" up to item level 35."),
		"It swaps one modifier for a random one when you reforge the item."
			.concat(" Keep it for a yellow jewel with two good stats and one to lose."),
	]
}

# Each reason to pick a modifier or none reads as its card says it.
expect {
	useless = |modifier, may_take_another|
		Pick({ modifier, why: Useless({ may_take_another: may_take_another }) })
	[
		Pick({ modifier: "9% increased Cast Speed", why: MostWorth }),
		useless("Gain 6 Life per Enemy Killed", False),
		useless("5% increased Light Radius", True),
		PickAnyway({
			modifier: "20% increased Spell Damage",
			scores: Ok({ score: 65, worn_score: 90.25 }),
		}),
		PickAnyway({ modifier: "20% increased Spell Damage", scores: Err(NotShown) }),
		UseElsewhere(Ok({ score: 65, worn_score: 90 })),
		NoUseForAny,
		WantsAll,
		UnknownEffect({ most_wanted: Ok("9% increased Cast Speed") }),
		UnknownEffect({ most_wanted: Err(NoneFits) }),
	].map(pick_words) == [
		"9% increased Cast Speed. It's worth the most to this build.",
		"Gain 6 Life per Enemy Killed. This build has no use for it.",
		"5% increased Light Radius. This build has no use for it."
			.concat(" If it shares its tier with the line above or below, they go together."),
		"Score 65, yours 90.25. An item can only be reforged once. If you still want to,"
			.concat(" pick 20% increased Spell Damage."),
		"An item can only be reforged once. If you still want to, pick 20% increased Spell Damage.",
		"Score 65, yours 90. Go back and use this on another item.",
		"This build has no use for any of these. Go back and use this on another item.",
		"This build wants all of these. Go back and use this on another item.",
		"I don't know what happens to the one you pick."
			.concat(" This build wants 9% increased Cast Speed most."),
		"I don't know what happens to the one you pick.",
	]
}

shown_by_build_failure : Build.Failure -> List(Str)
shown_by_build_failure = |failure| texts_of(Cards.build_failure(failure))

expect shown_by_build_failure(NoBuildPicked) == [
	"No build picked",
	"Pick one in the game's build planner.",
]
expect shown_by_build_failure(Unusable({ file: "One.build", problem: NoFile })) == [
	"I can't find your build file",
	"One.build",
]
expect shown_by_build_failure(Unusable({ file: "One.build", problem: NoSection })) == [
	"I don't know your build",
	"Pick one in the game that has a \"nevermore\" section.",
]
expect shown_by_build_failure(Unusable({ file: "One.build", problem: NotJson })) == [
	"Your build file isn't valid JSON",
	"Check One.build for a missing comma, quote or bracket.",
]
expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: Missing({ place: "weights", found_instead: Ok("weight") }),
	}),
) == ["Fix the nevermore section of One.build", "weights is missing. Is \"weight\" a typo?"]
expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: Missing({
			place: "slots entry 2: needs_energy_shield",
			found_instead: Err(NothingElse),
		}),
	}),
) == ["Fix the nevermore section of One.build", "slots entry 2: needs_energy_shield is missing"]
expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: WrongType({ place: "weights entry 1: weight", should_be: "a number" }),
	}),
) == ["Fix the nevermore section of One.build", "weights entry 1: weight should be a number"]
expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: UnknownClass({ place: "slots entry 1", class: "Helmet", meant: Ok(Helmets) }),
	}),
) == [
	"Fix the nevermore section of One.build",
	"slots entry 1: \"Helmet\" isn't an item class. Did you mean \"Helmets\"?",
]
expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: UnknownClass({ place: "slots entry 1", class: "Hat", meant: Err(NoGuess) }),
	}),
) == [
	"Fix the nevermore section of One.build",
	"slots entry 1: \"Hat\" isn't an item class. The README lists them.",
]
expect shown_by_build_failure(
	Unusable({ file: "One.build", problem: UnknownField("pure_energy_shield_after") }),
) == [
	"Fix the nevermore section of One.build",
	"I don't know the field \"pure_energy_shield_after\". The README lists them.",
]
expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: UnweightedStat({ place: "search entry 1", stat: "+# to maximum Lif" }),
	}),
) == [
	"Fix the nevermore section of One.build",
	"search entry 1: \"+# to maximum Lif\" isn't a stat in weights. Copy it from there.",
]

expect shown_by_build_failure(
	Unusable({
		file: "One.build",
		problem: UnknownSupport({ place: "supports entry 1", id: "SupportGemCain" }),
	}),
) == [
	"Fix the nevermore section of One.build",
	"supports entry 1: none of your build's skills gets \"SupportGemCain\"."
		.concat(" Copy its id from the skill."),
]

expect {
	shown = |uncut_gem, note|
		texts_of(Cards.planned_gem({ name: "Ravenous Swarm", uncut_gem, level: 4, note }))
	how = "Cut it from one of level 4 or higher."
	[shown(SpiritGem, Ok("Your first Spirit gem.")), shown(SkillGem, Err(NoNote))] == [
		[
			"Uncut Spirit Gem",
			"Ravenous Swarm",
			"${how} An Uncut Skill Gem lists it too, but can't make it.",
			"Your first Spirit gem.",
		],
		["Uncut Skill Gem", "Ravenous Swarm", how],
	]
}

# A reward's card names the charm to take when that's another one. Only one can be pointed at.
expect {
	shown = |choice| texts_of(Cards.charm_offer("Topaz Charm", choice))
	aged = Aged(AtLevel(7))
	[
		shown(TakeIt({ lowest: [Lightning], age: Fresh })),
		shown(TakeIt({ lowest: [Fire, Lightning], age: aged })),
		shown(TakeAnother({ lowest: [Fire, Cold], age: aged })),
		shown(LookFirst(NeverRead)),
	] == [
		["Pick this", "Topaz Charm", "Lightning is your lowest resistance.", charm_use],
		[
			"Pick this",
			"Topaz Charm",
			"Fire and lightning are your lowest resistances. I read your resistances at level 7.",
			charm_use,
		],
		[
			"Pick the fire or cold resistance charm",
			"Not Topaz Charm",
			"Fire and cold are your lowest resistances. I read your resistances at level 7.",
			"If there's none for that, this one will do.",
		],
		[
			"Look again",
			"Topaz Charm",
			"Look once with the character screen open, so I can say which charm to take.",
		],
	]
}

# A rune's card says where it goes, what was read when, and what to do when the better one isn't
# there.
expect {
	gear = Fixture.item("Item Class: Wands\nRarity: Magic\nThing\n--------\n+5 to maximum Life")
	spell_damage = "25% increased Spell Damage"
	iron = { rune: "Lesser Iron Rune", gear, stat: spell_damage, basis: NoResistance }
	cold_stat = "+10% to Cold Resistance"
	boots = { ..gear, class: Boots }
	glacial = |basis| { rune: "Lesser Glacial Rune", gear: boots, stat: cold_stat, basis }
	aged = Lowest(Aged(AtLevel(7)))
	shown = |choice, needs_socket|
		texts_of(Cards.rune_offer("Lesser Iron Rune", { choice, needs_socket }))
	[
		shown(TakeIt(iron), False),
		shown(TakeIt(iron), True),
		shown(TakeAnother({ better: glacial(aged), has_use: True }), False),
		shown(TakeAnother({ better: glacial(Lowest(Fresh)), has_use: False }), True),
		shown(TakeAnother({ better: glacial(LookFirst(NeverRead)), has_use: True }), False),
		shown(TakeIt(glacial(LookFirst(NeverRead))), False),
	] == [
		["Pick this", "Lesser Iron Rune", "For your wand: 25% increased Spell Damage."],
		[
			"Pick this",
			"Lesser Iron Rune",
			"For a socket in your wand: 25% increased Spell Damage.",
			"An Artificer's Orb adds one. Keep the rune until then.",
		],
		[
			"Pick the Lesser Glacial Rune",
			"Not Lesser Iron Rune",
			"For your boots: +10% to Cold Resistance.",
			"Cold is your lowest resistance. I read your resistances at level 7.",
			"If it isn't there, this one will do.",
		],
		[
			"Pick the Lesser Glacial Rune",
			"Not Lesser Iron Rune",
			"For a socket in your boots: +10% to Cold Resistance.",
			"Cold is your lowest resistance.",
			"An Artificer's Orb adds one. Keep the rune until then.",
			"If it isn't there, look at the others.",
		],
		look_for_rune,
		look_for_rune,
	]
}

look_for_rune : List(Str)
look_for_rune = [
	"Look again",
	"Lesser Iron Rune",
	"Look once with the character screen open, so I can say which rune to take.",
]

# Where an uncut gem is spent, the card names the skill to pick when that's another one.
expect {
	shown = |use| texts_of(Cards.pick_skill("Bone Cage", { use, gem_level: 4 }))
	[
		shown(Ok(Level({ skill: "BoneCage", to: 4, why: UsedMost }))),
		shown(Ok(Level({ skill: "Unearth", to: 4, why: UsedNow }))),
		shown(Ok(Cut("RavenousSwarm"))),
		shown(Err(NoneBelow)),
	] == [
		["Pick this", "Bone Cage", "You use it most."],
		["Pick Unearth", "Not Bone Cage", "You use it now."],
		["Pick Ravenous Swarm", "Not Bone Cage", "You don't have it yet."],
		[
			"Don't pick one",
			"Bone Cage",
			"None of your build's skills is below level 4. Save it for later.",
		],
	]
}

shown_by_settings_failure : Settings.Problem -> List(Str)
shown_by_settings_failure = |problem|
	texts_of(Cards.settings_failure(problem, "open Nevermore again"))

expect shown_by_settings_failure(NotJson) == [
	"Your settings file isn't valid JSON",
	"Check settings.json for a missing comma, quote or bracket, then open Nevermore again.",
]
expect [
	UnknownField("Look"),
	WrongType({ place: "shortcuts: look", should_be: "a list" }),
	UnknownKeys({ place: "shortcuts: look entry 2", keys: "F25" }),
	NeededElsewhere({ place: "shortcuts: look entry 1", keys: "K" }),
	SpoilsPaste({ place: "shortcuts: paste_search entry 1", keys: "Alt+V" }),
	KeysUsedTwice({ keys: "F9", first: "look", second: "quit" }),
	NotAColor({ place: "filter: try_color", text: "purple" }),
	NotAGameColor({ place: "filter: marker_color", text: "Gray" }),
	OutOfRange({ place: "filter: yellow_size", found: 50, least: 18, most: 45 }),
].map(shown_by_settings_failure) == [
	[
		"Fix settings.json",
		"I don't know the field \"Look\". The README lists them.",
		"Then open Nevermore again.",
	],
	["Fix settings.json", "shortcuts: look should be a list", "Then open Nevermore again."],
	[
		"Fix settings.json",
		"shortcuts: look entry 2: I don't know the shortcut \"F25\". The README lists the keys.",
		"Then open Nevermore again.",
	],
	[
		"Fix settings.json",
		"shortcuts: look entry 1: \"K\" is needed to type, copy or paste. Try it with Ctrl+Alt.",
		"Then open Nevermore again.",
	],
	[
		"Fix settings.json",
		"shortcuts: paste_search entry 1: holding \"Alt+V\" would spoil the paste."
			.concat(" Choose a key that isn't V, and add Ctrl to Alt or Shift."),
		"Then open Nevermore again.",
	],
	[
		"Fix settings.json",
		"shortcuts: \"F9\" is used twice, for look and for quit",
		"Then open Nevermore again.",
	],
	[
		"Fix settings.json",
		"filter: try_color: \"purple\" isn't a colour. Write it like \"#CD5AFF\".",
		"Then open Nevermore again.",
	],
	[
		"Fix settings.json",
		"filter: marker_color: \"Gray\" isn't one of the game's colours. The README lists them.",
		"Then open Nevermore again.",
	],
	[
		"Fix settings.json",
		"filter: yellow_size is 50, but it has to be from 18 to 45",
		"Then open Nevermore again.",
	],
]

# What to do next depends on what was being done when the mistake was found.
expect {
	problem = OutOfRange({ place: "filter: sound", found: 17, least: 0, most: 16 })
	shown = Cards.settings_failure(problem, "update the filter again")
	texts_of(shown).last() == Ok("Then update the filter again.")
}

# The colours for salvaging and for gear worth trying are chosen, and what else is outlined keeps
# its own. An item to identify is worth trying.
expect {
	look = { ..Look.defaults, try_color: 0x010203, salvage_color: 0x040506 }
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marks = [Wear, Keep, Identify, Salvage, Stash, Disenchant, Sell].map(
		|action| { area, action, standing: Settled },
	)
	Cards.mark_in_bag(Cards.nothing, marks, { look: look })
		.outlines.map(|outline| outline.color) == [
		0x010203,
		0x010203,
		0x010203,
		0x040506,
		0xff3344,
		0xffb400,
		0x808080,
	]
}

# The key counts the outlines of each colour on screen, in the same order every time, but leaves out
# the ones that the card already explains.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marks = [Sell, Stash, Sell, QuestItem, Wear].map(|action| { area, action, standing: Settled })
	key = |shown, look| {
		checked = Cards.mark_in_bag(shown, marks, { look: look })
		row = Cards.finished(Cards.mark_not_for_build(checked, [area]), look).rows.join()
		row.map(|line| (line.text, line.color))
	}
	sell = advise(
		"Linen Belt",
		{ action: Sell, reason: "It's no better than what you're wearing." },
	)
	[
		key(Cards.nothing, Look.defaults),
		key(sell, Look.defaults),
		key(Cards.nothing, { ..Look.defaults, shows_color_key: False }),
	] == [
		[
			("2 to wear or keep", 0xcd5aff),
			("3 to sell", 0x808080),
			("1 to stash", 0xff3344),
			("= not checked", muted),
		],
		[
			("2 to wear or keep", 0xcd5aff),
			("1 to sell, not checked", 0x808080),
			("1 to stash", 0xff3344),
		],
		[],
	]
}

# What a card's lines explain goes by what they're about, so every way of saying it counts.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	belt = Fixture.item("Item Class: Belts\nRarity: Normal\nLinen Belt")
	after_step = |step| {
		status = Cards.status({
			steps: [step],
			to_do: [],
			not_for_build: 0,
			seen_now: Part,
			level: Ok(8),
			gear_age: Fresh,
			orbs: [],
			play: Err(NothingPlanned),
			waits: [],
			look: Look.defaults,
		})
		marks = [Wear, Use].map(|action| { area, action, standing: Settled })
		checked = Cards.mark_in_bag(status, marks, { look: Look.defaults })
		Cards.finished(Cards.mark_gear(checked, [area]), Look.defaults)
			.rows.join().map(|line| line.text)
	}
	use_orb_on_belt = UseOrb({
		orb: Augmentation,
		item: belt,
		item_place: Worn,
		last_count: 1,
		count_age: Fresh,
		is_in_sight: True,
	})
	wear_belt = Wear([{ item: belt, level_to_check: Err(LevelIsFine) }])
	[CountOrbs(NeverRead), PointAtGear([Belt]), wear_belt, use_orb_on_belt].map(after_step) == [
		["1 to wear", "1 to use", "1 to point at"],
		["1 to wear", "1 to use"],
		["1 to wear", "1 to use", "1 to point at"],
		["1 to wear", "1 to use", "1 to point at"],
	]
}

expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	key = |shown| {
		checked = Cards.mark_in_bag(
			Cards.mark_gear(shown, [area]),
			[Use, Sell].map(|action| { area, action, standing: Settled }),
			{ look: Look.defaults },
		)
		Cards.finished(checked, Look.defaults).rows.join().map(|line| line.text)
	}
	for_window = |count| Cards.for_window({
		action: Sell,
		count,
		for_others: [],
		has_more_to_check: False,
		has_unchecked: False,
		not_for_build: 0,
		look: Look.defaults,
	})
	status = |not_for_build| Cards.status({
		steps: [CountOrbs(NeverRead)],
		to_do: [],
		not_for_build,
		seen_now: Part,
		level: Ok(8),
		gear_age: Fresh,
		orbs: [],
		play: Err(NothingPlanned),
		waits: [],
		look: Look.defaults,
	})
	worn = |orb_tip|
		Cards.worn({
			name: "Linen Belt",
			class: Belts,
			is_new: False,
			is_crafting: False,
			orb_tip,
			count_age: Fresh,
		})
	[
		key(worn(Err(NoOrb))),
		key(worn(Ok({ orb: Augmentation, last_count: 1 }))),
		key(for_window(0)),
		key(for_window(1)),
		key(status(0)),
		key(status(1)),
	] == [
		["1 to use", "1 to sell", "1 to point at"],
		["1 to use", "1 to sell", "1 to point at"],
		["1 to use", "1 to sell", "1 to point at"],
		["1 to use", "1 to point at"],
		["1 to use", "1 to sell", "1 to point at"],
		["1 to use", "1 to sell", "1 to point at"],
	]
}

# The gear to point at is in words on a card that asks for it, and only asked for when there's any.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	[[], [{ slot: Belt, frame: area }]].map(
		|gear| {
			shown = Cards.finished(Cards.point_out(Cards.nothing, gear), Look.defaults)
			(shown.lines.len(), shown.rows.len(), shown.outlines.len())
		},
	) == [(2, 0, 0), (3, 0, 1)]
}
expect [
	[Belt],
	[Boots],
	[LeftRing],
	[LeftRing, Amulet, RightRing],
	[Weapon, Amulet, LeftRing, RightRing],
	[Weapon, OffHand, Gloves, Boots],
].map(|slots| point_at_gear(slots).text) == [
	"Point at your belt so I can update it.",
	"Point at your boots so I can update them.",
	"Point at your left ring so I can update it.",
	"Point at your amulet and both rings so I can update them.",
	"Point at your weapon, your amulet and both rings so I can update them.",
	"Point at the outlined gear you're wearing so I can update it.",
]

# A material to use or to decide on is outlined too, so the key says so.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marks = [UseIt, YourCall].map(|action| { area, action, standing: Settled })
	checked = Cards.mark_in_bag(Cards.nothing, marks, { look: Look.defaults })
	Cards.finished(checked, Look.defaults).rows.join().map(|line| (line.text, line.color)) == [
		("2 to use or decide on", tip_color),
	]
}

# An item to identify and one to upgrade are each counted as that.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marks = [Identify, Upgrade].map(|action| { area, action, standing: Settled })
	checked = Cards.mark_in_bag(Cards.nothing, marks, { look: Look.defaults })
	Cards.finished(checked, Look.defaults).rows.join().map(|line| line.text) == [
		"1 to identify",
		"1 to upgrade",
	]
}

# What's outlined without advice of its own says in the key what its outline is for.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	key = |shown|
		Cards.finished(shown, Look.defaults).rows.join().map(|line| (line.text, line.color))
	[
		key(Cards.mark_gear(Cards.nothing, [area])),
		key(Cards.mark_use(Cards.nothing, [area, area])),
		key(Cards.mark_not_for_build(Cards.nothing, [area])),
		key(Cards.mark_unused(Cards.nothing, [area])),
	] == [
		[("1 to point at", 0xffffff)],
		[("2 to use now", 0x78b4ff)],
		[("1 to sell, not checked", 0x808080)],
		[("1 not for your build, not checked", 0x808080)],
	]
}

# The counts a card came with and the ones for its other outlines are in one order.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	status = Cards.status({
		steps: [],
		to_do: two_to_sell_and_one_to_stash,
		not_for_build: 0,
		seen_now: Part,
		level: Ok(8),
		gear_age: Fresh,
		orbs: [],
		play: Err(NothingPlanned),
		waits: [],
		look: Look.defaults,
	})
	quest_item = { area, action: QuestItem, standing: Settled }
	checked = Cards.mark_in_bag(status, [quest_item], { look: Look.defaults })
	Cards.finished(checked, Look.defaults).rows.join().map(|line| line.text) == [
		"1 to keep",
		"2 to sell",
		"1 to stash",
	]
}

## How someone without one kind of cone sees colours, from Machado, Oliveira and Fernandes (2009).
protanopia : List(F64)
protanopia = [
	0.152286,
	1.052583,
	-0.204868,
	0.114503,
	0.786281,
	0.099216,
	-0.003882,
	-0.048116,
	1.051998,
]

deuteranopia : List(F64)
deuteranopia = [
	0.367322,
	0.860646,
	-0.227968,
	0.280085,
	0.672501,
	0.047413,
	-0.011820,
	0.042940,
	0.968881,
]

tritanopia : List(F64)
tritanopia = [
	1.255528,
	-0.076749,
	-0.178779,
	-0.078411,
	0.930809,
	0.147602,
	0.004733,
	0.691367,
	0.303900,
]

distance : List(F64), List(F64) -> F64
distance = |one, other|
	one.map2(other, |first, second| (first - second) * (first - second)).sum().sqrt()

## Where a colour is in the Oklab colour space, as someone with a kind of colour blindness sees it.
oklab : U32, List(F64) -> List(F64)
oklab = |color, vision| {
	{ red, green, blue } = Color.channels(color)
	linear = [red, green, blue].map(
		|channel| {
			value = channel.to_f64() / 255
			if (value <= 0.04045) value / 12.92 else ((value + 0.055) / 1.055).pow(2.4)
		},
	)
	seen = times(vision, linear).map(|value| value.max(0))
	times(to_oklab, times(to_cones, seen).map(|value| value.pow(1 / 3)))
}

## A matrix of three rows times a column of three.
times : List(F64), List(F64) -> List(F64)
times = |matrix, column|
	[0, 3, 6].map(
		|start| matrix.sublist({ start, len: 3 }).map2(column, |weight, value| weight * value)
			.sum(),
	)

to_oklab : List(F64)
to_oklab = [
	0.2104542553,
	0.7936177850,
	-0.0040720468,
	1.9779984951,
	-2.4285922050,
	0.4505937099,
	0.0259040371,
	0.7827717662,
	-0.8086757660,
]

to_cones : List(F64)
to_cones = [
	0.4122214708,
	0.5363325363,
	0.0514459929,
	0.2119034982,
	0.6806995451,
	0.1073969566,
	0.0883024619,
	0.2817188376,
	0.6299787005,
]

normal_vision : List(F64)
normal_vision = [1, 0, 0, 0, 1, 0, 0, 0, 1]

# Every two colours of outlines look different, also with each of the common kinds of colour
# blindness, and they stand out from an empty square in the bag and the game's red and blue ones.
# Distances are in the Oklab colour space, where black and white are 1 apart.
expect {
	outlines = [
		Look.defaults.try_color,
		Look.defaults.salvage_color,
		tip_color,
		save_color,
		disenchant_color,
		sell_color,
		point_at_color,
	]
	colour_blindness = [protanopia, deuteranopia, tritanopia]
	apart = |one, other, vision| distance(oklab(one, vision), oklab(other, vision))
	pairs_from = |one, index| outlines.drop_first(index + 1).map(|other| (one, other))
	is_seen_apart = |(one, other)| {
		is_apart_for = |vision| apart(one, other, vision) >= 0.05
		apart(one, other, normal_vision) >= 0.2 and colour_blindness.all(is_apart_for)
	}
	outlines.map_with_index(pairs_from).join().all(is_seen_apart)
}
expect {
	outlines = [
		Look.defaults.try_color,
		Look.defaults.salvage_color,
		tip_color,
		save_color,
		disenchant_color,
		sell_color,
		point_at_color,
	]
	squares = [0x090909, 0x2b0101, 0x00001c]
	colour_blindness = [protanopia, deuteranopia, tritanopia]
	apart = |one, other, vision| distance(oklab(one, vision), oklab(other, vision))
	outlines.all(
		|color| squares.all(
			|square| colour_blindness.append(normal_vision).all(
				|vision| apart(color, square, vision) >= 0.15,
			),
		),
	)
}

# Every two outlines that can be on screen together and don't mean the same are told apart, by
# their style or else by colours that differ in more than how light they are. Gear to point at is
# only on what's worn, where nothing else is unchecked.
expect {
	possible = [
		(Look.defaults.try_color, [DoNow, Settled, MayChange]),
		(tip_color, [DoNow, Settled, MayChange]),
		(Look.defaults.salvage_color, [Settled, MayChange, NotChecked]),
		(save_color, [Settled, MayChange, NotChecked]),
		(sell_color, [Settled, MayChange, NotChecked]),
		(disenchant_color, [Settled, MayChange]),
	]
	outlines = possible.join_map(
		|(color, standings)| standings.map(|standing| { color, style: style_of(standing) }),
	)
	colour_blindness = [protanopia, deuteranopia, tritanopia]
	apart = |one, other, vision| distance(oklab(one, vision), oklab(other, vision))
	shade_free = |color| oklab(color, normal_vision).drop_first(1)
	has_other_colour = |one, other|
		apart(one, other, normal_vision) >= 0.2
			and distance(shade_free(one), shade_free(other)) >= 0.05
			and colour_blindness.all(|vision| apart(one, other, vision) >= 0.05)
	is_told_apart = |(one, other)|
		one.style != other.style or has_other_colour(one.color, other.color)
	pairs_from = |one, index| outlines.drop_first(index + 1).map(|other| (one, other))
	outlines.map_with_index(pairs_from).join().all(is_told_apart)
}

# White is always corner marks, and those are only on worn gear, so it's never taken for the grey of
# what to sell in the bag.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marked = Cards.mark_gear(Cards.nothing, [area])
	Cards.finished(marked, Look.defaults).outlines == [
		{ area, color: point_at_color, style: CornerMarks },
	]
}

# Each standing has a style of its own, which its mark in the row has too, and words that say it.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	drawn = |standing| {
		marked = Cards.mark_in_bag(
			Cards.nothing,
			[{ area, action: Stash, standing }],
			{ look: Look.defaults },
		)
		{ rows, outlines, .. } = Cards.finished(marked, Look.defaults)
		(rows.join().map(|line| (line.text, line.mark)), outlines.map(|outline| outline.style))
	}
	[DoNow, Settled, MayChange, NotChecked].map(drawn) == [
		([("1 to stash now", Frame(FilledCorner))], [FilledCorner]),
		([("1 to stash", Frame(Plain))], [Plain]),
		([("1 to stash, may change", Frame(Dashed))], [Dashed]),
		([("1 to stash, not checked", Frame(CornerMarks))], [CornerMarks]),
	]
}

## The key of a card with these outlines in the bag, as the text, colour and mark of each entry.
key_for : List((Verdict.Action, Cards.Standing)) -> List(List((Str, U32, Overlay.Mark)))
key_for = |outlined| {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marks = outlined.map(|(action, standing)| { area, action, standing })
	entries_of(Cards.mark_in_bag(Cards.nothing, marks, { look: Look.defaults }))
}

entries_of : Cards.Draft -> List(List((Str, U32, Overlay.Mark)))
entries_of = |shown|
	Cards.finished(shown, Look.defaults).rows.map(
		|row| row.map(|line| (line.text, line.color, line.mark)),
	)

# Every colour has one entry, however its outlines are drawn. A style that only one colour has is
# said there, if all of that colour has it.
expect key_for([(Sell, MayChange), (Stash, NotChecked), (Sell, MayChange), (Disenchant, Settled)])
	== [
		[
			("2 to sell, may change", 0x808080, Frame(Dashed)),
			("1 to disenchant", 0xffb400, Frame(Plain)),
			("1 to stash, not checked", 0xff3344, Frame(CornerMarks)),
		],
	]

# Two things in one colour that stand the same share the entry and its style.
expect key_for([(Wear, MayChange), (Keep, MayChange)]) == [
	[("2 to wear or keep, may change", 0xcd5aff, Frame(Dashed))],
]

# One that several colours have is said below them, once. They're still drawn that way.
expect key_for([(Sell, NotChecked), (Salvage, NotChecked), (Wear, DoNow)]) == [
	[
		("1 to wear now", 0xcd5aff, Frame(FilledCorner)),
		("1 to sell", 0x808080, Frame(CornerMarks)),
		("1 to salvage", 0x46dc5f, Frame(CornerMarks)),
	],
	[("= not checked", muted, TopEdge(CornerMarks))],
]

# So is one that not all of its colour has, in the same order every time. That colour has a dot,
# because a plain frame would say that its outlines are plain.
expect key_for([(Sell, NotChecked), (Sell, Settled), (Use, MayChange), (Use, DoNow)]) == [
	[("2 to use", 0x78b4ff, Dot), ("2 to sell", 0x808080, Dot)],
	[
		("= do now", muted, TopEdge(FilledCorner)),
		("= may change", muted, TopEdge(Dashed)),
		("= not checked", muted, TopEdge(CornerMarks)),
	],
]

# The footnote is written like the plain text above the key, and the entries are bold.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	marks = [Sell, Salvage].map(|action| { area, action, standing: NotChecked })
	shown = Cards.mark_in_bag(Cards.nothing, marks, { look: Look.defaults })
	{ lines, rows, .. } = Cards.finished(shown, Look.defaults)
	plain_text = lines.drop_first(1).map(|line| (line.color, line.size, line.bold))
	(plain_text, rows.map(|row| row.map(|line| (line.color, line.size, line.bold)))) == (
		[(muted, 14, False)],
		[[(sell_color, 14, True), (Look.defaults.salvage_color, 14, True)], [(muted, 14, False)]],
	)
}

# White is always corner marks, and pointing at something is enough to say that it isn't checked, so
# it leaves the words to another colour that has them.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	with_white = |outlined| entries_of(
		Cards.mark_gear(
			Cards.mark_in_bag(
				Cards.nothing,
				outlined.map(|action| { area, action, standing: NotChecked }),
				{ look: Look.defaults },
			),
			[area],
		),
	)
	white = ("1 to point at", 0xffffff, Frame(CornerMarks))
	[with_white([]), with_white([Sell]), with_white([Sell, Salvage])] == [
		[[white]],
		[[("1 to sell, not checked", 0x808080, Frame(CornerMarks)), white]],
		[
			[
				("1 to sell", 0x808080, Frame(CornerMarks)),
				("1 to salvage", 0x46dc5f, Frame(CornerMarks)),
				white,
			],
			[("= not checked", muted, TopEdge(CornerMarks))],
		],
	]
}

# An entry is true of all the outlines of its colour, whatever they're for.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	settled = [Upgrade, Identify, Sell, Use, Keep, Wear].map(
		|action| { area, action, standing: Settled },
	)
	marked = Cards.mark_in_bag(Cards.nothing, settled, { look: Look.defaults })
		|> Cards.mark_not_for_build([area, area])
		|> Cards.mark_use([area])
	colors_of = |shown| entries_of(shown).take_first(1).join()
	[colors_of(marked), colors_of(Cards.mark_unused(marked, [area])).take_last(1)] == [
		[
			("3 to wear, keep or identify", 0xcd5aff, Frame(Plain)),
			("3 to use or upgrade", 0x78b4ff, Dot),
			("3 to sell", 0x808080, Dot),
		],
		[("4 not for your build", 0x808080, Dot)],
	]
}

# A headline or a step only explains the outlines it's about, and not the ones that may change or
# aren't checked.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	advice = advise("Belt", { action: Sell, reason: "It's no better than what you're wearing." })
	key_beside = |standings| {
		marks = standings.map(|standing| { area, action: Sell, standing })
		entries_of(Cards.mark_in_bag(advice, marks, { look: Look.defaults }))
	}
	[key_beside([Settled]), key_beside([Settled, MayChange])] == [
		[],
		[[("1 to sell, may change", 0x808080, Frame(Dashed))]],
	]
}

two_to_sell_and_one_to_stash : List(Cards.ToDo)
two_to_sell_and_one_to_stash = [
	{ action: Sell, standing: Settled, count: 2 },
	{ action: Stash, standing: Settled, count: 1 },
]

shown_as_status : {
	steps : List(Next.Step),
	to_do : List((Verdict.Action, U64)),
	not_for_build : U64,
	seen_now : Cards.SeenNow,
} -> List(Str)
shown_as_status = |{ steps, to_do, not_for_build, seen_now }| {
	shown = Cards.status({
		steps,
		to_do: to_do.map(|(action, count)| { action, standing: Settled, count }),
		not_for_build,
		seen_now,
		level: Ok(8),
		gear_age: Fresh,
		orbs: [],
		play: Err(NothingPlanned),
		waits: [],
		look: Look.defaults,
	})
	{ lines, rows, .. } = Cards.finished(shown, Look.defaults)
	lines.map(|line| line.text).concat(rows.join().map(|line| line.text))
}

# The counts come last, and are enough by themselves. They're in the colours of their outlines.
expect {
	to_do = [(Identify, 0), (Sell, 2), (Disenchant, 5), (Stash, 1)]
	[
		shown_as_status({
			steps: [CheckBag({ some_are_outlined: True })],
			to_do,
			not_for_build: 0,
			seen_now: Part,
		}),
		shown_as_status({ steps: [], to_do, not_for_build: 0, seen_now: Nothing }),
	] == [
		[
			"What to do next",
			"Point at the bag items without an outline to check them.",
			"2 to sell",
			"5 to disenchant",
			"1 to stash",
		],
		["What to do next, from memory", "2 to sell", "5 to disenchant", "1 to stash"],
	]
}

# Without the key, the sentence counts what isn't checked too, and leaves open what to do with what
# may change.
expect {
	said = |may_change|
		said_to_do([
			{ action: Sell, standing: Settled, count: 2 },
			{ action: Sell, standing: MayChange, count: may_change },
			{ action: Salvage, standing: NotChecked, count: 1 },
			{ action: Salvage, standing: Settled, count: 1 },
			{ action: Stash, standing: Settled, count: 0 },
		])
	[0, 1, 2].map(said) == [
		"You have 2 to sell and 2 to salvage.",
		"You have 2 to sell and 2 to salvage. What to do with 1 may change.",
		"You have 2 to sell and 2 to salvage. What to do with 2 may change.",
	]
}
expect said_to_do([{ action: Stash, standing: MayChange, count: 1 }])
	== "What to do with 1 may change."

# Without the key, the counts are a sentence.
expect {
	status = |look| {
		shown = Cards.status({
			steps: [],
			to_do: two_to_sell_and_one_to_stash,
			not_for_build: 0,
			seen_now: Part,
			level: Ok(8),
			gear_age: Fresh,
			orbs: [],
			play: Err(NothingPlanned),
			waits: [],
			look,
		})
		Cards.finished(shown, look)
	}
	said = |{ lines, rows, .. }|
		lines.map(|line| (line.text, line.color))
			.concat(rows.join().map(|line| (line.text, line.color)))
	said(status(Look.defaults)) == [
		("What to do next", plain),
		("2 to sell", sell_color),
		("1 to stash", save_color),
	]
}
expect {
	status = |look| {
		shown = Cards.status({
			steps: [],
			to_do: two_to_sell_and_one_to_stash,
			not_for_build: 0,
			seen_now: Part,
			level: Ok(8),
			gear_age: Fresh,
			orbs: [],
			play: Err(NothingPlanned),
			waits: [],
			look,
		})
		Cards.finished(shown, look)
	}
	said = |{ lines, rows, .. }|
		lines.map(|line| (line.text, line.color))
			.concat(rows.join().map(|line| (line.text, line.color)))
	said(status({ ..Look.defaults, shows_color_key: False })) == [
		("What to do next", plain),
		("You have 2 to sell and 1 to stash.", plain),
	]
}

expect {
	last_line = |is_there| {
		area = { level: 14, is_there, deaths: 0, latest_death: NotRecent }
		level_up = LevelUp({ level: 8, area, level_to_reach: 11 })
		shown = shown_as_status({
			steps: [level_up],
			to_do: [],
			not_for_build: 0,
			seen_now: Nothing,
		})
		shown.last()
	}
	reach = "Reach level 11 in lower-level areas before"
	[True, False].map(last_line) == [
		Ok("You're level 8 and this area is level 14. ${reach} going on."),
		Ok("You're level 8 and the last area was level 14. ${reach} going back."),
	]
}

# Deaths are said in one line, without naming the area, with what could help if that's known, or
# else that it isn't.
expect {
	died = |{ is_there, deaths, fixes }| {
		area = { level: 14, is_there, deaths, latest_death: NotRecent }
		shown = shown_as_status({
			steps: [Died({ area, fixes })],
			to_do: [],
			not_for_build: 0,
			seen_now: Nothing,
		})
		shown.drop_first(1)
	}
	[
		died({ is_there: True, deaths: 3, fixes: [ReachLevel(11)] }),
		died({
			is_there: False,
			deaths: 3,
			fixes: [RaiseResistance({ damages: [Lightning], percent: 0, target: 30, age: Fresh })],
		}),
		died({
			is_there: True,
			deaths: 3,
			fixes: [
				RaiseResistance({
					damages: [Fire, Cold],
					percent: -5,
					target: 30,
					age: Aged(AtLevel(7)),
				}),
			],
		}),
		died({ is_there: False, deaths: 3, fixes: [] }),
		died({ is_there: True, deaths: 1, fixes: [] }),
		died({ is_there: True, deaths: 3, fixes: [SeeResistances(GameLowered)] }),
	] == [
		["You've died 3 times in this area. Reach level 11 in lower-level areas before going on."],
		[
			"You've died 3 times in the last area."
				.concat(" Raise your lightning resistance from 0% to 30% before going back."),
		],
		[
			"You've died 3 times in this area."
				.concat(" Raise your fire and cold resistances from -5% to 30% before going on.")
				.concat(" I read your resistances at level 7."),
		],
		["You've died 3 times in the last area. I can't tell why."],
		["You died in this area. I can't tell why."],
		[
			"You've died 3 times in this area."
				.concat(" The game has lowered your resistances since I read them.")
				.concat(" Look again with the character screen open,")
				.concat(" so I can say if one is too low."),
		],
	]
}

# The gear is named as it's worn, and two things to do are both said.
expect {
	gear = |text| Fixture.item("Item Class: ${text}\nRarity: Magic\nBlue ${text}")
	ring = gear("Rings")
	fixes = [AddDefence([gear("Belts"), ring]), AddEnergyShield([gear("Gloves")])]
	area = { level: 14, is_there: True, deaths: 1, latest_death: OnDeathScreen }
	shown = shown_as_status({
		steps: [Died({ area, fixes })],
		to_do: [],
		not_for_build: 0,
		seen_now: Nothing,
	})
	shown.drop_first(1) == [
		"You died in this area."
			.concat(" There's nothing on your belt and your Blue Rings that keeps you alive,")
			.concat(" such as life or a resistance.")
			.concat(" Your build wants energy shield on your gloves, and there's none."),
	]
}

# It only says that there's nothing to do, and how much room there is, when it can see everything.
expect [Everything({ free_squares: 27 }), Part, Nothing].map(
	|seen_now| shown_as_status({ steps: [], to_do: [(Sell, 0)], not_for_build: 0, seen_now }),
) == [
	["Nothing to do right now", "Level 8, 27 of 60 bag squares free"],
	["Nothing to do that I can see", "The tooltip is over some of your gear or bag.", "Level 8"],
	["Nothing to do that I know of", "Look again with just your inventory open to be sure."],
]

# A tooltip over the gear or bag doesn't keep it from saying what it remembers.
expect shown_with_age({ steps: [], seen_now: Part, age: Fresh }) == [
	"Nothing to do that I can see",
	"The tooltip is over some of your gear or bag.",
	"Level 12",
	"Orbs last counted: 11 Transmutation",
]

# With nothing to do, it says which skills to use against each case, and what the next way to play
# waits for, but not when something else comes first.
expect {
	play = Ok({ ..test_rotation, rule: Ok("Use the first one until it stops working") })
	waits = [Gear(Staves)]
	shown = |steps|
		texts_of(
			Cards.status({
				steps,
				to_do: [],
				not_for_build: 0,
				seen_now: Everything({ free_squares: 27 }),
				level: Ok(8),
				gear_age: Fresh,
				orbs: [],
				play,
				waits,
				look: Look.defaults,
			}),
		)
	[shown([]), shown([CountOrbs(NeverRead)])] == [
		[
			"Nothing to do right now",
			"Level 8, 27 of 60 bag squares free",
			"Packs: Contagion, then Unearth",
			"One tough enemy: Bone Cage, then Bonestorm",
			"Bosses: Bonestorm",
			"How you play changes once you wear a staff.",
		],
		["What to do next", "Point at your orbs once, so I can say where to use them."],
	]
}

test_rotation : Play.Rotation
test_rotation = {
	rule: Err(Unsaid),
	against: [
		{
			what: "Packs",
			seen_as: Ok("white and blue names"),
			use: [
				{ skill: "Contagion", how: Ok("First, on the pack") },
				{ skill: "Unearth", how: Err(Unsaid) },
			],
		},
		{
			what: "One tough enemy",
			seen_as: Err(Unsaid),
			use: [
				{ skill: "Bone Cage", how: Ok("To pin it") },
				{ skill: "Bonestorm", how: Ok("Hold it until it's full") },
			],
		},
		{
			what: "Bosses",
			seen_as: Ok("a health bar across the top"),
			use: [{ skill: "Bonestorm", how: Ok("Keep casting it") }],
		},
	],
	others: [],
}

# Each case is a block: what it is and how to tell it, then its skills in order.
expect texts_of(Cards.skills_to_use(test_rotation, { level: 12, waits: [] })) == [
	"Skills to use at level 12",
	"Packs: white and blue names",
	"1. Contagion: First, on the pack",
	"2. Unearth",
	"One tough enemy",
	"1. Bone Cage: To pin it",
	"2. Bonestorm: Hold it until it's full",
	"Bosses: a health bar across the top",
	"1. Bonestorm: Keep casting it",
]

# The rule comes first, and the skills that aren't for any one case last, with what they're for.
expect {
	rotation = {
		rule: Ok("Cage them, and storm whatever survives"),
		against: test_rotation.against.take_first(1),
		others: [
			{ skill: "Ravenous Swarm", how: Ok("Always on") },
			{ skill: "Skeletal Warrior", how: Err(Unsaid) },
		],
	}
	texts_of(Cards.skills_to_use(rotation, { level: 14, waits: [] })) == [
		"Skills to use at level 14",
		"Cage them, and storm whatever survives",
		"Packs: white and blue names",
		"1. Contagion: First, on the pack",
		"2. Unearth",
		"Other skills",
		"Ravenous Swarm: Always on",
		"Skeletal Warrior",
	]
}

# Last, it says what the next way to play waits for, and to look at the skills again for a skill.
expect {
	waits = [Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })]
	texts_of(Cards.skills_to_use(test_rotation, { level: 12, waits })).last() == Ok(
		"How you play changes once you have Exsanguinate. Look with the skills window open then.",
	)
}

# What a change in the build waits for ends a sentence, whatever it is.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	[
		BetterFrom([Level(31)]),
		BetterFrom([exsanguinate]),
		BetterFrom([Skill({ skill: "BoneCage", level: Ok(5) })]),
		BetterFrom([Level(28), Gear(Staves)]),
		BetterFrom([Gear(Amulets)]),
		BetterFrom([Gear(Gloves)]),
	].map(reason_words) == [
		"It's better, but this build only uses it from level 31.",
		"It's better, but this build only uses it once you have Exsanguinate."
			.concat(" Look with the skills window open then."),
		"It's better, but this build only uses it once Bone Cage is level 5."
			.concat(" Look with the skills window open then."),
		"It's better, but this build only uses it once you reach level 28 and you wear a staff.",
		"It's better, but this build only uses it once you wear an amulet.",
		"It's better, but this build only uses it once you wear gloves.",
	]
}

# A skill beside a level or gear still says to look at the skills.
expect {
	exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	[BetterFrom([Level(28), exsanguinate]), BetterFrom([exsanguinate, Gear(Staves)])]
		.map(reason_words)
		.all(|words| words.ends_with(" Look with the skills window open then."))
}

# The name of each case stands out from the skills under it.
expect {
	shown = Cards.skills_to_use(test_rotation, { level: 12, waits: [] })
	shown.lines.keep_if(|line| line.bold).map(|line| line.text) == [
		"Skills to use at level 12",
		"Packs: white and blue names",
		"One tough enemy",
		"Bosses: a health bar across the top",
	]
}

# What isn't for this build is something to do, whether or not anything else is.
expect {
	without_title = |not_for_build| {
		shown = shown_as_status({ steps: [], to_do: [(Sell, 2)], not_for_build, seen_now: Part })
		shown.drop_first(1)
	}
	[1, 3].map(without_title) == [
		[
			"The one with grey corners isn't for this build. Point at it before you sell it.",
			"2 to sell",
		],
		[
			"The 3 with grey corners aren't for this build. Point at each before you sell it.",
			"2 to sell",
		],
	]
}
expect {
	shown = shown_as_status({ steps: [], to_do: [], not_for_build: 1, seen_now: Part })
	shown.first() == Ok("What to do next")
}

# The line about it is in the colour of its outline.
expect {
	shown = Cards.status({
		steps: [],
		to_do: [],
		not_for_build: 1,
		seen_now: Part,
		level: Ok(8),
		gear_age: Fresh,
		orbs: [],
		play: Err(NothingPlanned),
		waits: [],
		look: Look.defaults,
	})
	{ lines, .. } = Cards.finished(shown, Look.defaults)
	lines.keep_if(|line| line.text.contains("grey corners")).map(|line| line.color) == [sell_color]
}

shown_for_window : {
	action : Verdict.Action,
	count : U64,
	others : List((Verdict.Action, U64)),
} -> List(Str)
shown_for_window = |{ action, count, others }| {
	for_others = others.map(|(other, other_count)| { action: other, count: other_count })
	texts_of(
		Cards.for_window({
			action,
			count,
			for_others,
			has_more_to_check: False,
			has_unchecked: False,
			not_for_build: 0,
			look: Look.defaults,
		}),
	)
}

expect [1, 3].map(|count| shown_for_window({ action: Sell, count, others: [(Disenchant, 2)] })) == [
	["Sell the outlined item"],
	["Sell the 3 outlined items"],
]
expect shown_for_window({ action: Disenchant, count: 0, others: [(Sell, 2), (Salvage, 1)] }) == [
	"Nothing left to disenchant",
	"You have 2 to sell and 1 to salvage.",
]
expect shown_for_window({ action: Sell, count: 0, others: [] }) == ["Nothing left to sell"]

# While others still have to be checked anyway, the ones that aren't for this build go without
# saying.
expect {
	shown = |{ has_unchecked, not_for_build }|
		texts_of(
			Cards.for_window({
				action: Sell,
				count: 0,
				for_others: [],
				has_more_to_check: True,
				has_unchecked,
				not_for_build,
				look: Look.defaults,
			}),
		)
	[
		shown({ has_unchecked: False, not_for_build: 1 }),
		shown({ has_unchecked: False, not_for_build: 2 }),
		shown({ has_unchecked: True, not_for_build: 2 }),
	] == [
		[
			"Nothing to sell yet",
			"1 unchecked item isn't for this build. Point at it to see if it goes here.",
		],
		[
			"Nothing to sell yet",
			"2 unchecked items aren't for this build. Point at each to see if it goes here.",
		],
		["Nothing to sell yet", unchecked_warning],
	]
}

expect {
	shown = |found, is_new|
		texts_of(Cards.stash_tab({ found, is_new, steps: [], look: Look.defaults }))
	[
		shown(Orbs({ transmutation: 16, augmentation: 0, regal: 1, exalted: 0 }), True),
		shown(Orbs(Verdict.no_orbs), False),
		shown(Runes(["Lesser Storm Rune", "Lesser Robust Rune"]), True),
		shown(NothingKnown, False),
	] == [
		["I've counted your orbs", "16 Transmutation, 1 Regal"],
		["Nothing new in this tab", "You have none that I use."],
		["I've seen your runes", "Lesser Storm and Lesser Robust"],
		["Nothing new in this tab", "Point at an item in it, or in your bag, to check it."],
	]
}

# Looking at the crafting menu is enough, unless a white item in the bag could be another one there.
expect {
	step = |text, item_place| {
		line_for = |item| {
			orb_use = UseOrb({
				orb: Augmentation,
				item,
				item_place,
				last_count: 2,
				count_age: Old(AtLevel(8)),
				is_in_sight: True,
			})
			step_line(orb_use, Look.defaults).text
		}
		Item.parse("Item Class: Belts\nRarity: ${text}").map_ok(line_for)
	}
	blue_belt = "Magic\nStout Belt\n--------\n+9 to maximum Life"
	[step("Normal\nBelt", Worn), step(blue_belt, InBag), step("Normal\nBelt", InBag)] == [
		Ok("Use the outlined Augmentation on your belt, then look at it again."),
		Ok("Use the outlined Augmentation on the Stout Belt in your bag, then look at it again."),
		Ok("Use the outlined Augmentation on the Belt in your bag, then point there again."),
	]
}

expect {
	line = |age, is_surely_empty| {
		tip_on_rune = { rune: "Lesser Storm Rune", damage: Lightning, age, is_surely_empty }
		Cards.with_rune(draft([], []), tip_on_rune).lines.map(|{ text, .. }| text)
	}
	[line(Fresh, False), line(Aged(BeforeToday), True)] == [
		[
			"If its socket is empty, put a Lesser Storm Rune in it."
				.concat(" Lightning is your lowest resistance."),
		],
		[
			"Put a Lesser Storm Rune in its socket. Lightning is your lowest resistance."
				.concat(" I read your resistances before today."),
		],
	]
}

resistance_line : Resisted.Known -> Str
resistance_line = |known| {
	target = Ok({ percent: 30, place: "in the campaign" })
	shown = Cards.with_resistances(draft([], []), { known, unread: [], age: Fresh, target })
	Str.join_with(texts_of(shown), "")
}

# Chaos isn't the lowest, and nothing more is needed when all three are high enough.
expect resistance_line([
	{ damage: Fire, percent: 40 },
	{ damage: Cold, percent: 40 },
	{ damage: Lightning, percent: 45 },
	{ damage: Chaos, percent: -10 },
]) == "Resistances: fire 40%, cold 40%, lightning 45%, chaos -10%. Lowest: fire and cold."

# With one or more missing, it says how to read the rest.
expect resistance_line([{ damage: Chaos, percent: 0 }]) == "Resistances: fire ?, cold ?, "
	.concat("lightning ?, chaos 0%.")
	.concat(" For each ?, scroll the stats down to Resistances and look again.")

# The reasons that need nothing else to be said.
expect [NotForBuild, ForQuest, UnknownKind, UniqueToIdentify, UniqueWithStats, UniqueWithoutStats]
	.map(reason_words) == [
	"This build doesn't use it.",
	"Keep it until its quest is done.",
	"I can't judge this kind of item yet.",
	"Uniques are always worth a look.",
	"It's unique and has stats this build wants. Read its other effects before you wear it.",
	"It's unique, but has no stats this build wants. Keep it for another character.",
]

expect reason_words(UnknownSkill)
	== "I don't know a gem by this name, and don't see it in your build."

# Copied or pasted, the card says what the search looks for, and where the cursor has to be.
expect texts_of(Cards.search_copied(["to spirit"])) == [
	"Search copied",
	"It finds the kinds of gear you wear with \"to spirit\".",
	"Paste it where a seller or your stash says \"Enter keywords here\".",
]
expect texts_of(Cards.paste_result(Ok({}), ["to spirit"])) == [
	"Search pasted",
	"It finds the kinds of gear you wear with \"to spirit\".",
	"Nothing there? Put the cursor in the game's search box and press again.",
]
expect texts_of(Cards.paste_result(Err(NotInFront), ["to spirit"])) == [
	"Open the game's search box first",
	"Put the cursor in it, then press again to paste the search.",
]
expect what_search_finds([]) == "It finds the kinds of gear you wear."
expect what_search_finds(["to spirit"]) == "It finds the kinds of gear you wear with \"to spirit\"."
expect {
	shown = what_search_finds(["to spirit", "cast speed"])
	shown == "It finds the kinds of gear you wear with \"to spirit\" or \"cast speed\"."
}

# The card names the first three, and says there are more.
expect {
	shown = what_search_finds(["to spirit", "cast speed", "maximum life", "fire resistance"])
	shown.ends_with(" \"maximum life\" or another stat your build wants.")
}

# A start without what was remembered says whether the old file was kept.
expect texts_of(Cards.started_afresh(Ok("state.unreadable.json"))) == [
	"I've started afresh",
	"I couldn't read what I remembered. It's kept as state.unreadable.json.",
]
expect {
	why = "I couldn't read what I remembered, so I'm leaving it alone."
		.concat(" What I learn now is forgotten when Nevermore closes.")
	texts_of(Cards.started_afresh(Err(NotKept))) == ["I've started afresh", why]
}

# An item that takes the place of another kind says what comes off, and what goes with it.
expect [
	{ gear: [Wands, Sceptres], skills: ["Bone Blast", "Skeletal Warrior"], one_of_two: [] },
	{ gear: [Staves], skills: [], one_of_two: [] },
	{ gear: [], skills: [], one_of_two: ["Doom Loop"] },
	{ gear: [], skills: [], one_of_two: [] },
].map(taking_off) == [
	"It takes the place of your wand and sceptre, so you'd lose Bone Blast and Skeletal Warrior.",
	"It takes the place of your staff.",
	"In place of Doom Loop.",
	"",
]

# What's remembered says how old it is in the player's terms, and only once it's old what to do.
expect [NeverRead, Fresh, Aged(AtLevel(11)), Aged(BeforeToday), Old(AtLevel(9))].map(
	|age| last_had(7, age),
) == [
	"You last had 7.",
	"You last had 7.",
	"You last had 7, at level 11.",
	"You last had 7, before today.",
	"You last had 7, at level 9. Point at them again to be sure.",
]
expect [NeverRead, Fresh, Aged(AtLevel(11)), Old(AtLevel(9))].map(gear_age_words) == [
	"I haven't seen all of your gear yet. Look once with just your inventory open.",
	"",
	"I last saw your gear at level 11.",
	"I last saw your gear at level 9. Look again with just your inventory open.",
]
expect [NeverRead, Fresh, Aged(AtLevel(11)), Old(AtLevel(9))].map(
	|age| texts_of(Cards.with_skills_age(Cards.nothing, age)).drop_first(2),
) == [
	[],
	[],
	["I last saw your skills at level 11."],
	["I last saw your skills at level 9. Look again with the skills window open."],
]

# Why to look at the resistances first goes with a rune for the socket.
expect {
	line = |why, is_surely_empty|
		texts_of(Cards.look_before_rune(draft([], []), { why, is_surely_empty }))
	[
		line(NeverRead, True),
		line(GearChanged(Belts), False),
		line(GameLowered, True),
		line(LongAgo(AtLevel(7)), True),
	] == [
		["Look once with the character screen open, so I can pick a rune for its socket."],
		[
			"Your belt may have changed since I read your resistances."
				.concat(" Look again with the character screen open,")
				.concat(" so I can pick a rune for its socket if that's empty."),
		],
		[
			"The game has lowered your resistances since I read them."
				.concat(" Look again with the character screen open,")
				.concat(" so I can pick a rune for its socket."),
		],
		[
			"I read your resistances at level 7."
				.concat(" Look again with the character screen open,")
				.concat(" so I can pick a rune for its socket."),
		],
	]
}

# Only a rune that raises a resistance goes by the lowest one, and only one in the stash could be
# gone since.
expect {
	gloves = Fixture.item("Item Class: Gloves\nRarity: Rare\nFoe Grip\nGloves")
	desert = Fixture.item(
		"Item Class: Stackable Currency\nRarity: Currency\nDesert Rune",
	)
	after_advice = |rune_place, basis| {
		rune_use = UseRune({ rune: desert, item: gloves, stat: "+10", rune_place, basis })
		step_line(rune_use, Look.defaults).text.split_last("back out.").map_ok(|parts| parts.after)
	}
	[
		after_advice(InBag, NoResistance),
		after_advice(InStash(Fresh), Lowest(Fresh)),
		after_advice(InStash(Aged(AtLevel(9))), Lowest(Aged(AtLevel(10)))),
		after_advice(InSight, LookFirst(NeverRead)),
	] == [
		Ok(""),
		Ok(""),
		Ok(" You had one at level 9. I read your resistances at level 10."),
		Ok(" Look once with the character screen open first, to see which is lowest."),
	]
}

# A gem in the stash is to be fetched, and says when it was seen there. Once that's a while ago, it
# may be gone. Until the skills are seen, there's no saying what it's for.
expect {
	gem = Fixture.item("Item Class: Uncut Gems\nRarity: Currency\nUncut Skill Gem (level 4)")
	line = |gem_place, reason| step_line(UseGem({ gem, reason, gem_place }), Look.defaults).text
	[
		line(InSight, CutSkill("BoneCage")),
		line(InBag, CutSkill("BoneCage")),
		line(InStash(Fresh), CutSkill("BoneCage")),
		line(InStash(Aged(AtLevel(14))), CutSkill("BoneCage")),
		line(InStash(Old(AtLevel(14))), CutSkill("BoneCage")),
		line(InStash(Fresh), SeeSkills),
		line(InStash(Aged(BeforeToday)), SeeSkills),
	] == [
		"The outlined Uncut Skill Gem (level 4): Cut Bone Cage from it. You don't have it yet.",
		"The Uncut Skill Gem (level 4) in your bag: Cut Bone Cage from it. You don't have it yet.",
		"Fetch the Uncut Skill Gem (level 4) from your stash:"
			.concat(" Cut Bone Cage from it. You don't have it yet."),
		"Fetch the Uncut Skill Gem (level 4), seen in your stash at level 14:"
			.concat(" Cut Bone Cage from it. You don't have it yet."),
		"Fetch the Uncut Skill Gem (level 4), seen in your stash at level 14:"
			.concat(" Cut Bone Cage from it. You don't have it yet.")
			.concat(" Point at it there again to be sure."),
		"The Uncut Skill Gem (level 4) in your stash:"
			.concat(" Look once with the skills window open, so I can say which skill to level."),
		"The Uncut Skill Gem (level 4), seen in your stash before today:"
			.concat(" Look once with the skills window open, so I can say which skill to level."),
	]
}

# When there's more to choose from, pointing at the gem again shows that too.
expect {
	gem = Fixture.item("Item Class: Uncut Gems\nRarity: Currency\nUncut Support Gem (level 1)")
	options = [{ skill: "BoneCage", supports: ["Tempo I", "Chain I"] }]
	reason = MakeSupport({
		support: "Tempo I",
		skill: "BoneCage",
		takes: Err(Unsaid),
		first_short: Err(NoneShort),
		options,
	})
	ending = |gem_place|
		step_line(UseGem({ gem, reason, gem_place }), Look.defaults)
			.text.split_last("unless it has that.")
			.map_ok(|parts| parts.after)
	[InBag, InStash(Fresh), InStash(Aged(AtLevel(9))), InStash(Old(AtLevel(9)))].map(ending) == [
		Ok(" Point at it to see what comes next."),
		Ok(" Point at it to see what comes next."),
		Ok(" Point at it to see what comes next."),
		Ok(" Point at it there again to be sure."),
	]
}

# The room for supports says when it was read, and to look again once that's a while ago.
expect [NeverRead, Fresh, Aged(AtLevel(11)), Old(AtLevel(9))].map(
	|age| texts_of(Cards.with_room_age(draft([], []), age)),
) == [
	[],
	[],
	["I last saw your room for supports at level 11."],
	["I last saw your room for supports at level 9. Look again with the skills window open."],
]

# What's worth another look says when it was seen.
expect [
	CountOrbs(NeverRead),
	CountOrbs(Old(AtLevel(9))),
	SeeRunes(NeverRead),
	SeeRunes(Old(AtLevel(5))),
	LookAtSellers({ last_seen_at: Err(NeverSeen) }),
	LookAtSellers({ last_seen_at: Ok(10) }),
].map(|step| step_line(step, Look.defaults).text) == [
	"Point at your orbs once, so I can say where to use them.",
	"You had no orbs at level 9. Look again with your currency tab open.",
	"Look once with the rune tab of your stash open, so I can say where to use one.",
	"I last saw your runes at level 5. Look again with the rune tab of your stash open.",
	"Sellers may have new things. Look at what they sell.",
	"Sellers may have new things since level 10. Look at what they sell.",
]

# One that wasn't read this time says when it was.
expect {
	shown = Cards.with_resistances(
		draft([], []),
		{
			known: [{ damage: Fire, percent: 6 }, { damage: Cold, percent: 18 }],
			unread: [Cold],
			age: Aged(AtLevel(11)),
			target: Err(Unsure),
		},
	)
	texts_of(shown).any(|text| text.contains("fire 6%, cold 18% last seen at level 11, "))
}

## The card for what to do next or, without steps, for nothing to do, with gear and orbs of an age.
shown_with_age : { steps : List(Next.Step), seen_now : Cards.SeenNow, age : Age.Known } -> List(Str)
shown_with_age = |{ steps, seen_now, age }|
	texts_of(
		Cards.status({
			steps,
			to_do: [],
			not_for_build: 0,
			seen_now,
			gear_age: age,
			level: Ok(12),
			orbs: [{ orb: Transmutation, count: 11, age }],
			play: Err(NothingPlanned),
			waits: [],
			look: Look.defaults,
		}),
	)

# The age of the gear is only said from memory, and only for a step that depends on it.
expect {
	belt = Fixture.item("Item Class: Belts\nRarity: Normal\nLinen Belt")
	wear_belt = Wear([{ item: belt, level_to_check: Err(LevelIsFine) }])
	says_age = |step, seen_now| {
		shown = shown_with_age({ steps: [step], seen_now, age: Aged(AtLevel(11)) })
		shown.contains("I last saw your gear at level 11.")
	}
	[
		says_age(wear_belt, Nothing),
		says_age(wear_belt, Part),
		says_age(LookAtSellers({ last_seen_at: Ok(10) }), Nothing),
	] == [True, False, False]
}

# With nothing to do, the orbs say when they were counted.
expect {
	orbs_line = |age|
		shown_with_age({ steps: [], seen_now: Everything({ free_squares: 9 }), age }).last()
	[Fresh, Aged(AtLevel(11)), Old(AtLevel(9))].map(orbs_line) == [
		Ok("Orbs last counted: 11 Transmutation"),
		Ok("Orbs last counted at level 11: 11 Transmutation"),
		Ok("Orbs last counted at level 9: 11 Transmutation. Point at them again to count them."),
	]
}

# An orb that was counted at another time than the rest says so by itself.
expect {
	counted_at = |transmutation, augmentation|
		last_counted([
			{ orb: Transmutation, count: 18, age: transmutation },
			{ orb: Augmentation, count: 6, age: augmentation },
		])
	[
		counted_at(Fresh, Fresh),
		counted_at(Aged(AtLevel(11)), Aged(AtLevel(11))),
		counted_at(Fresh, Aged(AtLevel(11))),
		counted_at(Old(AtLevel(9)), Aged(BeforeToday)),
	] == [
		"Orbs last counted: 18 Transmutation, 6 Augmentation",
		"Orbs last counted at level 11: 18 Transmutation, 6 Augmentation",
		"Orbs last counted: 18 Transmutation, 6 Augmentation (at level 11)",
		"Orbs last counted: 18 Transmutation (at level 9), 6 Augmentation (before today)",
	]
}

# What an item does to the resistances says what that goes by, unless they were read just now.
expect {
	aged = Screen(Aged(AtLevel(7)))
	[
		Raises({ lowest: [Fire], source: Screen(Fresh) }),
		Raises({ lowest: [Fire, Cold], source: aged }),
		Raises({ lowest: [Fire], source: Gear }),
		Drops({ damage: Fire, to: 17, source: Screen(Fresh) }),
		Drops({ damage: Fire, to: -3, source: aged }),
		Drops({ damage: Fire, to: 17, source: Gear }),
		Overshoots({ damage: Cold, to: 67, enough: 30, source: Screen(Fresh) }),
		Overshoots({ damage: Cold, to: 67, enough: 30, source: aged }),
		Overshoots({ damage: Cold, to: 67, enough: 30, source: Gear }),
	].map(change_words) == [
		"Fire is your lowest resistance.",
		"Fire and cold are your lowest resistances. I read your resistances at level 7.",
		"Fire is your lowest resistance, going by your gear.",
		"Your fire resistance would drop to 17%.",
		"Your fire resistance would drop to -3%. I read your resistances at level 7.",
		"Your fire resistance would drop to about 17%.",
		"It takes your cold resistance to 67%, but 30% is enough for now.",
		"It takes your cold resistance to 67%, but 30% is enough for now."
			.concat(" I read your resistances at level 7."),
		"It takes your cold resistance to about 67%, but 30% is enough for now.",
	]
}

medium_flask : Item
medium_flask = mana_flask({
	amount: 70,
	seconds: "2.10",
	most: 65,
	modifier: "30% increased Charges Gained",
})

mana_flask : { amount : U64, seconds : Str, most : U64, modifier : Str } -> Item
mana_flask = |{ amount, seconds, most, modifier }|
	Fixture.item(
		\\Item Class: Mana Flasks
		\\Rarity: Magic
		\\Mana Flask of ${amount.to_str()}
		\\--------
		\\Recovers ${amount.to_str()} Mana over ${seconds} Seconds
		\\Consumes 10 of ${most.to_str()} Charges on Use
		\\${modifier}
	)

## The card of a flask next to one that's equipped, or to none.
flask_card : Item, List(Item) -> Cards.Draft
flask_card = |flask, worn| {
	profile = Fixture.profile
	worn_score = Verdict.score_beside(worn, { replaced: [], profile })
	player = { level: Ok(15), can_salvage: True, gear: { kept: [], replaced: worn } }
	with_slot = { ..profile, slots: [{ class: ManaFlasks, needs_energy_shield: False }] }
	Cards.verdict(
		flask,
		Verdict.decide(flask, { worn_score, profile: with_slot, player }),
		{ look: Look.defaults, is_for_window: False, can_see_worn: True, count_age: Fresh },
	)
}

# A flask has its own word for wearing it, and is compared by what it does.
expect {
	greater = mana_flask({ amount: 90, seconds: "2.50", most: 70, modifier: "Refill at Wells" })
	texts_of(flask_card(greater, [medium_flask])) == [
		"Equip",
		"Mana Flask of 90",
		"It's better than yours.",
		"90 mana in 2.5 s, yours 70 in 2.1 s. 7 drinks, yours 6. Yours refills faster.",
	]
}
expect {
	lesser = mana_flask({ amount: 50, seconds: "2", most: 60, modifier: "Refill at Wells" })
	texts_of(flask_card(lesser, [medium_flask])).get(2) == Ok("It's no better than yours.")
}
expect {
	actions : List(Verdict.Action)
	actions = [Wear, Keep]
	actions.map(|action| meaning_for(action, ManaFlasks)) == [Ok(ToEquip), Ok(ToKeep)]
}
expect {
	greater = mana_flask({ amount: 90, seconds: "2.50", most: 70, modifier: "Refill at Wells" })
	flask_card(greater, [medium_flask]).explains == said_to_do_so(ToEquip)
}

# What's the same is only said once, and a flask that can't be read or isn't there is left out.
expect {
	facts = { amount: 90, seconds: 2.5, charges: Ok({ per_drink: 10, most: 70 }), refill: 0 }
	one_drink = Ok({ per_drink: 10, most: 10 })
	words = |flask, worn| flask_words(flask, { worn, class: LifeFlasks, from: " from memory" })
	[
		words(facts, Ok(facts)),
		words(facts, Ok({ ..facts, amount: 70 })),
		words({ ..facts, refill: 9 }, Ok({ ..facts, seconds: 3, charges: Err(Unread) })),
		words({ ..facts, seconds: 0 }, Ok({ ..facts, charges: one_drink })),
		words(facts, Err(NotAFlask)),
		words({ ..facts, charges: one_drink }, Err(NotAFlask)),
		words({ ..facts, charges: Err(Unread) }, Err(NotAFlask)),
	] == [
		"Both 90 life in 2.5 s from memory. 7 drinks each.",
		"90 life in 2.5 s, yours 70 in 2.5 s from memory. 7 drinks each.",
		"90 life in 2.5 s, yours 90 in 3 s from memory. It refills faster.",
		"90 life at once, yours 90 in 2.5 s from memory. 7 drinks, yours 1.",
		"90 life in 2.5 s. 7 drinks.",
		"90 life in 2.5 s. 1 drink.",
		"90 life in 2.5 s.",
	]
}

# One that's on is equipped, and so is one to put on next.
expect {
	title = |class, is_new|
		texts_of(
			Cards.worn({
				name: "This",
				class,
				is_new,
				is_crafting: False,
				orb_tip: Err(NoOrb),
				count_age: Fresh,
			}),
		).first()
	[title(Belts, True), title(ManaFlasks, True), title(Belts, False), title(ManaFlasks, False)]
		== [
			Ok("Remembered as worn"),
			Ok("Remembered as equipped"),
			Ok("You're wearing this"),
			Ok("You have this equipped"),
		]
}
expect {
	to_put_on = |text| {
		item: Fixture.item("Item Class: ${text}"),
		level_to_check: Err(LevelIsFine),
	}
	ring = to_put_on("Rings\nRarity: Normal\nRing")
	flask = to_put_on("Life Flasks\nRarity: Normal\nFlask")
	now = |meaning| { meaning, standing: DoNow }
	steps = [[flask], [flask, ring], [ring]].map(|items| Wear(items))
	steps.map(
		|step| (step_line(step, Look.defaults).text, explained_by_step(step)),
	) == [
		("Equip Flask. It's better than yours.", [now(ToEquip)]),
		("Wear Ring and equip Flask. They're better than yours.", [now(ToEquip), now(ToWear)]),
		("Wear Ring. It's better than yours.", [now(ToWear)]),
	]
}

# In the bag, it's outlined like gear to wear.
expect {
	area = { left: 0, top: 0, right: 10, bottom: 10 }
	to_wear = { area, action: Wear, standing: Settled }
	marked = Cards.mark_in_bag(Cards.nothing, [to_wear], { look: Look.defaults })
		|> Cards.mark_to_equip(area, { standing: Settled, look: Look.defaults })
		|> Cards.mark_to_equip(area, { standing: Settled, look: Look.defaults })
	Cards.finished(marked, Look.defaults).rows.join().map(|{ text, color, .. }| (text, color)) == [
		("3 to wear or equip", 0xcd5aff),
	]
}

# A card says both, right after whether to wear the item.
expect {
	ring = Fixture.item("Item Class: Rings\nRarity: Normal\nRuby Ring")
	player = { level: Ok(15), can_salvage: True, gear: { kept: [], replaced: [] } }
	as_it_is = Verdict.decide(ring, { worn_score: 0, profile: Fixture.profile, player })
	about = { look: Look.defaults, is_for_window: False, can_see_worn: True, count_age: Fresh }
	said = |verdict| texts_of(Cards.verdict(ring, verdict, about))
	raises = Ok(Raises({ lowest: [Fire], source: Screen(Fresh) }))
	added = said({ ..as_it_is, resistance: raises, better_find: Ok("Doom Loop") })
		.drop_if(|text| said(as_it_is).contains(text))
	added == ["Fire is your lowest resistance.", "Doom Loop in your bag is better still."]
}
