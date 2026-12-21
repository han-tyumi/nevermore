import pf.Overlay

import Age
import Build
import Cards
import Digits
import Fixture
import Judge
import Level
import Look
import Memory
import Options
import Ready
import Settings
import Sight
import Trip
import Verdict

## Keeps what a press read, knew and showed, to find out later whether its card was right, and why.
Recording :: [].{

	## What was remembered before the press is written like what's saved between runs, and the
	## settings, builds and the game's options are as they were in their files. Anything that
	## follows from all this is left out: the item, its score and verdict, the build's profile, and
	## what's remembered next. The picture is in a file beside this one.
	Press : PressWith(Overlay.Card)

	## A press with some shape of card.
	PressWith(shown_card) : {
		subject : Judge.Subject,
		reading : Judge.Reading,
		state : Str,
		level : Level.Known,
		area : Try(Ready.Area, [Unsure]),
		area_level : Try(U64, [Unsure]),
		today : Try(Str, [Untold]),
		trip : Trip.Known,
		options : List(Str),
		builds : List(Build.File),
		settings : Str,
		card : shown_card,
		milliseconds : { reading : U64, judging : U64 },
	}

	## The text of a recording's .json file.
	to_text : Press -> Str
	to_text = |press| Json.to_str(press)

	## Reads a recording's .json file. What was remembered says which version saved it, and that
	## goes for all of it, so one of another version isn't judged by an empty memory.
	from_text : Str -> Try(Press, [NotARecording])
	from_text = |text| {
		parsed : Try(PressWith(SavedCard), [InvalidJson(Str)])
		parsed = Json.parse(text)
		press = parsed ? |_| NotARecording
		_ = Memory.read_saved(press.state) ? |_| NotARecording
		{ subject, reading, state, level, area, area_level, today, .. } = press
		{ trip, options, builds, settings, card, milliseconds, .. } = press
		Ok({
			subject,
			reading,
			state,
			level,
			area,
			area_level,
			today,
			trip,
			options,
			builds,
			settings,
			card: with_styles(card),
			milliseconds,
		})
	}

	## The card the press gives now, going by what was known then. What it read can be read again
	## from the picture.
	judge_again : Press, Judge.Reading -> Overlay.Card
	judge_again = |press, reading| {
		{ subject, state, level, area, area_level, today, .. } = press
		{ trip, options, builds, settings, .. } = press
		look = Settings.read(settings).map_ok(|chosen| chosen.look) ?? Look.defaults
		build = Build.profile_of(builds).map_ok(|picked| picked.profile)
		known = {
			..Memory.from_saved(state),
			level,
			area,
			area_level,
			today,
			options: Options.from_lines(options),
		}
		judged = Judge.press(known, reading, { subject, build, trip, look })
		judged.card
	}

	## Says how the card that was shown differs from this one, or nothing if it doesn't.
	compare : Press, Overlay.Card -> List(Str)
	compare = |{ card: shown, .. }, card| {
		texts = shown.lines.map(|line| line.text)
		if card == shown {
			[]
		} else if card.lines.map(|line| line.text) == texts {
			["The card that was shown had the same text, but other outlines or colours."]
		} else {
			["The card that was shown was different:"].concat(texts.map(|text| "  ${text}"))
		}
	}

	## The name for both files of a press at a time such as "2026-12-15 21:06:10.042".
	name_at : Str -> Str
	name_at = |time| time.replace_first(" ", "_").replace_each(":", "-").replace_first(".", "-")

	## The name a press's files get once the player marks it.
	marked_name : Str -> Str
	marked_name = |name| if (name.starts_with(mark)) name else "${mark}${name}"

	## The file with a picture of how the card looked over the game, which only a marked press has.
	card_picture : Str -> Str
	card_picture = |name| "${name}${card_picture_end}"

	## The file with what was seen of the shortcuts' keys around the mark, which only a marked press
	## has.
	key_history : Str -> Str
	key_history = |name| "${name}${key_history_end}"

	## The files to delete to stay within a limit, starting with the oldest. Marked ones only go
	## once there's nothing else left, and any file that isn't a recording is left alone.
	to_delete : List({ name : Str, bytes : U64 }), { limit : U64 } -> List(Str)
	to_delete = |files, { limit }| {
		recorded = files.keep_oks(
			|{ name, bytes }| time_in(name).map_ok(
				|{ time, is_marked }| { name, bytes, time, is_marked },
			),
		)
			.sort_by(|file| file.time)
		var $bytes_left = recorded.map(|file| file.bytes).sum()
		var $deleted = []
		var $last_time = 0
		for { name, bytes, time, .. } in recorded.drop_if(|file| file.is_marked).concat(
			recorded.keep_if(|file| file.is_marked),
		) {
			# All files of a press go together.
			if $bytes_left > limit or time == $last_time {
				$bytes_left = $bytes_left - bytes
				$deleted = $deleted.append(name)
				$last_time = time
			}
		}
		$deleted
	}
}

