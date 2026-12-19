import pf.Overlay

import Age
import Color
import Level
import Skill
import Tooltip

## The skills in the game's skills window, and which one an uncut gem goes to.
Gems :: [].{

	## A row of the skills window, such as "LVL:5 BONE CAGE". A level that gear raises is blue.
	Row : { name : Str, level : U64, is_raised : Bool, area : Overlay.ScreenArea }

	## The rows in the text of the skills window. A name can be read apart from its level, and the
	## digit 1 as "I".
	rows_in : List(Tooltip.Line) -> List(Row)
	rows_in = |lines| {
		lines.keep_oks(
			|line| {
				after_label = line.text.drop_prefix("LVL")
					.trim_start()
					.drop_prefix(":")
					.trim_start()
				if after_label == line.text {
					return Err(NotARow)
				}
				{ number, name } = match after_label.trim_end() {
					"${number_text} ${name_text}" => {
						number: number_text,
						name: Ok(name_text.trim()),
					}
					alone => { number: alone, name: Err(ReadApart) }
				}
				level = U64.from_str(
					number.replace_each("I", "1").replace_each("l", "1").replace_each("O", "0"),
				) ? |_| NotARow
				{ whole_name, right } = match name {
					Ok(read) => { whole_name: read, right: line.right }
					Err(ReadApart) => {
						beside = name_beside(line, lines) ? |_| NotARow
						{ whole_name: beside.text, right: beside.right }
					}
				}
				Ok({
					name: whole_name,
					level,
					is_raised: is_blue(line.color),
					area: {
						left: line.left,
						top: line.top,
						right,
						bottom: line.bottom,
					},
				})
			},
		)
	}

	## Each skill's level when its row was last seen. The ones seen last come last.
	Known : List({ name : Str, level : U64, is_raised : Bool, seen_at : Age.Moment })

	## Keeps the level of a skill that wasn't read this time, which can be scrolled out of sight.
	remember : Known, { rows : List(Row), now : Age.Moment } -> Known
	remember = |known, { rows, now }| {
		seen = rows.map(|{ name, level, is_raised, .. }| { name, level, is_raised, seen_at: now })
		known.drop_if(|old| seen.any(|row| row.name == old.name)).concat(seen)
	}

	## How old the level of one of the build's skills is.
	level_age : Known, { skill : Str, now : Age.Moment } -> Age.Known
	level_age = |known, { skill, now }|
		age_at(known.find_first(|row| Skill.is_named_in(skill, row.name)), now)

	## How long ago the skills window was last seen, which tells what isn't in it.
	window_age : Known, Age.Moment -> Age.Known
	window_age = |known, now| age_at(known.last(), now)

	## An uncut gem, from a name such as "Uncut Skill Gem (level 2)".
	Uncut : { gem : [SkillGem, SpiritGem], level : U64 }

	## Which uncut gem a name such as "Uncut Skill Gem (level 2)" is.
	uncut_in : Str -> Try(Uncut, [NotUncut])
	uncut_in = |name|
		match name.with_ascii_lowercased() {
			"uncut skill gem${_}level ${level}" => uncut_at(SkillGem, level)
			"uncut spirit gem${_}level ${level}" => uncut_at(SpiritGem, level)
			_ => Err(NotUncut)
		}

	## What an uncut gem is for.
	Use : [Cut(Str), Level({ skill : Str, to : U64 })]

	## Which of the build's skills an uncut gem goes to, in the build's order: a new one the gem can
	## cut that the build uses by the character's level, or else one below the gem's level. A skill
	## used from level 1 doesn't count as new, since it can come with the character. A raised level
	## is taken to be one above the gem's own.
	use_on :
		Uncut,
		{
			known : Known,
			level : Level.Known,
			skills : List({ name : Str, from_level : U64, is_cut : Bool, ..others }),
		} -> Try(
			Use,
			[NotSeen, NoneBelow],
		)
	use_on = |{ gem, level: gem_level }, { known, level, skills }| {
		if known.is_empty() {
			return Err(NotSeen)
		}
		row_of = |skill| known.find_first(|row| Skill.is_named_in(skill.name, row.name))
		is_cut_from_gem = |skill| Skill.cut_from(skill.name).map_ok(|cut| cut.gem == gem) ?? False
		fitting = skills.keep_if(|skill| skill.is_cut and is_cut_from_gem(skill))
		can_cut = |skill| Skill.cut_from(skill.name).map_ok(|cut| cut.level <= gem_level) ?? False
		is_due = |skill| {
			is_used_by_now = level.map_ok(|now| skill.from_level <= now) ?? False
			is_used_by_now and skill.from_level > 1 and can_cut(skill)
		}
		match fitting.find_first(|skill| is_due(skill) and row_of(skill).is_err()) {
			Ok(skill) => Ok(Cut(skill.name))
			Err(NotFound) => {
				below = fitting.find_first(
					|skill| row_of(skill).map_ok(|row| own_level(row) < gem_level) ?? False,
				) ? |_| NoneBelow
				Ok(Level({ skill: below.name, to: gem_level }))
			}
		}
	}

	## The skill to use a Jeweller's Orb on, the one after it, and how many support sockets the orb
	## gives a skill. It works on any skill that has fewer.
	Socketing : { skill : Str, next : Try(Str, [NoneNext]), sockets : U64 }

	## Which skills a Jeweller's Orb goes to, in the order they get more support sockets. How many
	## each has isn't known. Until the skills window is seen, the skills the build uses by the
	## character's level are taken to be there.
	socket_on :
		Str,
		{
			support_order : List(Str),
			known : Known,
			level : Level.Known,
			skills : List({ name : Str, from_level : U64, ..others }),
		} -> Try(
			Socketing,
			[NotAJewellersOrb, NoneToSocket],
		)
	socket_on = |orb_name, { support_order, known, level, skills }| {
		sockets = sockets_from(orb_name)?
		is_used_by_now = |skill| level.map_ok(|now| skill.from_level <= now) ?? False
		is_there = |name|
			if known.is_empty() {
				skills.any(|skill| Skill.is_same(skill.name, name) and is_used_by_now(skill))
			} else {
				known.any(|row| Skill.is_named_in(name, row.name))
			}
		match support_order.keep_if(is_there) {
			[] => Err(NoneToSocket)
			[skill] => Ok({ skill, next: Err(NoneNext), sockets })
			[skill, next, ..] => Ok({ skill, next: Ok(next), sockets })
		}
	}

	## Where the skill's row is.
	row_for : Str, List(Row) -> Try(Overlay.ScreenArea, [NotInSight])
	row_for = |skill, rows|
		rows.find_first(|row| Skill.is_named_in(skill, row.name))
			.map_ok(|row| row.area)
			.map_err(|_| NotInSight)
}

