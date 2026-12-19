import pf.Overlay

import Anything
import Lenient
import Look

## What someone chose in settings.json, which is theirs to write. Nevermore only writes it when they
## ask to open it and there's none yet, and then with every default in it.
Settings :: [].{

	## What a shortcut does.
	Action : [
		LookAtScreen,
		ShowStatus,
		Hide,
		JudgeCopy,
		WearCopy,
		MarkCard,
		CopySearch,
		PasteSearch,
		UpdateFilter,
		Quit,
	]

	## The text is the whole file, to keep with what was judged by it.
	## The card opacity is how solid the background of a card is, in percent. The recording space is
	## the most bytes recordings may take.
	Chosen : {
		shortcuts : List({ keys : Overlay.Keys, message : Action }),
		look : Look.Choices,
		card_opacity : U64,
		records_presses : Bool,
		recording_space : U64,
		text : Str,
	}

	## Places are worded the way they're written in the file, such as "shortcuts: look entry 2".
	Problem : [
		NotJson,
		Missing(Lenient.Gap),
		WrongType(Lenient.Mismatch),
		UnknownField(Str),
		UnknownKeys({ place : Str, keys : Str }),
		NeededElsewhere({ place : Str, keys : Str }),
		SpoilsPaste({ place : Str, keys : Str }),
		KeysUsedTwice({ keys : Str, first : Str, second : Str }),
		NotAColor({ place : Str, text : Str }),
		NotAGameColor({ place : Str, text : Str }),
		OutOfRange({ place : Str, found : U64, least : U64, most : U64 }),
	]

	## Anything left out keeps its default. Each section is read by itself, so adding one means
	## adding it here, to Chosen and to section_names.
	read : Str -> Try(Chosen, Problem)
	read = |text| {
		json : Try(Anything, [InvalidJson(Str)])
		json = Json.parse(text)
		_ = json ? |_| NotJson

		sections : Try(Dict(Str, Anything), [InvalidJson(Str)])
		sections = Json.parse(text)
		names = sections ? |_| WrongType({ place: "everything", should_be: "inside { and }" })
		Lenient.check_field_names(names.keys(), { needed: [], optional: section_names })?

		Ok({
			shortcuts: read_shortcuts(text)?,
			look: read_look(text)?,
			card_opacity: read_card_opacity(text)?,
			records_presses: read_record_presses(text)?,
			recording_space: read_recording_space(text)?,
			text,
		})
	}

	## What settings.json holds when there's no file, so every default applies.
	without_file : Str
	without_file = "{}"

	## A file with every default in it, which shows what can be changed.
	with_defaults : Str
	with_defaults = {
		section = |name, fields| {
			lines = fields.map(|field| "    \"${field.name}\": ${field.value}")
			"  \"${name}\": {\n${Str.join_with(lines, ",\n")}\n  }"
		}
		shortcuts = actions.map(
			|{ name, default_keys, .. }| {
				name,
				value: "[${default_keys.map(quoted) |> Str.join_with(", ")}]",
			},
		)
		cards = [{ name: "opacity", value: default_card_opacity.to_str() }]
		sections = [
			section("shortcuts", shortcuts),
			section("filter", default_look),
			section("cards", cards),
			"  \"record_presses\": false",
			"  \"recording_space_gb\": ${default_recording_space_gb.to_str()}",
		]
		"{\n${Str.join_with(sections, ",\n")}\n}\n"
	}
}

section_names : List(Str)
section_names = ["shortcuts", "filter", "cards", "record_presses", "recording_space_gb"]

## The sections of settings.json, each with fields of one kind.
Sections(field) : Try(Dict(Str, Lenient(Dict(Str, Lenient(field)))), [InvalidJson(Str)])