## A card as it's saved. A recording can be without the styles, and then every outline was plain.
SavedCard : {
	lines : List(Overlay.Line),
	row : List(
		{
			text : Str,
			color : U32,
			size : U32,
			bold : Bool,
			style : Try(Overlay.Style, [Missing]),
		},
	),
	outlines : List(
		{ area : Overlay.ScreenArea, color : U32, style : Try(Overlay.Style, [Missing]) },
	),
	background : U32,
	border : U32,
	seconds : U32,
}

with_styles : SavedCard -> Overlay.Card
with_styles = |{ lines, row, outlines, background, border, seconds }| {
	lines,
	row: row.map(
		|{ text, color, size, bold, style }| { text, color, size, bold, style: style ?? Plain },
	),
	outlines: outlines.map(|{ area, color, style }| { area, color, style: style ?? Plain }),
	background,
	border,
	seconds,
}

## Reads the name of a recording's file, with its time as one number to sort by.
time_in : Str -> Try({ time : U64, is_marked : Bool }, [NotARecording])
time_in = |file| {
	name = file.drop_suffix(".json")
		.drop_suffix(card_picture_end)
		.drop_suffix(".png")
		.drop_suffix(key_history_end)
	bytes = name.drop_prefix(mark).to_utf8()
	pattern = "0000-00-00_00-00-00-000".to_utf8()
	fits = bytes.map2(
		pattern,
		|byte, expected| if (expected == '0') Digits.is_digit(byte) else byte == expected,
	)
	if name == file or bytes.len() != pattern.len() or fits.contains(False) {
		return Err(NotARecording)
	}
	time = U64.from_str(bytes.keep_if(Digits.is_digit) |> Str.from_utf8_lossy) ? |_| NotARecording
	Ok({ time, is_marked: name.starts_with(mark) })
}

card_picture_end : Str
card_picture_end = "_card.png"

key_history_end : Str
key_history_end = "_keys.txt"

## Puts marked recordings together in the folder.
mark : Str
mark = "marked_"

expect Recording.name_at("2026-12-15 21:06:10.042") == "2026-12-15_21-06-10-042"
expect Recording.marked_name("2026-12-15_21-06-10-042") == "marked_2026-12-15_21-06-10-042"
expect Recording.marked_name("marked_2026-12-15_21-06-10-042") == "marked_2026-12-15_21-06-10-042"
expect time_in("${Recording.marked_name(Recording.name_at("2026-12-15 21:06:10.042"))}.png") == Ok({
	time: 20261215210610042,
	is_marked: True,
})

last_press : List({ name : Str, bytes : U64 })
last_press = [
	{ name: "2026-12-16_09-00-00-000.json", bytes: 1 },
	{ name: "2026-12-16_09-00-00-000.png", bytes: 50 },
]

copied_press : List({ name : Str, bytes : U64 })
copied_press = [{ name: "2026-12-15_21-07-00-000.json", bytes: 1 }]

first_press : List({ name : Str, bytes : U64 })
first_press = [
	{ name: "2026-12-15_21-06-10-042.json", bytes: 1 },
	{ name: "2026-12-15_21-06-10-042.png", bytes: 50 },
]

# Nothing goes until the limit is passed. Then the oldest do, with their picture, however the
# folder lists them.
expect {
	files = last_press.concat(copied_press).concat(first_press)
	Recording.to_delete(files, { limit: 103 }) == []
}

names : List({ name : Str, bytes : U64 }) -> List(Str)
names = |files| files.map(|file| file.name)

expect {
	files = last_press.concat(copied_press).concat(first_press)
	Recording.to_delete(files, { limit: 102 }) == names(first_press)
}
expect {
	files = last_press.concat(copied_press).concat(first_press)
	Recording.to_delete(files, { limit: 51 }) == names(first_press.concat(copied_press))
}

marked_press : List({ name : Str, bytes : U64 })
marked_press = [
	{ name: "marked_2026-12-14_09-00-00-000.json", bytes: 1 },
	{ name: "marked_2026-12-14_09-00-00-000.png", bytes: 50 },
	{ name: Recording.card_picture("marked_2026-12-14_09-00-00-000"), bytes: 49 },
	{ name: Recording.key_history("marked_2026-12-14_09-00-00-000"), bytes: 1 },
]

