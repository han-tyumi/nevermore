import Digits

## Tells one trip out of town from another, from the game's log.
##
## Items leave the bag for good in a town or hideout, and new ones take their squares after it. So a
## trip runs from leaving one, through going back, until leaving again.
Trip :: [].{

	## What's different about the line in the log that started a trip, if one did.
	Known : Try(Str, [Untold])

	## Which trip it is now, from the log lines in order. The game
	## writes one for each area entered, even when going back to one. Logging in also starts a trip,
	## because it can be as someone else, with another bag.
	current : List(Str) -> Known
	current = |lines| {
		start = { left: Wild, trip: Err(Untold) }
		lines.fold(
			start,
			|{ left, trip }, line|
				match Trip.event_in(line) {
					Ok({ header, event: LoggedIn }) => { left: Wild, trip: Ok(header) }
					Ok({ header, event: Entered({ place, .. }) }) => {
						left: place,
						trip: if (ends_trip(left, place)) Ok(header) else trip,
					}
					Err(NothingNew) => { left, trip }
				},
		).trip
	}

	## The level of the area the character is in, which can be a town, from the log lines in order.
	## A hideout's level says nothing about where they got to, so the one from before it counts.
	area_level : List(Str) -> Try(U64, [Unsure])
	area_level = |lines| {
		level_in = |line|
			match Trip.event_in(line) {
				Ok({ event: Entered({ level, code, .. }), .. }) if !is_hideout(code) => Ok(level)
				_ => Err(NothingNew)
			}
		lines.keep_oks(level_in).last().map_err(|_| Unsure)
	}

	## Things can be sold and stashed in a town or hideout. That might be so in an unfamiliar place
	## too.
	Place : [Home, Wild, Unfamiliar]

	## Chat lines can have the same words after a player's name, so the text before them has to be
	## only the log's own header.
	event_in : Str -> Try(
		{ header : Str, event : [Entered({ place : Place, level : U64, code : Str }), LoggedIn] },
		[NothingNew],
	)
	event_in = |line| {
		match line {
			"${header} Client ${_}] ${message}" =>
				match message {
					"Generating level ${level_text} area \"${code}\"${_}" => {
						level = U64.from_str(level_text) ? |_| NothingNew
						Ok({ header, event: Entered({ place: place_of(code), level, code }) })
					}
					"Connected to ${_}.login.${_}" => Ok({ header, event: LoggedIn })
					_ => Err(NothingNew)
				}
			_ => Err(NothingNew)
		}
	}

	## What the log lines have to contain to be worth reading.
	line_parts : List(Str)
	line_parts = ["] Generating level ", "] Connected to "]
}

ends_trip : Trip.Place, Trip.Place -> Bool
ends_trip = |left, entered|
	match left {
		Home => True
		Wild => False
		Unfamiliar => entered != Home
	}

## Every town's code ends in "_town", and every hideout's has "Hideout" in it. Places to fight in
## have codes such as "G1_13_2", or start with "Map".
place_of : Str -> Trip.Place
place_of = |code| {
	name = code.with_ascii_lowercased()
	if name.ends_with("_town") or is_hideout(code) {
		Home
	} else if name.starts_with("map") or (is_numbered(name) and !without_monsters.contains(name)) {
		Wild
	} else {
		Unfamiliar
	}
}

is_hideout : Str -> Bool
is_hideout = |code| code.with_ascii_lowercased().contains("hideout")

is_numbered : Str -> Bool
is_numbered = |name| {
	is_number_part = |byte| byte == '_' or Digits.is_digit(byte)
	is_numbered_after_g = name.drop_prefix("g").to_utf8().all(is_number_part)
	name.starts_with("g") and name.contains("_") and is_numbered_after_g
}

## The numbered areas that the game's own list has no monsters in.
without_monsters : List(Str)
without_monsters = ["g2_13", "g4_4_3", "g4_12", "g4_13", "g4_14", "g6_7"]

## The time the trip started, after going to each of these places a minute apart.
started : List(Str) -> Try(Str, [Untold])
started = |codes| {
	line_at = |code, index| {
		time = "21:0${index.to_str()}"
		if (code == "login") logging_in(time) else entering(time, code)
	}
	lines = codes.map_with_index(line_at)
	Trip.current(lines).map_ok(|header| header.split_on(" ").get(1) ?? "")
}

logging_in : Str -> Str
logging_in = |time| "${info_header(time)} Connected to abc.login.pathofexile2.com in 16ms."

info_header : Str -> Str
info_header = |time| "2026/12/15 ${time} 30892781 3ef23181 [INFO Client 18028]"

entering : Str, Str -> Str
entering = |time, code| "${debug_header(time)} Generating level 4 area \"${code}\" with seed 1"

debug_header : Str -> Str
debug_header = |time| "2026/12/15 ${time} 30892781 2caa05ff [DEBUG Client 18028]"

# It lasts through other areas and back into town, until leaving again.
expect {
	codes = ["G9_town", "G9_4", "G9_5_1", "G9_town"]
	started_after = |_, index| started(codes.take_first(index + 1))
	codes.map_with_index(started_after) == [Err(Untold), Ok("21:01"), Ok("21:01"), Ok("21:01")]
}
expect started(["G9_town", "G9_4", "G9_town", "G9_4", "G9_town"]) == Ok("21:03")
expect started(["G_Nine_Town", "MapNine"]) == Ok("21:01")

# The same goes for a hideout, even to or from a town, and for a map that has one.
expect started(["G9_town", "MapNine", "HideoutNine", "MapNine"]) == Ok("21:03")
expect started(["G9_town", "MapNine", "HideoutNine", "G9_town"]) == Ok("21:03")
expect started(["G9_town", "MapNine", "MapHideoutNine_Claimable", "MapNine"]) == Ok("21:03")

# Things could have been stashed in an unfamiliar place, but nothing is picked up on the way home.
expect started(["G9_town", "G9_4", "SomeHub", "G9_4"]) == Ok("21:03")
expect started(["G9_town", "G9_4", "SomeHub", "G9_town"]) == Ok("21:01")
expect started(["G9_town", "G9_4", "G2_13", "G9_4"]) == Ok("21:03")

# Someone else can be playing after logging in.
expect started(["G9_town", "G9_4", "login", "G9_4"]) == Ok("21:02")

expect Trip.current([]) == Err(Untold)
expect {
	chat = "${info_header("21:06:10")} #Mallory:"
	lies = [
		"${chat} [DEBUG Client 1] Generating level 4 area \"G9_town\" with seed 1",
		"${chat} ] Generating level 4 area \"G9_town\" with seed 1",
		"${chat} ] Connected to abc.login.pathofexile2.com in 16ms.",
	]
	Trip.current(lies.append(entering("21:07", "G9_4"))) == Err(Untold)
}

# A town's level counts, and a hideout's doesn't.
expect {
	after = |codes| Trip.area_level(codes.map(|(level, code)| entering_at(level, code)))
	[
		after([]),
		after([(4, "G9_4"), (15, "G9_town")]),
		after([(15, "G9_town"), (70, "HideoutNine")]),
	] == [Err(Unsure), Ok(15), Ok(15)]
}

entering_at : U64, Str -> Str
entering_at = |level, code|
	entering("21:07", code).replace_first("level 4", "level ${level.to_str()}")

# Connecting to an area's server isn't logging in.
expect {
	connected = "${info_header("21:06:10")} Connected to abc.pathofexile2.com in 9ms."
	Trip.event_in(connected) == Err(NothingNew)
}