read_shortcuts : Str -> Try(
	List({ keys : Overlay.Keys, message : Settings.Action }),
	Settings.Problem,
)
read_shortcuts = |text| {
	sections : Sections(List(Lenient(Str)))
	sections = Json.parse(text)
	given = match (sections ?? Dict.empty()).get("shortcuts") {
		Ok(section) => Lenient.usable(section, { place: "shortcuts", should_be: "an object" })?
		Err(_) => Dict.empty()
	}
	Lenient.check_field_names(
		given.keys(),
		{ needed: [], optional: actions.map(|action| action.name) },
	)?

	var $named = []
	for { name, message, default_keys } in actions {
		raw = given.get(name) ?? Fine(default_keys.map(|keys| Fine(keys)))
		read_entry = if (message == PasteSearch) read_paste_keys else read_keys
		for keys in Lenient.read_list(
			raw,
			{ list: "shortcuts: ${name}", each_is: "text", read_entry },
		)? {
			match $named.find_first(|other| Overlay.is_same_keys(other.keys, keys)) {
				Ok(first) => {
					return Err(KeysUsedTwice({ keys: keys.name, first: first.name, second: name }))
				}
				Err(NotFound) => {
					$named = $named.append({ keys, message, name })
				}
			}
		}
	}
	Ok($named.map(|{ keys, message, .. }| { keys, message }))
}

read_paste_keys : Str, Str -> Try(Overlay.Keys, Settings.Problem)
read_paste_keys = |text, place| {
	keys = read_keys(text, place)?
	if (Overlay.can_hold_while_pasting(keys)) Ok(keys) else Err(SpoilsPaste({ place, keys: text }))
}

read_keys : Str, Str -> Try(Overlay.Keys, Settings.Problem)
read_keys = |keys, place|
	Overlay.parse_keys(keys).map_err(
		|problem|
			match problem {
				UnknownKeys => UnknownKeys({ place, keys })
				NeededElsewhere => NeededElsewhere({ place, keys })
			},
	)

## The filter section has text, numbers and true or false in it, so it's read once for each kind, to
## tell which value is the wrong kind.
read_look : Str -> Try(Look.Choices, Settings.Problem)
read_look = |text| {
	anything : Sections(Anything)
	anything = Json.parse(text)
	texts : Sections(Str)
	texts = Json.parse(text)
	numbers : Sections(U64)
	numbers = Json.parse(text)
	flags : Sections(Bool)
	flags = Json.parse(text)

	Lenient.check_field_names(
		filter_section(anything)?.keys(),
		{ needed: [], optional: default_look.map(|field| field.name) },
	)?
	named = filter_section(texts)?
	whole = filter_section(numbers)?
	true_or_false = filter_section(flags)?
	defaults = Look.defaults
	color = |name, default|
		read_field(named, { name, should_be: "text", default, check: read_color })
	between = |name, default, limit|
		read_field(
			whole,
			{ name, should_be: "a whole number", default, check: read_between(limit) },
		)
	on_or_off = |name, default|
		read_field(
			true_or_false,
			{ name, should_be: "true or false", default, check: |flag, _| Ok(flag) },
		)
	sound = between("sound", defaults.sound ?? no_sound, Look.sound_limit)?
	Ok({
		try_color: color("try_color", defaults.try_color)?,
		salvage_color: color("salvage_color", defaults.salvage_color)?,
		white_jewellery_color: color("white_jewellery_color", defaults.white_jewellery_color)?,
		background_color: color("background_color", defaults.background_color)?,
		marker_color: read_field(
			named,
			{
				name: "marker_color",
				should_be: "text",
				default: defaults.marker_color,
				check: read_game_color,
			},
		)?,
		shows_beams: on_or_off("beams", defaults.shows_beams)?,
		shows_map_icons: on_or_off("map_icons", defaults.shows_map_icons)?,
		sound: if (sound == no_sound) Err(Silent) else Ok(sound),
		volume: between("volume", defaults.volume, Look.volume_limit)?,
		high_tier_size: between("high_tier_size", defaults.high_tier_size, Look.size_limit)?,
		yellow_size: between("yellow_size", defaults.yellow_size, Look.size_limit)?,
		blue_size: between("blue_size", defaults.blue_size, Look.size_limit)?,
		last_area_level: between(
			"last_area_level",
			defaults.last_area_level,
			Look.area_level_limit,
		)?,
		shows_color_key: on_or_off("color_key", defaults.shows_color_key)?,
	})
}

## The fields of the filter section, which are none when it's left out.
filter_section : Sections(field) -> Try(Dict(Str, Lenient(field)), Settings.Problem)
filter_section = |sections| section_fields(sections, "filter")

