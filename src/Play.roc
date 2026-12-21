import Item
import Kind
import Skill
import Start

## How a build is played as it levels: the cases it names to play against, how to tell each on
## screen, the skills to use on each in order, and what its other skills are for.
Play :: [].{

	## Where a skill comes from. One that isn't said is cut from a gem.
	Source : [Cut, Passive, Gear(Kind.Class)]

	## A skill, and how to use it or what it's for, if the build says.
	Step : { skill : Str, how : Try(Str, [Unsaid]) }

	## Something to play against, by the build's own name for it, how to tell it on screen if the
	## build says, and the skills to use on it, in order.
	Case : { what : Str, seen_as : Try(Str, [Unsaid]), use : List(Step) }

	## How to play: the rule that decides between the cases if the build has one, the cases in the
	## build's order, and the skills that aren't for any one case.
	Rotation : { rule : Try(Str, [Unsaid]), against : List(Case), others : List(Step) }

	## From when it has all it needs, until a stage after it in the list has too.
	Stage : {
		needs : List(Start.Need),
		rule : Try(Str, [Unsaid]),
		against : List(Case),
		others : List(Step),
	}

	## Where each skill comes from, and the stages in order.
	Plan : { sources : List({ skill : Str, from : Source }), stages : List(Stage) }

	## How to play now: the last stage that has started, without the skills that come with a kind
	## of gear when what's worn in its place is known and doesn't grant them, and without a case
	## that leaves no skill to use.
	at : Plan, Start.Character -> Try(Rotation, [NothingPlanned])
	at = |{ sources, stages }, character| {
		stage = stages.find_last(|planned| has_started(planned, character)) ? |_| NothingPlanned
		worn = character.worn
		is_had = |{ skill, .. }|
			match sources.find_first(|source| Skill.is_same(source.skill, skill)) {
				Ok({ from: Gear(class), .. }) => {
					grants_skill = |item|
						item.granted_skill.map_ok(|name| Skill.is_named_in(skill, name)) ?? False
					worn.any(grants_skill) or !worn.any(|item| Kind.compete(item.class, class))
				}
				_ => True
			}
		against = stage.against
			.map(|planned| { ..planned, use: planned.use.keep_if(is_had) })
			.drop_if(|planned| planned.use.is_empty())
		others = stage.others.keep_if(is_had)
		if against.is_empty() and others.is_empty() {
			Err(NothingPlanned)
		} else {
			Ok({ rule: stage.rule, against, others })
		}
	}

	## What the stage after the one now still waits for, unless a level is part of that, which
	## comes by itself. Nothing, when there's no stage after it.
	waits_for : Plan, Start.Character -> List(Start.Need)
	waits_for = |{ stages, .. }, character| {
		started = stages.find_last_index(|planned| has_started(planned, character))
		next = stages.drop_first(started.map_ok(|index| index + 1) ?? 0).first()
		unmet = next.map_ok(|stage| Start.unmet(stage.needs, character)) ?? []
		if (Start.has_level(unmet)) [] else unmet
	}

	## The skills to use against the cases, each once, in the order they first come.
	used_against : Rotation -> List(Str)
	used_against = |{ against, .. }| {
		add_new = |used, skill|
			if (used.any(|named| Skill.is_same(named, skill))) used else used.append(skill)
		against.join_map(|planned| planned.use.map(|step| step.skill)).fold([], add_new)
	}
}

has_started : Play.Stage, Start.Character -> Bool
has_started = |stage, character| Start.unmet(stage.needs, character).is_empty()

## The skills by case, and the others, to compare in tests.
ByCase : { against : List((Str, List(Str))), others : List(Str) }

skills_at : U64, List(Item) -> Try(ByCase, [NothingPlanned])
skills_at = |level, worn|
	Play.at(test_plan, at_level(level, worn)).map_ok(
		|{ against, others, .. }| {
			against: against.map(|planned| (planned.what, planned.use.map(|step| step.skill))),
			others: others.map(|step| step.skill),
		},
	)

## A character at a level, wearing this, whose skills haven't been seen.
at_level : U64, List(Item) -> Start.Character
at_level = |level, worn| { level: Ok(level), skills: [], worn }