# A marked one is older, but it's the last to go.
expect {
	files = marked_press.concat(first_press).concat(last_press)
	Recording.to_delete(files, { limit: 152 }) == names(first_press)
}
expect {
	files = marked_press.concat(first_press).concat(last_press)
	Recording.to_delete(files, { limit: 101 }) == names(first_press.concat(last_press))
}
expect {
	files = marked_press.concat(first_press).concat(last_press)
	Recording.to_delete(files, { limit: 0 }) == names(
		first_press.concat(last_press).concat(marked_press),
	)
}

# Files that someone else put there are neither deleted nor counted.
expect {
	others = [
		"settings.json",
		"2026-12-15_21-06-10-042 - Copy.png",
		"2026-12-15_21-06-10-042.jpg",
		"2026-12-15_21-06-10-042",
		"2026-12-15 21-06-10-042.png",
		"2026-1x-15_21-06-10-042.png",
		"my_2026-12-15_21-06-10-042.json",
		"2694490_20261215210610_1.png",
		"marked_.png",
		"marked_2026-12-15_21-06-10-042_card.jpg",
		"_card.png",
		".json",
	]
	Recording.to_delete(
		others.map(|name| { name, bytes: 1000 }).concat(last_press),
		{ limit: 51 },
	) == []
}
expect {
	others = [
		"settings.json",
		"2026-12-15_21-06-10-042 - Copy.png",
		"2026-12-15_21-06-10-042.jpg",
		"2026-12-15_21-06-10-042",
		"2026-12-15 21-06-10-042.png",
		"2026-1x-15_21-06-10-042.png",
		"my_2026-12-15_21-06-10-042.json",
		"2694490_20261215210610_1.png",
		"marked_.png",
		"marked_2026-12-15_21-06-10-042_card.jpg",
		"_card.png",
		".json",
	]
	Recording.to_delete(others.map(|name| { name, bytes: 1000 }), { limit: 0 }) == []
}

recorded : Recording.Press
recorded = recorded_with({
	worn_belt: worse_belt,
	build: Ok(test_build),
	settings: "{ \"filter\": { \"try_color\": \"#FF8800\" } }",
})

## A look at a belt, while remembering another one.
recorded_with : { worn_belt : Str, build : Try(Str, [NotFound]), settings : Str } -> Recording.Press
recorded_with = |{ worn_belt, build, settings }| {
	unshown = {
		subject: InFocus,
		reading: belt_screen,
		state: { ..new_memory, worn: [Fixture.item(worn_belt)] }.to_saved(),
		level: Ok(8),
		area: Err(Unsure),
		area_level: Ok(4),
		today: Ok("2026-12-15"),
		trip: Ok("2026/12/15 21:06:10 30892781 2caa05ff [DEBUG"),
		options: [],
		builds: [
			{ path: "gone.build", character: Err(Unnamed), text: Err(NotFound) },
			{ path: "one.build", character: Ok("Ann"), text: build },
		],
		settings,
		card: Cards.marked,
		milliseconds: { reading: 700, judging: 30 },
	}
	{ ..unshown, card: Recording.judge_again(unshown, unshown.reading) }
}

belt_screen : Judge.Reading
belt_screen = Showed(Fixture.read(Fixture.linen_belt))

new_memory : Memory
new_memory = Memory.fresh

worse_belt : Str
worse_belt =
	\\Item Class: Belts
	\\Rarity: Normal
	\\Linen Belt
	\\--------
	\\20% increased Mana Recovery from Flasks

test_build : Str
test_build =
	\\{ "nevermore": {
	\\  "slots": [{ "class": "Belts", "needs_energy_shield": false }],
	\\  "granted_skills": [],
	\\  "energy_shield_weight": 0,
	\\  "weights": [{ "stat": "#% increased Mana Recovery from Flasks", "weight": 0.1 }]
	\\} }

# It's judged by the state, build and settings it was saved with.
expect recorded.card.lines.first().map_ok(|line| (line.text, line.color)) == Ok(("Wear", 0xff8800))

better_belt : Str
better_belt =
	\\Item Class: Belts
	\\Rarity: Magic
	\\Thing
	\\--------
	\\40% increased Mana Recovery from Flasks

expect recorded_with({ worn_belt: better_belt, build: Ok(test_build), settings: "{}" })
	.card.lines.first()
	.map_ok(|line| line.text) == Ok("Sell")
