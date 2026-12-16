## Shows a verdict on the item you're pointing at when a shortcut is pressed.
app [main!] { pf: platform "../overlay/platform/main.roc" }

import pf.Overlay
import Bag
import Build
import Cards
import Filter
import Gear
import Judge
import Level
import Look
import Panel
import Settings
import Stash
import Tooltip
import Trip
import Verdict

app_name = "Nevermore"

game_title = "Path of Exile 2"

## What the icon's menu adds to the actions that shortcuts have.
MenuAction : [Act(Settings.Action), OpenSettings, UseSettings]

## The game isn't in front when the menu is used, so nothing here may read the screen or copy.
menu : List({ label : Str, message : MenuAction })
menu = [
	{ label: "Update item filter", message: Act(UpdateFilter) },
	{ label: "Open settings file", message: OpenSettings },
	{ label: use_settings_label, message: UseSettings },
	{ label: "Quit", message: Act(Quit) },
]

use_settings_label = "Use changed settings"

main! : List(Str) => Try({}, _)
main! = |arguments|
	match arguments.drop_first(1) {
		[] => wait_for_shortcuts!({})
		["filter"] => print_outcome!(update_filter!({}))
		["quit"] => quit!({})
		["replay", "--save", folder, .. as screenshots] if !(screenshots.is_empty()) => replay!(screenshots, { save_to: Ok(folder) })
		["replay", .. as screenshots] if !(screenshots.is_empty()) and screenshots.first() != Ok("--save") => replay!(screenshots, { save_to: Err(NotSaving) })
		_ => {
			Overlay.log!("Usage: nevermore [filter | quit | replay [--save <folder>] <screenshot>...]")
			Err(Exit(2))
		}
	}

wait_for_shortcuts! : {} => Try({}, [Exit(I32)])
wait_for_shortcuts! = |{}|
	match read_settings!({}) {
		Err(problem) => fail_to_start!(Cards.settings_failure(problem, "open Nevermore again"))
		Ok(settings) =>
			match Overlay.run!({ title: app_name, menu, shortcuts: |running| running.settings.shortcuts.map(|{ keys, message }| { keys, message: Act(message) }), init!: |{}| { memory: load_memory!({}), settings }, update!: act! }) {
				Err(AlreadyRunning) => fail_to_start!(Cards.already_running)
				Err(ShortcutUnavailable(keys)) => fail_to_start!(Cards.shortcut_taken(keys, "open Nevermore again"))
				Ok({}) => Ok({})
			}
	}

Running : { memory : Judge.Memory, settings : Settings.Chosen }

act! : Running, MenuAction => { model : Running, card : Try(Overlay.Card, [NoCard]) }
act! = |running, chosen|
	match chosen {
		Act(shortcut) => {
			{ model, card } = update!(running.memory, { shortcut, look: running.settings.look })
			{ model: { ..running, memory: model }, card }
		}
		OpenSettings =>
			match Overlay.open_settings!({ app_name: app_name, to_start_from: Settings.with_defaults }) {
				Ok({}) => { model: running, card: Err(NoCard) }
				Err(NotOpened) => { model: running, card: Ok(Cards.settings_not_opened) }
			}
		UseSettings => {
			{ settings, card } = use_settings!(running.settings)
			{ model: { ..running, settings }, card: Ok(card) }
		}
	}

## Switches to what the settings file says now, or keeps the settings from before if that can't be used.
use_settings! : Settings.Chosen => { settings : Settings.Chosen, card : Overlay.Card }
use_settings! = |before| {
	then_do = "choose \"${use_settings_label}\" again"
	match read_settings!({}) {
		Err(problem) => { settings: before, card: Cards.settings_failure(problem, then_do) }
		Ok(changed) =>
			match Overlay.change_shortcuts!({ from: before.shortcuts.map(|shortcut| shortcut.keys), to: changed.shortcuts.map(|shortcut| shortcut.keys) }) {
				Err(ShortcutUnavailable(keys)) => { settings: before, card: Cards.shortcut_taken(keys, then_do) }
				Ok({}) => { settings: changed, card: Cards.settings_used({ look_changed: changed.look != before.look }) }
			}
	}
}

read_settings! : {} => Try(Settings.Chosen, Settings.Problem)
read_settings! = |{}| Settings.read(Overlay.read_settings!({ app_name: app_name }).ok_or(Settings.without_file))

## Says why Nevermore can't start on the screen, and in the terminal it was started from.
fail_to_start! : Overlay.Card => Try({}, [Exit(I32)])
fail_to_start! = |card| {
	print_card!(card)
	Overlay.show_alone!({ ..card, seconds: 15 })
	Err(Exit(1))
}

