import pf.Overlay

import Age
import Fixture
import Item
import Kind
import Percent
import Resisted
import Tooltip

## Reads the resistances on the character screen, and says what to aim for.
Resistances :: [].{

	## What's remembered of them, unless gear that can change them has changed since.
	Remembered : [
		NeverRead,
		GearChanged(Kind.Class),
		Read({ known : Resisted.Known, at : Age.Moment }),
	]

	## Why they have to be read before going by them.
	WhyLook : [NeverRead, GearChanged(Kind.Class), GameLowered, LongAgo(Age.When)]

	## The resistances to go by.
	Current : Try({ known : Resisted.Known, age : Age.Known }, WhyLook)

	## What the character resists, and how much is enough where they are. Without numbers to go by
	## from the character screen, it's what the worn gear adds up to, less what the game has taken
	## off so far. That can be off by what passives and rewards give.
	resisted :
		Remembered,
		{
			worn : List(Item),
			now : Age.Moment,
			area_level : Try(U64, [Unsure]),
		} -> Resisted.Now
	resisted = |remembered, { worn, now, area_level }| {
		enough = Resistances.target(area_level ?? 0).percent
		match Resistances.current(remembered, now) {
			Ok(read_before) => {
				known: read_before.known.drop_if(|{ damage, .. }| damage == Chaos),
				enough,
				source: Screen(read_before.age),
			}
			Err(_) => {
				lowered = times_lowered(now).to_i64_wrap() * 10
				known = [Fire, Cold, Lightning].map(
					|damage| { damage, percent: Resisted.given_by(worn, damage) - lowered },
				)
				{ known, enough, source: Gear }
			}
		}
	}

	## The resistances to go by, or why to read them first. Without fire, cold or lightning, there's
	## nothing to go by.
	current : Remembered, Age.Moment -> Current
	current = |remembered, now| {
		{ known, at } = still_true(remembered, now)?
		if Resisted.lowest(known).is_err() {
			return Err(NeverRead)
		}
		Ok({ known, age: Resistances.age(at, now) })
	}

	## How old what was read at a moment is.
	age : Age.Moment, Age.Moment -> Age.Known
	age = |at, now| Age.of(Ok(at), { now, levels_it_lasts: levels_they_last })

	## What's remembered after a look that read some of them. One that couldn't be read stays as it
	## was, if that's still true, and then they're all as old as that one.
	after_look : Remembered, { just_read : Resisted.Known, now : Age.Moment } -> Remembered
	after_look = |before, { just_read, now }| {
		if just_read.is_empty() {
			return before
		}
		match still_true(before, now) {
			Ok({ known, at }) => {
				is_read = |damage| just_read.any(|entry| entry.damage == damage)
				has_old_one = known.any(|{ damage, .. }| !is_read(damage))
				Read({
					known: Resistances.update(known, just_read),
					at: if (has_old_one) at else now,
				})
			}
			Err(_) => Read({ known: just_read, at: now })
		}
	}

	## What's remembered once some gear has changed.
	after_gear : Remembered, Kind.Class -> Remembered
	after_gear = |before, class|
		match before {
			NeverRead => NeverRead
			GearChanged(_) | Read(_) => GearChanged(class)
		}

	## The resistances on the character screen, if it's open. A row of the stats list names its
	## resistance and has three numbers, so it comes first if they agree. If they don't all show,
	## the number under the icon does. The list can be scrolled away, and the numbers under the
	## icons can be missed, so either one fills in for the other.
	read : List(Tooltip.Line) -> Try(Resisted.Known, [NotShown])
	read = |lines| {
		label = lines.find_first(is_label) ? |_| NotShown
		under_icons = lines.keep_if(|line| is_under(line, label))
		resistance_of = |damage, column| {
			under_icon = percent_under_icon(under_icons, { column, label })
			percent = match list_row(lines, { damage, label }) {
				Ok({ value, .. }) if numbers_agree(value) => percent_in_row(value)
				Ok({ value, .. }) => under_icon.on_err(|_| percent_in_row(value))
				Err(NotFound) => under_icon
			}
			percent.map_ok(|known| { damage, percent: known })
		}
		Ok(Resisted.every_damage.map_with_index(resistance_of).keep_oks(|known| known))
	}

	## The kind of damage the game names so.
	damage_named : Str -> Try(Resisted.Damage, [UnknownDamage])
	damage_named = |name|
		Resisted.every_damage.find_first(|damage| Resisted.damage_name(damage) == name)
			.map_err(|_| UnknownDamage)

	## Where the number under each icon is, for [Percent.read]. The word over them says where that
	## is, so there are none without it.
	number_areas : List(Tooltip.Line) -> List(Overlay.ScreenArea)
	number_areas = |lines|
		match lines.find_first(is_label) {
			Err(_) => []
			Ok(label) => Resisted.every_damage.map_with_index(
				|_, column| Percent.area({
					middle: icon_middle(label, column).max(0).to_u32_wrap(),
					top: label.bottom + 15,
				}),
			)
		}

	## Puts the number that [Percent.read] found in one of those places with the lines, instead of
	## what Windows read there.
	with_number :
		List(Tooltip.Line), { area : Overlay.ScreenArea, percent : I64 } -> List(Tooltip.Line)
	with_number = |lines, { area, percent }| {
		{ left, top, right, bottom } = area
		number = { text: "${percent.to_str()}%", left, top, right, bottom, color: number_color }
		Tooltip.replace_area(lines, { area, found: [number] })
	}

	## The rows of the stats list whose number is missing. Read by itself, such a row gives numbers
	## that are missed when the whole screen is read. The frame on the right of the list can stop
	## them being read, so the area stops short of it, with the numbers that matter.
	unclear_rows : List(Tooltip.Line) -> List(Overlay.ScreenArea)
	unclear_rows = |lines|
		match lines.find_first(is_label) {
			Err(_) => []
			Ok(label) =>
				Resisted.every_damage
					.keep_oks(|damage| list_row(lines, { damage, label }))
					.keep_if(|row| percent_in_row(row.value).is_err())
					.map(
						|{ name, .. }| {
							left: name.right + 20,
							top: name.top.minus_saturated(15),
							right: center_of(label) + list_reach,
							bottom: name.bottom + 20,
						},
					)
		}

	## What was just read, with what was known before for the ones that couldn't be.
	update : Resisted.Known, Resisted.Known -> Resisted.Known
	update = |before, just_read|
		Resisted.every_damage.keep_oks(
			|damage| just_read.find_first(|known| known.damage == damage).on_err(
				|_| before.find_first(|known| known.damage == damage),
			),
		)

	## The lowest of fire, cold and lightning resistance, as long as they're under the cap.
	to_raise : Resisted.Known -> List(Resisted.Damage)
	to_raise = |known|
		match Resisted.lowest(known) {
			Ok({ damages, percent }) if percent < Resisted.cap => damages
			_ => []
		}

	## The least fire, cold and lightning resistance to have in an area of this level, and where
	## that is. Maxroll's defence guide for 1.0 says to stay above 30% in the campaign, and that
	## maps are balanced around the 75% cap: https://maxroll.gg/poe2/getting-started/defence-guide.
	## Maps start at area level 65, with the first tier of waystones.
	target : U64 -> { percent : I64, place : Str }
	target = |area_level|
		if (area_level >= 65) { percent: Resisted.cap, place: "in maps" } else {
			percent: 30,
			place: "in the campaign",
		}
}

