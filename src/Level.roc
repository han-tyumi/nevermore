import Digits

## A character's level, which the game's log tells.
Level :: [].{

	## A level, or that it isn't known yet, which it isn't until the character levels up.
	Known : Try(U64, [UnknownLevel])

	## Whether the character is known to be below a level. An unknown one isn't, so it never rules
	## anything out.
	is_below : Known, U64 -> Bool
	is_below = |level, needed| level.map_ok(|known| known < needed) ?? False

	## Whether the character is known to be above a level.
	is_above : Known, U64 -> Bool
	is_above = |level, passed| level.map_ok(|known| known > passed) ?? False

	## What a log line has to contain to be worth reading.
	line_part : Str
	line_part = ") is now level "

	## The level this character last reached, from the log lines in order.
	last_of : List(Str), Str -> Known
	last_of = |lines, character|
		lines
			.keep_oks(Level.level_up_in)
			.keep_if(|{ name, .. }| name == character)
			.last()
			.map_ok(|{ level, .. }| level)
			.map_err(|_| UnknownLevel)

	## Who reached which level in a log line such as ": Name (Class) is now level 8", when it's the
	## game saying so.
	level_up_in : Str -> Try({ name : Str, level : U64 }, [NotLevelUp])
	level_up_in = |line| {
		message = Level.game_message(line) ? |_| NotLevelUp
		match message {
			"${name} (${_}) is now level ${level_text}" => {
				level = U64.from_str(level_text.trim()) ? |_| NotLevelUp
				Ok({ name, level })
			}
			_ => Err(NotLevelUp)
		}
	}

	## What the game itself tells the player in a log line. Chat lines have the same words after a
	## player's name, so the text before them has to be only the log's own header.
	game_message : Str -> Try(Str, [NotFromGame])
	game_message = |line| {
		match line {
			"${header}] : ${message}" =>
				match header {
					"${_}[INFO Client ${process}" if is_digits(process) => Ok(message)
					_ => Err(NotFromGame)
				}
			_ => Err(NotFromGame)
		}
	}
}

is_digits : Str -> Bool
is_digits = |text| !text.is_empty() and text.to_utf8().all(Digits.is_digit)

header : Str
header = "2026/12/15 21:06:10 30892781 3ef23181 [INFO Client 18028]"

expect Level.level_up_in("${header} : Ann (Witch) is now level 8") == Ok({ name: "Ann", level: 8 })
expect Level.level_up_in("${header} : Ann (Witch) has been slain") == Err(NotLevelUp)
expect Level.level_up_in("${header} #Mallory: ] : Ann (Witch) is now level 90") == Err(NotLevelUp)
expect Level.level_up_in("${header} : Ann (Witch) is now level x") == Err(NotLevelUp)

# Others level up too, and a line about something else can come after the last level.
expect {
	messages = [
		"Ann (Witch) is now level 8",
		"Ann (Witch) is now level 9",
		"Anna (Witch) is now level 30",
		"Ann (Witch) has been slain",
	]
	lines = messages.map(|message| "${header} : ${message}")
	last_levels = ["Ann", "Anna", "Bea"].map(|name| Level.last_of(lines, name))
	last_levels == [Ok(9), Ok(30), Err(UnknownLevel)]
}

# An unknown level is neither below nor above any other, and the highest one is a level like others.
expect [Ok(7), Ok(8), Ok(100), Err(UnknownLevel)].map(|level| Level.is_below(level, 8)) == [
	True,
	False,
	False,
	False,
]
expect [Ok(8), Ok(9), Ok(100), Err(UnknownLevel)].map(|level| Level.is_above(level, 8)) == [
	False,
	True,
	True,
	False,
]
