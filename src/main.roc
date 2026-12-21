# Shows a verdict on the item you're pointing at when a shortcut is pressed.
app [main!] { pf: platform "../overlay/platform/main.roc" }

import pf.Overlay

import Age
import Build
import Cards
import Crafting
import Digits
import Filter
import Gear
import Judge
import Level
import Look
import Memory
import Options
import Panel
import Percent
import Ready
import Recording
import Resistances
import Search
import Settings
import Sight
import Squares
import Stash
import Tooltip
import Trip
import Verdict
import Window
import "main.roc" as source : Str

main! : List(Str) => Try({}, _)
main! = |arguments|
	match arguments.drop_first(1) {
		[] => wait_for_shortcuts!()
		["filter"] => print_outcome!(update_filter!(load_memory!()))
		["hide"] => hide_card!()
		["quit"] => quit!()
		["keys", name] => print_presses!(name)
		["replay", .. as rest] =>
			match replay_request(rest) {
				Ok({ paths, options }) => replay!(paths, options)
				Err(Unclear) => explain_usage!()
			}
		_ => explain_usage!()
	}

wait_for_shortcuts! : () => Try({}, [Exit(I32)])
wait_for_shortcuts! = ||
	match read_settings!() {
		Err(problem) => fail_to_start!(Cards.settings_failure(problem, "open Nevermore again"))
		Ok(settings) =>
			match Overlay.run!({
				title: app_name,
				menu,
				watched: {
					path: Overlay.settings_file!({ app_name: app_name }),
					message: UseSettings,
				},
				shortcuts: |running| what_shortcuts_do(running.settings.shortcuts),
				init!: || start!(settings),
				update!: act!,
			}) {
				Err(AlreadyRunning) => fail_to_start!(Cards.already_running)
				Err(ShortcutUnavailable(keys)) =>
					fail_to_start!(Cards.shortcut_taken(keys, "open Nevermore again"))
				Ok({}) => Ok({})
			}
	}

## Says why Nevermore can't start on the screen, and in the terminal it was started from.
fail_to_start! : Overlay.Card => Try({}, [Exit(I32)])
fail_to_start! = |card| {
	print_card!(card)
	Overlay.show_alone!({ ..card, seconds: 15 })
	Err(Exit(1))
}

## What the icon's menu adds to the actions that shortcuts have.
MenuAction : [Act(Settings.Action), ActOnSecondPress(Settings.Action), OpenSettings, UseSettings]

## The game isn't in front when the menu is used, so nothing here may read the screen, copy or
## paste.
menu : List({ label : Str, message : MenuAction })
menu = [
	{ label: "Update item filter", message: Act(UpdateFilter) },
	{ label: "Copy a search for sellers", message: Act(CopySearch) },
	{ label: "Open settings file", message: OpenSettings },
	{ label: use_settings_label, message: UseSettings },
	{ label: "Quit", message: Act(Quit) },
]

use_settings_label : Str
use_settings_label = "Use changed settings"

## A shortcut's keys and what they do.
Shortcut(action) : { keys : Overlay.Keys, message : action }

## The second press of a key only has a first one to go by if pressing it once does something too.
what_shortcuts_do : List(Shortcut(Settings.Action)) -> List(Shortcut(MenuAction))
what_shortcuts_do = |shortcuts| {
	for_menu = |{ keys, message }| {
		single = { ..keys, is_double: False }
		has_first = shortcuts.any(|other| Overlay.is_same_keys(other.keys, single))
		action = if (keys.is_double and has_first) ActOnSecondPress(message) else Act(message)
		{ keys, message: action }
	}
	shortcuts.map(for_menu)
}

## What a press read from the screen, and when it started and finished.
Seen : { screen : Sight.Screen, started : U64, read_at : U64 }

## The first reading is from the last press, which can turn out to be the first of a double one.
## Nothing is saved while a file that couldn't be read is in the way. The unmarked name is the one
## the last press took from a recording by marking it.
Running : {
	memory : Memory,
	is_saving : Bool,
	settings : Settings.Chosen,
	last_recording : Try(Str, Cards.Unmarkable),
	first_reading : Try(Seen, [NotRead]),
	unmarked_name : Try(Str, [NotMarked]),
}

start! : Settings.Chosen => Running
start! = |settings| {
	Overlay.set_card_opacity!(settings.card_opacity.to_u8_wrap())
	{ memory, is_saving } = start_memory!()
	{
		memory,
		is_saving,
		settings,
		last_recording: Err(NoCardYet),
		first_reading: Err(NotRead),
		unmarked_name: Err(NotMarked),
	}
}