still_true :
	Resistances.Remembered, Age.Moment -> Try({ known : Resisted.Known, at : Age.Moment }, _)
still_true = |remembered, now|
	match remembered {
		NeverRead => Err(NeverRead)
		GearChanged(class) => Err(GearChanged(class))
		Read({ at, .. }) if times_lowered(now) > times_lowered(at) => Err(GameLowered)
		Read({ known, at }) =>
			match Resistances.age(at, now) {
				Old(when) => Err(LongAgo(when))
				NeverRead | Fresh | Aged(_) => Ok({ known, at })
			}
	}

## How many times the game has lowered fire, cold and lightning resistance by 10% in the area the
## character is in. It goes by the area's level, as the client of 1.0.0 has it:
## https://exiledb.com/tools/defence.
times_lowered : Age.Moment -> U64
times_lowered = |{ area_level, .. }|
	[16, 33, 45, 54, 60, 65].count_if(|lowered_from| (area_level ?? 0) >= lowered_from)

## Passives and rewards can change them without any sign of it. Some of either comes within this
## many levels.
levels_they_last : U64
levels_they_last = 5

is_under : Tooltip.Line, Tooltip.Line -> Bool
is_under = |line, label| line.top >= label.bottom and line.top < label.bottom + 120

## The number under an icon. Windows can read several numbers as one line, with its middle under an
## icon too, so the last line goes: what [Resistances.with_number] adds comes after the rest.
percent_under_icon :
	List(Tooltip.Line), { column : U64, label : Tooltip.Line } -> Try(I64, [NotRead])
