import Level
import Trip

## Tells whether a character is too far below an area's level to get full experience there, and how
## often they died there.
Ready :: [].{

	## The area last entered to fight in, whether the character is still there, how many times they
	## died there, and how long ago the last of those was.
	Area : { level : U64, is_there : Bool, deaths : U64, latest_death : LatestDeath }

	## Whether the character is on the screen the game shows after a death, has just come back from
	## it, or neither. Coming back is to a checkpoint or a town. It's over once they go out to fight
	## again from there, or reach a level.
	LatestDeath : [OnDeathScreen, JustRevived, NotRecent]

	## The area this character last entered to fight in since logging in, from the log lines in
	## order. The log doesn't say who logs in. It's taken to be this character, unless only others
	## have levelled up since then. One that never has in these lines has no level to compare
	## either.
	##
	## Being in an area lasts through dying, going to town, logging out and reaching a level, until
	## another area to fight in is entered.
	last_area : List(Str), Str -> Try(Area, [Unsure])
	last_area = |lines, character| {
		start : {
			area : Try({ level : U64, is_there : Bool }, [Unsure]),
			player : [Unnamed, Named, SomeoneElse],
			has_level : Bool,
			visit : { code : Try(Str, [NoneEntered]), deaths : U64, latest : LatestDeath },
		}
		start = {
			area: Err(Unsure),
			player: Unnamed,
			has_level: False,
			visit: { code: Err(NoneEntered), deaths: 0, latest: NotRecent },
		}
		{ area, player, has_level, visit } = lines.fold(
			start,
			|known, line|
				match (Trip.event_in(line), Level.level_up_in(line)) {
					(Ok({ event: LoggedIn, .. }), _) => {
						..known,
						area: Err(Unsure),
						player: Unnamed,
						visit: { ..known.visit, latest: after_place(known.visit.latest, Home) },
					}
					(Ok({ event: Entered({ place, level, code }), .. }), _) => {
						latest = after_place(known.visit.latest, place)
						after_entering = { ..known.visit, latest }
						match place {
							Wild => {
								..known,
								area: Ok({ level, is_there: True }),
								visit: if (after_entering.code == Ok(code)) after_entering else {
									code: Ok(code),
									deaths: 0,
									latest: NotRecent,
								},
							}
							Home => {
								..known,
								area: known.area.map_ok(|left| { ..left, is_there: False }),
								visit: after_entering,
							}
							Unfamiliar => { ..known, area: Err(Unsure), visit: after_entering }
						}
					}
					(_, Ok({ name, .. })) if name == character => {
						..known,
						player: Named,
						has_level: True,
						visit: {
							..known.visit,
							latest: after_level(known.visit.latest),
						},
					}
					(_, Ok(_)) if known.player == Unnamed => { ..known, player: SomeoneElse }

					# Only the one who plays can die here, so it's them.
					_ if died_in(line) == Ok(character) => {
						..known,
						player: Named,
						visit: {
							..known.visit,
							deaths: known.visit.deaths + 1,
							latest: OnDeathScreen,
						},
					}
					_ => known
				},
		)
		if has_level and player != SomeoneElse {
			area.map_ok(
				|{ level, is_there }| {
					level,
					is_there,
					deaths: visit.deaths,
					latest_death: visit.latest,
				},
			)
		} else {
			Err(Unsure)
		}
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

	## What a log line has to contain to be about a death.
	line_part : Str
	line_part = " has been slain."
}

## Leaving the screen after a death is going somewhere, and going out to fight again from there ends
## having just come back.
after_place : Ready.LatestDeath, Trip.Place -> Ready.LatestDeath
after_place = |latest, place|
	match (latest, place) {
		(OnDeathScreen, _) => JustRevived
		(JustRevived, Wild) => NotRecent
		(JustRevived, Home) | (JustRevived, Unfamiliar) => JustRevived
		(NotRecent, _) => NotRecent
	}

## Reaching a level is moving on from having just come back.
after_level : Ready.LatestDeath -> Ready.LatestDeath
after_level = |latest| if (latest == JustRevived) NotRecent else latest

## Who died in a log line such as ": Name has been slain.", when it's the game saying so.
died_in : Str -> Try(Str, [NotDeath])
died_in = |line| {
	message = Level.game_message(line).map_ok(Str.trim_end) ? |_| NotDeath
	name = message.drop_suffix(Ready.line_part)
	if (name == message or name.contains(" ")) Err(NotDeath) else Ok(name)
}

# The gap grows by one at level 16.
expect [1, 4, 5, 14, 18, 19, 20, 21].map(Ready.level_for) == [1, 1, 2, 11, 15, 16, 16, 17]
expect [65, 80].map(Ready.level_for) == [59, 73]

login : Str
login = "${header} [INFO Client 18028] Connected to abc.login.pathofexile2.com in 16ms."

level_up : Str -> Str
level_up = |name| "${header} [INFO Client 18028] : ${name} (Witch) is now level 8"

entering : U64, Str -> Str
entering = |level, code|
	"${header} [DEBUG Client 18028] Generating level ${level.to_str()} area \"${code}\" with seed 1"

header : Str
header = "2026/12/15 21:06:10 30892781 2caa05ff"

area_for_ann : List(Str) -> Try(Ready.Area, [Unsure])
area_for_ann = |lines| Ready.last_area(lines, "Ann")

# A town has a level too, which says nothing about where the character fights.
expect {
	lines = [
		login,
		level_up("Ann"),
		entering(15, "G9_town"),
		entering(14, "G9_4"),
		entering(15, "G9_town"),
		entering(65, "MapNine"),
	]
	[3, 4, 5, 6].map(|count| area_for_ann(lines.take_first(count))) == [
		Err(Unsure),
		Ok({ level: 14, is_there: True, deaths: 0, latest_death: NotRecent }),
		Ok({ level: 14, is_there: False, deaths: 0, latest_death: NotRecent }),
		Ok({ level: 65, is_there: True, deaths: 0, latest_death: NotRecent }),
	]
}

# An unfamiliar place may not be one to fight in, even when it's back to town from there.
expect [[], [entering(15, "G9_town")]].all(
	|after| area_for_ann(
		[level_up("Ann"), entering(14, "G9_4"), entering(9, "SomeHub")].concat(after),
	) == Err(Unsure),
)

# Logging in can be as someone else, which shows once they level up. With both, they're in a party.
expect {
	after_login = |names|
		area_for_ann(
			[level_up("Ann"), entering(30, "G9_5"), login, entering(14, "G9_4")]
				.concat(names.map(level_up)),
		)
	there = Ok({ level: 14, is_there: True, deaths: 0, latest_death: NotRecent })
	[[], ["Ann"], ["Bea"], ["Bea", "Ann"], ["Ann", "Bea"]].map(after_login) == [
		there,
		there,
		Err(Unsure),
		there,
		there,
	]
}
expect area_for_ann([level_up("Ann"), entering(14, "G9_4"), login]) == Err(Unsure)
expect area_for_ann([level_up("Ann"), login, level_up("Bea"), login, entering(14, "G9_4")]) == Ok({
	level: 14,
	is_there: True,
	deaths: 0,
	latest_death: NotRecent,
})

# The remembered level can be another character's when this one has none in the log.
expect area_for_ann([login, entering(14, "G9_4")]) == Err(Unsure)

slain : Str -> Str
slain = |name| "${header} [INFO Client 18028] : ${name} has been slain."

## The area and deaths after each of these lines, following a level-up.
areas_after : List(Str) -> List(Try(Ready.Area, [Unsure]))
areas_after = |lines|
	lines.map_with_index(
		|_, index| area_for_ann([level_up("Ann")].concat(lines.take_first(index + 1))),
	)

# The game enters the area again at a checkpoint after a death, or the town. The deaths are counted
# through that and logging out, until another area is entered.
expect {
	in_area = |is_there, deaths| Ok({ level: 14, is_there, deaths })
	without_latest = |area|
		area.map_ok(|{ level, is_there, deaths, .. }| { level, is_there, deaths })
	lines = [
		entering(14, "G9_4"),
		slain("Ann"),
		entering(14, "G9_4"),
		slain("Ann"),
		entering(15, "G9_town"),
		login,
		entering(15, "G9_town"),
		entering(14, "G9_4"),
		entering(13, "G9_3"),
	]
	areas_after(lines).map(without_latest) == [
		in_area(True, 0),
		in_area(True, 1),
		in_area(True, 1),
		in_area(True, 2),
		in_area(False, 2),
		Err(Unsure),
		Err(Unsure),
		in_area(True, 2),
		Ok({ level: 13, is_there: True, deaths: 0 }),
	]
}

# The death screen lasts until the game enters an area again, and having just come back lasts until
# going out to fight again or reaching a level.
expect {
	lines = [
		entering(14, "G9_4"),
		slain("Ann"),
		entering(14, "G9_4"),
		entering(15, "G9_town"),
		entering(14, "G9_4"),
		slain("Ann"),
		entering(15, "G9_town"),
		level_up("Ann"),
	]
	areas_after(lines).map(|area| area.map_ok(|known| known.latest_death)) == [
		Ok(NotRecent),
		Ok(OnDeathScreen),
		Ok(JustRevived),
		Ok(JustRevived),
		Ok(NotRecent),
		Ok(OnDeathScreen),
		Ok(JustRevived),
		Ok(NotRecent),
	]
}

# Logging in again from the death screen comes back from it too, so going out to fight is moving on.
expect areas_after([entering(14, "G9_4"), slain("Ann"), login, entering(14, "G9_4")]).last() == Ok(
	Ok({ level: 14, is_there: True, deaths: 1, latest_death: NotRecent }),
)

# Reaching a level doesn't take the character off the death screen.
expect areas_after([entering(14, "G9_4"), slain("Ann"), level_up("Ann")]).last() == Ok(
	Ok({ level: 14, is_there: True, deaths: 1, latest_death: OnDeathScreen }),
)

# An unfamiliar place after a death is coming back too, so going out to fight from it is moving on.
expect areas_after(
	[entering(14, "G9_4"), slain("Ann"), entering(9, "SomeHub"), entering(14, "G9_4")],
).last() == Ok(Ok({ level: 14, is_there: True, deaths: 1, latest_death: NotRecent }))

# A death of this character says who's playing, after someone else has levelled up.
expect areas_after(
	[login, level_up("Bea"), entering(14, "G9_4"), slain("Ann")],
).last() == Ok(Ok({ level: 14, is_there: True, deaths: 1, latest_death: OnDeathScreen }))

# Going back to an area after another one starts again.
expect areas_after([entering(14, "G9_4"), slain("Ann"), entering(13, "G9_3"), entering(14, "G9_4")])
	.last() == Ok(
	Ok({ level: 14, is_there: True, deaths: 0, latest_death: NotRecent }),
)

# The deaths before reaching a level still count.
expect {
	areas = areas_after([
		entering(14, "G9_4"),
		slain("Ann"),
		slain("Ann"),
		level_up("Ann"),
		slain("Ann"),
	])
	areas.map(|area| area.map_ok(|known| known.deaths)) == [
		Ok(0),
		Ok(1),
		Ok(2),
		Ok(2),
		Ok(3),
	]
}

# Someone else in the party, or in chat, isn't this character.
expect {
	chat = "${header} [INFO Client 18028] #Mallory: ] : Ann has been slain."
	areas_after([entering(14, "G9_4"), slain("Bea"), slain("Anna"), chat, slain("Ann Bea")])
		.last() == Ok(
		Ok({ level: 14, is_there: True, deaths: 0, latest_death: NotRecent }),
	)
}