## What was saved, or nothing at first. A file that can't be read is set aside, so that saving
## doesn't replace it, and a card says so.
start_memory! : () => { memory : Memory, is_saving : Bool }
start_memory! = || {
	why = match Overlay.load!({ app_name: app_name }) {
		Err(NothingSaved) => {
			return { memory: Memory.fresh, is_saving: True }
		}
		Err(Unreadable) => "it can't be opened"
		Ok(text) =>
			match Memory.read_saved(text) {
				Ok(memory) => {
					return { memory, is_saving: True }
				}
				Err(NotUnderstood(problem)) => "it isn't what I save (${problem})"
				Err(OtherVersion(version)) =>
					"another Nevermore saved it, as version ${version.to_str()}"
			}
	}
	kept = set_aside_state!()
	what_now = match kept {
		Ok(name) => "It's kept as ${name}."
		Err(NotKept) => "It couldn't be set aside, so nothing is saved until the next start."
	}
	Overlay.log!("What I remembered couldn't be read, because ${why}. ${what_now}")
	{ is_saving, card } = after_unreadable(kept)
	Overlay.show!({ ..card, seconds: 15 })
	{ memory: Memory.fresh, is_saving }
}

## Keeps the file under a name of its own. One kept before isn't replaced, so a later one has the
## time in its name.
set_aside_state! : () => Try(Str, [NotKept])
set_aside_state! = || {
	set_aside_as! = |name| Overlay.set_aside!({ app_name: app_name, name }).map_ok(|_| name)
	match set_aside_as!("state.unreadable.json") {
		Err(Taken) => {
			stamped = "state.unreadable.${Recording.name_at(Overlay.local_time!())}.json"
			set_aside_as!(stamped).map_err(|_| NotKept)
		}
		kept => kept.map_err(|_| NotKept)
	}
}

## A file that couldn't be read and couldn't be set aside either isn't saved over, so the next start
## can try again. Until then, what's learnt is only remembered while Nevermore runs.
after_unreadable : Try(Str, [NotKept]) -> { is_saving : Bool, card : Overlay.Card }
after_unreadable = |kept| { is_saving: kept.is_ok(), card: Cards.started_afresh(kept) }

act! : Running, MenuAction => { model : Running, card : Try(Overlay.Card, [NoCard]) }
act! = |running, chosen|
	match chosen {
		Act(shortcut) => {
			keep_key_history!(running.last_recording)
			update!(
				{ ..running, first_reading: Err(NotRead), unmarked_name: Err(NotMarked) },
				shortcut,
			)
		}
		ActOnSecondPress(shortcut) => {
			unmarked = unmark!(running)
			keep_key_history!(unmarked.last_recording)
			{ model, card } = update!(unmarked, shortcut)
			{ model: { ..model, first_reading: Err(NotRead) }, card }
		}
		OpenSettings =>
			match Overlay.open_settings!({
				app_name: app_name,
				to_start_from: Settings.with_defaults,
			}) {
				Ok({}) => { model: running, card: Err(NoCard) }
				Err(NotOpened) => { model: running, card: Ok(Cards.settings_not_opened) }
			}
		UseSettings => {
			{ settings, card } = use_settings!(running.settings)
			{ model: { ..running, settings }, card: Ok(card) }
		}
	}

## Saves what was seen of the shortcuts' keys beside the last recording if that's marked, to tell
## why a press that was meant to do something else marked it. What came after the mark matters most,
## so this waits for the next press.
keep_key_history! : Try(Str, Cards.Unmarkable) => {}
keep_key_history! = |last_recording|
	match last_recording {
		Ok(name) if Recording.marked_name(name) == name => {
			_ = Overlay.write_file!({
				path: "${recordings_folder!()}/${Recording.key_history(name)}",
				text: Overlay.key_history!(),
			})
		}
		_ => {}
	}

update! : Running, Settings.Action => { model : Running, card : Try(Overlay.Card, [NoCard]) }
update! = |running, shortcut|
	match shortcut {
		LookAtScreen => use_screen!(running, InFocus)
		ShowStatus => use_screen!(running, Status)
		Hide => {
			Overlay.hide!()
			{ model: running, card: Err(NoCard) }
		}
		JudgeCopy => use_copy!(running, { puts_on: False })
		WearCopy => use_copy!(running, { puts_on: True })
		MarkCard => mark_card!(running)
		CopySearch => { model: running, card: Ok(copy_search!(running.memory)) }
		PasteSearch => { model: running, card: Ok(paste_search!(running.memory)) }
		UpdateFilter =>
			match update_filter!(running.memory) {
				Ok(card) | Err(card) => { model: running, card: Ok(card) }
			}
		Quit => {
			Overlay.close!()
			{ model: running, card: Err(NoCard) }
		}
	}

