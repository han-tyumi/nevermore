import Level

## How long ago something was read from a screen, in what a player can tell: their level then, or
## else that it was on another day.
Age :: [].{

	## When something is read. The area is the one the character is in, which can be a town. The day
	## is written like "2026-12-15".
	Moment : {
		level : Level.Known,
		area_level : Try(U64, [Unsure]),
		day : Try(Str, [Untold]),
	}

	## What to say about when it was.
	When : [AtLevel(U64), BeforeToday]

	## How old something is, if it was ever read. Once it's old, it's likely out of date.
	Known : [NeverRead, Fresh, Aged(When), Old(When)]

	## How old something is that's likely out of date after some levels. Only when a level isn't
	## known does it go by the day, and then what's from another day is old. A level that's lower
	## than the one before is another character's.
	of : Try(Moment, [NeverRead]), { now : Moment, levels_it_lasts : U64 } -> Known
	of = |read_at, { now, levels_it_lasts }|
		match read_at {
			Err(NeverRead) => NeverRead
			Ok(then) => {
				is_same_day = then.day == now.day
				match (then.level, now.level) {
					(Ok(before), Ok(after)) if before == after =>
						if (is_same_day) Fresh else Aged(BeforeToday)
					(Ok(before), Ok(after)) =>
						if before < after and after - before < levels_it_lasts {
							Aged(AtLevel(before))
						} else {
							Old(AtLevel(before))
						}
					_ => if (is_same_day) Fresh else Old(BeforeToday)
				}
			}
		}

	## Whether something has to be looked at before relying on it.
	needs_look : Known -> Bool
	needs_look = |age|
		match age {
			NeverRead | Old(_) => True
			Fresh | Aged(_) => False
		}

	## The day in a time such as "2026-12-15 21:06:10.042".
	day_in : Str -> Try(Str, [Untold])
	day_in = |time|
		match time {
			"${day} ${_}" => Ok(day)
			_ => Err(Untold)
		}
}

## How old something is at level 12, after being read at another level or on another day.
age_at_twelve : { level : Level.Known, day : Str } -> Age.Known
age_at_twelve = |{ level, day }| {
	now = { level: Ok(12), area_level: Err(Unsure), day: Ok("2026-12-15") }
	Age.of(Ok({ ..now, level, day: Ok(day) }), { now, levels_it_lasts: 2 })
}

# It's old after the levels it lasts, and so is what another character read at a higher level.
expect [12, 11, 10, 9, 13].map(
	|level| age_at_twelve({ level: Ok(level), day: "2026-12-15" }),
) == [Fresh, Aged(AtLevel(11)), Old(AtLevel(10)), Old(AtLevel(9)), Old(AtLevel(13))]

# The day only counts when the level says nothing.
expect [Ok(12), Ok(11), Err(UnknownLevel)].map(
	|level| age_at_twelve({ level, day: "2026-12-14" }),
) == [Aged(BeforeToday), Aged(AtLevel(11)), Old(BeforeToday)]
expect age_at_twelve({ level: Err(UnknownLevel), day: "2026-12-15" }) == Fresh

expect {
	now = { level: Ok(12), area_level: Err(Unsure), day: Err(Untold) }
	Age.of(Err(NeverRead), { now, levels_it_lasts: 2 }) == NeverRead
}
expect [NeverRead, Fresh, Aged(BeforeToday), Old(BeforeToday)].map(Age.needs_look) == [
	True,
	False,
	False,
	True,
]

expect ["2026-12-15 21:06:10.042", ""].map(Age.day_in) == [Ok("2026-12-15"), Err(Untold)]