percent_under_icon = |under_icons, { column, label }| {
	middle = icon_middle(label, column)
	near =
		under_icons.find_last(|line| center_of(line).to_i64().abs_diff(middle) < 90) ? |_| NotRead
	first_percent(near.text)
}

icon_middle : Tooltip.Line, U64 -> I64
icon_middle = |label, column|
	center_of(label).to_i64() + (column.to_i64_wrap() * 2 - 3) * icon_spacing // 2

## How far apart the numbers under the icons are, and how far right a row of the stats list is read,
## from the middle of the label.
icon_spacing : I64
icon_spacing = 224

## The word over the numbers under the icons. The game writes it in capitals, unlike the heading of
## the same name in the stats list.
is_label : Tooltip.Line -> Bool
is_label = |line| line.text == "RESISTANCES"

## The name of a resistance in the stats list, and the text beside it, from the left. The list is
## below the icons, and its name can be over the screen in an explanation too.
list_row :
	List(Tooltip.Line),
	{ damage : Resisted.Damage, label : Tooltip.Line } -> Try(
		{ name : Tooltip.Line, value : Str },
		[NotFound],
	)
list_row = |lines, { damage, label }| {
	named = "${Resisted.damage_name(damage)} Resistance"
	is_name = |line| line.top > label.bottom + 150 and line.text.caseless_ascii_equals(named)
	name = lines.find_first(is_name) ? |_| NotFound
	middle = (name.top + name.bottom) // 2
	is_beside = |line| line.left > name.right and line.top <= middle and line.bottom >= middle
	beside = lines.keep_if(is_beside).sort_by(|line| line.left)
	Ok({ name, value: Str.join_with(beside.map(|line| line.text), " ") })
}

## The resistance in text such as "18% (Uncapped 18% Max 75%)". The first number is the lower of the
## other two, so that's what it is if it was missed. If it was read as something else, a digit was
## missed, and the row is unclear.
percent_in_row : Str -> Try(I64, [NotRead])
percent_in_row = |text| {
	match (first_percent(text), lower_of_others(text)) {
		(Ok(percent), Ok(lower)) => if (percent == lower) Ok(percent) else Err(NotRead)
		(Ok(percent), Err(NotRead)) => Ok(percent)
		(Err(NotRead), lower) => lower
	}
}

## Whether all three numbers of a row were read, and the first is the lower of the other two.
numbers_agree : Str -> Bool
numbers_agree = |text|
	match (first_percent(text), lower_of_others(text)) {
		(Ok(percent), Ok(lower)) => percent == lower
		_ => False
	}

lower_of_others : Str -> Try(I64, [NotRead])
lower_of_others = |text| {
	uncapped = percent_after(text, "Uncapped") ? |_| NotRead
	most = percent_after(text, "Max") ? |_| NotRead
	Ok(uncapped.min(most))
}

## The number after a word such as "Max".
percent_after : Str, Str -> Try(I64, [NotRead])
percent_after = |text, word| {
	parts = text.split_first("${word} ") ? |_| NotRead
	first_percent(parts.after)
}

first_percent : Str -> Try(I64, [NotRead])
first_percent = |text| {
	word = text.split_on(" ").first() ? |_| NotRead
	percent_in(word)
}

## A number such as "6%", "-12%" or "75%)".
percent_in : Str -> Try(I64, [NotRead])
percent_in = |word| {
	number = word.drop_suffix(")").drop_suffix("%")
	if number == word.drop_suffix(")") {
		return Err(NotRead)
	}
	match ["-", "−", "–", "—"].find_first(|sign| number.starts_with(sign)) {
		Ok(sign) => I64.from_str(number.drop_prefix(sign)).map_ok(I64.negate).map_err(|_| NotRead)
		Err(_) => I64.from_str(number).map_err(|_| NotRead)
	}
}

## The colour of the numbers under the icons.
number_color : U32
number_color = 0xd2d0c6