## A second press goes by what the first one read. Once it has come, the first has nothing left to
## do.
use_screen! : Running, Judge.Subject => { model : Running, card : Try(Overlay.Card, [NoCard]) }
use_screen! = |running, subject| {
	options = read_options!()
	read = match running.first_reading {
		Ok(seen) => Ok(seen)
		Err(NotRead) => read_game!(running.memory, options)
	}
	match read {
		Err(NotInFront) => { model: running, card: Err(NoCard) }
		Ok(seen) => {
			with_reading = { ..running, first_reading: Ok(seen) }
			if options.is_hdr_on() {
				{ model: { ..running, last_recording: Err(NoCardYet) }, card: Ok(Cards.hdr_is_on) }
			} else if Overlay.is_pressed_twice!() {
				{ model: with_reading, card: Err(NoCard) }
			} else {
				judge_press!(
					with_reading,
					Showed(seen.screen),
					{ subject, started: seen.started, read_at: seen.read_at, options },
				)
			}
		}
	}
}

read_game! : Memory, Options => Try(Seen, [NotInFront])
read_game! = |memory, options| {
	started = Overlay.milliseconds!()
	screen = match Overlay.read_screen!(game_title) {
		Err(NotInFront) => {
			return Err(NotInFront)
		}
		Err(Unreadable) => Sight.unreadable
		Ok(read) => {
			width = if (options.can_use_controller()) Ok(read.width) else Err(UnknownLayout)
			look_closer!(read.lines, { width, memory })
		}
	}
	Ok({ screen, started, read_at: Overlay.milliseconds!() })
}

use_copy! : Running, { puts_on : Bool } => { model : Running, card : Try(Overlay.Card, [NoCard]) }
use_copy! = |running, { puts_on }| {
	started = Overlay.milliseconds!()
	copied = Overlay.copy_from!(game_title)
	times = {
		subject: InFocus,
		started,
		read_at: Overlay.milliseconds!(),
		options: read_options!(),
	}
	match copied {
		Err(NotInFront) => { model: running, card: Err(NoCard) }
		Err(NothingCopied) | Ok("") =>
			judge_press!(running, NothingCopied({ puts_on: puts_on }), times)
		Ok(text) => judge_press!(running, Copied({ text, puts_on }), times)
	}
}

## Reads the game's options that change what's on screen, and nothing else, in one go.
read_options! : () => Options
read_options! = ||
	Options.from_lines(Overlay.lines_with!({ path: game_settings_file!(), texts: Options.wanted }))

## Judges what a press read with the build picked in the game, read afresh because it can change,
## and saves what it changed.
judge_press! :
	Running,
	Judge.Reading,
	{
		subject : Judge.Subject,
		started : U64,
		read_at : U64,
		options : Options,
	} => { model : Running, card : Try(Overlay.Card, [NoCard]) }
judge_press! = |running, reading, { subject, started, read_at, options }| {
	judged_from = Overlay.milliseconds!()
	{ memory, is_saving, settings, .. } = running
	builds = read_builds!()
	build = Build.profile_of(builds)
	log = logged!(Trip.line_parts.concat([Level.line_part, Ready.line_part]))

	level = level_in(log, { build, remembered: memory.level })
	area = match build {
		Ok({ character: Ok(name), .. }) => Ready.last_area(log, name)
		_ => Err(Unsure)
	}
	area_level = Trip.area_level(log)
	today = Age.day_in(Overlay.local_time!())
	trip = match reading {
		Showed(_) => Trip.current(log)
		Copied(_) | NothingCopied(_) => Err(Untold)
	}
	judged = Judge.press(
		{ ..memory, level, area, area_level, today, options },
		reading,
		{ subject, build: build.map_ok(|picked| picked.profile), trip, look: settings.look },
	)
	if is_saving and judged.memory != memory {
		match Overlay.save!({ app_name: app_name, text: judged.memory.to_saved() }) {
			Ok({}) => {}
			Err(NotWritten) => Overlay.log!("What I remember couldn't be saved")
		}
	}
	if settings.records_presses {
		judged_at = Overlay.milliseconds!()

		# The card is up before any of the work of recording starts.
		Overlay.show!(judged.card)
		recording = {
			subject,
			reading,
			state: memory.to_saved(),
			level,
			area,
			area_level,
			today,
			trip,
			options: options.to_lines(),
			builds,
			settings: settings.text,
			card: judged.card,
			milliseconds: { reading: read_at - started, judging: judged_at - judged_from },
		}
		{
			model: {
				..running,
				memory: judged.memory,
				last_recording: record!(recording, { limit: settings.recording_space }),
			},
			card: Err(NoCard),
		}
	} else {
		{
			model: { ..running, memory: judged.memory, last_recording: Err(NoCardYet) },
			card: Ok(judged.card),
		}
	}
}

## Saves a press with the picture it read, after making room for it within the limit in bytes.
## Returns its name.
record! : Recording.Press, { limit : U64 } => Try(Str, Cards.Unmarkable)
record! = |recording, { limit }| {
	folder = recordings_folder!()
	for old in Recording.to_delete(Overlay.files_in!(folder), { limit: limit }) {
		Overlay.delete_file!("${folder}/${old}")
	}
	name = Recording.name_at(Overlay.local_time!())
	match Overlay.write_file!({
		path: "${folder}/${name}.json",
		text: Recording.to_text(recording),
	}) {
		Ok({}) => {
			match recording.reading {
				Showed(_) => Overlay.save_picture!("${folder}/${name}.png")
				Copied(_) | NothingCopied(_) => {}
			}
			Ok(name)
		}
		Err(NotWritten) => Err(NotRecorded)
	}
}