## Takes a field's value after checking it, or the default when it's left out.
read_field :
	Dict(Str, Lenient(value)),
	{
		name : Str,
		should_be : Str,
		default : checked,
		check : value, Str -> Try(checked, Settings.Problem),
	} -> Try(
		checked,
		Settings.Problem,
	)
read_field = |fields, { name, should_be, default, check }|
	match fields.get(name) {
		Ok(raw) => {
			place = "filter: ${name}"
			check(Lenient.usable(raw, { place, should_be })?, place)
		}
		Err(_) => Ok(default)
	}

read_color : Str, Str -> Try(U32, Settings.Problem)
read_color = |text, place| Look.color_from(text).map_err(|_| NotAColor({ place, text }))

read_game_color : Str, Str -> Try(Str, Settings.Problem)
read_game_color = |text, place| Look.named_color(text).map_err(|_| NotAGameColor({ place, text }))

read_card_opacity : Str -> Try(U64, Settings.Problem)
read_card_opacity = |text| {
	anything : Sections(Anything)
	anything = Json.parse(text)
	numbers : Sections(U64)
	numbers = Json.parse(text)
	Lenient.check_field_names(
		section_fields(anything, "cards")?.keys(),
		{ needed: [], optional: ["opacity"] },
	)?
	place = "cards: opacity"
	match section_fields(numbers, "cards")?.get("opacity") {
		Ok(raw) => {
			percent = Lenient.usable(raw, { place, should_be: "a whole number" })?
			if (percent <= 100) Ok(percent) else Err(
				OutOfRange({ place, found: percent, least: 0, most: 100 }),
			)
		}
		Err(_) => Ok(default_card_opacity)
	}
}

## The fields of a section, which are none when it's left out.
section_fields : Sections(field), Str -> Try(Dict(Str, Lenient(field)), Settings.Problem)
section_fields = |sections, name|
	match (sections ?? Dict.empty()).get(name) {
		Ok(section) => Ok(Lenient.usable(section, { place: name, should_be: "an object" })?)
		Err(_) => Ok(Dict.empty())
	}

read_record_presses : Str -> Try(Bool, Settings.Problem)
read_record_presses = |text| {
	flags : Try(Dict(Str, Lenient(Bool)), [InvalidJson(Str)])
	flags = Json.parse(text)
	match (flags ?? Dict.empty()).get("record_presses") {
		Ok(flag) => Ok(
			Lenient.usable(flag, { place: "record_presses", should_be: "true or false" })?,
		)
		Err(_) => Ok(False)
	}
}

read_recording_space : Str -> Try(U64, Settings.Problem)
read_recording_space = |text| {
	numbers : Try(Dict(Str, Lenient(U64)), [InvalidJson(Str)])
	numbers = Json.parse(text)
	place = "recording_space_gb"
	gigabytes = match (numbers ?? Dict.empty()).get(place) {
		Ok(raw) => read_between(recording_space_limit)(
			Lenient.usable(raw, { place, should_be: "a whole number" })?,
			place,
		)?
		Err(_) => default_recording_space_gb
	}
	Ok(gigabytes * bytes_in_gigabyte)
}

read_between : Look.Limit -> (U64, Str -> Try(U64, Settings.Problem))
read_between = |{ least, most }|
	|found, place| if (found >= least and found <= most) Ok(found) else Err(
		OutOfRange({ place, found, least, most }),
	)

recording_space_limit : Look.Limit
recording_space_limit = { least: 1, most: 1000 }

## Gigabytes are counted the way Windows shows the folder's size.
bytes_in_gigabyte : U64
bytes_in_gigabyte = 1024 * 1024 * 1024

## F9 is on any keyboard, and the game doesn't use it.
actions : List({ name : Str, message : Settings.Action, default_keys : List(Str) })
actions = [
	{ name: "look", message: LookAtScreen, default_keys: ["F9"] },
	{ name: "status", message: ShowStatus, default_keys: [] },
	{ name: "hide", message: Hide, default_keys: [] },
	{ name: "judge_copy", message: JudgeCopy, default_keys: [] },
	{ name: "wear_copy", message: WearCopy, default_keys: [] },
	{ name: "mark_card", message: MarkCard, default_keys: [] },
	{ name: "copy_search", message: CopySearch, default_keys: [] },
	{ name: "paste_search", message: PasteSearch, default_keys: [] },
	{ name: "update_filter", message: UpdateFilter, default_keys: [] },
	{ name: "quit", message: Quit, default_keys: [] },
]

