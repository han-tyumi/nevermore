import Item
import Kind
import Level
import Skill

## How a build is played as it levels: the skills to use on a pack and on a boss, in order.
Play :: [].{

	## Where a skill comes from. One that isn't said is cut from a gem.
	Source : [Cut, Passive, Gear(Kind.Class)]

	## A skill, and how to use it if the build says.
	Step : { skill : Str, how : Try(Str, [Unsaid]) }

	## From its level until the next stage's.
	Stage : { from_level : U64, pack : List(Step), boss : List(Step) }

	## Where each skill comes from, and the stages in order.
	Plan : { sources : List({ skill : Str, from : Source }), stages : List(Stage) }

	## The steps at the character's level, if that's known, as [Play.now] gives them.
	at :
		Plan,
		{ level : Level.Known, worn : List(Item) } -> Try(
			{ pack : List(Step), boss : List(Step) },
			[NothingPlanned],
		)
	at = |plan, { level: known_level, worn }| {
		level = known_level ? |_| NothingPlanned
		Play.now(plan, { level, worn })
	}

	## The steps at a level, without the skills that come with a kind of gear when what's worn in
	## its place is known and doesn't grant them.
	now :
		Plan,
		{ level : U64, worn : List(Item) } -> Try(
			{ pack : List(Step), boss : List(Step) },
			[NothingPlanned],
		)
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
		pack = stage.pack.keep_if(is_had)
		boss = stage.boss.keep_if(is_had)
		if (pack.is_empty() and boss.is_empty()) Err(NothingPlanned) else Ok({ pack, boss })
	}
}

skills_at : U64, List(Item) -> Try({ pack : List(Str), boss : List(Str) }, [NothingPlanned])
skills_at = |level, worn|
	Play.now(test_plan, { level, worn }).map_ok(
		|{ pack, boss }| { pack: pack.map(|step| step.skill), boss: boss.map(|step| step.skill) },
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
			pack: [
				{ skill: "Bone Cage", how: Err(Unsaid) },
				{ skill: "Bone Blast", how: Err(Unsaid) },
			],
			boss: [],
		},
		{
			from_level: 1,
			pack: [
				{ skill: "Contagion", how: Ok("First") },
				{ skill: "Unearth", how: Ok("Then this") },
			],
			boss: [{ skill: "Bone Blast", how: Err(Unsaid) }],
		},
		{ from_level: 20, pack: [{ skill: "Exsanguinate", how: Err(Unsaid) }], boss: [] },
	],
}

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

# Each stage lasts until the next one, whatever order they're written in.
expect [1, 5, 6, 19, 20].map(|level| skills_at(level, [bone_wand])) == [
	Ok({ pack: ["Contagion", "Unearth"], boss: ["Bone Blast"] }),
	Ok({ pack: ["Contagion", "Unearth"], boss: ["Bone Blast"] }),
	Ok({ pack: ["Bone Cage", "Bone Blast"], boss: [] }),
	Ok({ pack: ["Bone Cage", "Bone Blast"], boss: [] }),
	Ok({ pack: ["Exsanguinate"], boss: [] }),
]

staff : Item
staff = test_item(
	\\Staves
	\\Rarity: Normal
	\\Voltaic Staff
	\\--------
	\\Grants Skill: Level 3 Lightning Bolt
)

# A skill from a wand is left out once another weapon is known to be worn instead, and so is a stage
# that leaves nothing to do.
expect skills_at(6, [staff]) == Ok({ pack: ["Bone Cage"], boss: [] })
expect skills_at(6, [{ ..staff, granted_skill: Err(NoSkill) }]) == Ok({
	pack: ["Bone Cage"],
	boss: [],
})
expect skills_at(1, []) == Ok({ pack: ["Contagion", "Unearth"], boss: ["Bone Blast"] })
expect {
	stages = [{ from_level: 1, pack: [], boss: [{ skill: "Bone Blast", how: Err(Unsaid) }] }]
	Play.now({ ..test_plan, stages }, { level: 1, worn: [staff] }) == Err(NothingPlanned)
}

expect Play.now({ sources: [], stages: [] }, { level: 1, worn: [] }) == Err(NothingPlanned)
expect Play.now(test_plan, { level: 0, worn: [] }) == Err(NothingPlanned)