## Renames the last recording, so that it stands out and is kept longer, and adds how its card looks
## over the game if that's still up. Marking it again would only show the card that says it's
## marked.
mark_card! : Running => { model : Running, card : Try(Overlay.Card, [NoCard]) }
mark_card! = |running|
	match running.last_recording {
		_ if !running.settings.records_presses => {
			model: running,
			card: Ok(Cards.mark_failure(RecordingIsOff)),
		}
		Err(problem) => { model: running, card: Ok(Cards.mark_failure(problem)) }
		Ok(name) => {
			folder = recordings_folder!()
			marked = Recording.marked_name(name)
			match Overlay.rename_file!({
				from: "${folder}/${name}.json",
				to: "${folder}/${marked}.json",
			}) {
				Err(NotRenamed) => { model: running, card: Ok(Cards.mark_failure(NotRecorded)) }
				Ok({}) => {
					# A press that copied an item has no picture.
					_ = Overlay.rename_file!({
						from: "${folder}/${name}.png",
						to: "${folder}/${marked}.png",
					})
					if marked != name {
						Overlay.save_with_card!({
							title: game_title,
							path: "${folder}/${Recording.card_picture(marked)}",
						})
					}
					unmarked_name = if (marked != name) Ok(name) else Err(NotMarked)
					{
						model: { ..running, last_recording: Ok(marked), unmarked_name },
						card: Ok(Cards.marked),
					}
				}
			}
		}
	}

copy_search! : Memory => Overlay.Card
copy_search! = |memory|
	match put_search_on_clipboard!(memory) {
		Ok(stats) => Cards.search_copied(stats)
		Err(card) => card
	}

## Sends the game one Ctrl+V, which is only for the player's own press of this shortcut to do.
paste_search! : Memory => Overlay.Card
paste_search! = |memory|
	match put_search_on_clipboard!(memory) {
		Ok(stats) =>
			match Overlay.paste_into!({ title: game_title, class: game_class }) {
				Ok({}) => Cards.search_pasted(stats)
				Err(NotInFront) => Cards.search_failure(NotInFront)
			}
		Err(card) => card
	}

## Puts a search made from the build on the clipboard, in place of what was copied before. Returns
## the stats in it, or the card that says why there's none.
put_search_on_clipboard! : Memory => Try(List(Str), Overlay.Card)
put_search_on_clipboard! = |memory| {
	build = Build.profile_of(read_builds!())
	level = level_in(logged!([Level.line_part]), { build, remembered: memory.level })
	match build {
		Err(failure) => Err(Cards.build_failure(failure))
		Ok({ profile, .. }) =>
			match Search.for_build(Verdict.wanted_now(profile, { ..memory.character(), level })) {
				Err(NoGear) => Err(Cards.search_failure(NoGear))
				Ok({ text, stats }) =>
					match Overlay.put_on_clipboard!(text) {
						Ok({}) => Ok(stats)
						Err(NotCopied) => Err(Cards.search_failure(NotCopied))
					}
			}
	}
}

game_class : Str
game_class = "POEWindowClass"

## The lines in the game's log with any of these texts in them.
logged! : List(Str) => List(Str)
logged! = |texts|
	match Overlay.program_folder!(game_title) {
		Ok(game_folder) => Overlay.lines_with!({ path: "${game_folder}/logs/Client.txt", texts })
		Err(NotRunning) => []
	}

game_title : Str
game_title = "Path of Exile 2"

## The level the log tells of the character of the build. Without one, the remembered level stays.
level_in :
	List(Str),
	{
		build : Try(
			{ profile : Verdict.Profile, character : Try(Str, [Unnamed]) },
			Build.Failure,
		),
		remembered : Level.Known,
	} -> Level.Known
level_in = |log, { build, remembered }|
	match build {
		Ok({ character: Ok(name), .. }) => Level.last_of(log, name).on_err(|_| remembered)
		_ => remembered
	}

## Brings the item filter picked in the game up to date with the build, and says how it went.
update_filter! : Memory => Try(Overlay.Card, Overlay.Card)
update_filter! = |memory|
	match read_settings!() {
		Err(problem) => Err(Cards.settings_failure(problem, "update the filter again"))
		Ok({ look, .. }) => update_filter_for!({ look, memory })
	}