## Enough of the game shows through for the card to stay clear over a bright one.
default_card_opacity : U64
default_card_opacity = 75

## The fields of the filter section, with their defaults the way they're written in the file.
default_look : List({ name : Str, value : Str })
default_look = {
	look = Look.defaults
	color = |chosen| quoted(Look.color_text(chosen))
	on_or_off = |flag| if (flag) "true" else "false"
	[
		{ name: "try_color", value: color(look.try_color) },
		{ name: "salvage_color", value: color(look.salvage_color) },
		{ name: "white_jewellery_color", value: color(look.white_jewellery_color) },
		{ name: "background_color", value: color(look.background_color) },
		{ name: "marker_color", value: quoted(look.marker_color) },
		{ name: "beams", value: on_or_off(look.shows_beams) },
		{ name: "map_icons", value: on_or_off(look.shows_map_icons) },
		{ name: "sound", value: (look.sound ?? no_sound).to_str() },
		{ name: "volume", value: look.volume.to_str() },
		{ name: "high_tier_size", value: look.high_tier_size.to_str() },
		{ name: "yellow_size", value: look.yellow_size.to_str() },
		{ name: "blue_size", value: look.blue_size.to_str() },
		{ name: "last_area_level", value: look.last_area_level.to_str() },
		{ name: "color_key", value: on_or_off(look.shows_color_key) },
	]
}

quoted : Str -> Str
quoted = |text| "\"${text}\""

## What the file says for no sound at all.
no_sound : U64
no_sound = 0

## About 450 presses, with a picture of 2560x1600 each, which is a few evenings of play.
default_recording_space_gb : U64
default_recording_space_gb = 2

shortcuts_in : Str -> Try(List({ keys : Str, message : Settings.Action }), Settings.Problem)
shortcuts_in = |text|
	Settings.read(text).map_ok(
		|chosen| chosen.shortcuts.map(|{ keys, message }| { keys: keys.name, message }),
	)

# Without a file, or without a word on looking in it, only looking is on.
expect shortcuts_in(Settings.without_file) == Ok([{ keys: "F9", message: LookAtScreen }])
expect shortcuts_in("{ \"shortcuts\": { \"quit\": [\"Ctrl+Alt+Q\"] } }") == Ok([
	{ keys: "F9", message: LookAtScreen },
	{ keys: "Ctrl+Alt+Q", message: Quit },
])

# The file to start from has every setting in it, and reads back as the defaults.
expect shortcuts_in(Settings.with_defaults) == shortcuts_in(Settings.without_file)

look_in : Str -> Try(Look.Choices, Settings.Problem)
look_in = |text| Settings.read(text).map_ok(|chosen| chosen.look)

expect look_in(Settings.with_defaults) == Ok(Look.defaults)

records : Str -> Try(Bool, Settings.Problem)
records = |text| Settings.read(text).map_ok(|chosen| chosen.records_presses)

expect records(Settings.with_defaults) == Ok(False)

# Its settings are one to a line, with nothing after the comma between them.
expect Settings.with_defaults.ends_with("false,\n  \"recording_space_gb\": 2\n}\n")
expect Settings.with_defaults.contains("\n  \"record_presses\": ")
expect {
	lines = Settings.with_defaults.split_on("\n")
	lines.take_first(4) == [
		"{",
		"  \"shortcuts\": {",
		"    \"look\": [\"F9\"],",
		"    \"status\": [],",
	]
}
expect {
	lines = Settings.with_defaults.split_on("\n")
	actions.map(|action| action.name)
		.concat(default_look.map(|field| field.name))
		.all(|name| lines.any(|line| line.starts_with("    \"${name}\": ")))
}

# An action can have several shortcuts, or none.
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\", \"F14\"] } }") == Ok([
	{ keys: "F13", message: LookAtScreen },
	{ keys: "F14", message: LookAtScreen },
])
expect shortcuts_in("{ \"shortcuts\": { \"look\": [] } }") == Ok([])