## An uncut gem for a higher level comes about every other level.
age_at : Try({ seen_at : Age.Moment, ..others }, _), Age.Moment -> Age.Known
age_at = |row, now| {
	read_at = row.map_ok(|{ seen_at, .. }| seen_at).map_err(|_| NeverRead)
	Age.of(read_at, { now, levels_it_lasts: 2 })
}

## The name on the same row, read apart from its level.
name_beside : Tooltip.Line, List(Tooltip.Line) -> Try(Tooltip.Line, [NotFound])
name_beside = |line, lines| {
	middle = |other| (other.top + other.bottom) // 2
	is_close_after = |other|
		other.left > line.right and other.left - line.right < (line.bottom - line.top) * 2
	is_next = |other|
		is_close_after(other) and middle(other) >= line.top and middle(other) <= line.bottom
	lines.find_first(is_next)
}

is_blue : U32 -> Bool
is_blue = |color| {
	{ red, blue, .. } = Color.channels(color)
	blue > red + 0x20
}

uncut_at : [SkillGem, SpiritGem], Str -> Try(Gems.Uncut, [NotUncut])
uncut_at = |gem, level_text| {
	level = U64.from_str(level_text.drop_suffix(")").trim()) ? |_| NotUncut
	Ok({ gem, level })
}

own_level : { level : U64, is_raised : Bool, ..others } -> U64
own_level = |{ level, is_raised, .. }| if (is_raised and level > 1) level - 1 else level

sockets_from : Str -> Try(U64, [NotAJewellersOrb])
sockets_from = |orb_name|
	match orb_name {
		"Lesser Jeweller's Orb" => Ok(3)
		"Greater Jeweller's Orb" => Ok(4)
		"Perfect Jeweller's Orb" => Ok(5)
		_ => Err(NotAJewellersOrb)
	}

## The skills window as it was read, with one level that gear raises.
window : List(Tooltip.Line)
window = [
	{ text: "SKILLS", left: 2478, top: 262, right: 2644, bottom: 310, color: 0xeaeabf },
	{ text: "LVL:3 BONE BLAST", left: 558, top: 625, right: 986, bottom: 670, color: 0xa5a4ea },
	{ text: "DPS:", left: 1518, top: 627, right: 1616, bottom: 665, color: 0xb8ac7a },
	{
		text: "LVL:I SKELETAL WARRIOR MINION",
		left: 558,
		top: 929,
		right: 1337,
		bottom: 974,
		color: 0xc9be94,
	},
	{ text: "LVL: 4", left: 558, top: 1841, right: 694, bottom: 1886, color: 0xa3a2ed },
	{ text: "DPS: 110.3", left: 1518, top: 1842, right: 1755, bottom: 1888, color: 0xdbd7ca },
	{ text: "BONE CAGE", left: 734, top: 1842, right: 976, bottom: 1879, color: 0xb6aa79 },
	{
		text: "SUPPORT GEM CAPACITY:",
		left: 793,
		top: 2603,
		right: 1387,
		bottom: 2643,
		color: 0xaeae8d,
	},
]

