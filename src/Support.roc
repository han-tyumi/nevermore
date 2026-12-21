import Age
import Item
import Level
import Skill

## The support gems a build puts in its skills: which one to make, and which skill one goes in.
Support :: [].{

	## A support that a skill gets, from one level of the character up to another. The id is short,
	## such as "BrutalityTwo". Which uncut gem makes it and which attribute it takes are only known
	## when the build says.
	Wanted : {
		id : Str,
		name : Str,
		from_level : U64,
		to_level : U64,
		gem_level : Try(U64, [Unsaid]),
		attribute : Try(Item.Attribute, [Unsaid]),
	}

	## What a skill gets, with what matters most first.
	InSkill : { skill : Str, wanted : List(Wanted) }

	## How many supports of each attribute are in use, and how many the character is strong enough
	## for. One that couldn't be read is left out.
	Room : List({ attribute : Item.Attribute, used : U64, holds : U64 })

	## The room for supports, and when it was read. Until the skills window is seen, or once the
	## gear has changed since, it isn't known.
	Remembered : Try({ room : Room, seen_at : Age.Moment }, [NotKnown])

	## The room as it was last read, which is empty when it isn't known.
	room_in : Remembered -> Room
	room_in = |remembered| remembered.map_ok(|{ room, .. }| room) ?? []

	## How old the reading is. Each level can add to the attributes, and each gem that's put in a
	## skill takes some.
	room_age : Remembered, Age.Moment -> Age.Known
	room_age = |remembered, now| {
		read_at = remembered.map_ok(|{ seen_at, .. }| seen_at).map_err(|_| NeverRead)
		Age.of(read_at, { now, levels_it_lasts: 2 })
	}

	## What a choice goes by. The skills come in the order they need supports.
	About : {
		supports : List(InSkill),
		is_had : Str -> Bool,
		level : Level.Known,
		room : Room,
	}

	## A support that the character isn't strong enough for, and how much more would surely do.
	Short : { support : Str, skill : Str, attribute : Item.Attribute, missing : U64 }

	## The attribute a support takes, when it isn't known whether the character has that to spare.
	Takes : Try(Item.Attribute, [KnownToFit, Unsaid])

	## The support to make, and all that could be made, by skill, since what a skill already has
	## isn't known.
	Making : {
		support : Str,
		skill : Str,
		takes : Takes,
		first_short : Try(Short, [NoneShort]),
		options : List({ skill : Str, supports : List(Str) }),
	}

	## Why there's nothing to make: the character is too weak for all of it, it takes a gem of a
	## higher level, or the build wants nothing for the skills there are.
	NoMaking : [
		TooWeak(Short),
		GemTooLow({ support : Str, skill : Str, gem_level : U64 }),
		NothingWanted,
	]

	## Where a support that's already made goes, and the skill after that one.
	Placing : { skill : Str, next : Try(Str, [NoneNext]), takes : Takes }

	## Why a support goes nowhere now.
	NoPlacing : [
		Weak(Short),
		FromLevel({ skill : Str, level : U64 }),
		SkillNotHad(Str),
		Replaced,
		NotInBuild,
	]

	## What there is to say about a support that's pointed at where one is picked: it's the best
	## one, it's the best once its skill has these, the character is too weak for it, or it isn't
	## one to pick now.
	Standing : [
		Best({ next : Try(Str, [NoneNext]) }),
		After(List(Str)),
		TooWeakFor(Short),
		NotNow,
	]

	## The best support to pick, and how the one that's pointed at compares.
	Picked : { best : Try(Making, NoMaking), standing : Standing }

	## What the screen for picking a support shows. One of the titles names the skill that it's
	## for, and the supports in grey can't be made from the gem that's being used.
	Screen : { titles : List(Str), greyed : List(Str) }

	## Each support gem takes this much of its attribute, and stops working without it.
	attribute_each : U64
	attribute_each = 5

	## The part of a support's id that says which one it is, as "ArcaneTempo" in
	## "Metadata/Items/Gems/SupportGemArcaneTempo".
	short_id : Str -> Try(Str, [NotASupport])
	short_id = |id|
		id.split_last("SupportGem").map_ok(|parts| parts.after).map_err(|_| NotASupport)

	## The name that an id such as "BrutalityTwo" makes, which isn't always the one in the game.
	name_from : Str -> Str
	name_from = |id| {
		{ base, step } = steps_in(id)
		numeral = numerals.find_first(|known| known.step == step).map_ok(|known| known.numeral)
		if (step == 1) Skill.readable(base) else "${Skill.readable(base)} ${numeral ?? ""}"
	}

	## The name in the title of a tooltip, whose numeral can be read as other letters or digits.
	titled : Str -> Str
	titled = |title|
		match title.split_last(" ") {
			Ok({ before, after }) =>
				numeral_in(after).map_ok(|{ numeral, .. }| "${before} ${numeral}") ?? title
			Err(NotFound) => title
		}

	## Puts the skills with these names first, in that order, and leaves the rest as it was.
	in_order : List(InSkill), List(Str) -> List(InSkill)
	in_order = |supports, first| {
		is_for = |entry, name| Skill.is_same(entry.skill, name)
		named = first.keep_oks(|name| supports.find_first(|entry| is_for(entry, name)))
		named.concat(supports).fold(
			[],
			|ordered, entry| if ordered.any(|other| is_for(other, entry.skill)) {
				ordered
			} else {
				ordered.append(entry)
			},
		)
	}

	## Which support to make from an uncut gem of a level.
	make : U64, About -> Try(Making, NoMaking)
	make = |gem_level, about| {
		wanted = wanted_now(about)
		needs_better = |{ support, .. }|
			support.gem_level.map_ok(|level| level > gem_level) ?? False
		match (wanted.drop_if(needs_better), wanted.find_first(needs_better)) {
			([], Ok({ skill, support: { name, gem_level: Ok(level), .. } })) =>
				Err(GemTooLow({ support: name, skill, gem_level: level }))
			(can_make, _) => choose(without_replaced(can_make), about.room)
		}
	}

	## Which support to pick, and how the one with this name compares. Only the skill that the
	## screen is for counts, unless the build wants nothing for that.
	pick : Str, Screen, About -> Picked
	pick = |name, { titles, greyed }, about| {
		is_titled = |skill| titles.any(|title| Skill.is_same(title, skill))
		is_greyed = |{ support, .. }| greyed.any(|other| Support.is_same(other, support.name))
		is_had = |skill| is_titled(skill) or (about.is_had)(skill)
		wanted = wanted_now({ ..about, is_had }).drop_if(is_greyed)
		for_skill = wanted.keep_if(|{ skill, .. }| is_titled(skill))
		candidates = without_replaced(if (for_skill.is_empty()) wanted else for_skill)
		best = choose(candidates, about.room)
		is_pointed_at = |{ support, .. }| Support.is_same(support.name, name)
		in_best_skill = match best {
			Ok({ skill, .. }) => candidates.keep_if(|entry| entry.skill == skill)
			Err(_) => candidates
		}
		{ fitting, .. } = by_strength(in_best_skill, about.room)
		names = fitting.map(|{ support, .. }| support.name)
		standing = match in_best_skill.find_first(is_pointed_at) {
			Err(NotFound) => NotNow
			Ok(entry) =>
				match (shortage(entry, about.room), fitting.find_first_index(is_pointed_at)) {
					(Ok(short), _) => TooWeakFor(short)
					(_, Ok(0)) => Best({ next: names.get(1).map_err(|_| NoneNext) })
					(_, Ok(index)) => After(names.take_first(index))
					_ => NotNow
				}
		}
		{ best, standing }
	}

	## Which skill a support goes in, by its name.
	place : Str, About -> Try(Placing, NoPlacing)
	place = |name, about| {
		{ supports, is_had, level, room } = about
		uses = every_one(supports).keep_if(|{ support, .. }| Support.is_same(support.name, name))
		match wanted_now(about).keep_if(|{ support, .. }| Support.is_same(support.name, name)) {
			[first, .. as others] =>
				match shortage(first, room) {
					Ok(short) => Err(Weak(short))
					Err(NotShort) => Ok({
						skill: first.skill,
						next: others.first().map_ok(|{ skill, .. }| skill).map_err(|_| NoneNext),
						takes: takes(first, room),
					})
				}
			[] => {
				is_later = |{ support, .. }| support.from_level > (level ?? 1)
				is_missing = |{ skill, support }| is_wanted_at(support, level) and !is_had(skill)
				match (uses, uses.find_first(is_missing), uses.find_first(is_later)) {
					([], _, _) => Err(NotInBuild)
					(_, Ok({ skill, .. }), _) => Err(SkillNotHad(skill))
					(_, _, Ok({ skill, support })) =>
						Err(FromLevel({ skill, level: support.from_level }))
					_ => Err(Replaced)
				}
			}
		}
	}

	## The level of the uncut gem that makes the support with this name, if the build says.
	gem_level_of : Str, List(InSkill) -> Try(U64, [Unsaid])
	gem_level_of = |name, supports| {
		is_named = |{ support, .. }| Support.is_same(support.name, name)
		{ support: found, .. } = every_one(supports).find_first(is_named) ? |_| Unsaid
		found.gem_level
	}

	## Whether two names are the same support. One without a numeral is the first step.
	is_same : Str, Str -> Bool
	is_same = |one, other| {
		split_name = |name|
			match name.split_last(" ") {
				Ok({ before, after }) =>
					match numeral_in(after) {
						Ok({ step, .. }) => { base: before, step }
						Err(NotANumeral) => { base: name, step: 1 }
					}
				Err(NotFound) => { base: name, step: 1 }
			}
		first = split_name(one)
		second = split_name(other)
		first.step == second.step and Skill.is_same(first.base, second.base)
	}
}