## Brings the filter up to date with the build and how the settings say it should look. The filter
## goes by the area's level, so gear that waits for a level stays in it with that level, and gear
## that waits for anything else is in it once that's known.
update_filter_for! : { look : Look.Choices, memory : Memory } => Try(Overlay.Card, Overlay.Card)
update_filter_for! = |{ look, memory }| {
	wanted = read_profile!() ? |failure| Cards.build_failure(failure)
	profile = Verdict.wanted_now(wanted, { ..memory.character(), level: Err(UnknownLevel) })
	name = read_setting!("item_filter") ? |_| Cards.filter_update(NotFound)
	path = "${game_files!()}/${name}"
	filter = Overlay.read_file!(path) ? |_| Cards.filter_update(NotFound)
	match Filter.update(filter, profile, { look: look }) {
		Err(NoMarkers) => Err(Cards.filter_update(NoMarkers))
		Ok(updated) if updated == filter => Ok(Cards.filter_update(AlreadyMatched(name)))
		Ok(updated) =>
			match Overlay.write_file!({ path, text: updated }) {
				Ok({}) => Ok(Cards.filter_update(Updated))
				Err(NotWritten) => Err(Cards.filter_update(NotWritten(name)))
			}
	}
}

## Takes back the mark of the first press of a double one, which asks for something else.
unmark! : Running => Running
unmark! = |running|
	match (running.unmarked_name, running.last_recording) {
		(Ok(name), Ok(marked)) => {
			folder = recordings_folder!()
			unmarked = { ..running, unmarked_name: Err(NotMarked) }
			match Overlay.rename_file!({
				from: "${folder}/${marked}.json",
				to: "${folder}/${name}.json",
			}) {
				Err(NotRenamed) => unmarked
				Ok({}) => {
					_ = Overlay.rename_file!({
						from: "${folder}/${marked}.png",
						to: "${folder}/${name}.png",
					})
					Overlay.delete_file!("${folder}/${Recording.card_picture(marked)}")
					{ ..unmarked, last_recording: Ok(name) }
				}
			}
		}
		_ => running
	}

recordings_folder! : () => Str
recordings_folder! = || "${Overlay.app_folder!({ app_name: app_name })}/recordings"

## Switches to what the settings file says now, or keeps the settings from before if that can't be
## used.
use_settings! : Settings.Chosen => { settings : Settings.Chosen, card : Overlay.Card }
use_settings! = |before| {
	then_do = "save it again"
	match read_settings!() {
		Err(problem) => { settings: before, card: Cards.settings_failure(problem, then_do) }
		Ok(changed) =>
			match Overlay.change_shortcuts!({
				from: before.shortcuts.map(|shortcut| shortcut.keys),
				to: changed.shortcuts.map(|shortcut| shortcut.keys),
			}) {
				Err(ShortcutUnavailable(keys)) => {
					settings: before,
					card: Cards.shortcut_taken(keys, then_do),
				}
				Ok({}) => {
					Overlay.set_card_opacity!(changed.card_opacity.to_u8_wrap())

					# Whether the cards have a key to the colours makes no difference to the filter.
					ignoring_key = { ..changed.look, shows_color_key: before.look.shows_color_key }
					{
						settings: changed,
						card: Cards.settings_used({ look_changed: ignoring_key != before.look }),
					}
				}
			}
	}
}

print_outcome! : Try(Overlay.Card, Overlay.Card) => Try({}, [Exit(I32)])
print_outcome! = |outcome|
	match outcome {
		Ok(card) => Ok(print_card!(card))
		Err(card) => {
			print_card!(card)
			Err(Exit(1))
		}
	}

print_card! : Overlay.Card => {}
print_card! = |card|
	for line in card.lines {
		Overlay.log!(line.text)
	}

hide_card! : () => Try({}, [Exit(I32)])
hide_card! = ||
	match Overlay.hide_other!({ title: app_name }) {
		Ok({}) => Ok({})
		Err(NotRunning) => Ok(Overlay.log!("Nevermore isn't running"))
	}

quit! : () => Try({}, [Exit(I32)])
quit! = ||
	match Overlay.close_other!({ title: app_name }) {
		Ok({}) => Ok(Overlay.log!("Nevermore has closed"))
		Err(NotRunning) => Ok(Overlay.log!("Nevermore isn't running"))
		Err(StillRunning) => {
			Overlay.log!("Nevermore is still running")
			Err(Exit(1))
		}
	}

## Prints when a key goes down and up until it's stopped, to find out what a controller sends for
## it. It only looks at the key, so it works while Nevermore runs too.
print_presses! : Str => Try({}, [Exit(I32)])
print_presses! = |name|
	match Overlay.parse_keys(name) {
		Err(_) => {
			Overlay.log!("I don't know the key \"${name}\". The README lists them.")
			Err(Exit(2))
		}
		Ok(keys) => {
			Overlay.log!("Watching ${keys.name}. Press Ctrl+C here to stop.")
			var $is_down = True
			var $changed_at = Err(NotPressedYet)
			while Overlay.wait_for_key!(keys, { is_down: $is_down }).is_ok() {
				now = Overlay.milliseconds!()
				after = match $changed_at {
					Ok(before) => " after ${(now - before).to_str()} ms"
					Err(NotPressedYet) => ""
				}
				Overlay.log!("${if ($is_down) "down" else "up  "}${after}")
				$changed_at = Ok(now)
				$is_down = !$is_down
			}
			Overlay.log!("I can't watch this key")
			Err(Exit(1))
		}
	}

