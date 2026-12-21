import pf.Overlay

import Age
import Color
import Fixture
import Item
import Level
import Play
import Skill
import Support
import Tooltip

## The skills in the game's skills window and on the screen where an uncut gem is spent, and which
## one the gem goes to.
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
				level = Tooltip.level_in(number) ? |_| NotARow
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

	## The level of an uncut support gem, from a name such as "Uncut Support Gem (level 1)".
	uncut_support_in : Str -> Try(U64, [NotUncut])
	uncut_support_in = |name|
		match name.with_ascii_lowercased() {
			"uncut support gem${_}level ${level}" => gem_level_in(level)
			_ => Err(NotUncut)
		}

	## How many supports of each attribute there's room for, from the bottom of the skills window,
	## such as "STR (2/3), DEX (1/1), INT (4/6)". Some of the numbers can be missed.
	support_room_in : List(Tooltip.Line) -> Support.Room
	support_room_in = |lines|
		match lines.find_first(|line| line.text.starts_with("SUPPORT GEM CAPACITY")) {
			Err(NotFound) => []
			Ok(label) => {
				is_in_row = |line| line.top > label.bottom and line.top < label.bottom + 100
				is_under = |line| line.right + 200 > label.left and line.left < label.right + 200
				words = lines.keep_if(|line| is_in_row(line) and is_under(line))
					.sort_by(|line| line.left)
					.join_map(|line| line.text.split_on(" "))
				words.map2(words.drop_first(1), support_room_from).keep_oks(|entry| entry)
			}
		}

	## What the screen for picking a support shows. The skill is named at its top, and what the gem
	## can't make is in grey.
	picking_screen : List(Tooltip.Line) -> Support.Screen
	picking_screen = |lines| {
		titles: lines.keep_if(|line| line.bottom <= title_bottom).map(|line| line.text),
		greyed: lines.keep_if(|line| is_grey(line.color)).map(|line| line.text),
	}

	## A skill that the uncut gem being spent can level, and the level it gets.
	Offer : { name : Str, to : U64 }

	## The skills that can be levelled, where an uncut gem is spent. Each has its name above its
	## levels, such as "Level 3 > Level 4", in which the arrow isn't always read.
	offers_in : List(Tooltip.Line) -> List(Offer)
	offers_in = |lines| {
		rows = Tooltip.join_rows(lines)
		rows.keep_oks(
			|row| {
				to = match row.text {
					"Level ${_}Level ${after}" => Tooltip.level_in(after)?
					_ => return Err(NotALevel)
				}
				named = rows.find_last(|other| is_right_above(other, row)) ? |_| NotALevel
				Ok({ name: named.text, to })
			},
		)
	}

	## The uncut gem being spent, going by what it can level.
	spent_on : List(Offer) -> Try(Uncut, [NothingOffered])
	spent_on = |offers|
		offers.keep_oks(
			|{ name, to, .. }| Skill.cut_from(name).map_ok(|{ gem, .. }| { gem, level: to }),
		)
			.first()
			.map_err(|_| NothingOffered)

	## How many levels the worn gear adds to skills, going by every line about that. Which of them
	## count for a skill isn't known.
	levels_from_gear : List(Item) -> U64
	levels_from_gear = |worn| {
		adds_levels = |stat|
			stat.pattern.with_ascii_lowercased().starts_with("+# to level of all ")
		worn.join_map(|item| item.stats)
			.keep_if(adds_levels)
			.map(|stat| stat.value.to_u64_wrap())
			.sum()
	}

	## Why a skill is the one to level: it's the first to use against the build's first case, it's
	## another to use against a case at the character's level, or it's only the next in the build's
	## order.
	Why : [UsedMost, UsedNow, NextInBuild]

	## What an uncut gem is for.
	Use : [Cut(Str), Level({ skill : Str, to : U64, why : Why })]

	## Which of the build's skills an uncut gem goes to: a new one the gem can cut that the build
	## uses by the character's level, or else one below the gem's level. The ones in the build's own
	## order to level come first, then the ones to use at the character's level, and then the rest.
	##
	## A skill used from level 1 doesn't count as new, since it can come with the character. Where
	## the gem is spent, what's offered there says which skills are below it. Anywhere else, a
	## raised level is taken to have everything the gear adds in it, and at least one.
	use_on :
		Uncut,
		{
			known : Known,
			offers : List(Offer),
			from_gear : U64,
			level : Level.Known,
			skills : List({ name : Str, from_level : U64, is_cut : Bool, ..others }),
			level_order : List(Str),
			play : Try(Play.Rotation, [NothingPlanned]),
		} -> Try(
			Use,
			[NotSeen, NoneBelow],
		)
	use_on = |{ gem, level: gem_level }, about| {
		{ known, offers, from_gear, level, skills, level_order, play } = about
		if known.is_empty() and offers.is_empty() {
			return Err(NotSeen)
		}
		row_of = |skill| known.find_first(|row| Skill.is_named_in(skill.name, row.name))
		is_offered = |skill| offers.any(|offer| Skill.is_same(skill.name, offer.name))
		is_new = |skill| !known.is_empty() and row_of(skill).is_err() and !is_offered(skill)
		is_below = |skill|
			if offers.is_empty() {
				row_of(skill).map_ok(|row| Gems.own_levels(row, from_gear).least < gem_level)
					?? False
			} else {
				is_offered(skill)
			}
		is_cut_from_gem = |skill| Skill.cut_from(skill.name).map_ok(|cut| cut.gem == gem) ?? False
		fits = |skill| skill.is_cut and is_cut_from_gem(skill)
		because = |why| |name| { name, why }
		named = level_order.map(because(NextInBuild))
			.concat(in_use(play))
			.concat(skills.map(|skill| skill.name).map(because(NextInBuild)))
		fitting = named.keep_oks(
			|{ name, why }|
				skills.find_first(|skill| Skill.is_same(skill.name, name) and fits(skill))
					.map_ok(|skill| { skill, why }),
		)
		can_cut = |skill| Skill.cut_from(skill.name).map_ok(|cut| cut.level <= gem_level) ?? False
		is_due = |skill| {
			is_used_by_now = level.map_ok(|now| skill.from_level <= now) ?? False
			is_used_by_now and skill.from_level > 1 and can_cut(skill)
		}
		match fitting.find_first(|{ skill, .. }| is_due(skill) and is_new(skill)) {
			Ok({ skill, .. }) => Ok(Cut(skill.name))
			Err(NotFound) => {
				below = fitting.find_first(|{ skill, .. }| is_below(skill)) ? |_| NoneBelow
				Ok(Level({ skill: below.skill.name, to: gem_level, why: below.why }))
			}
		}
	}

	## The lowest and highest level a skill's gem can have, without what the gear adds. A raised
	## level has at least one from the gear in it, and at most all it adds to any skill.
	own_levels : { level : U64, is_raised : Bool, ..others }, U64 -> { least : U64, most : U64 }
	own_levels = |{ level, is_raised, .. }, from_gear|
		if (is_raised) {
			least: level.minus_saturated(from_gear.max(1)).max(1),
			most: level.minus_saturated(1).max(1),
		} else {
			{ least: level, most: level }
		}

	## The skill to use a Jeweller's Orb on, the one after it, and how many support sockets the orb
	## gives a skill. It works on any skill that has fewer.
	Socketing : { skill : Str, next : Try(Str, [NoneNext]), sockets : U64 }

	## Which skills a Jeweller's Orb goes to, in the order they get more support sockets. How many
	## each has isn't known.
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
		is_there = |name| Gems.is_had(name, { known, level, skills })
		match support_order.keep_if(is_there) {
			[] => Err(NoneToSocket)
			[skill] => Ok({ skill, next: Err(NoneNext), sockets })
			[skill, next, ..] => Ok({ skill, next: Ok(next), sockets })
		}
	}

	## Whether the character has a skill. Until the skills window is seen, the ones the build uses
	## by the character's level are taken to be there.
	is_had :
		Str,
		{
			known : Known,
			level : Level.Known,
			skills : List({ name : Str, from_level : U64, ..others }),
		} -> Bool
	is_had = |name, { known, level, skills }| {
		is_used_by_now = |skill| level.map_ok(|now| skill.from_level <= now) ?? False
		if known.is_empty() {
			skills.any(|skill| Skill.is_same(skill.name, name) and is_used_by_now(skill))
		} else {
			known.any(|row| Skill.is_named_in(name, row.name))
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

## The titles of windows are above this.
title_bottom : U32
title_bottom = 340

is_grey : U32 -> Bool
is_grey = |color| {
	{ red, green, blue } = Color.channels(color)
	red.abs_diff(green) < 0x08 and green.abs_diff(blue) < 0x08
}

uncut_at : [SkillGem, SpiritGem], Str -> Try(Gems.Uncut, [NotUncut])
uncut_at = |gem, level_text| gem_level_in(level_text).map_ok(|level| { gem, level })

gem_level_in : Str -> Try(U64, [NotUncut])
gem_level_in = |level_text|
	U64.from_str(level_text.drop_suffix(")").trim()).map_err(|_| NotUncut)

## Reads an attribute and what's after it, such as "INT" and "(4/6)".
support_room_from :
	Str, Str -> Try({ attribute : Item.Attribute, used : U64, holds : U64 }, [NotRead])
support_room_from = |name, numbers| {
	attribute = match name {
		"STR" => Strength
		"DEX" => Dexterity
		"INT" => Intelligence
		_ => return Err(NotRead)
	}
	match numbers.drop_suffix(",") {
		"(${taken}/${most})" => {
			used = Tooltip.level_in(taken) ? |_| NotRead
			holds = Tooltip.level_in(most) ? |_| NotRead
			Ok({ attribute, used, holds })
		}
		_ => Err(NotRead)
	}
}

## The skills to use against the cases now, in order.
in_use : Try(Play.Rotation, [NothingPlanned]) -> List({ name : Str, why : Gems.Why })
in_use = |play|
	match play.map_ok(Play.used_against) {
		Ok([most, .. as others]) =>
			[{ name: most, why: UsedMost }].concat(others.map(|name| { name, why: UsedNow }))
		Ok([]) | Err(NothingPlanned) => []
	}

## Whether a line is centred right above another, as a name is above the levels.
is_right_above : Tooltip.Line, Tooltip.Line -> Bool
is_right_above = |above, line| {
	is_centred = (above.left + above.right).abs_diff(line.left + line.right) < 40
	is_centred and above.bottom <= line.top and line.top - above.bottom < line.bottom - line.top
}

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

expect ["Uncut Support Gem (level 1)", "UNCUT SUPPORT GEM (LEVEL 3)", "Uncut Skill Gem (level 2)"]
	.map(Gems.uncut_support_in) == [Ok(1), Ok(3), Err(NotUncut)]

# The room for supports is read with a number missing, whichever words were found together. More
# can be in use than there's room for.
expect {
	room = |rows| Gems.support_room_in(window.concat(Fixture.lines(rows)))
	dexterity_unread =
		\\740|2682|961|2736|218|216|205|STR (2/3),
		\\1233|2682|1314|2722|223|220|209|INT
		\\984|2683|1073|2722|221|218|208|DEX
		\\1334|2683|1437|2736|131|122|96|(4/6)
		\\140|3046|630|3105|221|218|208|Toggle Weapon Set
	read_together =
		\\740|2682|1180|2736|218|216|205|STR (2/1), DEX
		\\1233|2682|1437|2722|223|220|209|INT (3/5)
	[room(dexterity_unread), room(read_together), room("")] == [
		[
			{ attribute: Strength, used: 2, holds: 3 },
			{ attribute: Intelligence, used: 4, holds: 6 },
		],
		[
			{ attribute: Strength, used: 2, holds: 1 },
			{ attribute: Intelligence, used: 3, holds: 5 },
		],
		[],
	]
}

## Three skills that can be levelled and one that can't, where an uncut gem is spent.
offer_lines : Str
offer_lines =
	\\3730|692|3920|727|228|206|152|UNEARTH
	\\3705|734|3947|764|156|156|226|Level 3 Level 4
	\\4188|692|4430|727|228|206|152|CONTAGION
	\\4189|734|4312|764|167|167|168|Level 3 >
	\\4326|734|4431|764|156|156|226|Level 4
	\\3954|1032|4182|1067|226|205|150|BONE CAGE
	\\3947|1074|4189|1104|156|156|226|Level 3 > Level 4
	\\3878|1372|4258|1408|227|206|151|RAVENOUS SWARM
	\\4017|1414|4120|1443|167|167|167|Level 4

expect Gems.offers_in(Fixture.lines(offer_lines)) == [
	{ name: "UNEARTH", to: 4 },
	{ name: "CONTAGION", to: 4 },
	{ name: "BONE CAGE", to: 4 },
]

# Levels without a name right above them aren't taken for the skill over them.
expect {
	unnamed = offer_lines.replace_each("3954|1032|4182|1067|226|205|150|BONE CAGE", "")
	Gems.offers_in(Fixture.lines(unnamed)).map(|offer| offer.name) == ["UNEARTH", "CONTAGION"]
}
expect {
	in_one_column =
		\\3954|1032|4182|1067|226|205|150|BONE CAGE
		\\3947|1414|4189|1444|156|156|226|Level 3 > Level 4
	Gems.offers_in(Fixture.lines(in_one_column)) == []
}

# The gem that's spent is the kind that makes what it can level.
expect [["Ravenous Swarm"], ["Skeletal Warrior", "BONE CAGE"], []]
	.map(|names| Gems.spent_on(names.map(|name| { name, to: 5 }))) == [
	Ok({ gem: SpiritGem, level: 5 }),
	Ok({ gem: SkillGem, level: 5 }),
	Err(NothingOffered),
]

# Each line on the gear adds its levels, however it's written.
expect {
	wand =
		\\Item Class: Wands
		\\Rarity: Rare
		\\Doom Song
		\\Bone Wand
		\\--------
		\\+2 to Level of All Physical Spell Skills (fractured)
		\\20% increased Mana Regeneration Rate
	amulet = wand.replace_each("+2 to Level of All", "+1 to Level of all")
	added_by = |worn| Gems.levels_from_gear(worn.map(Fixture.item))
	[added_by([]), added_by([wand]), added_by([wand, amulet])] == [0, 2, 3]
}

use_at : Str, { level : Level.Known, rows : List(Str) } -> Try(Gems.Use, [NotSeen, NoneBelow])
use_at = |gem_name, { level, rows }| use_with(gem_name, { level, rows, offers: [], from_gear: 0 })

use_with :
	Str,
	{
		level : Level.Known,
		rows : List(Str),
		offers : List(Str),
		from_gear : U64,
	} -> Try(Gems.Use, [NotSeen, NoneBelow])
use_with = |gem_name, { level, rows, offers, from_gear }| {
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
	offered = offers.map(|name| { name, to: uncut.level })
	Gems.use_on(
		uncut,
		{
			known,
			offers: offered,
			from_gear,
			level,
			skills: test_skills,
			level_order: [],
			play: Err(NothingPlanned),
		},
	)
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
	Ok(Level({ skill: "Unearth", to: 3, why: NextInBuild })),
	Ok(Cut("BoneCage")),
	Ok(Cut("BoneCage")),
]
expect use_at("Uncut Skill Gem (level 2)", { level: Ok(6), rows: ["LVL:I UNEARTH"] }) == Ok(
	Level({ skill: "Unearth", to: 2, why: NextInBuild }),
)

# A skill used from the start isn't new, even when it isn't in the window.
expect use_at("Uncut Skill Gem (level 2)", { level: Ok(3), rows: ["LVL:I BONE CAGE"] }) == Ok(
	Level({ skill: "BoneCage", to: 2, why: NextInBuild }),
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
) == Ok(Level({ skill: "BoneCage", to: 5, why: NextInBuild }))
expect use_at(
	"Uncut Skill Gem (level 4)",
	{ level: Ok(8), rows: ["LVL:5 UNEARTH", "LVL:I SKELETAL WARRIOR MINION", "LVL:5 BONE CAGE"] },
) == Err(NoneBelow)

# Gear that adds two levels leaves Bone Cage at 3 here, and one that isn't raised as it was.
expect [1, 2, 9].map(
	|from_gear| use_with(
		"Uncut Skill Gem (level 4)",
		{ level: Ok(8), rows: ["LVL:4 UNEARTH", "LVL:5 BONE CAGE"], offers: [], from_gear },
	),
) == [
	Err(NoneBelow),
	Ok(Level({ skill: "BoneCage", to: 4, why: NextInBuild })),
	Ok(Level({ skill: "BoneCage", to: 4, why: NextInBuild })),
]

# Where the gem is spent, only what's offered can be levelled, whatever the skills window showed.
# A skill the build needs by now still comes first, but only once that window has been seen.
expect {
	spent = |rows, offers|
		use_with("Uncut Skill Gem (level 4)", { level: Ok(8), rows, offers, from_gear: 0 })
	[
		spent(["LVL:2 UNEARTH", "LVL:5 BONE CAGE"], ["BONE CAGE"]),
		spent([], ["UNEARTH"]),
		spent(["LVL:2 UNEARTH"], ["UNEARTH"]),
		spent(["LVL:2 UNEARTH"], ["BONE CAGE"]),
		spent([], ["SPARK"]),
	] == [
		Ok(Level({ skill: "BoneCage", to: 4, why: NextInBuild })),
		Ok(Level({ skill: "Unearth", to: 4, why: NextInBuild })),
		Ok(Cut("BoneCage")),
		Ok(Level({ skill: "BoneCage", to: 4, why: NextInBuild })),
		Err(NoneBelow),
	]
}

## Which skill a gem of level 3 goes to, when the window shows these at level 2.
levelled_first :
	{
		level_order : List(Str),
		against : List(List(Str)),
		rows : List(Str),
	} -> Try(Gems.Use, [NotSeen, NoneBelow])
levelled_first = |{ level_order, against, rows }| {
	planned_case = |skills|
		{
			what: "Packs",
			seen_as: Err(Unsaid),
			use: skills.map(|skill| { skill, how: Err(Unsaid) }),
		}
	Gems.use_on(
		{ gem: SkillGem, level: 3 },
		{
			known: rows.map(|name| { name, level: 2, is_raised: False, seen_at: at_level(8) }),
			offers: [],
			from_gear: 0,
			level: Ok(8),
			skills: ["Unearth", "Contagion", "BoneCage", "Spark"].map(
				|name| { name, from_level: if (name == "Spark") 7 else 1, is_cut: True },
			),
			level_order,
			play: Ok({ rule: Err(Unsaid), against: against.map(planned_case), others: [] }),
		},
	)
}

# The skill to use first against the first case comes first, then the others to use against any case
# in the order they first come, and then the build's order. One that comes with gear is passed over.
expect {
	rows = ["UNEARTH", "CONTAGION", "BONE CAGE", "SPARK"]
	first = |against| levelled_first({ level_order: [], against, rows })
	[
		first([["Bone Cage", "Contagion"]]),
		first([["Bone Blast", "Contagion"], ["Bone Cage"]]),
		first([["Bone Blast"], ["Bone Cage"]]),
		first([["Bone Blast"], ["Bone Blast", "Contagion"], ["Bone Cage"]]),
		first([["Bone Blast"]]),
	] == [
		Ok(Level({ skill: "BoneCage", to: 3, why: UsedMost })),
		Ok(Level({ skill: "Contagion", to: 3, why: UsedNow })),
		Ok(Level({ skill: "BoneCage", to: 3, why: UsedNow })),
		Ok(Level({ skill: "Contagion", to: 3, why: UsedNow })),
		Ok(Level({ skill: "Unearth", to: 3, why: NextInBuild })),
	]
}

# The build's own order comes before what's used now, and a new skill before any to level.
expect {
	first = |rows|
		levelled_first({ level_order: ["Contagion"], against: [["Bone Cage"]], rows })
	[first(["UNEARTH", "CONTAGION", "BONE CAGE", "SPARK"]), first(["CONTAGION", "BONE CAGE"])] == [
		Ok(Level({ skill: "Contagion", to: 3, why: NextInBuild })),
		Ok(Cut("Spark")),
	]
}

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