test_plan : Play.Plan
test_plan = {
	sources: [
		{ skill: "Bone Blast", from: Gear(Wands) },
		{ skill: "Exsanguinate", from: Passive },
	],
	stages: [
		{
			needs: [Level(1)],
			rule: Err(Unsaid),
			against: [
				test_case("Packs", ["Contagion", "Unearth"]),
				test_case("Bosses", ["Bone Blast"]),
			],
			others: [],
		},
		{
			needs: [Level(6)],
			rule: Ok("Cage them, then blast what's left"),
			against: [
				test_case("Packs", ["Bone Cage", "Bone Blast"]),
				test_case("Bosses", ["Bone Blast"]),
			],
			others: [{ skill: "Unearth", how: Ok("Once something has died") }],
		},
		{
			needs: [Level(20)],
			rule: Err(Unsaid),
			against: [test_case("Packs", ["Exsanguinate"])],
			others: [{ skill: "Bone Blast", how: Err(Unsaid) }],
		},
	],
}

test_case : Str, List(Str) -> Play.Case
test_case = |what, skills|
	{ what, seen_as: Err(Unsaid), use: skills.map(|skill| { skill, how: Err(Unsaid) }) }

bone_wand : Item
bone_wand = test_item(
	\\Wands
	\\Rarity: Normal
	\\Bone Wand
	\\--------
	\\Grants Skill: Level 3 Bone Blast
)

test_item : Str -> Item
test_item = |text|
	match Item.parse("Item Class: ${text}") {
		Ok(item) => item
		Err(NotAnItem) => crash "This should be an item"
	}

caged : List((Str, List(Str)))
caged = [("Packs", ["Bone Cage", "Bone Blast"]), ("Bosses", ["Bone Blast"])]

# Each stage lasts until a later one has started.
expect [1, 5, 6, 19, 20].map(|level| skills_at(level, [bone_wand])) == [
	Ok({ against: [("Packs", ["Contagion", "Unearth"]), ("Bosses", ["Bone Blast"])], others: [] }),
	Ok({ against: [("Packs", ["Contagion", "Unearth"]), ("Bosses", ["Bone Blast"])], others: [] }),
	Ok({ against: caged, others: ["Unearth"] }),
	Ok({ against: caged, others: ["Unearth"] }),
	Ok({ against: [("Packs", ["Exsanguinate"])], others: ["Bone Blast"] }),
]

## The test plan, with its last stage waiting for Exsanguinate instead of level 20.
after_trial : List(Start.Need) -> Play.Plan
after_trial = |needs|
	{
		..test_plan,
		stages: test_plan.stages.map(
			|stage| if (stage.needs == [Level(20)]) { ..stage, needs } else stage,
		),
	}

exsanguinate : Start.Need
exsanguinate = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })

## What's used against the first case at a level, with these skills seen.
first_case_at : Play.Plan, { level : U64, skills : List(Str) } -> List(Str)
first_case_at = |plan, { level, skills }| {
	character = { ..at_level(level, []), skills: skills.map(|name| { name, level: 1 }) }
	rotation = Play.at(plan, character)
	steps = rotation.map_ok(|{ against, .. }| against.first().map_ok(|planned| planned.use) ?? [])
	(steps ?? []).map(|step| step.skill)
}

# A stage that waits for a skill starts once the skills window has shown it, whatever the level.
expect [
	first_case_at(after_trial([exsanguinate]), { level: 25, skills: ["BONE CAGE"] }),
	first_case_at(after_trial([exsanguinate]), { level: 15, skills: ["EXSANGUINATE"] }),
] == [["Bone Cage", "Bone Blast"], ["Exsanguinate"]]

# With a level too, it waits for both.
expect {
	plan = after_trial([Level(20), exsanguinate])
	[
		first_case_at(plan, { level: 19, skills: ["EXSANGUINATE"] }),
		first_case_at(plan, { level: 20, skills: [] }),
		first_case_at(plan, { level: 20, skills: ["EXSANGUINATE"] }),
	] == [["Bone Cage", "Bone Blast"], ["Bone Cage", "Bone Blast"], ["Exsanguinate"]]
}

# The last stage in the list that has started is the one, so one that's met again later doesn't win.
expect {
	first_last = test_plan.stages.drop_first(1).concat(test_plan.stages.take_first(1))
	first_case_at({ ..test_plan, stages: first_last }, { level: 20, skills: [] }) == [
		"Contagion",
		"Unearth",
	]
}