expect Gems.rows_in(window) == [
	{
		name: "BONE BLAST",
		level: 3,
		is_raised: True,
		area: { left: 558, top: 625, right: 986, bottom: 670 },
	},
	{
		name: "SKELETAL WARRIOR MINION",
		level: 1,
		is_raised: False,
		area: { left: 558, top: 929, right: 1337, bottom: 974 },
	},
	{
		name: "BONE CAGE",
		level: 4,
		is_raised: True,
		area: { left: 558, top: 1841, right: 976, bottom: 1886 },
	},
]

# A space after a level that was read apart from its name isn't the name.
expect {
	spaced = window.map(|line| if (line.text == "LVL: 4") { ..line, text: "LVL: 4 " } else line)
	Gems.rows_in(spaced) == Gems.rows_in(window)
}

# A level whose name wasn't read anywhere says nothing.
expect Gems.rows_in(window.drop_if(|line| line.text == "BONE CAGE")).map(|row| row.name) == [
	"BONE BLAST",
	"SKELETAL WARRIOR MINION",
]

# Another look can miss a row, or show it with a new level.
expect {
	after_window.map(|row| row.level) == [3, 1, 5]
}

## What's remembered after the whole window was seen at level 8, and only one skill at level 10.
after_window : Gems.Known
after_window = {
	whole = Gems.remember([], { rows: Gems.rows_in(window), now: at_level(8) })
	row = {
		name: "BONE CAGE",
		level: 5,
		is_raised: True,
		area: { left: 0, top: 0, right: 0, bottom: 0 },
	}
	Gems.remember(whole, { rows: [row], now: at_level(10) })
}

at_level : U64 -> Age.Moment
at_level = |level| { level: Ok(level), area_level: Err(Unsure), day: Err(Untold) }

# A skill's level is as old as the last look at its row, and what's not in the window as old as the
# last look at any.
expect {
	now = at_level(11)
	level_age = |skill| Gems.level_age(after_window, { skill, now })
	[level_age("BoneCage"), level_age("Bone Blast"), level_age("Unearth")] == [
		Aged(AtLevel(10)),
		Old(AtLevel(8)),
		NeverRead,
	]
}
expect [10, 11, 12].map(|level| Gems.window_age(after_window, at_level(level))) == [
	Fresh,
	Aged(AtLevel(10)),
	Old(AtLevel(10)),
]

expect {
	names = [
		"Uncut Skill Gem (level 2)",
		"UNCUT SPIRIT GEM (LEVEL 10)",
		"Uncut Support Gem (level 1)",
		"Orb of Transmutation",
	]
	names.map(Gems.uncut_in) == [
		Ok({ gem: SkillGem, level: 2 }),
		Ok({ gem: SpiritGem, level: 10 }),
		Err(NotUncut),
		Err(NotUncut),
	]
}

use_at : Str, { level : Level.Known, rows : List(Str) } -> Try(Gems.Use, [NotSeen, NoneBelow])
use_at = |gem_name, { level, rows }| {
	lines = rows.map(
		|text| {
			text,
			left: 558,
			top: 625,
			right: 986,
			bottom: 670,
			color: if (text.contains("BONE CAGE")) 0xa5a4ea else 0xd8d1b7,
		},
	)
	known = Gems.remember([], { rows: Gems.rows_in(lines), now: at_level(8) })
	uncut = Gems.uncut_in(gem_name) ? |_| NotSeen
	Gems.use_on(uncut, { known, level, skills: test_skills })
}

test_skills : List({ name : Str, from_level : U64, is_cut : Bool })
test_skills = [
	{ name: "Unearth", from_level: 1, is_cut: True },
	{ name: "Skeletal Warrior", from_level: 1, is_cut: False },
	{ name: "BoneCage", from_level: 6, is_cut: True },
	{ name: "RavenousSwarm", from_level: 10, is_cut: True },
	{ name: "Exsanguinate", from_level: 1, is_cut: True },
]

# A skill that isn't cut from a gem can't be levelled with one either.
expect use_at(
	"Uncut Skill Gem (level 3)",
	{ level: Ok(8), rows: ["LVL:5 UNEARTH", "LVL:5 BONE CAGE", "LVL:2 EXSANGUINATE"] },
) == Err(NoneBelow)

# Until the window is seen, the skills' levels aren't known.
expect use_at("Uncut Skill Gem (level 3)", { level: Ok(8), rows: [] }) == Err(NotSeen)