## A support in one of the skills.
Use : { skill : Str, support : Support.Wanted }

## What the build wants at the character's level in the skills there are, in the order to make it.
wanted_now : Support.About -> List(Use)
wanted_now = |{ supports, is_had, level, .. }|
	every_one(supports.keep_if(|{ skill, .. }| is_had(skill)))
		.keep_if(|{ support, .. }| is_wanted_at(support, level))

every_one : List(Support.InSkill) -> List(Use)
every_one = |supports|
	supports.join_map(|{ skill, wanted }| wanted.map(|support| { skill, support }))

## While the level isn't known, only what's wanted from the start is.
is_wanted_at : Support.Wanted, Level.Known -> Bool
is_wanted_at = |{ from_level, to_level, .. }, level|
	from_level <= (level ?? 1) and (level ?? 1) <= to_level

## Leaves out a support when a later step of it, such as Brutality II for Brutality I, can be had
## for the same skill.
without_replaced : List(Use) -> List(Use)
without_replaced = |uses|
	uses.drop_if(
		|{ skill, support }| {
			{ base, step } = steps_in(support.id)
			uses.any(
				|other| {
					later = steps_in(other.support.id)
					other.skill == skill and later.base == base and later.step > step
				},
			)
		},
	)

## The first one the character is strong enough for.
choose : List(Use), Support.Room -> Try(Support.Making, Support.NoMaking)
choose = |uses, room| {
	{ fitting, too_weak } = by_strength(uses, room)
	match (fitting, too_weak) {
		([], [short, ..]) => Err(TooWeak(short))
		([], []) => Err(NothingWanted)
		([first, ..], _) => Ok({
			support: first.support.name,
			skill: first.skill,
			takes: takes(first, room),
			first_short: match uses.first() {
				Ok(top) => shortage(top, room).map_err(|_| NoneShort)
				Err(ListWasEmpty) => Err(NoneShort)
			},
			options: by_skill(fitting).take_first(most_skills_listed),
		})
	}
}