## What the card for each screenshot is about, and where to save what was read.
ReplayOptions : { subject : Judge.Subject, save_to : Try(Str, [NotSaving]) }

replay_request : List(Str) -> Try({ paths : List(Str), options : ReplayOptions }, [Unclear])
replay_request = |arguments|
	match arguments {
		["--status", .. as rest] => {
			with_status = |{ paths, options }| { paths, options: { ..options, subject: Status } }
			replay_request(rest).map_ok(with_status)
		}
		["--save", folder, .. as rest] => {
			saving = |{ paths, options }| { paths, options: { ..options, save_to: Ok(folder) } }
			replay_request(rest).map_ok(saving)
		}
		[first, ..] if !first.starts_with("--") => Ok({
			paths: arguments,
			options: { subject: InFocus, save_to: Err(NotSaving) },
		})
		_ => Err(Unclear)
	}

## Prints the card each screenshot gives, as if a shortcut had been pressed on one after another.
## What's remembered carries on from one to the next, but only in here. A picture doesn't say which
## trip it's from, so the bag marks don't outlast a change of gold. A recording has all that with
## it, so nothing carries over to or from one, and which shortcut it was. It can also save what it
## read, so a test can use a real screen without the picture.
replay! : List(Str), ReplayOptions => Try({}, [Exit(I32)])
replay! = |paths, { subject, save_to }| {
	look = match read_settings!() {
		Ok(chosen) => chosen.look
		Err(_) => {
			Overlay.log!("settings.json has a mistake, so the default colours are used")
			Look.defaults
		}
	}
	var $memory = { ..load_memory!(), today: Age.day_in(Overlay.local_time!()) }
	var $all_read = True
	for path in paths {
		Overlay.log!(path)
		if path.ends_with(".json") {
			$all_read = replay_recording!(path, { save_to: save_to }) and $all_read
		} else {
			match Overlay.read_picture!(path) {
				Err(Unreadable) => {
					Overlay.log!("  I can't read this picture")
					$all_read = False
				}
				Ok(read) => {
					screen = look_closer!(read.lines, { width: Ok(read.width), memory: $memory })
					$all_read = save_screen!(screen, path, { save_to: save_to }) and $all_read
					judged = Judge.press(
						$memory,
						Showed(screen),
						{ subject, build: read_profile!(), trip: Err(Untold), look },
					)
					$memory = judged.memory
					print_judged!(judged.card)
				}
			}
		}
	}
	if ($all_read) Ok({}) else Err(Exit(1))
}

read_settings! : () => Try(Settings.Chosen, Settings.Problem)
read_settings! = ||
	Settings.read(Overlay.read_settings!({ app_name: app_name }) ?? Settings.without_file)

## What was saved, which a replay never changes.
load_memory! : () => Memory
load_memory! = || Overlay.load!({ app_name: app_name }).map_ok(Memory.from_saved) ?? Memory.fresh

app_name : Str
app_name = "Nevermore"

## Judges a recorded press again, after reading its picture again, and says whether the card is
## still the one that was shown. Returns whether the recording could be used.
replay_recording! : Str, { save_to : Try(Str, [NotSaving]) } => Bool
replay_recording! = |path, { save_to }| {
	recorded = match Overlay.read_file!(path) {
		Ok(text) => Recording.from_text(text)
		Err(NotFound) => Err(NotARecording)
	}
	match recorded {
		Err(NotARecording) => {
			Overlay.log!("  I can't read this recording")
			False
		}
		Ok(recording) => {
			reading = match recording.reading {
				Copied(_) | NothingCopied(_) => recording.reading
				Showed(recorded_screen) => {
					memory = Memory.from_saved(recording.state)
					Showed(read_again!(path, recorded_screen, { memory: memory }))
				}
			}
			is_saved = match reading {
				Copied(_) | NothingCopied(_) => True
				Showed(screen) => save_screen!(screen, path, { save_to: save_to })
			}
			card = Recording.judge_again(recording, reading)
			print_judged!(card)
			for line in Recording.compare(recording, card) {
				Overlay.log!("  ${line}")
			}
			is_saved
		}
	}
}

## Reads the picture beside a recording, or makes do with what was read from it before.
read_again! : Str, Sight.Screen, { memory : Memory } => Sight.Screen
read_again! = |path, recorded_screen, { memory }|
	match Overlay.read_picture!("${path.drop_suffix(".json")}.png") {
		Err(Unreadable) => {
			Overlay.log!("  I can't read its picture, so this goes by the text saved with it")
			recorded_screen
		}
		Ok(read) => {
			screen = look_closer!(read.lines, { width: recorded_screen.width, memory })
			if screen != recorded_screen {
				Overlay.log!("  Its picture is read differently now")
			}
			screen
		}
	}

