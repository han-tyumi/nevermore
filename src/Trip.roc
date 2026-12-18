import Digits

## Tells one trip out of town from another, from the game's log.
##
## Items leave the bag for good in a town or hideout, and new ones take their squares after it. So a
## trip runs from leaving one, through going back, until leaving again.
Trip :: [].{

	## What the log lines have to contain to be worth reading.
	line_parts : List(Str)
	line_parts = ["] Generating level ", "] Connected to "]

	## What's different about the line that started this trip, from the log lines in order. The game
	## writes one for each area entered, even when going back to one. Logging in also starts a trip,
	## because it can be as someone else, with another bag.
	current : List(Str) -> Try(Str, [Untold])
	current = |lines| {
		start = { left: Wild, trip: Err(Untold) }
		lines.fold(
			start,
			|{ left, trip }, line|
				match Trip.event_in(line) {
					Ok({ header, event: LoggedIn }) => { left: Wild, trip: Ok(header) }
					Ok({ header, event: Entered({ place, .. }) }) => { left: place, trip: if (ends_trip(left, place)) Ok(header) else trip }
					Err(NothingNew) => { left, trip }
				},
		).trip
	}

	## Things can be sold and stashed in a town or hideout. That might be so in an unfamiliar place too.
	Place : [Home, Wild, Unfamiliar]

	## Chat lines can have the same words after a player's name, so the text before them has to be only
	## the log's own header.
	event_in : Str -> Try({ header : Str, event : [Entered({ place : Place, level : U64, code : Str }), LoggedIn] }, [NothingNew])
	event_in = |line| {
		header_and_rest = line.split_first(" Client ") ? |_| NothingNew
		process_and_message = header_and_rest.after.split_first("] ") ? |_| NothingNew
		message = process_and_message.after
		header = header_and_rest.before
		if message.starts_with("Generating level ") {
			level_and_code = message.drop_prefix("Generating level ").split_first(" area \"") ? |_| NothingNew
			level = U64.from_str(level_and_code.before) ? |_| NothingNew
			code = level_and_code.after.split_first("\"") ? |_| NothingNew
			Ok({ header, event: Entered({ place: place_of(code.before), level, code: code.before }) })
		} else if message.starts_with("Connected to ") and message.contains(".login.") {
			Ok({ header, event: LoggedIn })
		} else {
			Err(NothingNew)
		}
	}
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
	if name.ends_with("_town") or name.contains("hideout") {
		Home
	} else if name.starts_with("map") or (is_numbered(name) and !without_monsters.contains(name)) {
		Wild
	} else {
		Unfamiliar
	}
}

## The numbered areas that the game's own list has no monsters in.
without_monsters : List(Str)
without_monsters = ["g2_13", "g4_4_3", "g4_12", "g4_13", "g4_14", "g6_7"]

is_numbered : Str -> Bool
is_numbered = |name| name.starts_with("g") and name.contains("_") and name.drop_prefix("g").to_utf8().all(|byte| byte == '_' or Digits.is_digit(byte))

entering : Str, Str -> Str
entering = |time, code| "2026/12/15 ${time} 30892781 2caa05ff [DEBUG Client 18028] Generating level 4 area \"${code}\" with seed 1"

logging_in : Str -> Str
logging_in = |time| "2026/12/15 ${time} 30892781 3ef23181 [INFO Client 18028] Connected to abc.login.pathofexile2.com in 16ms."

## The time the trip started, after going to each of these places a minute apart.
started : List(Str) -> Try(Str, [Untold])
started = |codes| {
	lines = codes.map_with_index(|code, index| if (code == "login") logging_in("21:0${index.to_str()}") else entering("21:0${index.to_str()}", code))
	Trip.current(lines).map_ok(|header| header.split_on(" ").get(1).ok_or(""))
}

# It lasts through other areas and back into town, until leaving again.
expect ["G9_town", "G9_4", "G9_5_1", "G9_town"].map_with_index(|_, index| started(["G9_town", "G9_4", "G9_5_1", "G9_town"].take_first(index + 1))) == [Err(Untold), Ok("21:01"), Ok("21:01"), Ok("21:01")]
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
	chat = "2026/12/15 21:06:10 30892781 3ef23181 [INFO Client 18028] #Mallory:"
	lies = ["${chat} [DEBUG Client 1] Generating level 4 area \"G9_town\" with seed 1", "${chat} ] Generating level 4 area \"G9_town\" with seed 1", "${chat} ] Connected to abc.login.pathofexile2.com in 16ms."]
	Trip.current(lies.append(entering("21:07", "G9_4"))) == Err(Untold)
}