by_strength : List(Use), Support.Room -> { fitting : List(Use), too_weak : List(Support.Short) }
by_strength = |uses, room| {
	fitting: uses.keep_if(|use| shortage(use, room).is_err()),
	too_weak: uses.keep_oks(|use| shortage(use, room)),
}

## More would make the card too long to compare by eye.
most_skills_listed : U64
most_skills_listed = 3

## Whether the character is too weak for one more support of this attribute, and how much more is
## surely enough. The room only tells how many supports the attribute is enough for, so it can take
## a little less. A later step can go in the place of the one before it, which takes nothing more.
shortage : Use, Support.Room -> Try(Support.Short, [NotShort])
shortage = |{ skill, support }, room| {
	attribute = support.attribute ? |_| NotShort
	{ used, holds, .. } = room.find_first(|entry| entry.attribute == attribute) ? |_| NotShort
	if used < holds or steps_in(support.id).step > 1 {
		Err(NotShort)
	} else {
		missing = (used + 1 - holds) * Support.attribute_each
		Ok({ support: support.name, skill, attribute, missing })
	}
}

takes : Use, Support.Room -> Support.Takes
takes = |{ support, .. }, room| {
	attribute = support.attribute ? |_| Unsaid
	if (room.any(|entry| entry.attribute == attribute)) Err(KnownToFit) else Ok(attribute)
}