## Looks again at what the first read can miss, and at the gear, bag, stash and seller if they're
## showing. In the crafting menu, it only looks for the frame around the item.
look_closer! : List(Overlay.ScreenLine), { width : Panel.Width, memory : Memory } => Sight.Screen
look_closer! = |first_read, { width, memory }| {
	panel = Panel.side(width)
	cleared_up = clear_up!(first_read.map(Tooltip.mark_unmet))
	lines = find_resistances!(find_gold!(cleared_up, panel))
	match panel {
		Ok(panel_side) if Gear.is_shown(lines, panel_side) => {
			var $slots = []
			for { slot, area, .. } in Gear.visible_slots(panel_side, Tooltip.covered_areas(lines)) {
				$slots = $slots.append({ slot, picture: Overlay.colors_in!(area, Gear.grid) })
			}
			var $edges = []
			for edge in Squares.edge_areas(panel_side) {
				$edges = $edges.concat(Overlay.colors_in!(edge, Squares.edge_grid))
			}
			var $stash = []
			for slot in Stash.slots_on(width) {
				compared = Overlay.colors_in!(slot.compared, Stash.grid)
				border = Overlay.colors_in!(slot.border, Stash.border_grid)
				picture = compared.concat(border)
				number = if Stash.has_number(slot, picture) {
					Overlay.colors_in!(Digits.area(slot.frame), Digits.grid)
				} else {
					[]
				}
				$stash = $stash.append(picture.concat(number))
			}
			if !Stash.count_orbs($stash).is_empty() {
				for place in memory.orb_places() {
					digits = Digits.area(Squares.frame(place, panel_side))
					$stash = $stash.append(Overlay.colors_in!(digits, Digits.grid))
				}
			}
			var $stacks = []
			for square in Squares.all_squares {
				digits = Digits.area(Squares.frame(square, panel_side))
				if Digits.read(Overlay.colors_in!(digits, Digits.grid)).is_ok() {
					$stacks = $stacks.append(square)
				}
			}
			window_squares = match Window.gear_grid(lines, width) {
				Ok(grid) => Overlay.colors_in!(Window.area(grid), Window.cells(grid))
				Err(NoGrid) => []
			}
			{
				width,
				lines,
				slots: $slots,
				bag: {
					squares: Overlay.colors_in!(Squares.area(panel_side), Squares.grid),
					edges: $edges,
					stacks: $stacks,
				},
				stash: $stash,
				window_squares,
			}
		}
		Ok(panel_side) if Crafting.is_open(lines) => {
			var $slots = []
			for visible in Gear.visible_slots(panel_side, []) {
				var $picture = []
				for side in Crafting.sides_of(visible) {
					$picture = $picture.concat(Overlay.colors_in!(side, Crafting.side_grid))
				}
				$slots = $slots.append({ slot: visible.slot, picture: $picture })
			}
			var $edges = []
			for line in Crafting.lines_in_bag(panel_side) {
				$edges = $edges.concat(Overlay.colors_in!(line, Crafting.line_grid))
			}
			{
				width,
				lines,
				slots: $slots,
				bag: { squares: [], edges: $edges, stacks: [] },
				stash: [],
				window_squares: [],
			}
		}
		_ => { width, lines, slots: [], bag: Squares.hidden, stash: [], window_squares: [] }
	}
}

## Reads the gold again if the first read missed it, because that tells whether the bag is showing.
find_gold! : List(Tooltip.Line), Try(U32, [UnknownShape]) => List(Tooltip.Line)
find_gold! = |lines, panel|
	match Gear.missed_gold(lines, panel) {
		Ok(area) => {
			found = Overlay.read_area!(area).map(Tooltip.mark_unmet)
			Tooltip.replace_area(lines, { area, found })
		}
		Err(NotMissed) => lines
	}

## Reads the numbers under the icons of the resistances from the picture, if the character screen is
## open, because Windows misses most of them.
find_resistances! : List(Tooltip.Line) => List(Tooltip.Line)
find_resistances! = |lines| {
	var $lines = lines
	for area in Resistances.number_areas(lines) {
		match Percent.read(Overlay.colors_in!(area, Percent.grid)) {
			Ok(percent) => {
				$lines = Resistances.with_number($lines, { area, percent })
			}
			Err(Unsure) => {}
		}
	}
	$lines
}

## Reads the parts of a tooltip with missing text again, and the resistances with a missing number.
clear_up! : List(Tooltip.Line) => List(Tooltip.Line)
clear_up! = |lines| {
	var $lines = lines
	for area in Tooltip.unclear_areas(lines).concat(Resistances.unclear_rows(lines)) {
		found = Overlay.read_area!(area).map(Tooltip.mark_unmet)
		$lines = Tooltip.replace_area($lines, { area, found })
	}
	$lines
}

