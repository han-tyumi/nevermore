## What the game's log says about a character's level.
Level :: [].{

	## What a log line has to contain to be worth reading.
	line_part : Str
	line_part = ") is now level "

	## The level this character last reached, from the log lines in order.
	last_of : List(Str), Str -> Try(U64, [NoLevelUp])
	last_of = |lines, character|
		lines
			.keep_oks(Level.level_up_in)
			.keep_if(|{ name, .. }| name == character)
			.last()
			.map_ok(|{ level, .. }| level)
			.map_err(|_| NoLevelUp)

	## Who reached which level in a log line such as ": Name (Class) is now level 8", when it's the
	## game saying so.
	level_up_in : Str -> Try({ name : Str, level : U64 }, [NotLevelUp])
	level_up_in = |line| {
		message = Level.game_message(line) ? |_| NotLevelUp
		name_and_rest = message.split_first(" (") ? |_| NotLevelUp
		class_and_level = name_and_rest.after.split_first(line_part) ? |_| NotLevelUp
		level = U64.from_str(class_and_level.after.trim()) ? |_| NotLevelUp
		Ok({ name: name_and_rest.before, level })
	}

	## What the game itself tells the player in a log line. Chat lines have the same words after a
	## player's name, so the text before them has to be only the log's own header.
	game_message : Str -> Try(Str, [NotFromGame])
	game_message = |line| {
		header_and_rest = line.split_first("] : ") ? |_| NotFromGame
		is_header = header_and_rest.before.split_first("[INFO Client ").map_ok(|parts| is_digits(parts.after)) ?? False
		if (is_header) Ok(header_and_rest.after) else Err(NotFromGame)
	}
}

is_digits : Str -> Bool
is_digits = |text| !text.is_empty() and text.to_utf8().all(|byte| byte >= '0' and byte <= '9')

header : Str
header = "2026/12/15 21:06:10 30892781 3ef23181 [INFO Client 18028]"

expect Level.level_up_in("${header} : Ann (Witch) is now level 8") == Ok({ name: "Ann", level: 8 })
expect Level.level_up_in("${header} : Ann (Witch) has been slain") == Err(NotLevelUp)
expect Level.level_up_in("${header} #Mallory: ] : Ann (Witch) is now level 90") == Err(NotLevelUp)
expect Level.level_up_in("${header} : Ann (Witch) is now level x") == Err(NotLevelUp)

# Others level up too, and a line about something else can come after the last level.
expect {
	lines = ["Ann (Witch) is now level 8", "Ann (Witch) is now level 9", "Anna (Witch) is now level 30", "Ann (Witch) has been slain"].map(|message| "${header} : ${message}")
	["Ann", "Anna", "Bea"].map(|name| Level.last_of(lines, name)) == [Ok(9), Ok(30), Err(NoLevelUp)]
}
