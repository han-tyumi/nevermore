import Age
import Fixture
import Gems
import Item
import Skill
import Support
import Tooltip

## Reads the stash's gem tab, and remembers the gems that were pointed at in it.
GemTab :: [].{

	## The levels that have a gem in the tab, going by its headings. It has one for each, with the
	## highest level first. From one level up, none can have been missed.
	Listing : { levels : List(U64), whole_from : Try(U64, [Unsure]) }

	## Reads the headings, if the tab is open. Its name can be anything, so it's known by the
	## buttons above the gems. A tooltip can cover the headings below the gem that's pointed at, or
	## just their numbers.
	read : List(Tooltip.Line) -> Try(Listing, [NotOpen])
	read = |lines| {
		has_button = |name| lines.any(|line| line.text == name)
		if !has_button("RESERVE") or !has_button("UNCUT") {
			return Err(NotOpen)
		}
		if lines.any(counts_none) {
			return Ok({ levels: [], whole_from: Ok(0) })
		}
		{ levels, last_top, is_sure } =
			lines.keep_if(is_heading).sort_by(|line| line.top).fold(
				{ levels: [], last_top: Err(NoneYet), is_sure: True },
				|above, heading|
					match Tooltip.level_in(heading.text.drop_prefix("LEVEL")) {
						Ok(level) if above.is_sure and follows(above, { heading, level }) => {
							levels: above.levels.append(level),
							last_top: Ok(heading.top),
							is_sure: True,
						}
						_ => { ..above, is_sure: False }
					},
			)
		ends_in_sight = last_top.map_ok(|top| top < lowest_last_heading) ?? False
		whole_from = if (is_sure and ends_in_sight) Ok(0) else levels.last().map_err(|_| Unsure)
		Ok({ levels, whole_from })
	}

	## An uncut gem of a level, or a support that's already made.
	Gem : [UncutSkill(U64), UncutSpirit(U64), UncutSupport(U64), MadeSupport(Str)]

	## Which gem an item is.
	gem_in : Item -> Try(Gem, [NotAGem])
	gem_in = |item|
		match (Gems.uncut_in(item.name), Gems.uncut_support_in(item.name)) {
			(Ok({ gem: SkillGem, level }), _) => Ok(UncutSkill(level))
			(Ok({ gem: SpiritGem, level }), _) => Ok(UncutSpirit(level))
			(_, Ok(level)) => Ok(UncutSupport(level))
			_ if item.class == SupportGems => Ok(MadeSupport(item.name))
			_ => Err(NotAGem)
		}

	## The gem as an item, to judge it like one in the bag.
	item_for : Gem -> Try(Item, [NotAnItem])
	item_for = |gem| {
		uncut = |kind, level|
			"Item Class: Uncut Gems\nRarity: Currency\nUncut ${kind} Gem (level ${level.to_str()})"
		Item.parse(
			match gem {
				UncutSkill(level) => uncut("Skill", level)
				UncutSpirit(level) => uncut("Spirit", level)
				UncutSupport(level) => uncut("Support", level)
				MadeSupport(name) => "Item Class: Support Gems\nRarity: Gem\n${name}"
			},
		)
	}

	## The gems that were pointed at in the tab, and when each last was.
	Known : List({ gem : Gem, seen_at : Age.Moment })

	## What's known after a look at the tab: a gem is added when it's pointed at, and gone when
	## there are none of its level. A support that's made is taken to be listed at the level of the
	## gem that makes it, which the build can say.
	after_tab :
		Known,
		Listing,
		{
			pointed_at : Try(Gem, [NoGem]),
			supports : List(Support.InSkill),
			now : Age.Moment,
		} -> Known
	after_tab = |known, { levels, whole_from }, { pointed_at, supports, now }| {
		is_told = |level| whole_from.map_ok(|from| from <= level) ?? False
		is_gone = |gem| {
			level = match gem {
				UncutSkill(of_gem) | UncutSpirit(of_gem) | UncutSupport(of_gem) => Ok(of_gem)
				MadeSupport(name) => Support.gem_level_of(name, supports)
			}
			match level {
				Ok(listed_at) => is_told(listed_at) and !levels.contains(listed_at)
				Err(Unsaid) => is_told(0) and levels.is_empty()
			}
		}
		there = known.drop_if(|{ gem, .. }| is_gone(gem))
		match pointed_at {
			Ok(gem) => GemTab.without(there, gem).append({ gem, seen_at: now })
			Err(NoGem) => there
		}
	}

	## Leaves out the gem that each skill was cut from or levelled with, once the skills window
	## shows it at that gem's level. One of the same kind and level in the bag was more likely the
	## one that was used.
	after_skills :
		Known,
		{
			before : Gems.Known,
			after : Gems.Known,
			from_gear : U64,
			in_bag : List(Gem),
		} -> Known
	after_skills = |known, { before, after, from_gear, in_bag }| {
		has_risen = |row|
			before.find_first(|old| old.name == row.name).map_ok(|old| old.level < row.level)
				?? !before.is_empty()
		after.keep_if(has_risen).fold(
			known,
			|left, row| {
				levels = Gems.own_levels(row, from_gear)
				could_make = |kind, level|
					kind_for(row.name) == Ok(kind)
						and level >= levels.least and level <= levels.most
				could_be_used = |{ gem, .. }|
					match gem {
						UncutSkill(level) => could_make(SkillGem, level)
						UncutSpirit(level) => could_make(SpiritGem, level)
						UncutSupport(_) | MadeSupport(_) => False
					}
				match GemTab.best_first(left).find_first(could_be_used) {
					Ok({ gem, .. }) if !in_bag.contains(gem) => GemTab.without(left, gem)
					_ => left
				}
			},
		)
	}

	## Leaves out a gem that was taken from the tab.
	without : Known, Gem -> Known
	without = |known, gone| known.drop_if(|{ gem, .. }| gem == gone)

	## The gems with the highest level first, which does the most for a skill.
	best_first : Known -> Known
	best_first = |known|
		known.sort_by_reversed(
			|{ gem, .. }|
				match gem {
					UncutSkill(level) | UncutSpirit(level) | UncutSupport(level) => level
					MadeSupport(_) => 0
				},
		)

	## How old a look at a gem is. A better one comes about every other level.
	age : Age.Moment, Age.Moment -> Age.Known
	age = |seen_at, now| Age.of(Ok(seen_at), { now, levels_it_lasts: 2 })
}