# A key can do one thing when it's pressed once and another when it's pressed twice.
expect shortcuts_in(
	"{ \"shortcuts\": { \"look\": [\"F13\"], \"status\": [\"F13 twice\"] } }",
) == Ok([
	{ keys: "F13", message: LookAtScreen },
	{ keys: "F13 twice", message: ShowStatus },
])
expect shortcuts_in(
	"{ \"shortcuts\": { \"status\": [\"F13 twice\"], \"quit\": [\"f13  Twice\"] } }",
) == Err(
	KeysUsedTwice({ keys: "f13  Twice", first: "status", second: "quit" }),
)

# The file ends early, has a comma too many, or is empty.
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\"] }") == Err(NotJson)
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\",] } }") == Err(NotJson)
expect shortcuts_in("") == Err(NotJson)

# A name is misspelled.
expect shortcuts_in("{ \"shortcut\": {} }") == Err(UnknownField("shortcut"))
expect shortcuts_in("{ \"shortcuts\": { \"Look\": [\"F13\"] } }") == Err(UnknownField("Look"))

# A value is the wrong kind.
expect shortcuts_in("[\"F13\"]") == Err(
	WrongType({ place: "everything", should_be: "inside { and }" }),
)
expect shortcuts_in("{ \"shortcuts\": [\"F13\"] }") == Err(
	WrongType({ place: "shortcuts", should_be: "an object" }),
)
expect shortcuts_in("{ \"shortcuts\": { \"look\": \"F13\" } }") == Err(
	WrongType({ place: "shortcuts: look", should_be: "a list" }),
)
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\", 14] } }") == Err(
	WrongType({ place: "shortcuts: look entry 2", should_be: "text" }),
)

# The keys don't exist, are needed for typing, or already do something else.
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\", \"F25\"] } }") == Err(
	UnknownKeys({ place: "shortcuts: look entry 2", keys: "F25" }),
)
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"K\"] } }") == Err(
	NeededElsewhere({ place: "shortcuts: look entry 1", keys: "K" }),
)
expect shortcuts_in(
	"{ \"shortcuts\": { \"judge_copy\": [\"Ctrl+Alt+D\"], \"wear_copy\": [\"alt+ctrl+d\"] } }",
) == Err(
	KeysUsedTwice({ keys: "alt+ctrl+d", first: "judge_copy", second: "wear_copy" }),
)

# Without a file, or without a word on the filter in it, nothing about the look changes.
expect look_in(Settings.without_file) == Ok(Look.defaults)
expect look_in("{ \"shortcuts\": { \"look\": [\"F13\"] } }") == Ok(Look.defaults)
expect look_in("{ \"filter\": {} }") == Ok(Look.defaults)

filter_with : Str -> Str
filter_with = |fields| "{ \"filter\": { ${fields} } }"

# What's chosen replaces the default, and what isn't stays.
expect {
	chosen =
		\\"try_color": "#ff8800", "marker_color": "orange", "beams": false,
		\\"sound": 0, "yellow_size": 30, "last_area_level": 45
	look_in(filter_with(chosen)) == Ok({
		..Look.defaults,
		try_color: 0xff8800,
		marker_color: "Orange",
		shows_beams: False,
		sound: Err(Silent),
		yellow_size: 30,
		last_area_level: 45,
	})
}

# The limits themselves are fine.
expect {
	limits =
		\\"sound": 16, "volume": 1, "blue_size": 18, "high_tier_size": 45,
		\\"last_area_level": 100
	look_in(filter_with(limits)) == Ok({
		..Look.defaults,
		sound: Ok(16),
		volume: 1,
		blue_size: 18,
		high_tier_size: 45,
		last_area_level: 100,
	})
}

# A name is misspelled.
expect look_in(filter_with("\"try_colour\": \"#ff8800\"")) == Err(UnknownField("try_colour"))
expect look_in("{ \"filters\": {} }") == Err(UnknownField("filters"))

