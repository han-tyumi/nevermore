## What the game's log says about where the player is.
Visit := [].{

	## What the log line has to contain to be worth reading, for `in_town`.
	line_part : Str
	line_part = "] Generating level "

	## Tells this visit to a town apart from every other one, from the last log line about entering
	## an area. The game writes one each time, even when going back to an area. Every town's code
	## ends in "_town". Chat lines can have the same words after a player's name.
	in_town : Str -> Try(Str, [NotInTown])
	in_town = |line| {
		header_and_rest = line.split_first(" [DEBUG Client ") ? |_| NotInTown
		area_and_rest = header_and_rest.after.split_first(" area \"") ? |_| NotInTown
		code = area_and_rest.after.split_first("\"") ? |_| NotInTown
		is_chat = header_and_rest.before.contains("[")
		if (!(is_chat) and code.before.with_ascii_lowercased().ends_with("_town")) Ok(header_and_rest.before) else Err(NotInTown)
	}
}

expect Visit.in_town("2026/12/15 21:06:10 30892781 2caa05ff [DEBUG Client 18028] Generating level 4 area \"G9_town\" with seed 1") == Ok("2026/12/15 21:06:10 30892781 2caa05ff")
expect Visit.in_town("2026/12/15 21:06:10 30892781 2caa05ff [DEBUG Client 18028] Generating level 4 area \"G_Nine_Town\" with seed 1").is_ok()
expect Visit.in_town("2026/12/15 21:06:10 30892781 2caa05ff [DEBUG Client 18028] Generating level 4 area \"G9_4\" with seed 1") == Err(NotInTown)
expect Visit.in_town("2026/12/15 21:06:10 30892781 3ef23181 [INFO Client 18028] #Mallory: [DEBUG Client 1] Generating level 4 area \"G9_town\" with seed 1") == Err(NotInTown)