center_of : Tooltip.Line -> U32
center_of = |line| (line.left + line.right) // 2

list_reach : U32
list_reach = 1320

icons : List(Tooltip.Line)
icons = [
	line("6%", (208, 1338, 280, 1379)),
	line("0%", (654, 1338, 728, 1380)),
	line("0%", (878, 1338, 952, 1380)),
]

stats_list : List(Tooltip.Line)
stats_list = [
	line("Resistances", (171, 2273, 486, 2320)),
	line("Fire Resistance", (170, 2361, 498, 2397)),
	line("Cold Resistance", (168, 2424, 516, 2463)),
	line("Lightning Resistance", (170, 2490, 630, 2537)),
	line("Chaos Resistance", (168, 2556, 552, 2595)),
	line("6% (Uncapped 6% Max 75%)", (1343, 2358, 1974, 2409)),
	line("(Uncapped Max 75%)", (1412, 2424, 1974, 2475)),
	line("0% (Uncapped 0% Max 75%)", (1342, 2490, 1974, 2541)),
	line("0% (Uncapped 0% Max 75%)", (1342, 2556, 1974, 2607)),
]

## Lines a 2560x1600 screen gave, with the stats list beside the icons. The number under the cold
## icon was missed, and its row in the list had only "(Uncapped Max 75%)".
line : Str, (U32, U32, U32, U32) -> Tooltip.Line
line = |text, (left, top, right, bottom)| { text, left, top, right, bottom, color: 0xd2d0c6 }

expect Resistances.read(icons.concat(stats_list)) == Err(NotShown)

percents : Try(Resisted.Known, [NotShown]) -> List(I64)
percents = |read| (read ?? []).map(|{ percent, .. }| percent)

label_line : Tooltip.Line
label_line = line("RESISTANCES", (448, 1270, 706, 1305))

expect percents(Resistances.read([label_line].concat(icons))) == [6, 0, 0]
expect Resistances.read([label_line].concat(icons)).map_ok(
	|known| known.map(|{ damage, .. }| damage),
) == Ok([Fire, Lightning, Chaos])

# Reading the cold row by itself finds its number.
expect {
	lines = [label_line].concat(icons).concat(stats_list)
	area = Resistances.unclear_rows(lines)
	area == [{ left: 536, top: 2409, right: 1897, bottom: 2483 }]
}

## The row of the cold resistance, read by itself. What was read before reaches further right, so it
## stays beside it.
cold_row : Tooltip.Line
cold_row = line("18% (Uncapped 18% Max 7", (1312, 2424, 1896, 2475))

expect {
	lines = [label_line].concat(icons).concat(stats_list)
	area = Resistances.unclear_rows(lines)
	reread = area.first().map_ok(
		|row| Tooltip.replace_area(lines, { area: row, found: [cold_row] }),
	) ?? []
	percents(Resistances.read(reread)) == [6, 18, 0, 0]
}

# The list goes first, and a missing number under an icon is in it.
expect percents(
	Resistances.read([
		label_line,
		line("5%", (208, 1338, 280, 1379)),
		line("Fire Resistance", (170, 2361, 498, 2397)),
		line("6% (Uncapped 6% Max 75%)", (1343, 2358, 1974, 2409)),
	]),
) == [6]
expect percents(
	Resistances.read([
		label_line,
		line("Cold Resistance", (168, 2424, 516, 2463)),
		line("18% (Uncapped 18% Max 75%)", (1312, 2424, 1974, 2475)),
	]),
) == [18]

# If the numbers of a row don't agree or the other two are missing, its first has or can have lost a
# digit, so the number under the icon goes first.
expect {
	cold_with = |row| percents(
		Resistances.read([
			label_line,
			line("18%", (430, 1338, 530, 1380)),
			line("Cold Resistance", (168, 2424, 516, 2463)),
			line(row, (1312, 2424, 1974, 2475)),
		]),
	)
	rows = ["8% (Uncapped 18% Max 75%)", "8% (Uncapped Max 75%)"]
	rows.map(cold_with) == [[18], [18]]
}

# Each number has its place under the word, at an even place even if the word isn't.
expect Resistances.number_areas([label_line]).map(|area| (area.left, area.right, area.top)) == [
	(144, 336, 1320),
	(368, 560, 1320),
	(592, 784, 1320),
	(816, 1008, 1320),
]
expect Resistances.number_areas(icons.concat(stats_list)) == []