## Whether a line is the count below the gems, such as "0 / 500", with none in the tab.
counts_none : Tooltip.Line -> Bool
counts_none = |line| {
	is_below_gems = line.top > 2320 and line.bottom < 2430 and line.left > 1400 and line.left < 1800
	count = match line.text {
		"${number}/${_}" => Tooltip.level_in(number)
		_ => Err(NotALevel)
	}
	is_below_gems and count == Ok(0)
}

## Whether a line is one of the headings, such as "LEVEL 3". They start at the same place on every
## shape of screen, as the stash is at its left edge.
is_heading : Tooltip.Line -> Bool
is_heading = |line| line.text.starts_with("LEVEL") and line.left.abs_diff(788) < heading_slack

## The levels of the headings from the top down, and where the last of them is. They're sure until
## one can't be read, or isn't where it should be.
ReadSoFar : { levels : List(U64), last_top : Try(U32, [NoneYet]), is_sure : Bool }

## Whether a heading is right below the ones above it. The first one is at the top unless the list
## is scrolled. A gap that's no whole number of rows has a heading in it that wasn't read.
follows : ReadSoFar, { heading : Tooltip.Line, level : U64 } -> Bool
follows = |{ levels, last_top, .. }, { heading, level }|
	match (last_top, levels.last()) {
		(Ok(top), Ok(higher)) => {
			past_one_row = (heading.top + heading_slack).minus_saturated(top + with_one_row)
			is_after_a_row = heading.top + heading_slack >= top + with_one_row
			is_after_a_row and past_one_row % row_height <= heading_slack * 2 and level < higher
		}
		_ => heading.top.abs_diff(first_heading) < heading_slack
	}