# A value is the wrong kind.
expect look_in("{ \"filter\": [] }") == Err(WrongType({ place: "filter", should_be: "an object" }))
expect look_in(filter_with("\"try_color\": 16746496")) == Err(
	WrongType({ place: "filter: try_color", should_be: "text" }),
)
expect look_in(filter_with("\"beams\": \"off\"")) == Err(
	WrongType({ place: "filter: beams", should_be: "true or false" }),
)
expect look_in(filter_with("\"sound\": \"3\"")) == Err(
	WrongType({ place: "filter: sound", should_be: "a whole number" }),
)
expect look_in(filter_with("\"yellow_size\": 30.5")) == Err(
	WrongType({ place: "filter: yellow_size", should_be: "a whole number" }),
)
expect look_in(filter_with("\"yellow_size\": -30")) == Err(
	WrongType({ place: "filter: yellow_size", should_be: "a whole number" }),
)

# A colour is written the way the game writes it, or with a name it doesn't have.
expect look_in(filter_with("\"salvage_color\": \"70 220 95\"")) == Err(
	NotAColor({ place: "filter: salvage_color", text: "70 220 95" }),
)
expect look_in(filter_with("\"background_color\": \"#3e005\"")) == Err(
	NotAColor({ place: "filter: background_color", text: "#3e005" }),
)
expect look_in(filter_with("\"white_jewellery_color\": \"#gg0000\"")) == Err(
	NotAColor({ place: "filter: white_jewellery_color", text: "#gg0000" }),
)
expect look_in(filter_with("\"marker_color\": \"Gray\"")) == Err(
	NotAGameColor({ place: "filter: marker_color", text: "Gray" }),
)
expect look_in(filter_with("\"marker_color\": \"#ff8800\"")) == Err(
	NotAGameColor({ place: "filter: marker_color", text: "#ff8800" }),
)

# A number is outside what the game accepts.
expect look_in(filter_with("\"sound\": 17")) == Err(
	OutOfRange({ place: "filter: sound", found: 17, least: 0, most: 16 }),
)
expect look_in(filter_with("\"volume\": 301")) == Err(
	OutOfRange({ place: "filter: volume", found: 301, least: 1, most: 300 }),
)
expect look_in(filter_with("\"blue_size\": 17")) == Err(
	OutOfRange({ place: "filter: blue_size", found: 17, least: 18, most: 45 }),
)
expect look_in(filter_with("\"high_tier_size\": 46")) == Err(
	OutOfRange({ place: "filter: high_tier_size", found: 46, least: 18, most: 45 }),
)
expect look_in(filter_with("\"last_area_level\": 0")) == Err(
	OutOfRange({ place: "filter: last_area_level", found: 0, least: 1, most: 100 }),
)
expect look_in(filter_with("\"last_area_level\": 101")) == Err(
	OutOfRange({ place: "filter: last_area_level", found: 101, least: 1, most: 100 }),
)

# Nothing is recorded unless someone asks for it.
expect records(Settings.without_file) == Ok(False)
expect records("{ \"shortcuts\": { \"mark_card\": [\"F14\"] }, \"filter\": {} }") == Ok(False)
expect {
	settings =
		\\{ "record_presses": true, "shortcuts": { "mark_card": ["F14"] },
		\\  "filter": { "beams": false } }
	records(settings) == Ok(True)
}
expect records("{ \"record_presses\": false }") == Ok(False)

# It's misspelled, in the wrong place, or the wrong kind.
expect records("{ \"record_press\": true }") == Err(UnknownField("record_press"))
expect records("{ \"filter\": { \"record_presses\": true } }") == Err(
	UnknownField("record_presses"),
)
expect ["\"true\"", "1", "null", "{}"].all(
	|value| records("{ \"record_presses\": ${value} }") == Err(
		WrongType({ place: "record_presses", should_be: "true or false" }),
	),
)

# The shortcuts still work beside it, and a mistake in either is found.
expect {
	chosen = Settings.read(
		\\{ "shortcuts": { "look": ["F13"] }, "filter": { "beams": false } }
	)
	chosen.map_ok(
		|settings| (settings.shortcuts.len(), settings.look.shows_beams),
	) == Ok((1, False))
}
expect {
	chosen = Settings.read(
		\\{ "shortcuts": { "look": ["F25"] }, "filter": { "beams": false } }
	)
	chosen.is_err()
}