by_skill : List(Use) -> List({ skill : Str, supports : List(Str) })
by_skill = |uses|
	uses.fold(
		[],
		|groups, { skill, support }| {
			add = |group|
				if group.skill == skill {
					{ ..group, supports: group.supports.append(support.name) }
				} else {
					group
				}
			if groups.any(|group| group.skill == skill) {
				groups.map(add)
			} else {
				groups.append({ skill, supports: [support.name] })
			}
		},
	)

## Which support an id is a step of. The first step's id has no number.
steps_in : Str -> { base : Str, step : U64 }
steps_in = |id| {
	found = numerals.find_first(|{ in_id, .. }| id.ends_with(in_id))
	found.map_ok(|{ in_id, step, .. }| { base: id.drop_suffix(in_id), step })
		?? { base: id, step: 1 }
}

Step : { in_id : Str, numeral : Str, step : U64 }

## Reads the numeral at the end of a name. An I can be read as a small L or the digit 1.
numeral_in : Str -> Try({ numeral : Str, step : U64 }, [NotANumeral])
numeral_in = |word| {
	written = word.replace_each("l", "I").replace_each("1", "I").with_ascii_uppercased()
	if written == "I" {
		Ok({ numeral: "I", step: 1 })
	} else {
		numerals.find_first(|known| known.numeral == written)
			.map_ok(|{ numeral, step, .. }| { numeral, step })
			.map_err(|_| NotANumeral)
	}
}

## How an id and a name write each step.
numerals : List(Step)
numerals = [
	{ in_id: "Two", numeral: "II", step: 2 },
	{ in_id: "Three", numeral: "III", step: 3 },
	{ in_id: "Four", numeral: "IV", step: 4 },
	{ in_id: "Five", numeral: "V", step: 5 },
]

expect ["Metadata/Items/Gems/SupportGemArcaneTempo", "SupportGemBrutalityTwo", "SkillGemBoneCage"]
	.map(Support.short_id) == [Ok("ArcaneTempo"), Ok("BrutalityTwo"), Err(NotASupport)]
expect ["ArcaneTempo", "BrutalityTwo", "ZenithThree"].map(Support.name_from) == [
	"Arcane Tempo",
	"Brutality II",
	"Zenith III",
]

# A tooltip's numeral can be read in other ways, and in small letters.
expect ["Burgeon 1", "Brutality Ii", "Brutality Il", "Chain 11", "Heft", "Spell Cascade"]
	.map(Support.titled) == [
	"Burgeon I",
	"Brutality II",
	"Brutality II",
	"Chain II",
	"Heft",
	"Spell Cascade",
]

# A name without a numeral is the first step, however it's spaced.
expect ["Brutality", "BRUTALITY I", "Brutality II", "Heft"]
	.map(|name| Support.is_same("Brutality I", name)) == [True, True, False, False]

## What's known at a level, with all three skills and the most needed one first.
at_level : U64, Support.Room -> Support.About
at_level = |level, room| {
	supports: Support.in_order(
		test_supports,
		["Bone Cage", "Bone Blast", "Bonestorm", "Bone Cage"],
	),
	is_had: |_| True,
	level: Ok(level),
	room,
}

test_supports : List(Support.InSkill)
test_supports = [
	{ skill: "Contagion", wanted: [wanted("Tempo", (1, 100), { gem: 1, takes: Intelligence })] },
	{
		skill: "BoneCage",
		wanted: [
			wanted("Cascade", (1, 100), { gem: 1, takes: Intelligence }),
			wanted("Mobility", (32, 100), { gem: 3, takes: Dexterity }),
		].concat(brutality),
	},
	{
		skill: "Bonestorm",
		wanted: brutality.append(wanted("Burgeon", (1, 54), { gem: 1, takes: Intelligence })),
	},
]

