import pf.Overlay

import Tooltip

## Reads the resistances on the character screen, and says what to aim for.
Resistances :: [].{

	## A kind of damage that can be resisted.
	Damage : [Fire, Cold, Lightning, Chaos]

	## The resistances that could be read, as percentages that can be below 0.
	Known : List({ damage : Damage, percent : I64 })

	## The resistances on the character screen, if it's open. The stats list names each one, so it
	## comes first. It can be scrolled away, and the numbers under the icons can be missed, so
	## either one fills in for the other.
	read : List(Tooltip.Line) -> Try(Known, [NotShown])
	read = |lines| {
		label = lines.find_first(is_label) ? |_| NotShown
		under_icons = lines.keep_if(|line| is_under(line, label))
		resistance_of = |damage, column| {
			from_list = match list_row(lines, { damage, label }) {
				Ok(row) => percent_in_row(row.value)
				Err(NotFound) => Err(NotRead)
			}
			percent = from_list.on_err(|_| percent_under_icon(under_icons, { column, label }))
			percent.map_ok(|known| { damage, percent: known })
		}
		Ok(damage_types.map_with_index(resistance_of).keep_oks(|known| known))
	}

	## The kind of damage the game names so.
	damage_named : Str -> Try(Damage, [UnknownDamage])
	damage_named = |name|
		Resistances.damage_types.find_first(|damage| Resistances.damage_name(damage) == name)
			.map_err(|_| UnknownDamage)

	## A kind of damage as the game names it.
	damage_name : Damage -> Str
	damage_name = |damage|
		match damage {
			Fire => "Fire"
			Cold => "Cold"
			Lightning => "Lightning"
			Chaos => "Chaos"
		}

	## The rows of the stats list whose number is missing. Read by itself, such a row gives numbers
	## that are missed when the whole screen is read. The frame on the right of the list can stop
	## them being read, so the area stops short of it, with the numbers that matter.
	unclear_rows : List(Tooltip.Line) -> List(Overlay.ScreenArea)
	unclear_rows = |lines|
		match lines.find_first(is_label) {
			Err(_) => []
			Ok(label) =>
				damage_types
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
	update : Known, Known -> Known
	update = |before, just_read|
		damage_types.keep_oks(
			|damage| just_read.find_first(|known| known.damage == damage).on_err(
				|_| before.find_first(|known| known.damage == damage),
			),
		)

	## In the order the character screen shows them.
	damage_types : List(Damage)
	damage_types = [Fire, Cold, Lightning, Chaos]

	## The lowest of fire, cold and lightning resistance, as long as they're under the cap.
	to_raise : Known -> List(Damage)
	to_raise = |known|
		match Resistances.lowest(known) {
			Ok({ damages, percent }) if percent < cap => damages
			_ => []
		}

	## The fire, cold or lightning resistances that are lowest. Chaos resistance is left out,
	## because guides call it nice to have, but not expected.
	lowest : Known -> Try({ damages : List(Damage), percent : I64 }, [NoneKnown])
	lowest = |known| {
		elemental = known.drop_if(|{ damage, .. }| damage == Chaos)
		least = elemental.map(|{ percent, .. }| percent).min() ? |_| NoneKnown
		Ok({
			damages: elemental.keep_if(|{ percent, .. }| percent == least)
				.map(|{ damage, .. }| damage),
			percent: least,
		})
	}

	## The least fire, cold and lightning resistance to have in an area of this level, and where
	## that is. Maxroll's defence guide for 1.0 says to stay above 30% in the campaign, and that
	## maps are balanced around the 75% cap: https://maxroll.gg/poe2/getting-started/defence-guide.
	## Maps start at area level 65, with the first tier of waystones.
	target : U64 -> { percent : I64, place : Str }
	target = |area_level|
		if (area_level >= 65) { percent: cap, place: "in maps" } else {
			percent: 30,
			place: "in the campaign",
		}
}

## The most that fire, cold or lightning resistance can be, unless something raises it.
cap : I64
cap = 75

is_under : Tooltip.Line, Tooltip.Line -> Bool
is_under = |line, label| line.top >= label.bottom and line.top < label.bottom + 120

## The number under an icon, which is the first one if there are more.
percent_under_icon :
	List(Tooltip.Line), { column : U64, label : Tooltip.Line } -> Try(I64, [NotRead])
percent_under_icon = |under_icons, { column, label }| {
	middle = center_of(label).to_i64() + (column.to_i64_wrap() * 2 - 3) * icon_spacing // 2
	near =
		under_icons.find_first(|line| center_of(line).to_i64().abs_diff(middle) < 90) ? |_| NotRead
	first_percent(near.text)
}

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
	{ damage : Resistances.Damage, label : Tooltip.Line } -> Try(
		{ name : Tooltip.Line, value : Str },
		[NotFound],
	)
list_row = |lines, { damage, label }| {
	named = "${Resistances.damage_name(damage)} Resistance"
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

percents : Try(Known, [NotShown]) -> List(I64)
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

# Chaos is never named as lowest, even when it's below the rest or the only one known.
expect Resistances.lowest([
	{ damage: Fire, percent: 6 },
	{ damage: Cold, percent: 18 },
	{ damage: Lightning, percent: 0 },
	{ damage: Chaos, percent: -20 },
]) == Ok({
	damages: [Lightning],
	percent: 0,
})
expect Resistances.lowest([{ damage: Chaos, percent: 0 }]) == Err(NoneKnown)

# At the cap, more does nothing.
expect [74, 75].map(|percent| Resistances.to_raise([{ damage: Fire, percent }])) == [[Fire], []]
expect Resistances.lowest([
	{ damage: Fire, percent: 0 },
	{ damage: Lightning, percent: 0 },
	{ damage: Chaos, percent: 0 },
]) == Ok({
	damages: [Fire, Lightning],
	percent: 0,
})

expect [64, 65].map(|level| Resistances.target(level).percent) == [30, 75]

expect ["Fire", "Cold", "Lightning", "Chaos", "Physical"].map(Resistances.damage_named) == [
	Ok(Fire),
	Ok(Cold),
	Ok(Lightning),
	Ok(Chaos),
	Err(UnknownDamage),
]