print_card! : Overlay.Card => {}
print_card! = |card|
	for line in card.lines {
		Overlay.log!(line.text)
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

quit! : {} => Try({}, [Exit(I32)])
quit! = |{}|
	match Overlay.close_other!({ title: app_name }) {
		Ok({}) => Ok(Overlay.log!("Nevermore has closed"))
		Err(NotRunning) => Ok(Overlay.log!("Nevermore isn't running"))
		Err(StillRunning) => {
			Overlay.log!("Nevermore is still running")
			Err(Exit(1))
		}
	}

## Prints the card each screenshot gives, as if a shortcut had been pressed on one after another.
## What's remembered carries on from one to the next, but only in here. A picture doesn't say which
## trip it's from, so the bag marks don't outlast a change of gold. It can also save what it read, so
## a test can use a real screen without the picture.
replay! : List(Str), { save_to : Try(Str, [NotSaving]) } => Try({}, [Exit(I32)])
replay! = |screenshots, { save_to }| {
	look = match read_settings!({}) {
		Ok(chosen) => chosen.look
		Err(_) => {
			Overlay.log!("settings.json has a mistake, so the default colours are used")
			Look.defaults
		}
	}
	var $memory = load_memory!({})
	var $all_read = True
	for path in screenshots {
		Overlay.log!(path)
		match Overlay.read_picture!(path) {
			Err(Unreadable) => {
				Overlay.log!("  I can't read this picture")
				$all_read = False
			}
			Ok(read) => {
				screen = look_closer!(read)
				match save_to {
					Ok(folder) =>
						match Overlay.write_file!({ path: "${folder}/${file_name(path)}.json", text: Json.to_str(screen) }) {
							Ok({}) => {}
							Err(NotWritten) => {
								Overlay.log!("  I can't save to ${folder}")
								$all_read = False
							}
						}
					Err(NotSaving) => {}
				}
				judged = match read_profile!({}) {
					Err(failure) => { memory: $memory, card: Cards.build_failure(failure) }
					Ok(profile) => Judge.screen($memory, screen, { profile, trip: "", look })
				}
				$memory = judged.memory
				for line in judged.card.lines {
					Overlay.log!("  ${line.text}")
				}
				if !(judged.card.outlines.is_empty()) {
					Overlay.log!("  outlines: ${judged.card.outlines.len().to_str()}")
				}
			}
		}
	}
	if ($all_read) Ok({}) else Err(Exit(1))
}

## The name of a file without its folder or ending.
file_name : Str -> Str
file_name = |path| {
	after_last = |text, separator| text.split_last(separator).map_ok(|parts| parts.after).ok_or(text)
	name = path |> after_last("/") |> after_last("\\")
	name.split_last(".").map_ok(|parts| parts.before).ok_or(name)
}

expect file_name("C:\\Pictures\\one.two.png") == "one.two"
expect file_name("shots/one") == "one"

load_memory! : {} => Judge.Memory
load_memory! = |{}| Judge.from_saved(Overlay.load!({ app_name: app_name }))

update! : Judge.Memory, { shortcut : Settings.Action, look : Look.Choices } => { model : Judge.Memory, card : Try(Overlay.Card, [NoCard]) }
update! = |memory, { shortcut, look }|
	match shortcut {
		LookAtScreen =>
			match Overlay.read_screen!(game_title) {
				Err(NotInFront) => { model: memory, card: Err(NoCard) }
				Err(Unreadable) => { model: memory, card: Ok(Cards.nothing) }
				Ok(read) => {
					screen = look_closer!(read)
					trip = Trip.current(logged!(Trip.line_parts)).ok_or("")
					follow_build!(memory, |before, profile| Judge.screen(before, screen, { profile, trip, look }))
				}
			}
		JudgeCopy => use_copy!(memory, { puts_on: False, look })
		WearCopy => use_copy!(memory, { puts_on: True, look })
		UpdateFilter =>
			match update_filter!({}) {
				Ok(card) | Err(card) => { model: memory, card: Ok(card) }
			}
		Quit => {
			Overlay.close!({})
			{ model: memory, card: Err(NoCard) }
		}
	}

## Handles a shortcut with the build picked in the game, read afresh because it can change, and
## saves what it changed.
follow_build! : Judge.Memory, (Judge.Memory, Verdict.Profile -> Judge.Judged) => { model : Judge.Memory, card : Try(Overlay.Card, [NoCard]) }
follow_build! = |memory, judge|
	match read_build!({}) {
		Err(failure) => { model: memory, card: Ok(Cards.build_failure(failure)) }
		Ok({ profile, character }) => {
			judged = judge({ ..memory, level: current_level!(character, memory.level) }, profile)
			if judged.memory != memory {
				match Overlay.save!({ app_name: app_name, text: Judge.to_saved(judged.memory) }) {
					Ok({}) => {}
					Err(NotWritten) => Overlay.log!("What I remember couldn't be saved")
				}
			}
			{ model: judged.memory, card: Ok(judged.card) }
		}
	}

read_profile! : {} => Try(Verdict.Profile, Build.Failure)
read_profile! = |{}| read_build!({}).map_ok(|picked| picked.profile)

## The profile of the first usable build picked in the game, with the character it is for.
read_build! : {} => Try({ profile : Verdict.Profile, character : Try(Str, [Unnamed]) }, Build.Failure)
read_build! = |{}| {
	var $builds = []
	for build in Build.active_builds(read_setting!("active_builds").ok_or("")) {
		$builds = $builds.append({ path: build.path, character: build.character, text: Overlay.read_file!(build.path) })
	}
	Build.profile_of($builds)
}

game_files! : {} => Str
game_files! = |{}| "${Overlay.documents_folder!({})}/My Games/Path of Exile 2"

## The game's settings have lines such as "item_filter=My filter.filter".
read_setting! : Str => Try(Str, [NotFound])
read_setting! = |name| {
	lines = Overlay.lines_with!({ path: "${game_files!({})}/poe2_production_Config.ini", texts: ["${name}="] })
	lines.last().map_ok(|line| line.drop_prefix("${name}=")).map_err(|_| NotFound)
}

## Brings the item filter picked in the game up to date with the build, and says how it went.
update_filter! : {} => Try(Overlay.Card, Overlay.Card)
update_filter! = |{}|
	match read_settings!({}) {
		Err(problem) => Err(Cards.settings_failure(problem, "update the filter again"))
		Ok({ look, .. }) => update_filter_for!({ look: look })
	}

## Brings the filter up to date with the build and how the settings say it should look.
update_filter_for! : { look : Look.Choices } => Try(Overlay.Card, Overlay.Card)
update_filter_for! = |{ look }| {
	name = read_setting!("item_filter").ok_or("")
	path = "${game_files!({})}/${name}"
	match (read_profile!({}), Overlay.read_file!(path)) {
		(Err(failure), _) => Err(Cards.build_failure(failure))
		(_, Err(NotFound)) => Err(Cards.message("I can't find your item filter", "Pick one in the game's options that's on this computer."))
		(Ok(profile), Ok(filter)) =>
			match Filter.update(filter, profile, { look: look }) {
				Err(NoMarkers) => Err(Cards.message("I can't change this filter", "It needs lines that mark where my rules go."))
				Ok(updated) if updated == filter => Ok(Cards.message("Your filter already matches your build and settings", name))
				Ok(updated) =>
					match Overlay.write_file!({ path, text: updated }) {
						Ok({}) => Ok(Cards.message("Your filter now matches your build and settings", "Reload it in the game's options."))
						Err(NotWritten) => Err(Cards.message("I couldn't save your filter", name))
					}
			}
	}
}

use_copy! : Judge.Memory, { puts_on : Bool, look : Look.Choices } => { model : Judge.Memory, card : Try(Overlay.Card, [NoCard]) }
use_copy! = |memory, { puts_on, look }|
	match Overlay.copy_from!(game_title) {
		Err(NotInFront) => { model: memory, card: Err(NoCard) }
		Err(NothingCopied) => { model: memory, card: Ok(Cards.nothing) }
		Ok(text) => follow_build!(memory, |before, profile| Judge.copy(before, text, { profile, puts_on, look }))
	}

## Looks again at what the first read can miss, and at the gear and bag if they're showing.
look_closer! : { width : U32, lines : List(Overlay.ScreenLine) } => Judge.Screen
look_closer! = |read| {
	width = read.width
	panel_side = Panel.side(width)
	lines = clear_up!(read.lines)
	if Gear.is_shown(lines, panel_side) {
		var $slots = []
		for { slot, area, .. } in Gear.visible_slots(panel_side, Tooltip.covered_areas(lines)) {
			$slots = $slots.append({ slot, picture: Overlay.colors_in!(area, Gear.grid) })
		}
		var $edges = []
		for edge in Bag.edge_areas(panel_side) {
			$edges = $edges.concat(Overlay.colors_in!(edge, Bag.edge_grid))
		}
		var $stash = []
		for { compared, .. } in Stash.slots_on(width) {
			$stash = $stash.append(Overlay.colors_in!(compared, Stash.grid))
		}
		{ width, lines, slots: $slots, bag: { squares: Overlay.colors_in!(Bag.area(panel_side), Bag.grid), edges: $edges }, stash: $stash }
	} else {
		{ width, lines, slots: [], bag: Bag.hidden, stash: [] }
	}
}

## Reads the parts of a tooltip with missing text again.
clear_up! : List(Overlay.ScreenLine) => List(Overlay.ScreenLine)
clear_up! = |lines| {
	var $lines = lines
	for area in Tooltip.unclear_areas(lines) {
		$lines = Tooltip.replace_area($lines, area, Overlay.read_area!(area))
	}
	$lines
}

## The game logs a line such as ": Someone (Witch) is now level 8" for each level a character
## reaches. Without one for the character of the build, the saved level stays.
current_level! : Try(Str, [Unnamed]), U64 => U64
current_level! = |played, saved_level|
	match played {
		Ok(character) =>
			match logged!([Level.line_start(character)]).last() {
				Ok(line) => Level.from_line(line, character).ok_or(saved_level)
				Err(_) => saved_level
			}
		Err(Unnamed) => saved_level
	}

## The lines in the game's log with any of these texts in them.
logged! : List(Str) => List(Str)
logged! = |texts|
	match Overlay.program_folder!(game_title) {
		Ok(game_folder) => Overlay.lines_with!({ path: "${game_folder}/logs/Client.txt", texts })
		Err(NotRunning) => []
	}
