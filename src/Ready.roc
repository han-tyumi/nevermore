import Level
import Trip

## Tells whether a character is too far below an area's level to get full experience there.
Ready := [].{

	## The area last entered to fight in, and whether the character is still there.
	Area : { level : U64, is_there : Bool }

	## The area this character last entered to fight in since logging in, from the log lines in order.
	## The log doesn't say who logs in. It's taken to be this character, unless only others have
	## levelled up since then. One that never has in these lines has no level to compare either.
	last_area : List(Str), Str -> Try(Area, [Unsure])
	last_area = |lines, character| {
		start = { area: Err(Unsure), player: Unnamed, has_level: False }
		{ area, player, has_level } = lines.fold(
			start,
			|known, line|
				match (Trip.event_in(line), Level.level_up_in(line)) {
					(Ok({ event: LoggedIn, .. }), _) => { ..known, area: Err(Unsure), player: Unnamed }
					(Ok({ event: Entered({ place, level }), .. }), _) =>
						match place {
							Wild => { ..known, area: Ok({ level, is_there: True }) }
							Home => { ..known, area: known.area.map_ok(|left| { ..left, is_there: False }) }
							Unfamiliar => { ..known, area: Err(Unsure) }
						}
					(_, Ok({ name, .. })) if name == character => { ..known, player: Named, has_level: True }
					(_, Ok(_)) if known.player == Unnamed => { ..known, player: SomeoneElse }
					_ => known
				},
		)
		if (has_level and player != SomeoneElse) area else Err(Unsure)
	}

	## The lowest level with full experience in an area. Players found that monsters give less once
	## they're more than three levels above a character, with one more for every 16 levels of the
	## character. That's about experience only, and doesn't say how dangerous an area is.
	level_for : U64 -> U64
	level_for = |area_level| {
		var $level = 1
		while $level + 3 + $level // 16 < area_level {
			$level = $level + 1
		}
		$level
	}
}

# The gap grows by one at level 16.
expect [1, 4, 5, 14, 18, 19, 20, 21].map(Ready.level_for) == [1, 1, 2, 11, 15, 16, 16, 17]
expect [65, 80].map(Ready.level_for) == [59, 73]

header = "2026/12/15 21:06:10 30892781 2caa05ff"

entering : U64, Str -> Str
entering = |level, code| "${header} [DEBUG Client 18028] Generating level ${level.to_str()} area \"${code}\" with seed 1"

login = "${header} [INFO Client 18028] Connected to abc.login.pathofexile2.com in 16ms."

level_up : Str -> Str
level_up = |name| "${header} [INFO Client 18028] : ${name} (Witch) is now level 8"

area_for_ann : List(Str) -> Try(Ready.Area, [Unsure])
area_for_ann = |lines| Ready.last_area(lines, "Ann")

# A town has a level too, which says nothing about where the character fights.
expect {
	lines = [login, level_up("Ann"), entering(15, "G9_town"), entering(14, "G9_4"), entering(15, "G9_town"), entering(65, "MapNine")]
	[3, 4, 5, 6].map(|count| area_for_ann(lines.take_first(count))) == [Err(Unsure), Ok({ level: 14, is_there: True }), Ok({ level: 14, is_there: False }), Ok({ level: 65, is_there: True })]
}

# An unfamiliar place may not be one to fight in, even when it's back to town from there.
expect [[], [entering(15, "G9_town")]].all(|after| area_for_ann([level_up("Ann"), entering(14, "G9_4"), entering(9, "SomeHub")].concat(after)) == Err(Unsure))

# Logging in can be as someone else, which shows once they level up. With both, they're in a party.
expect {
	after_login = |names| area_for_ann([level_up("Ann"), entering(30, "G9_5"), login, entering(14, "G9_4")].concat(names.map(level_up)))
	there = Ok({ level: 14, is_there: True })
	[[], ["Ann"], ["Bea"], ["Bea", "Ann"], ["Ann", "Bea"]].map(after_login) == [there, there, Err(Unsure), there, there]
}
expect area_for_ann([level_up("Ann"), entering(14, "G9_4"), login]) == Err(Unsure)
expect area_for_ann([level_up("Ann"), login, level_up("Bea"), login, entering(14, "G9_4")]) == Ok({ level: 14, is_there: True })

# The remembered level can be another character's when this one has none in the log.
expect area_for_ann([login, entering(14, "G9_4")]) == Err(Unsure)