# The same word at the left edge of the screen has no room for the first icons.
expect Resistances.number_areas([line("RESISTANCES", (0, 1270, 258, 1305))]).map(
	|area| area.left,
) == [0, 0, 144, 368]

## With what was found in the picture under each icon.
with_numbers : List(Tooltip.Line), List(I64) -> List(Tooltip.Line)
with_numbers = |lines, numbers|
	Resistances.number_areas(lines)
		.map2(numbers, |area, percent| { area, percent })
		.fold(lines, Resistances.with_number)

# Windows found only the last number, and what's in the picture goes before what it read.
expect percents(
	Resistances.read(
		with_numbers([label_line, line("0%", (878, 1338, 952, 1380))], [18, 16, -28, 0]),
	),
) == [18, 16, -28, 0]
expect {
	misread = [label_line, line("8%", (208, 1338, 280, 1379))]
	merged = [label_line, line("18% 16% 28%", (190, 1338, 745, 1380))]
	read = [misread, merged].map(
		|lines| percents(Resistances.read(with_numbers(lines, [18, 16, 28, 0]))),
	)
	read == [[18, 16, 28, 0], [18, 16, 28, 0]]
}

# A first number that doesn't fit the others has lost a digit, so the row is read again by itself.
expect ["8% (Uncapped 18% Max 75%)", "5% (Uncapped 102% Max 75%)", "18% (Uncapped 18% Max 7"]
	.map(percent_in_row) == [
	Err(NotRead),
	Err(NotRead),
	Ok(18),
]
expect {
	unclear = Resistances.unclear_rows([
		label_line,
		line("Cold Resistance", (168, 2424, 516, 2463)),
		line("8% (Uncapped 18% Max 75%)", (1312, 2424, 1974, 2475)),
	])
	unclear.len() == 1
}

# Over the cap and below 0, and with the first number missed.
expect {
	rows = [
		"75% (Uncapped 102% Max 75%)",
		"-12% (Uncapped -12% Max 75%)",
		"−30%",
		"(Uncapped 102% Max 75%)",
		"(Uncapped 18% Max 75%)",
		"(Uncapped Max 75%)",
		"Max 75%",
	]
	rows.map(percent_in_row) == [
		Ok(75),
		Ok(-12),
		Ok(-30),
		Ok(75),
		Ok(18),
		Err(NotRead),
		Err(NotRead),
	]
}
expect ["6%", "-12%", "75%)", "18", "%", "1É"].map(percent_in) == [
	Ok(6),
	Ok(-12),
	Ok(75),
	Err(NotRead),
	Err(NotRead),
	Err(NotRead),
]

# An explanation of fire resistance over the top of the screen isn't the list.
expect Resistances.unclear_rows([label_line, line("Fire Resistance", (50, 726, 424, 767))]) == []

expect Resistances.update(
	[{ damage: Cold, percent: 18 }, { damage: Fire, percent: 2 }],
	[{ damage: Fire, percent: 6 }],
) == [
	{ damage: Fire, percent: 6 },
	{ damage: Cold, percent: 18 },
]

at : { level : U64, area_level : U64 } -> Age.Moment
at = |{ level, area_level }| { level: Ok(level), area_level: Ok(area_level), day: Err(Untold) }

fire_and_cold : Resisted.Known
fire_and_cold = [{ damage: Fire, percent: 6 }, { damage: Cold, percent: 18 }]

# They can be gone by for a few levels, and until the game lowers them. Going back to where it
# hadn't yet doesn't make them old.
expect {
	read = Read({ known: fire_and_cold, at: at({ level: 12, area_level: 15 }) })
	read_later = Read({ known: fire_and_cold, at: at({ level: 12, area_level: 16 }) })
	[
		Resistances.current(read, at({ level: 12, area_level: 15 })),
		Resistances.current(read, at({ level: 16, area_level: 15 })),
		Resistances.current(read, at({ level: 17, area_level: 15 })),
		Resistances.current(read, at({ level: 12, area_level: 16 })),
		Resistances.current(read_later, at({ level: 12, area_level: 15 })),
	] == [
		Ok({ known: fire_and_cold, age: Fresh }),
		Ok({ known: fire_and_cold, age: Aged(AtLevel(12)) }),
		Err(LongAgo(AtLevel(12))),
		Err(GameLowered),
		Ok({ known: fire_and_cold, age: Fresh }),
	]
}