## Where the first heading is, how far the next is below it when there's one row of gems between
## them, and how much further with each row more.
first_heading : U32
first_heading = 710

with_one_row : U32
with_one_row = 238

row_height : U32
row_height = 142

heading_slack : U32
heading_slack = 12

## It would take more than 60 gems of one level below a heading that's higher than this to push
## another heading out of sight.
lowest_last_heading : U32
lowest_last_heading = 1500

## The uncut gem that a skill in the skills window is cut from, if it's cut.
kind_for : Str -> Try([SkillGem, SpiritGem], [NotCut])
kind_for = |name|
	Skill.cut_from(name).on_err(|_| Skill.cut_from(name.drop_suffix(" MINION")))
		.map_ok(|{ gem, .. }| gem)

listing : Str -> Try(GemTab.Listing, [NotOpen])
listing = |rows| GemTab.read(Fixture.lines(rows))

expect listing(Fixture.gem_tab_lines) == Ok({ levels: [3, 2, 1], whole_from: Ok(0) })

# Below the gem that's pointed at, a heading's number can be covered.
expect listing(Fixture.pointed_in_gem_tab) == Ok({ levels: [4], whole_from: Ok(4) })

# Without both buttons, it's another tab.
expect ["RESERVE", "UNCUT"].map(
	|button| listing(Fixture.gem_tab_lines.replace_each("|${button}", "|FLASK")),
) == [Err(NotOpen), Err(NotOpen)]

## What the headings tell when one of them is somewhere else, or reads as something else.
listing_with : Str, Str -> Try(GemTab.Listing, [NotOpen])
listing_with = |from, to| {
	changed = Fixture.gem_tab_lines.replace_first(from, to)
	if (changed == Fixture.gem_tab_lines) Err(NotOpen) else listing(changed)
}

# A heading that wasn't read leaves a gap, and the ones after it say nothing for sure. Neither do
# ones that aren't in order, or that are scrolled.
expect [
	listing_with("788|948|922|982|235|225|190|LEVEL 2", ""),
	listing_with("|LEVEL 2", "|LEVEL"),
	listing_with("|LEVEL 2", "|LEVEL 3"),
	listing_with("788|948|922", "788|900|922"),
	listing_with("788|710|922|746", "788|760|922|796"),
] == [
	Ok({ levels: [3], whole_from: Ok(3) }),
	Ok({ levels: [3], whole_from: Ok(3) }),
	Ok({ levels: [3], whole_from: Ok(3) }),
	Ok({ levels: [3], whole_from: Ok(3) }),
	Ok({ levels: [], whole_from: Err(Unsure) }),
]

# After one that wasn't read, a heading that would be in the right place isn't trusted either.
expect {
	covered = Fixture.gem_tab_lines.replace_first("|LEVEL 2", "|LEVEL")
	listing(covered.replace_first("788|1186|918|1219", "788|1090|918|1123"))
		== Ok({ levels: [3], whole_from: Ok(3) })
}

# More than one row of gems puts the next heading further down. Below a heading near the bottom,
# there can be more out of sight.
expect [("1186|918|1219", "1328|918|1361"), ("1186|918|1219", "1612|918|1645")].map(
	|(from, to)| listing_with("788|${from}", "788|${to}"),
) == [
	Ok({ levels: [3, 2, 1], whole_from: Ok(0) }),
	Ok({ levels: [3, 2, 1], whole_from: Ok(1) }),
]

# The name of another tab isn't a heading.
expect listing_with("788|948|922|982|235", "250|948|422|982|235") == Ok({
	levels: [3],
	whole_from: Ok(3),
})