# Hiding is a shortcut like the others, and can be the second press of looking.
expect shortcuts_in("{ \"shortcuts\": { \"hide\": [\"F14\"] } }") == Ok([
	{ keys: "F9", message: LookAtScreen },
	{ keys: "F14", message: Hide },
])
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\"], \"hide\": [\"F13 twice\"] } }") == Ok([
	{ keys: "F13", message: LookAtScreen },
	{ keys: "F13 twice", message: Hide },
])
expect {
	shortcuts = shortcuts_in("{ \"shortcuts\": { \"copy_search\": [\"F14\"] } }")
	shortcuts == Ok([{ keys: "F9", message: LookAtScreen }, { keys: "F14", message: CopySearch }])
}

# Pasting is a shortcut of its own, with keys that can be held without pasting again.
expect {
	shortcuts = shortcuts_in("{ \"shortcuts\": { \"paste_search\": [\"F14\"] } }")
	shortcuts == Ok([{ keys: "F9", message: LookAtScreen }, { keys: "F14", message: PasteSearch }])
}
expect shortcuts_in("{ \"shortcuts\": { \"paste_search\": [\"Ctrl+Alt+V\"] } }") == Err(
	SpoilsPaste({ place: "shortcuts: paste_search entry 1", keys: "Ctrl+Alt+V" }),
)
expect shortcuts_in("{ \"shortcuts\": { \"hide\": [\"Ctrl+Alt+V\"] } }").is_ok()

opacity_in : Str -> Try(U64, Settings.Problem)
opacity_in = |text| Settings.read(text).map_ok(|chosen| chosen.card_opacity)

# Without a word on it, the game shows through the cards a little.
expect opacity_in(Settings.without_file) == Ok(default_card_opacity)
expect default_card_opacity < 100
expect opacity_in("{ \"cards\": {} }") == Ok(default_card_opacity)
expect opacity_in(Settings.with_defaults) == Ok(default_card_opacity)
expect Settings.with_defaults.contains("\n  \"cards\": {\n    \"opacity\": ")
expect ["0", "40", "100"].map(
	|percent| opacity_in("{ \"cards\": { \"opacity\": ${percent} } }"),
) == [
	Ok(0),
	Ok(40),
	Ok(100),
]

# It's misspelled, the wrong kind, or more than solid.
expect opacity_in("{ \"cards\": { \"opacty\": 40 } }") == Err(UnknownField("opacty"))
expect opacity_in("{ \"card\": { \"opacity\": 40 } }") == Err(UnknownField("card"))
expect opacity_in("{ \"cards\": 40 }") == Err(WrongType({ place: "cards", should_be: "an object" }))
expect ["\"40\"", "40.5", "-1"].all(
	|value| opacity_in("{ \"cards\": { \"opacity\": ${value} } }") == Err(
		WrongType({ place: "cards: opacity", should_be: "a whole number" }),
	),
)
expect opacity_in("{ \"cards\": { \"opacity\": 101 } }") == Err(
	OutOfRange({ place: "cards: opacity", found: 101, least: 0, most: 100 }),
)

space_in : Str -> Try(U64, Settings.Problem)
space_in = |text| Settings.read(text).map_ok(|chosen| chosen.recording_space)

# Without a word on it, recordings may take a few gigabytes, counted as Windows counts them.
expect space_in(Settings.without_file) == Ok(2 * 1_073_741_824)
expect space_in(Settings.with_defaults) == space_in(Settings.without_file)
expect Settings.with_defaults.contains("\n  \"recording_space_gb\": ")
expect ["1", "10", "1000"].map(
	|gigabytes| space_in("{ \"recording_space_gb\": ${gigabytes} }"),
) == [
	Ok(1_073_741_824),
	Ok(10_737_418_240),
	Ok(1_073_741_824_000),
]

# It's misspelled, the wrong kind, nothing at all or more than a disk.
expect space_in("{ \"recording_space\": 2 }") == Err(UnknownField("recording_space"))
expect ["\"2 GB\"", "1.5", "-1"].all(
	|value| space_in("{ \"recording_space_gb\": ${value} }") == Err(
		WrongType({ place: "recording_space_gb", should_be: "a whole number" }),
	),
)
expect space_in("{ \"recording_space_gb\": 0 }") == Err(
	OutOfRange({ place: "recording_space_gb", found: 0, least: 1, most: 1000 }),
)
expect space_in("{ \"recording_space_gb\": 1001 }") == Err(
	OutOfRange({ place: "recording_space_gb", found: 1001, least: 1, most: 1000 }),
)
