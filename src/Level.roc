## What the game's log says about a character's level.
Level := [].{

	## What the log line has to contain to be worth reading, for `from_line`.
	line_start : Str -> Str
	line_start = |character| "] : ${character} ("

	## The level in a log line such as ": Name (Class) is now level 8", when it's the game saying so
	## about this character. Chat lines have the same words after a player's name, so the text
	## before them has to be only the log's own header.
	from_line : Str, Str -> Try(U64, [NotLevelUp])
	from_line = |line, character| {
		header_and_rest = line.split_first(line_start(character)) ? |_| NotLevelUp
		is_header = header_and_rest.before.split_first("[INFO Client ").map_ok(|parts| is_digits(parts.after)).ok_or(False)
		if !(is_header) {
			return Err(NotLevelUp)
		}
		class_and_level = header_and_rest.after.split_first(") is now level ") ? |_| NotLevelUp
		U64.from_str(class_and_level.after.trim()).map_err(|_| NotLevelUp)
	}
}

is_digits : Str -> Bool
is_digits = |text| !(text.is_empty()) and text.to_utf8().all(|byte| byte >= '0' and byte <= '9')

header = "2026/12/15 21:06:10 30892781 3ef23181 [INFO Client 18028]"

expect Level.from_line("${header} : Ann (Witch) is now level 8", "Ann") == Ok(8)
expect Level.from_line("${header} : Bea (Witch) is now level 8", "Ann") == Err(NotLevelUp)
expect Level.from_line("${header} : Anna (Witch) is now level 8", "Ann") == Err(NotLevelUp)
expect Level.from_line("${header} : Ann (Witch) has been slain", "Ann") == Err(NotLevelUp)
expect Level.from_line("${header} #Mallory: ] : Ann (Witch) is now level 90", "Ann") == Err(NotLevelUp)
expect Level.from_line("${header} : Ann (Witch) is now level x", "Ann") == Err(NotLevelUp)