## The tab with only this for the count, wherever that is.
without_headings : Str -> Try(GemTab.Listing, [NotOpen])
without_headings = |count|
	listing(
		\\1831|575|2026|608|231|225|160|RESERVE
		\\2283|575|2463|608|230|224|159|UNCUT
		\\${count}
	)

# Without headings, the count tells whether the tab is empty.
expect [
	"1575|2354|1709|2400|228|206|151|0 / 500",
	"1575|2354|1709|2400|228|206|151|5 / 500",
	"1575|2354|1709|2400|228|206|151|500",
	"3575|2354|3709|2400|228|206|151|0 / 500",
	"1575|1354|1709|1400|228|206|151|0 / 500",
].map(without_headings) == [
	Ok({ levels: [], whole_from: Ok(0) }),
	Ok({ levels: [], whole_from: Err(Unsure) }),
	Ok({ levels: [], whole_from: Err(Unsure) }),
	Ok({ levels: [], whole_from: Err(Unsure) }),
	Ok({ levels: [], whole_from: Err(Unsure) }),
]

one_of_each : List(GemTab.Gem)
one_of_each = [UncutSkill(4), UncutSpirit(5), UncutSupport(1), MadeSupport("Tempo I")]

# A gem reads back as the item it was.
expect one_of_each.map(|gem| GemTab.item_for(gem).map_ok(GemTab.gem_in)) == one_of_each.map(
	|gem| Ok(Ok(gem)),
)
expect one_of_each.keep_oks(GemTab.item_for).map(|item| item.name) == [
	"Uncut Skill Gem (level 4)",
	"Uncut Spirit Gem (level 5)",
	"Uncut Support Gem (level 1)",
	"Tempo I",
]
expect GemTab.gem_in(Fixture.item(Fixture.copied_belt)) == Err(NotAGem)

## The gems left of one of each after a look at the tab at level 9.
left_after : GemTab.Listing, Try(GemTab.Gem, [NoGem]) -> GemTab.Known
left_after = |listed, pointed_at|
	GemTab.after_tab(
		seen_in_tab(one_of_each),
		listed,
		{ pointed_at, supports: Fixture.supported_profile.supports, now: at_level(9) },
	)

seen_in_tab : List(GemTab.Gem) -> GemTab.Known
seen_in_tab = |gems| gems.map(|gem| { gem, seen_at: at_level(8) })

at_level : U64 -> Age.Moment
at_level = |level| { level: Ok(level), area_level: Err(Unsure), day: Err(Untold) }

# A gem is gone once the tab has none of its level, as far as that can be told. The build says which
# level a support that's made has.
expect [
	{ levels: [5, 4, 1], whole_from: Ok(0) },
	{ levels: [5, 1], whole_from: Ok(0) },
	{ levels: [4], whole_from: Ok(4) },
	{ levels: [5, 4], whole_from: Ok(0) },
	{ levels: [], whole_from: Err(Unsure) },
	{ levels: [], whole_from: Ok(0) },
].map(|listed| left_after(listed, Err(NoGem)).map(|{ gem, .. }| gem)) == [
	one_of_each,
	[UncutSpirit(5), UncutSupport(1), MadeSupport("Tempo I")],
	[UncutSkill(4), UncutSupport(1), MadeSupport("Tempo I")],
	[UncutSkill(4), UncutSpirit(5)],
	one_of_each,
	[],
]

# One that the build has no level for is only gone when the tab is empty.
expect {
	left = |listed|
		GemTab.after_tab(
			seen_in_tab([MadeSupport("Heft")]),
			listed,
			{ pointed_at: Err(NoGem), supports: [], now: at_level(9) },
		)
	[
		left({ levels: [3], whole_from: Ok(0) }),
		left({ levels: [], whole_from: Err(Unsure) }),
		left({ levels: [], whole_from: Ok(0) }),
	].map(|gems| gems.len()) == [1, 1, 0]
}