# A new skill comes first once the build uses it and the gem can cut it, and a skill gem can't make
# a spirit one.
expect [Ok(5), Ok(6), Ok(100)]
	.map(|level| use_at("Uncut Skill Gem (level 3)", { level, rows: ["LVL:2 UNEARTH"] })) == [
	Ok(Level({ skill: "Unearth", to: 3 })),
	Ok(Cut("BoneCage")),
	Ok(Cut("BoneCage")),
]
expect use_at("Uncut Skill Gem (level 2)", { level: Ok(6), rows: ["LVL:I UNEARTH"] }) == Ok(
	Level({ skill: "Unearth", to: 2 }),
)

# A skill used from the start isn't new, even when it isn't in the window.
expect use_at("Uncut Skill Gem (level 2)", { level: Ok(3), rows: ["LVL:I BONE CAGE"] }) == Ok(
	Level({ skill: "BoneCage", to: 2 }),
)
expect use_at(
	"Uncut Spirit Gem (level 4)",
	{ level: Ok(10), rows: ["LVL:2 UNEARTH", "LVL:3 BONE CAGE"] },
) == Ok(Cut("RavenousSwarm"))

# A skill at the gem's level or above it, or that comes with gear, is skipped. Gear raises Bone Cage
# to 5 here, from 4.
expect use_at(
	"Uncut Skill Gem (level 5)",
	{ level: Ok(8), rows: ["LVL:5 UNEARTH", "LVL:I SKELETAL WARRIOR MINION", "LVL:5 BONE CAGE"] },
) == Ok(Level({ skill: "BoneCage", to: 5 }))
expect use_at(
	"Uncut Skill Gem (level 4)",
	{ level: Ok(8), rows: ["LVL:5 UNEARTH", "LVL:I SKELETAL WARRIOR MINION", "LVL:5 BONE CAGE"] },
) == Err(NoneBelow)

# The character's level isn't known yet.
expect use_at(
	"Uncut Skill Gem (level 3)",
	{ level: Err(UnknownLevel), rows: ["LVL:3 UNEARTH"] },
) == Err(NoneBelow)

socket_at :
	Str,
	{ level : Level.Known, rows : List(Str) } -> Try(
		Gems.Socketing,
		[NotAJewellersOrb, NoneToSocket],
	)
socket_at = |orb_name, { level, rows }|
	Gems.socket_on(
		orb_name,
		{
			support_order: ["Ravenous Swarm", "Bone Blast", "Bone Cage", "Unearth"],
			known: rows.map(|name| { name, level: 1, is_raised: False, seen_at: at_level(8) }),
			level,
			skills: test_skills,
		},
	)

# A Jeweller's Orb goes to the first skills in the order that are in the skills window, whatever the
# character's level. One that comes with gear doesn't have to be one of the build's gems.
expect socket_at("Lesser Jeweller's Orb", { level: Ok(1), rows: ["UNEARTH", "BONE CAGE"] }) == Ok(
	{ skill: "Bone Cage", next: Ok("Unearth"), sockets: 3 },
)
expect socket_at("Lesser Jeweller's Orb", { level: Ok(1), rows: ["UNEARTH", "BONE BLAST"] }) == Ok(
	{ skill: "Bone Blast", next: Ok("Unearth"), sockets: 3 },
)
expect socket_at("Lesser Jeweller's Orb", { level: Ok(12), rows: ["UNEARTH"] }) == Ok(
	{ skill: "Unearth", next: Err(NoneNext), sockets: 3 },
)
expect socket_at("Lesser Jeweller's Orb", { level: Ok(12), rows: ["CONTAGION"] }) == Err(
	NoneToSocket,
)

# Until the window is seen, it goes to the first ones the build uses by the character's level.
expect [Ok(9), Ok(10), Err(UnknownLevel)]
	.map(|level| socket_at("Lesser Jeweller's Orb", { level, rows: [] })) == [
	Ok({ skill: "Bone Cage", next: Ok("Unearth"), sockets: 3 }),
	Ok({ skill: "Ravenous Swarm", next: Ok("Bone Cage"), sockets: 3 }),
	Err(NoneToSocket),
]

# Each kind of Jeweller's Orb gives a skill more sockets than the last.
expect ["Lesser", "Greater", "Perfect", "Other"]
	.map(|kind| socket_at("${kind} Jeweller's Orb", { level: Ok(1), rows: ["UNEARTH"] }))
	.map(|found| found.map_ok(|{ sockets, .. }| sockets)) == [
	Ok(3),
	Ok(4),
	Ok(5),
	Err(NotAJewellersOrb),
]

expect Gems.row_for("BoneCage", Gems.rows_in(window)) == Ok({
	left: 558,
	top: 1841,
	right: 976,
	bottom: 1886,
})