# The game lowers them six times.
expect {
	lowered_at = |area_level| times_lowered(at({ level: 12, area_level }))
	[1, 15, 16, 32, 33, 44, 45, 53, 54, 59, 60, 64, 65, 80].map(lowered_at) == [
		0,
		0,
		1,
		1,
		2,
		2,
		3,
		3,
		4,
		4,
		5,
		5,
		6,
		6,
	]
}

# An area that isn't known says nothing about when they were lowered since.
expect {
	unknown = { ..at({ level: 12, area_level: 1 }), area_level: Err(Unsure) }
	read_in = |moment| Read({ known: fire_and_cold, at: moment })
	[
		Resistances.current(read_in(unknown), at({ level: 12, area_level: 16 })).is_ok(),
		Resistances.current(read_in(at({ level: 12, area_level: 16 })), unknown).is_ok(),
	] == [False, True]
}

# Chaos alone is nothing to go by, and neither is what was read before some gear changed.
expect {
	now = at({ level: 12, area_level: 15 })
	read = |known| Read({ known, at: now })
	changed = |remembered| Resistances.after_gear(remembered, Belts)
	[
		read([{ damage: Chaos, percent: 0 }]),
		NeverRead,
		changed(NeverRead),
		changed(read(fire_and_cold)),
	].map(|remembered| Resistances.current(remembered, now)) == [
		Err(NeverRead),
		Err(NeverRead),
		Err(NeverRead),
		Err(GearChanged(Belts)),
	]
}

# One that couldn't be read stays, with the age it had. Once they're old, only new ones count.
expect {
	before = at({ level: 12, area_level: 15 })
	later = at({ level: 13, area_level: 15 })
	lowered = at({ level: 13, area_level: 16 })
	fire = [{ damage: Fire, percent: 30 }]
	both = [{ damage: Fire, percent: 30 }, { damage: Cold, percent: 18 }]
	read = Read({ known: fire_and_cold, at: before })
	looks = [
		{ just_read: [], now: later },
		{ just_read: fire, now: later },
		{ just_read: both, now: later },
		{ just_read: fire, now: lowered },
	]
	looks.map(|look| Resistances.after_look(read, look)) == [
		read,
		Read({ known: both, at: before }),
		Read({ known: both, at: later }),
		Read({ known: fire, at: lowered }),
	]
}

# At the cap, more does nothing.
expect [74, 75].map(|percent| Resistances.to_raise([{ damage: Fire, percent }])) == [[Fire], []]
expect [64, 65].map(|level| Resistances.target(level).percent) == [30, 75]

expect ["Fire", "Cold", "Lightning", "Chaos", "Physical"].map(Resistances.damage_named) == [
	Ok(Fire),
	Ok(Cold),
	Ok(Lightning),
	Ok(Chaos),
	Err(UnknownDamage),
]

# The numbers from the character screen come first. Once those are out of date, it's what the worn
# gear gives, less 10% for each time the game has lowered them.
expect {
	ring = Fixture.item(
		\\Item Class: Rings
		\\Rarity: Normal
		\\Ring
		\\--------
		\\+25% to Fire Resistance
	)
	resisted = |remembered, area_level|
		Resistances.resisted(
			remembered,
			{ worn: [ring], now: at({ level: 12, area_level }), area_level: Ok(area_level) },
		)
	with_chaos = fire_and_cold.append({ damage: Chaos, percent: 0 })
	read = Read({ known: with_chaos, at: at({ level: 10, area_level: 12 }) })
	from_gear = |(fire, others)| [
		{ damage: Fire, percent: fire },
		{ damage: Cold, percent: others },
		{ damage: Lightning, percent: others },
	]
	[
		resisted(read, 12),
		resisted(GearChanged(Rings), 12),
		resisted(read, 35),
		resisted(NeverRead, 65),
	] == [
		{ known: fire_and_cold, enough: 30, source: Screen(Aged(AtLevel(10))) },
		{ known: from_gear((25, 0)), enough: 30, source: Gear },
		{ known: from_gear((5, -20)), enough: 30, source: Gear },
		{ known: from_gear((-35, -60)), enough: 75, source: Gear },
	]
}