brutality : List(Support.Wanted)
brutality = [
	wanted("Brutality", (1, 25), { gem: 1, takes: Strength }),
	wanted("BrutalityTwo", (15, 100), { gem: 2, takes: Strength }),
]

wanted : Str, (U64, U64), { gem : U64, takes : Item.Attribute } -> Support.Wanted
wanted = |id, (from_level, to_level), { gem, takes: attribute }| {
	id,
	name: Support.name_from(id),
	from_level,
	to_level,
	gem_level: Ok(gem),
	attribute: Ok(attribute),
}

expect at_level(1, []).supports.map(|entry| entry.skill) == ["BoneCage", "Bonestorm", "Contagion"]

## The support to make and its skill.
made : U64, Support.About -> Try((Str, Str), Support.NoMaking)
made = |gem_level, about|
	Support.make(gem_level, about).map_ok(|{ support, skill, .. }| (support, skill))

# The first support of the most needed skill comes first, and one for a skill that isn't there is
# passed over.
expect made(1, at_level(10, [])) == Ok(("Cascade", "BoneCage"))
expect made(1, { ..at_level(10, []), is_had: |skill| skill != "BoneCage" }) == Ok(
	("Brutality", "Bonestorm"),
)

# Everything the gem can make is listed by skill, without what the gem or the level is too low for.
# A gem that makes the second step of a support isn't for the first.
expect {
	options = |gem_level, level|
		Support.make(gem_level, at_level(level, [])).map_ok(
			|making| making.options.map(|{ supports, .. }| supports),
		)
	[options(1, 15), options(2, 15), options(2, 14), options(3, 32)] == [
		Ok([["Cascade", "Brutality"], ["Brutality", "Burgeon"], ["Tempo"]]),
		Ok([["Cascade", "Brutality II"], ["Brutality II", "Burgeon"], ["Tempo"]]),
		Ok([["Cascade", "Brutality"], ["Brutality", "Burgeon"], ["Tempo"]]),
		Ok([["Cascade", "Mobility", "Brutality II"], ["Brutality II", "Burgeon"], ["Tempo"]]),
	]
}

# A second step in one skill leaves the first for another skill that only wants that.
expect {
	supports = [
		{ skill: "Bonestorm", wanted: brutality },
		{ skill: "Contagion", wanted: brutality.take_first(1) },
	]
	Support.make(2, { ..at_level(20, []), supports }).map_ok(|making| making.options) == Ok([
		{ skill: "Bonestorm", supports: ["Brutality II"] },
		{ skill: "Contagion", supports: ["Brutality"] },
	])
}

# With more skills than fit on a card, only the first ones are listed.
expect {
	supports = ["Unearth", "Contagion", "BoneCage", "Bonestorm"].map(
		|skill| { skill, wanted: brutality.take_first(1) },
	)
	Support.make(1, { ..at_level(10, []), supports })
		.map_ok(|making| making.options.map(|{ skill, .. }| skill))
		== Ok(["Unearth", "Contagion", "BoneCage"])
}

# A gem that's too low for all of it says which one the next support needs.
expect {
	supports = [{ skill: "Bonestorm", wanted: brutality }]
	made(1, { ..at_level(30, []), supports }) == Err(
		GemTooLow({ support: "Brutality II", skill: "Bonestorm", gem_level: 2 }),
	)
}
expect made(1, { ..at_level(30, []), supports: [] }) == Err(NothingWanted)

# A support that the build says nothing more about is still named.
expect {
	unsaid = { ..wanted("Heft", (1, 100), { gem: 5, takes: Strength }), gem_level: Err(Unsaid) }
	supports = [{ skill: "Bonestorm", wanted: [{ ..unsaid, attribute: Err(Unsaid) }] }]
	Support.make(1, { ..at_level(30, []), supports })
		.map_ok(|making| (making.support, making.takes))
		== Ok(("Heft", Err(Unsaid)))
}

no_intelligence : Support.Room
no_intelligence = [
	{ attribute: Intelligence, used: 5, holds: 4 },
	{ attribute: Strength, used: 0, holds: 1 },
]

