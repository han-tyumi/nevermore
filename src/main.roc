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
import Panel
import Stash
import Tooltip
import Verdict
import Visit

Shortcut : [LookAtScreen, JudgeCopy, WearCopy, UpdateFilter, Quit]

app_name = "Nevermore"

game_title = "Path of Exile 2"

main! : List(Str) => Try({}, _)
main! = |arguments|
	match arguments.drop_first(1) {
		[] => wait_for_shortcuts!({})
		["replay", "--save", folder, .. as screenshots] if !(screenshots.is_empty()) => replay!(screenshots, { save_to: Ok(folder) })
		["replay", .. as screenshots] if !(screenshots.is_empty()) and screenshots.first() != Ok("--save") => replay!(screenshots, { save_to: Err(NotSaving) })
		_ => {
			Overlay.log!("Usage: nevermore [replay [--save <folder>] <screenshot>...]")
			Err(Exit(2))
		}
	}

wait_for_shortcuts! : {} => Try({}, [ShortcutUnavailable(Str)])
wait_for_shortcuts! = |{}| {
	Overlay.run!({
		title: app_name,
		shortcuts: [
			# A controller can't use the game's copy shortcut, because any key press in the stash
			# moves from the item to the search box.
			{ keys: "F13", message: LookAtScreen },
			{ keys: "F14", message: LookAtScreen },
			{ keys: "Ctrl+Alt+D", message: JudgeCopy },
			{ keys: "Ctrl+Alt+W", message: WearCopy },
			{ keys: "Ctrl+Alt+F", message: UpdateFilter },
			{ keys: "Ctrl+Alt+Q", message: Quit },
		],
		init!: load_memory!,
		update!,
	})
}

## Prints the card each screenshot gives, as if a shortcut had been pressed on one after another.
## What's remembered carries on from one to the next, but only in here. A picture doesn't say when it
## was in a town, so no sale is recognised. It can also save what it read, so a test can use a real
## screen without the picture.
replay! : List(Str), { save_to : Try(Str, [NotSaving]) } => Try({}, [Exit(I32)])
replay! = |screenshots, { save_to }| {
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
					Ok(profile) => Judge.screen($memory, screen, { profile, town_visit: "" })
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

update! : Judge.Memory, Shortcut => { model : Judge.Memory, card : Try(Overlay.Card, [NoCard]) }
update! = |memory, shortcut|
	match shortcut {
		Quit => {
			Overlay.close!({})
			{ model: memory, card: Err(NoCard) }
		}
		LookAtScreen =>
			match Overlay.read_screen!(game_title) {
				Err(NotInFront) => { model: memory, card: Err(NoCard) }
				Err(Unreadable) => { model: memory, card: Ok(Cards.nothing) }
				Ok(read) => {
					screen = look_closer!(read)
					town_visit = logged!([Visit.line_part]).last().ok_or("") |> Visit.in_town
					follow_build!(memory, |before, profile| Judge.screen(before, screen, { profile, town_visit: town_visit.ok_or("") }))
				}
			}
		JudgeCopy => use_copy!(memory, { puts_on: False })
		WearCopy => use_copy!(memory, { puts_on: True })
		UpdateFilter => { model: memory, card: Ok(update_filter!({})) }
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

## Brings the item filter picked in the game up to date with the build.
update_filter! : {} => Overlay.Card
update_filter! = |{}| {
	name = read_setting!("item_filter").ok_or("")
	path = "${game_files!({})}/${name}"
	match (read_profile!({}), Overlay.read_file!(path)) {
		(Err(failure), _) => Cards.build_failure(failure)
		(_, Err(NotFound)) => Cards.message("I can't find your item filter", "Pick one in the game's options that's on this computer.")
		(Ok(profile), Ok(filter)) =>
			match Filter.update(filter, profile) {
				Err(NoMarkers) => Cards.message("I can't change this filter", "It needs lines that mark where my rules go.")
				Ok(updated) if updated == filter => Cards.message("Your filter already matches your build", name)
				Ok(updated) =>
					match Overlay.write_file!({ path, text: updated }) {
						Ok({}) => Cards.message("Your filter now matches your build", "Reload it in the game's options.")
						Err(NotWritten) => Cards.message("I couldn't save your filter", name)
					}
			}
	}
}

use_copy! : Judge.Memory, { puts_on : Bool } => { model : Judge.Memory, card : Try(Overlay.Card, [NoCard]) }
use_copy! = |memory, { puts_on }|
	match Overlay.copy_from!(game_title) {
		Err(NotInFront) => { model: memory, card: Err(NoCard) }
		Err(NothingCopied) => { model: memory, card: Ok(Cards.nothing) }
		Ok(text) => follow_build!(memory, |before, profile| Judge.copy(before, text, { profile, puts_on: puts_on }))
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