## Saves what was read from a picture if that was asked for, and returns whether that went well.
save_screen! : Sight.Screen, Str, { save_to : Try(Str, [NotSaving]) } => Bool
save_screen! = |screen, path, { save_to }|
	match save_to {
		Err(NotSaving) => True
		Ok(folder) =>
			match Overlay.write_file!({
				path: "${folder}/${file_name(path)}.json",
				text: Json.to_str(screen),
			}) {
				Ok({}) => True
				Err(NotWritten) => {
					Overlay.log!("  I can't save to ${folder}")
					False
				}
			}
	}

## The name of a file without its folder or ending.
file_name : Str -> Str
file_name = |path| {
	after_last = |text, separator| text.split_last(separator).map_ok(|parts| parts.after) ?? text
	name = path |> after_last("/") |> after_last("\\")
	name.split_last(".").map_ok(|parts| parts.before) ?? name
}

print_judged! : Overlay.Card => {}
print_judged! = |card| {
	for line in card.lines {
		Overlay.log!("  ${line.text}")
	}
	for row in card.rows {
		Overlay.log!("  ${row.map(|line| line.text) |> Str.join_with(" | ")}")
	}
	if !card.outlines.is_empty() {
		Overlay.log!("  outlines: ${card.outlines.len().to_str()}")
	}
}

read_profile! : () => Try(Verdict.Profile, Build.Failure)
read_profile! = || Build.profile_of(read_builds!()).map_ok(|picked| picked.profile)

read_builds! : () => List(Build.File)
read_builds! = || {
	var $builds = []
	for build in read_setting!("active_builds").map_ok(Build.active_builds) ?? [] {
		$builds = $builds.append({
			path: build.path,
			character: build.character,
			text: Overlay.read_file!(build.path),
		})
	}
	$builds
}

## The game's settings have lines such as "item_filter=My filter.filter".
read_setting! : Str => Try(Str, [NotFound])
read_setting! = |name| {
	lines = Overlay.lines_with!({ path: game_settings_file!(), texts: ["${name}="] })
	lines.find_last(|line| line.starts_with("${name}=")).map_ok(|line| line.drop_prefix("${name}="))
}

game_settings_file! : () => Str
game_settings_file! = || "${game_files!()}/poe2_production_Config.ini"

game_files! : () => Str
game_files! = || "${Overlay.documents_folder!()}/My Games/Path of Exile 2"

explain_usage! : () => Try({}, [Exit(I32)])
explain_usage! = || {
	replay = "replay [--status] [--save <folder>] <screenshot or recording>..."
	Overlay.log!("Usage: nevermore [filter | hide | quit | keys <key> | ${replay}]")
	Err(Exit(2))
}

expect replay_request(["one.png", "two.png"]) == Ok({
	paths: ["one.png", "two.png"],
	options: { subject: InFocus, save_to: Err(NotSaving) },
})
expect replay_request(["--save", "folder", "--status", "one.png"]) == Ok({
	paths: ["one.png"],
	options: { subject: Status, save_to: Ok("folder") },
})
expect {
	unclear = [[], ["--status"], ["--save", "folder"], ["--save"], ["--other", "one.png"]]
	unclear.all(|arguments| replay_request(arguments) == Err(Unclear))
}

expect {
	messages = |names| {
		shortcuts = names.keep_oks(Overlay.parse_keys).map(|keys| { keys, message: ShowStatus })
		what_shortcuts_do(shortcuts).map(|shortcut| shortcut.message)
	}
	messages(["F13", "F13 twice"]) == [Act(ShowStatus), ActOnSecondPress(ShowStatus)]
}
expect {
	messages = |names| {
		shortcuts = names.keep_oks(Overlay.parse_keys).map(|keys| { keys, message: ShowStatus })
		what_shortcuts_do(shortcuts).map(|shortcut| shortcut.message)
	}
	messages(["F9", "F13 twice"]) == [Act(ShowStatus), Act(ShowStatus)]
}

# The game gets a Ctrl+V from a press of one shortcut only, and using the menu isn't one.
expect !menu.any(|entry| entry.message == Act(PasteSearch))
expect !menu.any(|entry| entry.message == ActOnSecondPress(PasteSearch))
expect {
	calls = |name| source.split_on("${name}!(").len() - 1
	from_its_shortcut = "PasteSearch => { model: running, card: Ok(paste_search"
	["Overlay.paste_into", "paste_search", from_its_shortcut].map(calls) == [1, 1, 1]
}

expect file_name("C:\\Pictures\\one.two.png") == "one.two"
expect file_name("shots/one") == "one"

expect [
	after_unreadable(Ok("state.unreadable.json")).is_saving,
	after_unreadable(Err(NotKept)).is_saving,
] == [True, False]