seen_exsanguinate : List({ name : Str, level : U64 })
seen_exsanguinate = [{ name: "EXSANGUINATE", level: 1 }]

# The next stage says what it waits for when that's not a level, which comes by itself.
expect [
	Play.waits_for(after_trial([exsanguinate]), at_level(10, [])),
	Play.waits_for(after_trial([exsanguinate]), at_level(3, [])),
	Play.waits_for(after_trial([Level(20), exsanguinate]), at_level(19, [])),
	Play.waits_for(after_trial([Level(20), exsanguinate]), at_level(20, [])),
	Play.waits_for(test_plan, at_level(10, [])),
	Play.waits_for(after_trial([exsanguinate]), { ..at_level(10, []), skills: seen_exsanguinate }),
] == [[exsanguinate], [], [], [exsanguinate], [], []]

# Before any stage has started, the first one is next.
expect {
	first = test_plan.stages.take_first(1).map(|stage| { ..stage, needs: [Gear(Staves)] })
	rest = test_plan.stages.drop_first(1).map(|stage| { ..stage, needs: [exsanguinate] })
	Play.waits_for({ ..test_plan, stages: first.concat(rest) }, at_level(10, [])) == [Gear(Staves)]
}

# The rule and what each skill is for come along with the skills.
expect Play.at(test_plan, at_level(6, [])).map_ok(|rotation| rotation.rule) == Ok(
	Ok("Cage them, then blast what's left"),
)
expect Play.at(test_plan, at_level(6, [])).map_ok(|rotation| rotation.others) == Ok(
	[{ skill: "Unearth", how: Ok("Once something has died") }],
)

staff : Item
staff = test_item(
	\\Staves
	\\Rarity: Normal
	\\Voltaic Staff
	\\--------
	\\Grants Skill: Level 3 Lightning Bolt
)

# A skill from a wand is left out once another weapon is known to be worn instead, from the cases
# and the others alike, and so is a case that leaves nothing to use.
expect skills_at(6, [staff]) == Ok({ against: [("Packs", ["Bone Cage"])], others: ["Unearth"] })
expect skills_at(6, [{ ..staff, granted_skill: Err(NoSkill) }]) == Ok({
	against: [("Packs", ["Bone Cage"])],
	others: ["Unearth"],
})
expect skills_at(20, [staff]) == Ok({ against: [("Packs", ["Exsanguinate"])], others: [] })
expect skills_at(1, []) == Ok({
	against: [("Packs", ["Contagion", "Unearth"]), ("Bosses", ["Bone Blast"])],
	others: [],
})

# A stage that leaves nothing to use or know about plans nothing.
expect {
	stages = [
		{
			needs: [Level(1)],
			rule: Ok("Blast everything"),
			against: [test_case("Bosses", ["Bone Blast"])],
			others: [{ skill: "Bone Blast", how: Err(Unsaid) }],
		},
	]
	Play.at({ ..test_plan, stages }, at_level(1, [staff])) == Err(NothingPlanned)
}

expect Play.at({ sources: [], stages: [] }, at_level(1, [])) == Err(NothingPlanned)
expect Play.at(test_plan, at_level(0, [])) == Err(NothingPlanned)
expect Play.at(test_plan, { ..at_level(1, []), level: Err(UnknownLevel) }) == Err(NothingPlanned)

# A skill used against several cases is levelled where it first comes.
expect Play.at(test_plan, at_level(6, [bone_wand])).map_ok(Play.used_against) == Ok(
	["Bone Cage", "Bone Blast"],
)
expect Play.at(test_plan, at_level(1, [])).map_ok(Play.used_against) == Ok(
	["Contagion", "Unearth", "Bone Blast"],
)

# A stage whose cases are all gone still says what its other skills are for.
expect {
	stages = [
		{
			needs: [Level(1)],
			rule: Err(Unsaid),
			against: [test_case("Bosses", ["Bone Blast"])],
			others: [{ skill: "Unearth", how: Err(Unsaid) }],
		},
	]
	Play.at({ ..test_plan, stages }, at_level(1, [staff])) == Ok(
		{ rule: Err(Unsaid), against: [], others: [{ skill: "Unearth", how: Err(Unsaid) }] },
	)
}