expect recorded_with({ worn_belt: better_belt, build: Err(NotFound), settings: "{}" })
	.card == Cards.build_failure(
	Unusable({ file: "gone.build", problem: NoFile }),
)

read_back : Recording.Press -> Try(Recording.Press, [NotARecording])
read_back = |press| Recording.from_text(Recording.to_text(press))

# Everything is there after saving it, and gives the same card.
expect read_back(recorded) == Ok(recorded)
expect read_back(recorded).map_ok(
	|press| Recording.compare(press, Recording.judge_again(press, press.reading)),
) == Ok([])
expect {
	copied = {
		..recorded,
		reading: Copied({ text: "\"Quoted\"\r\nSmørrebrød", puts_on: True }),
		builds: [],
	}
	read_back(copied) == Ok(copied)
}
expect {
	nothing_copied = { ..recorded, reading: NothingCopied({ puts_on: True }) }
	read_back(nothing_copied) == Ok(nothing_copied)
}

# What the character lacked is in what was read, so the card is the same without the picture.
expect {
	lines = |screen| screen.lines.map(
		|line| if (line.text == "HAS 1 CHARM SLOT") {
			..line,
			text: "REQUIRES: 9 (UNMET) STRENGTH",
		} else line,
	)
	reading = match belt_screen {
		Showed(screen) => Showed({ ..screen, lines: lines(screen) })
		Copied(_) | NothingCopied(_) => belt_screen
	}
	press = { ..recorded, reading }
	judged = read_back(press).map_ok(|known| Recording.judge_again(known, known.reading))
	advice = "It's better, but needs 9 Strength."
		.concat(" Picking Strength on one more Attribute passive is enough.")
	judged.map_ok(|card| card.lines.map(|line| line.text).get(2)) == Ok(Ok(advice))
}

# It keeps which of the two was asked for.
expect {
	about_status = { ..recorded, subject: Status }
	read_back(about_status) == Ok(about_status)
}
expect {
	about_status = { ..recorded, subject: Status }
	Recording.judge_again(about_status, about_status.reading) != recorded.card
}

# The area's level is kept.
expect {
	behind = {
		..recorded,
		subject: Status,
		reading: Showed(Sight.unreadable),
		area: Ok({ level: 14, is_there: True, deaths: 0 }),
	}
	read_back(behind) == Ok(behind)
}
expect {
	behind = {
		..recorded,
		subject: Status,
		reading: Showed(Sight.unreadable),
		area: Ok({ level: 14, is_there: True, deaths: 0 }),
	}
	says_so = |press|
		Recording.judge_again(press, press.reading).lines.any(
			|line| line.text.starts_with("You're level 8 and this area is level 14."),
		)
	says_so(behind)
}

# The deaths read from the log are kept, so the card is the same.
expect {
	died = {
		..recorded,
		subject: Status,
		reading: Showed(Sight.unreadable),
		area: Ok({ level: 8, is_there: True, deaths: 2 }),
	}
	read_back(died) == Ok(died)
}
expect {
	died = {
		..recorded,
		subject: Status,
		reading: Showed(Sight.unreadable),
		area: Ok({ level: 8, is_there: True, deaths: 2 }),
	}
	says_so = |press|
		Recording.judge_again(press, press.reading).lines.any(
			|line| line.text.starts_with("You've died 2 times in this area."),
		)
	says_so(died)
}

# The area's level and the day are kept, which tell whether what's remembered is old.
expect {
	worn = { ..new_memory, gear_seen_at: Ok(at_level_seven), worn: [Fixture.item(worse_belt)] }
	orbs = { ..Verdict.no_orbs, transmutation: 2 }
	press = {
		..recorded,
		subject: Status,
		reading: Showed({ ..Sight.unreadable, width: Ok(5120) }),
		state: { ..worn, orbs }.to_saved(),
		level: Err(UnknownLevel),
	}
	says_so = |known|
		Recording.judge_again(known, known.reading).lines.any(
			|line| line.text.starts_with("I last saw your gear before today."),
		)
	[says_so(press), says_so({ ..press, today: Ok("2026-12-16") })] == [False, True]
}
expect {
	resistances = Read({ known: [{ damage: Fire, percent: 6 }], at: at_level_seven })
	press = {
		..recorded,
		subject: Status,
		reading: Showed(Sight.unreadable),
		state: { ..new_memory, resistances }.to_saved(),
		area: Ok({ level: 8, is_there: True, deaths: 2 }),
	}
	says_so = |known|
		Recording.judge_again(known, known.reading).lines.any(
			|line| line.text.contains("The game has lowered your resistances"),
		)
	[says_so(press), says_so({ ..press, area_level: Ok(16) })] == [False, True]
}

