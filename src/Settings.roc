import pf.Overlay
import Anything
import Lenient

## What someone chose in settings.json, which is theirs alone to write.
Settings := [].{

	Action : [LookAtScreen, JudgeCopy, WearCopy, UpdateFilter, Quit]

	Chosen : { shortcuts : List({ keys : Overlay.Keys, message : Action }) }

	## Places are worded the way they're written in the file, such as "shortcuts: look entry 2".
	Problem : [
		NotJson,
		Missing(Lenient.Gap),
		WrongType(Lenient.Mismatch),
		UnknownField(Str),
		UnknownKeys({ place : Str, keys : Str }),
		NeededElsewhere({ place : Str, keys : Str }),
		KeysUsedTwice({ keys : Str, first : Str, second : Str }),
	]

	without_file : Str
	without_file = "{}"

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

		Ok({ shortcuts: read_shortcuts(text)? })
	}
}

section_names : List(Str)
section_names = ["shortcuts"]

## F9 is on any keyboard, and the game doesn't use it.
actions : List({ name : Str, message : Settings.Action, default_keys : List(Str) })
actions = [
	{ name: "look", message: LookAtScreen, default_keys: ["F9"] },
	{ name: "judge_copy", message: JudgeCopy, default_keys: [] },
	{ name: "wear_copy", message: WearCopy, default_keys: [] },
	{ name: "update_filter", message: UpdateFilter, default_keys: [] },
	{ name: "quit", message: Quit, default_keys: [] },
]

read_shortcuts : Str -> Try(List({ keys : Overlay.Keys, message : Settings.Action }), Settings.Problem)
read_shortcuts = |text| {
	sections : Try(Dict(Str, Lenient(Dict(Str, Lenient(List(Lenient(Str)))))), [InvalidJson(Str)])
	sections = Json.parse(text)
	given = match sections.ok_or(Dict.empty()).get("shortcuts") {
		Ok(section) => Lenient.usable(section, { place: "shortcuts", should_be: "an object" })?
		Err(_) => Dict.empty()
	}
	Lenient.check_field_names(given.keys(), { needed: [], optional: actions.map(|action| action.name) })?

	var $named = []
	for { name, message, default_keys } in actions {
		raw = given.get(name).ok_or(Fine(default_keys.map(|keys| Fine(keys))))
		for keys in Lenient.read_list(raw, { list: "shortcuts: ${name}", each_is: "text", read_entry: read_keys })? {
			match $named.find_first(|other| other.keys.modifiers == keys.modifiers and other.keys.key == keys.key) {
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

read_keys : Str, Str -> Try(Overlay.Keys, Settings.Problem)
read_keys = |keys, place|
	Overlay.parse_keys(keys).map_err(
		|problem|
			match problem {
				UnknownKeys => UnknownKeys({ place, keys })
				NeededElsewhere => NeededElsewhere({ place, keys })
			},
	)

shortcuts_in : Str -> Try(List({ keys : Str, message : Settings.Action }), Settings.Problem)
shortcuts_in = |text| Settings.read(text).map_ok(|chosen| chosen.shortcuts.map(|{ keys, message }| { keys: keys.name, message }))

# Without a file, or without a word on looking in it, only looking is on.
expect shortcuts_in(Settings.without_file) == Ok([{ keys: "F9", message: LookAtScreen }])
expect shortcuts_in("{ \"shortcuts\": { \"quit\": [\"Ctrl+Alt+Q\"] } }") == Ok([{ keys: "F9", message: LookAtScreen }, { keys: "Ctrl+Alt+Q", message: Quit }])

# An action can have several shortcuts, or none.
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\", \"F14\"] } }") == Ok([{ keys: "F13", message: LookAtScreen }, { keys: "F14", message: LookAtScreen }])
expect shortcuts_in("{ \"shortcuts\": { \"look\": [] } }") == Ok([])

# The file ends early, has a comma too many, or is empty.
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\"] }") == Err(NotJson)
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\",] } }") == Err(NotJson)
expect shortcuts_in("") == Err(NotJson)

# A name is misspelled.
expect shortcuts_in("{ \"shortcut\": {} }") == Err(UnknownField("shortcut"))
expect shortcuts_in("{ \"shortcuts\": { \"Look\": [\"F13\"] } }") == Err(UnknownField("Look"))

# A value is the wrong kind.
expect shortcuts_in("[\"F13\"]") == Err(WrongType({ place: "everything", should_be: "inside { and }" }))
expect shortcuts_in("{ \"shortcuts\": [\"F13\"] }") == Err(WrongType({ place: "shortcuts", should_be: "an object" }))
expect shortcuts_in("{ \"shortcuts\": { \"look\": \"F13\" } }") == Err(WrongType({ place: "shortcuts: look", should_be: "a list" }))
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\", 14] } }") == Err(WrongType({ place: "shortcuts: look entry 2", should_be: "text" }))

# The keys don't exist, are needed for typing, or already do something else.
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"F13\", \"F25\"] } }") == Err(UnknownKeys({ place: "shortcuts: look entry 2", keys: "F25" }))
expect shortcuts_in("{ \"shortcuts\": { \"look\": [\"K\"] } }") == Err(NeededElsewhere({ place: "shortcuts: look entry 1", keys: "K" }))
expect shortcuts_in("{ \"shortcuts\": { \"judge_copy\": [\"Ctrl+Alt+D\"], \"wear_copy\": [\"alt+ctrl+d\"] } }") == Err(KeysUsedTwice({ keys: "alt+ctrl+d", first: "judge_copy", second: "wear_copy" }))