# One that the character is too weak for gives way to the next, with how much is missing.
expect {
	making = Support.make(1, at_level(10, no_intelligence))?
	short = { support: "Cascade", skill: "BoneCage", attribute: Intelligence, missing: 10 }
	(making.support, making.takes, making.first_short) == (
		"Brutality",
		Err(KnownToFit),
		Ok(short),
	)
}
expect {
	full = [Strength, Intelligence].map(|attribute| { attribute, used: 1, holds: 1 })
	made(1, at_level(10, full)) == Err(
		TooWeak({ support: "Cascade", skill: "BoneCage", attribute: Intelligence, missing: 5 }),
	)
}

# A second step can take the place of the first, so it isn't called short.
expect {
	full = [Strength, Intelligence].map(|attribute| { attribute, used: 1, holds: 1 })
	made(2, at_level(15, full)) == Ok(("Brutality II", "BoneCage"))
}

# A support that's already made goes in the first skill that wants it now.
expect {
	place = |name, level| Support.place(name, at_level(level, []))
	[
		place("Brutality I", 10),
		place("Burgeon I", 10),
		place("Brutality II", 10),
		place("Brutality I", 30),
		place("Spark", 10),
	] == [
		Ok({ skill: "BoneCage", next: Ok("Bonestorm"), takes: Ok(Strength) }),
		Ok({ skill: "Bonestorm", next: Err(NoneNext), takes: Ok(Intelligence) }),
		Err(FromLevel({ skill: "BoneCage", level: 15 })),
		Err(Replaced),
		Err(NotInBuild),
	]
}
expect Support.place("Cascade", { ..at_level(10, []), is_had: |_| False }) == Err(
	SkillNotHad("BoneCage"),
)
expect Support.place("Cascade", at_level(10, no_intelligence)) == Err(
	Weak({ support: "Cascade", skill: "BoneCage", attribute: Intelligence, missing: 10 }),
)

## How a support compares where one is picked for Bonestorm, at level 15 with a gem of level 1.
standing_of : Str, Support.Room -> (Try(Str, Support.NoMaking), Support.Standing)
standing_of = |name, room| {
	screen = { titles: ["SKILLS", "BONESTORM"], greyed: ["BRUTALITY II"] }
	{ best, standing } = Support.pick(name, screen, at_level(15, room))
	(best.map_ok(|making| making.support), standing)
}

expect [("Brutality I", []), ("Burgeon I", []), ("Brutality II", []), ("Cascade", [])]
	.map(|(name, room)| standing_of(name, room)) == [
	(Ok("Brutality"), Best({ next: Ok("Burgeon") })),
	(Ok("Brutality"), After(["Brutality"])),
	(Ok("Brutality"), NotNow),
	(Ok("Brutality"), NotNow),
]
expect standing_of("Burgeon I", no_intelligence) == (
	Ok("Brutality"),
	TooWeakFor({ support: "Burgeon", skill: "Bonestorm", attribute: Intelligence, missing: 10 }),
)

# When the build wants nothing for the skill on the screen, another skill's support is best.
expect {
	screen = { titles: ["UNEARTH"], greyed: [] }
	{ best, standing } = Support.pick("Cascade", screen, at_level(10, []))
	(best.map_ok(|making| making.skill), standing) == (
		Ok("BoneCage"),
		Best({ next: Ok("Brutality") }),
	)
}

# The build says which gem makes a support, however its name is written.
expect ["BRUTALITY II", "Brutality", "Heft"].map(
	|name| Support.gem_level_of(name, test_supports),
) == [Ok(2), Ok(1), Err(Unsaid)]

# The room is as old as its reading, and unknown without one.
expect {
	at = |level| { level: Ok(level), area_level: Err(Unsure), day: Err(Untold) }
	read = Ok({ room: [{ attribute: Strength, used: 1, holds: 2 }], seen_at: at(8) })
	[8, 9, 10].map(|level| Support.room_age(read, at(level))) == [
		Fresh,
		Aged(AtLevel(8)),
		Old(AtLevel(8)),
	] and Support.room_age(Err(NotKnown), at(8)) == NeverRead
}