at_level_seven : Age.Moment
at_level_seven = { level: Ok(7), area_level: Ok(4), day: Ok("2026-12-15") }

# The game's options are kept.
expect {
	with_options = { ..recorded, options: ["always_show_sockets=false"] }
	read_back(with_options) == Ok(with_options)
}

# A card is judged again with the game's options it had.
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
	stats = [
		"#% increased Mana Regeneration Rate",
		"#% increased Mana Recovery from Flasks",
		"Gain #% of Damage as Extra Fire Damage",
	]
	weights = stats.map(|stat| "{ \"stat\": \"${stat}\", \"weight\": 1 }")
	build =
		\\{ "nevermore": {
		\\  "slots": [{ "class": "Wands", "needs_energy_shield": false }],
		\\  "granted_skills": [],
		\\  "energy_shield_weight": 0,
		\\  "weights": [${Str.join_with(weights, ", ")}]
		\\} }
	memory = {
		..new_memory,
		worn: [Fixture.item(wand)],
		in_stash: { ..new_memory.in_stash, runes: ["Lesser Desert Rune"] },
	}
	press = {
		..recorded,
		subject: Status,
		reading: Showed(Sight.unreadable),
		state: memory.to_saved(),
		builds: [{ path: "one.build", character: Ok("Ann"), text: Ok(build) }],
	}
	suggests = |options|
		Recording.judge_again({ ..press, options }, press.reading)
			.lines.any(|line| line.text.contains("Always Show Sockets"))
	[suggests(["always_show_sockets=false"]), suggests([])] == [True, False]
}

# Resistances read on the character screen are in what was read, and the one from before is in the
# state, so the card is the same.
expect {
	press = {
		..recorded,
		reading: Showed(Fixture.read(Fixture.character)),
		state: {
			..new_memory,
			resistances: Read({
				known: [{ damage: Cold, percent: 18 }],
				at: { level: Ok(7), area_level: Ok(4), day: Ok("2026-12-15") },
			}),
		}.to_saved(),
	}
	last_line = |known|
		Recording.judge_again(known, known.reading).lines.last().map_ok(|line| line.text)
	read_back(press).map_ok(last_line) == Ok(
		Ok(
			"Resistances: fire 6%, cold 18% last seen at level 7, lightning 0%, chaos 0%."
				.concat(" Lowest: lightning."),
		),
	)
}

# One from before outlines had styles can still be judged, and all of its outlines were plain.
expect {
	with_mark = |style| {
		..recorded.card,
		row: [{ text: "1 to point at", color: 0xffffff, size: 14, bold: True, style }],
		outlines: [
			{ area: { left: 1, top: 2, right: 3, bottom: 4 }, color: 0xffffff, style },
		],
	}
	text = Recording.to_text({ ..recorded, card: with_mark(Dashed) })
	without_styles = text.replace_each(",\"style\":\"Dashed\"", "")
	!without_styles.contains("style\":") and Recording.from_text(without_styles) == Ok({
		..recorded,
		card: with_mark(Plain),
	})
}
expect {
	dashed = {
		..recorded.card,
		row: [{ text: "1 to point at", color: 0xffffff, size: 14, bold: True, style: Dashed }],
		outlines: [
			{ area: { left: 1, top: 2, right: 3, bottom: 4 }, color: 0xffffff, style: Dashed },
		],
	}
	read_back({ ..recorded, card: dashed }).map_ok(|press| press.card) == Ok(dashed)
}

# The file ends early, or is another one.
expect Recording.from_text(Recording.to_text(recorded).drop_suffix("}")) == Err(NotARecording)
expect Recording.from_text(Fixture.linen_belt) == Err(NotARecording)
expect Recording.from_text("") == Err(NotARecording)

# What was remembered then was saved by another version, so judging by it would go by nothing.
expect {
	state = recorded.state.replace_first("\"version\":4", "\"version\":3")
	state != recorded.state and read_back({ ..recorded, state }) == Err(NotARecording)
}

expect Recording.compare(recorded, Cards.marked).first() == Ok(
	"The card that was shown was different:",
)
expect Recording.compare(recorded, Cards.marked).get(1) == Ok("  Wear")
expect Recording.compare(recorded, { ..recorded.card, outlines: [] }) == [
	"The card that was shown had the same text, but other outlines or colours.",
]
