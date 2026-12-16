import Verdict

## The game's own build files, which can have a "nevermore" section with what items are worth.
Build := [].{

	## Finds the files of the builds picked in the game, in the line of its settings about them.
	active_files : Str -> List(Str)
	active_files = |line| {
		builds : Try(List({ path : Str }), [InvalidJson(Str)])
		builds = Json.parse(line.drop_prefix("active_builds="))
		builds.ok_or([]).map(|build| build.path.drop_prefix("file:"))
	}

	profile_in : Str -> Try(Verdict.Profile, [NoSection])
	profile_in = |text| {
		build : Try({ nevermore : Section }, [InvalidJson(Str)])
		build = Json.parse(text)
		{ nevermore } = build ? |_| NoSection
		{ slots, granted_skills, energy_shield_weight, weights } = nevermore
		Ok({ slots, granted_skills, energy_shield_weight, weights, skills: skills_in(text) })
	}
}

Section : {
	slots : List({ class : Str, needs_energy_shield : Bool }),
	granted_skills : List({ class : Str, skill : Str }),
	energy_shield_weight : Dec,
	weights : List({ stat : Str, weight : Dec }),
}

## A skill can be an object or only an id, such as "Metadata/Items/Gem/SkillGemBoneCage", so this
## looks for the ids themselves.
skills_in : Str -> List(Str)
skills_in = |text|
	text
		.split_on("\"")
		.keep_if(|part| part.starts_with("Metadata/Items/"))
		.keep_oks(|id| id.split_first("/SkillGem"))
		.map(|parts| parts.after)

test_build =
	\\{
	\\  "name": "Test",
	\\  "passives": ["strength89", { "id": "spells18", "level_interval": [0, 100] }],
	\\  "skills": [
	\\    "Metadata/Items/Gems/SkillGemContagion",
	\\    { "id": "Metadata/Items/Gem/SkillGemBoneCage", "support_skills": ["Metadata/Items/Gems/SupportGemMobility"] }
	\\  ],
	\\  "nevermore": {
	\\    "slots": [{ "class": "Helmets", "needs_energy_shield": true }],
	\\    "granted_skills": [],
	\\    "energy_shield_weight": 0.3,
	\\    "weights": [{ "stat": "+# to maximum Life", "weight": 0.3 }]
	\\  }
	\\}

expect Build.profile_in(test_build) == Ok({
	slots: [{ class: "Helmets", needs_energy_shield: True }],
	granted_skills: [],
	energy_shield_weight: 0.3,
	weights: [{ stat: "+# to maximum Life", weight: 0.3 }],
	skills: ["Contagion", "BoneCage"],
})
expect Build.profile_in("{ \"name\": \"Test\" }") == Err(NoSection)
expect Build.profile_in("") == Err(NoSection)
expect Build.active_files("active_builds=[{\"character\":\"Someone\",\"path\":\"file:C:/Builds/Test one.build\"}]") == ["C:/Builds/Test one.build"]
expect Build.active_files("active_builds=") == []
