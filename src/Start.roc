import Item
import Kind
import Level
import Skill

## When a change in the build starts, such as a stage of play or gear it only wears later: once the
## character is known to have everything the change needs.
Start :: [].{

	## One thing a change needs: the character's level, a skill that the skills window has shown,
	## at a level of its own if the build says, or a kind of gear that's worn. Each is a field of
	## its own in the build file, such as `from_skill`.
	Need : [Level(U64), Skill({ skill : Str, level : Try(U64, [AnyLevel]) }), Gear(Kind.Class)]

	## What's known of the character: its level, the skills that the skills window has shown with
	## the level each had there, and what it wears.
	Character : {
		level : Level.Known,
		skills : List({ name : Str, level : U64 }),
		worn : List(Item),
	}

	## What a change needs that isn't known to be so yet. It has started when that's nothing.
	unmet : List(Start.Need), Character -> List(Start.Need)
	unmet = |needs, character| needs.drop_if(|need| is_met(need, character))

	## The level a change waits for, when that's all it waits for.
	only_level : List(Start.Need) -> Try(U64, [NotOnlyLevel])
	only_level = |needs| {
		levels = needs.keep_oks(level_in)
		if levels.len() == needs.len() {
			levels.max().map_err(|_| NotOnlyLevel)
		} else {
			Err(NotOnlyLevel)
		}
	}

	## Whether one of the needs is a level, which comes by itself.
	has_level : List(Start.Need) -> Bool
	has_level = |needs| needs.any(|need| level_in(need).is_ok())
}

is_met : Start.Need, Start.Character -> Bool
is_met = |need, { level, skills, worn }|
	match need {
		Level(needed) => level.map_ok(|now| now >= needed) ?? False
		Skill({ skill, level: least }) => {
			is_high_enough = |row| least.map_ok(|needed| row.level >= needed) ?? True
			skills.any(|row| Skill.is_named_in(skill, row.name) and is_high_enough(row))
		}
		Gear(class) => worn.any(|item| item.class == class)
	}

level_in : Start.Need -> Try(U64, [NotALevel])
level_in = |need|
	match need {
		Level(needed) => Ok(needed)
		Skill(_) | Gear(_) => Err(NotALevel)
	}

## A character at level 20 with two skills, and nothing known to be worn.
at_twenty : Start.Character
at_twenty = {
	level: Ok(20),
	skills: [{ name: "BONE CAGE", level: 5 }, { name: "SKELETAL WARRIOR MINION", level: 1 }],
	worn: [],
}

# A level is met from that level on, and never while it isn't known.
expect Start.unmet([Level(20), Level(21)], at_twenty) == [Level(21)]
expect Start.unmet([Level(1)], { ..at_twenty, level: Err(UnknownLevel) }) == [Level(1)]

# A skill is met once its row is seen, however it's spaced, and at the level the build says.
expect Start.unmet([Skill({ skill: "BoneCage", level: Err(AnyLevel) })], at_twenty) == []
expect Start.unmet([Skill({ skill: "Skeletal Warrior", level: Err(AnyLevel) })], at_twenty) == []
expect [5, 6].map(
	|least| Start.unmet([Skill({ skill: "Bone Cage", level: Ok(least) })], at_twenty).len(),
) == [0, 1]
expect Start.unmet([Skill({ skill: "Bonestorm", level: Err(AnyLevel) })], at_twenty).len() == 1

# Gear is met while one of its kind is worn.
expect {
	staff = Item.parse("Item Class: Staves\nRarity: Normal\nVoltaic Staff") ?? crash "A staff"
	needs = [Gear(Staves)]
	[Start.unmet(needs, at_twenty), Start.unmet(needs, { ..at_twenty, worn: [staff] })] == [
		needs,
		[],
	]
}

# A change that waits for more than a level isn't only waiting for one.
expect [
	[Level(20), Level(31)],
	[Level(31), Gear(Staves)],
	[Gear(Staves)],
	[],
].map(Start.only_level) == [Ok(31), Err(NotOnlyLevel), Err(NotOnlyLevel), Err(NotOnlyLevel)]
expect [[Level(20), Gear(Staves)], [Gear(Staves)]].map(Start.has_level) == [True, False]
