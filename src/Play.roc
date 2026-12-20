import Item
import Kind
import Level
import Skill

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

	## From its level until the next stage's.
	Stage : {
		from_level : U64,
		rule : Try(Str, [Unsaid]),
		against : List(Case),
		others : List(Step),
	}

	## Where each skill comes from, and the stages in order.
	Plan : { sources : List({ skill : Str, from : Source }), stages : List(Stage) }

	## How to play at the character's level, if that's known, as [Play.now] gives it.
	at : Plan, { level : Level.Known, worn : List(Item) } -> Try(Rotation, [NothingPlanned])
	at = |plan, { level: known_level, worn }| {
		level = known_level ? |_| NothingPlanned
		Play.now(plan, { level, worn })
	}

	## How to play at a level, without the skills that come with a kind of gear when what's worn in
	## its place is known and doesn't grant them, and without a case that leaves no skill to use.
	now : Plan, { level : U64, worn : List(Item) } -> Try(Rotation, [NothingPlanned])
	now = |{ sources, stages }, { level, worn }| {
		stage = stages.sort_by(|planned| planned.from_level)
			.find_last(|planned| planned.from_level <= level) ? |_| NothingPlanned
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

	## The skills to use against the cases, each once, in the order they first come.
	used_against : Rotation -> List(Str)
	used_against = |{ against, .. }| {
		add_new = |used, skill|
			if (used.any(|named| Skill.is_same(named, skill))) used else used.append(skill)
		against.join_map(|planned| planned.use.map(|step| step.skill)).fold([], add_new)
	}
}

## The skills by case, and the others, to compare in tests.
ByCase : { against : List((Str, List(Str))), others : List(Str) }

skills_at : U64, List(Item) -> Try(ByCase, [NothingPlanned])
skills_at = |level, worn|
	Play.now(test_plan, { level, worn }).map_ok(
		|{ against, others, .. }| {
			against: against.map(|planned| (planned.what, planned.use.map(|step| step.skill))),
			others: others.map(|step| step.skill),
		},
	)

test_plan : Play.Plan
test_plan = {
	sources: [
		{ skill: "Bone Blast", from: Gear(Wands) },
		{ skill: "Exsanguinate", from: Passive },
	],
	stages: [
		{
			from_level: 6,
			rule: Ok("Cage them, then blast what's left"),
			against: [
				test_case("Packs", ["Bone Cage", "Bone Blast"]),
				test_case("Bosses", ["Bone Blast"]),
			],
			others: [{ skill: "Unearth", how: Ok("Once something has died") }],
		},
		{
			from_level: 1,
			rule: Err(Unsaid),
			against: [
				test_case("Packs", ["Contagion", "Unearth"]),
				test_case("Bosses", ["Bone Blast"]),
			],
			others: [],
		},
		{
			from_level: 20,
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

# Each stage lasts until the next one, whatever order they're written in.
expect [1, 5, 6, 19, 20].map(|level| skills_at(level, [bone_wand])) == [
	Ok({ against: [("Packs", ["Contagion", "Unearth"]), ("Bosses", ["Bone Blast"])], others: [] }),
	Ok({ against: [("Packs", ["Contagion", "Unearth"]), ("Bosses", ["Bone Blast"])], others: [] }),
	Ok({ against: caged, others: ["Unearth"] }),
	Ok({ against: caged, others: ["Unearth"] }),
	Ok({ against: [("Packs", ["Exsanguinate"])], others: ["Bone Blast"] }),
]

# The rule and what each skill is for come along with the skills.
expect Play.now(test_plan, { level: 6, worn: [] }).map_ok(|rotation| rotation.rule) == Ok(
	Ok("Cage them, then blast what's left"),
)
expect Play.now(test_plan, { level: 6, worn: [] }).map_ok(|rotation| rotation.others) == Ok(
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
			from_level: 1,
			rule: Ok("Blast everything"),
			against: [test_case("Bosses", ["Bone Blast"])],
			others: [{ skill: "Bone Blast", how: Err(Unsaid) }],
		},
	]
	Play.now({ ..test_plan, stages }, { level: 1, worn: [staff] }) == Err(NothingPlanned)
}

expect Play.now({ sources: [], stages: [] }, { level: 1, worn: [] }) == Err(NothingPlanned)
expect Play.now(test_plan, { level: 0, worn: [] }) == Err(NothingPlanned)

# A skill used against several cases is levelled where it first comes.
expect Play.now(test_plan, { level: 6, worn: [bone_wand] }).map_ok(Play.used_against) == Ok(
	["Bone Cage", "Bone Blast"],
)
expect Play.now(test_plan, { level: 1, worn: [] }).map_ok(Play.used_against) == Ok(
	["Contagion", "Unearth", "Bone Blast"],
)

# A stage whose cases are all gone still says what its other skills are for.
expect {
	stages = [
		{
			from_level: 1,
			rule: Err(Unsaid),
			against: [test_case("Bosses", ["Bone Blast"])],
			others: [{ skill: "Unearth", how: Err(Unsaid) }],
		},
	]
	Play.now({ ..test_plan, stages }, { level: 1, worn: [staff] }) == Ok(
		{ rule: Err(Unsaid), against: [], others: [{ skill: "Unearth", how: Err(Unsaid) }] },
	)
}