# Pointing at a gem again only changes when it was seen, and a new one is added.
expect {
	unsure = { levels: [], whole_from: Err(Unsure) }
	[left_after(unsure, Ok(UncutSkill(4))), left_after(unsure, Ok(UncutSkill(5)))] == [
		seen_in_tab([UncutSpirit(5), UncutSupport(1), MadeSupport("Tempo I")])
			.append({ gem: UncutSkill(4), seen_at: at_level(9) }),
		seen_in_tab(one_of_each).append({ gem: UncutSkill(5), seen_at: at_level(9) }),
	]
}

## The gems left of these once the skills window shows the skills as they are after, with gear that
## adds two levels to some.
left_after_skills :
	List(GemTab.Gem),
	{
		before : List((Str, U64)),
		after : List((Str, U64)),
		in_bag : List(GemTab.Gem),
	} -> List(GemTab.Gem)
left_after_skills = |gems, { before, after, in_bag }| {
	rows = |skills| skills.map(
		|(name, level)| {
			name,
			level,
			is_raised: name == "BONE CAGE",
			seen_at: at_level(8),
		},
	)
	left = GemTab.after_skills(
		seen_in_tab(gems),
		{ before: rows(before), after: rows(after), from_gear: 2, in_bag },
	)
	left.map(|{ gem, .. }| gem)
}

# A skill that got to a gem's level was levelled with it, and a new one was cut from it. Only one of
# the same kind can have been used, and only by a skill that has risen.
expect {
	gems = [UncutSkill(3), UncutSkill(4), UncutSpirit(4), UncutSupport(4)]
	left = |before, after| left_after_skills(gems, { before, after, in_bag: [] })
	[
		left([("CONTAGION", 3)], [("CONTAGION", 4)]),
		left([("CONTAGION", 3)], [("CONTAGION", 3), ("SKELETAL SNIPER MINION", 4)]),
		left([("CONTAGION", 3)], [("CONTAGION", 3), ("RAVENOUS SWARM", 4)]),
		left([("CONTAGION", 3)], [("CONTAGION", 5)]),
		left([("CONTAGION", 4)], [("CONTAGION", 4)]),
		left([("CONTAGION", 3)], [("CONTAGION", 3), ("BONE BLAST", 4)]),
	] == [
		[UncutSkill(3), UncutSpirit(4), UncutSupport(4)],
		[UncutSkill(3), UncutSpirit(4), UncutSupport(4)],
		[UncutSkill(3), UncutSkill(4), UncutSupport(4)],
		gems,
		gems,
		gems,
	]
}

# Until the window was seen once, no skill in it is new.
expect left_after_skills(
	[UncutSkill(4)],
	{ before: [], after: [("CONTAGION", 4)], in_bag: [] },
) == [UncutSkill(4)]

# Gear can add one or two of the levels here, so the best gem that fits is the one that was used.
expect [[UncutSkill(3), UncutSkill(4)], [UncutSkill(3)], [UncutSkill(5)], [UncutSkill(2)]].map(
	|gems| left_after_skills(
		gems,
		{ before: [("BONE CAGE", 4)], after: [("BONE CAGE", 5)], in_bag: [] },
	),
) == [[UncutSkill(3)], [], [UncutSkill(5)], [UncutSkill(2)]]

# One in the bag was at hand, so that was used first.
expect left_after_skills(
	[UncutSkill(4)],
	{ before: [("CONTAGION", 3)], after: [("CONTAGION", 4)], in_bag: [UncutSkill(4)] },
) == [UncutSkill(4)]

# The best comes first, whichever was seen first.
expect GemTab.best_first(seen_in_tab([MadeSupport("Heft"), UncutSkill(2), UncutSpirit(5)])).map(
	|{ gem, .. }| gem,
) == [UncutSpirit(5), UncutSkill(2), MadeSupport("Heft")]

expect [8, 9, 10].map(|level| GemTab.age(at_level(8), at_level(level))) == [
	Fresh,
	Aged(AtLevel(8)),
	Old(AtLevel(8)),
]
