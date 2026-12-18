import Anything
import Kind
import Lenient
import Play
import Reach
import Skill
import Verdict

## The game's own build files, which can have a "nevermore" section with what items are worth.
Build :: [].{

	## Finds the files of the builds picked in the game, in its setting about them, with the
	## character each is for when the setting says.
	active_builds : Str -> List({ path : Str, character : Try(Str, [Unnamed]) })
	active_builds = |setting| {
		named : Try(List({ path : Str, character : Str }), [InvalidJson(Str)])
		named = Json.parse(setting)
		unnamed : Try(List({ path : Str }), [InvalidJson(Str)])
		unnamed = Json.parse(setting)
		match named {
			Ok(builds) => builds.map(
				|{ path, character }| { path: path.drop_prefix("file:"), character: Ok(character) },
			)
			Err(_) => (unnamed ?? []).map(
				|{ path }| { path: path.drop_prefix("file:"), character: Err(Unnamed) },
			)
		}
	}

	## A picked build, with what's in its file.
	File : { path : Str, character : Try(Str, [Unnamed]), text : Try(Str, [NotFound]) }

	## What's wrong with the nevermore section, or why there's none to read. Places are worded
	## the way the player wrote them, such as "slots entry 2: needs_energy_shield".
	Problem : [
		NoFile,
		NotJson,
		NoSection,
		Missing(Lenient.Gap),
		WrongType(Lenient.Mismatch),
		UnknownClass({ place : Str, class : Str, meant : Try(Kind.Class, [NoGuess]) }),
		UnknownField(Str),
		UnweightedStat({ place : Str, stat : Str }),
	]

	## Why no build could be used.
	Failure : [NoBuildPicked, Unusable({ file : Str, problem : Problem })]

	## Takes the profile from the first build that has a usable one, with the character it is for.
	## When none does, it reports the problem of the build that got furthest, since that's the one
	## being worked on.
	profile_of : List(File) -> Try(
		{ profile : Verdict.Profile, character : Try(Str, [Unnamed]) },
		Failure,
	)
	profile_of = |builds| {
		var $failure = NoBuildPicked
		for build in builds {
			match profile_from_file(build.text) {
				Ok(profile) => {
					return Ok({ profile, character: build.character })
				}
				Err(problem) => {
					if how_far(problem) > how_far_failed($failure) {
						$failure = Unusable({ file: file_name(build.path), problem })
					}
				}
			}
		}
		Err($failure)
	}
}

profile_from_file : Try(Str, [NotFound]) -> Try(Verdict.Profile, Build.Problem)
profile_from_file = |file|
	match file {
		Ok(text) => profile_in(text)
		Err(NotFound) => Err(NoFile)
	}

RawSlot : { class : Lenient(Str), needs_energy_shield : Lenient(Bool) }

RawGrantedSkill : {
	class : Lenient(Str),
	skill : Lenient(Str),
	bases : Lenient(List(Lenient(Str))),
}

RawWeight : { stat : Lenient(Str), weight : Lenient(Dec) }

## The section as written, where each value can be wrong without hiding the rest.
RawSection : {
	slots : Lenient(List(Lenient(RawSlot))),
	granted_skills : Lenient(List(Lenient(RawGrantedSkill))),
	energy_shield_weight : Lenient(Dec),
	weights : Lenient(List(Lenient(RawWeight))),
}

RawSource : { skill : Lenient(Str), from : Lenient(Str) }

RawStep : { skill : Lenient(Str), how : Lenient(Str) }

RawStage : {
	from_level : Lenient(U64),
	pack : Lenient(List(Lenient(RawStep))),
	boss : Lenient(List(Lenient(RawStep))),
}

## How the build is played, which only builds that say so have.
RawPlay : { sources : Lenient(List(Lenient(RawSource))), stages : Lenient(List(Lenient(RawStage))) }

## The JSON parser only says "Invalid JSON" or which field is missing, so this reads the text in
## steps, to tell where a mistake is. Adding a field to the section means adding it here, to
## RawSection and to needed_fields. One that can be left out goes in optional_fields instead, and
## is read like pure_energy_shield_after_level.
profile_in : Str -> Try(Verdict.Profile, Build.Problem)
profile_in = |text| {
	sections : Try({ nevermore : Anything }, [InvalidJson(Str)])
	sections = Json.parse(text)
	_ = sections ? |InvalidJson(message)| if message == "Missing field: nevermore" {
		NoSection
	} else {
		NotJson
	}

	names : Try({ nevermore : Dict(Str, Anything) }, [InvalidJson(Str)])
	names = Json.parse(text)
	{ nevermore: fields } = names ? |_| not_an_object
	Lenient.check_field_names(fields.keys(), { needed: needed_fields, optional: optional_fields })?

	build : Try({ nevermore : RawSection }, [InvalidJson(Str)])
	build = Json.parse(text)
	{ nevermore } = build ? |_| not_an_object

	slots = Lenient.read_list(
		nevermore.slots,
		{ list: "slots", each_is: "an object", read_entry: read_slot },
	)?
	starts : Try(
		{ nevermore : { slots : Lenient(List(Lenient(Dict(Str, Lenient(U64))))) } },
		[InvalidJson(Str)],
	)
	starts = Json.parse(text)
	{ nevermore: { slots: slot_fields } } = starts ? |_| not_an_object
	from_levels = Lenient.read_list(
		slot_fields,
		{ list: "slots", each_is: "an object", read_entry: read_from_level },
	)?
	by_level = List.map2(slots, from_levels, |slot, from_level| { slot, from_level })
	is_from_start = |{ from_level, .. }| from_level <= 1
	granted_skills = Lenient.read_list(
		nevermore.granted_skills,
		{ list: "granted_skills", each_is: "an object", read_entry: read_granted_skill },
	)?
	energy_shield_weight = Lenient.usable(
		nevermore.energy_shield_weight,
		{ place: "energy_shield_weight", should_be: "a number" },
	)?
	weights = Lenient.read_list(
		nevermore.weights,
		{ list: "weights", each_is: "an object", read_entry: read_weight },
	)?

	numbers : Try({ nevermore : Dict(Str, Lenient(U64)) }, [InvalidJson(Str)])
	numbers = Json.parse(text)
	{ nevermore: whole_numbers } = numbers ? |_| not_an_object
	pure_energy_shield_after_level = match whole_numbers.get("pure_energy_shield_after_level") {
		Ok(level) => Ok(
			Lenient.usable(
				level,
				{ place: "pure_energy_shield_after_level", should_be: "a whole number" },
			)?,
		)
		Err(_) => Err(NotSet)
	}

	plays : Try({ nevermore : Dict(Str, Lenient(RawPlay)) }, [InvalidJson(Str)])
	plays = Json.parse(text)
	{ nevermore: as_plays } = plays ? |_| not_an_object
	play = match as_plays.get("play") {
		Ok(raw) => read_play(Lenient.usable(raw, { place: "play", should_be: "an object" })?)?
		Err(_) => { sources: [], stages: [] }
	}
	text_lists : Try({ nevermore : Dict(Str, Lenient(List(Lenient(Str)))) }, [InvalidJson(Str)])
	text_lists = Json.parse(text)
	{ nevermore: as_text_lists } = text_lists ? |_| not_an_object
	names_in = |list|
		match as_text_lists.get(list) {
			Ok(raw) =>
				Lenient.read_list(raw, { list, each_is: "text", read_entry: |name, _| Ok(name) })
			Err(_) => Ok([])
		}
	level_order = names_in("level_order")?
	planned_skills = skills_in(text)
	is_socketed_by_level = |name| is_from_passive(name, { skills: planned_skills, play })
	support_order = names_in("support_order")?.drop_if(is_socketed_by_level)
	search = match as_text_lists.get("search") {
		Ok(raw) => {
			read_entry = |stat, place| weighted_stat(stat, { place, weights })
			Ok(Lenient.read_list(raw, { list: "search", each_is: "text", read_entry })?)
		}
		Err(_) => Err(NotSet)
	}
	skills = planned_skills.map(
		|skill| {
			..skill,
			is_cut: skill.is_cut and is_cut_by_section(skill.name, { granted_skills, play }),
		},
	)
	Ok({
		slots: by_level.keep_if(is_from_start).map(|{ slot, .. }| slot),
		later_slots: by_level.drop_if(is_from_start),
		granted_skills,
		energy_shield_weight,
		pure_energy_shield_after_level,
		weights,
		search,
		skills: in_level_order(skills, level_order),
		support_order,
		plan: plan_in(text),
		play,
	})
}

not_an_object : Build.Problem
not_an_object = WrongType({ place: "nevermore", should_be: "an object" })

needed_fields : List(Str)
needed_fields = ["slots", "granted_skills", "energy_shield_weight", "weights"]

optional_fields : List(Str)
optional_fields = [
	"pure_energy_shield_after_level",
	"play",
	"level_order",
	"support_order",
	"search",
]

read_slot : RawSlot, Str -> Try(Verdict.Slot, Build.Problem)
read_slot = |slot, place|
	Ok({
		class: read_class(slot.class, place)?,
		needs_energy_shield: Lenient.usable(
			slot.needs_energy_shield,
			{ place: "${place}: needs_energy_shield", should_be: "true or false" },
		)?,
	})

## The level a slot counts from, which is 1 when it doesn't say.
read_from_level : Dict(Str, Lenient(U64)), Str -> Try(U64, Build.Problem)
read_from_level = |fields, place| {
	known = ["class", "needs_energy_shield", "from_level"]
	match (fields.keys().find_first(|name| !known.contains(name)), fields.get("from_level")) {
		(Ok(unknown), _) => Err(UnknownField("${place}: ${unknown}"))
		(_, Ok(level)) =>
			Ok(
				Lenient.usable(
					level,
					{ place: "${place}: from_level", should_be: "a whole number" },
				)?,
			)
		_ => Ok(1)
	}
}

read_granted_skill : RawGrantedSkill, Str -> Try(Verdict.GrantedSkill, Build.Problem)
read_granted_skill = |granted, place|
	Ok({
		class: read_class(granted.class, place)?,
		skill: Lenient.usable(granted.skill, { place: "${place}: skill", should_be: "text" })?,
		bases: Lenient.read_list(
			granted.bases,
			{ list: "${place}: bases", each_is: "text", read_entry: |base, _| Ok(base) },
		)?,
	})

read_class : Lenient(Str), Str -> Try(Kind.Class, Build.Problem)
read_class = |raw, place|
	known_class(Lenient.usable(raw, { place: "${place}: class", should_be: "text" })?, place)

read_weight : RawWeight, Str -> Try(Verdict.Weight, Build.Problem)
read_weight = |weighted, place|
	Ok({
		stat: Lenient.usable(weighted.stat, { place: "${place}: stat", should_be: "text" })?,
		weight: Lenient.usable(
			weighted.weight,
			{ place: "${place}: weight", should_be: "a number" },
		)?,
	})

read_play : RawPlay -> Try(Play.Plan, Build.Problem)
read_play = |raw|
	Ok({
		sources: Lenient.read_list(
			raw.sources,
			{ list: "play: sources", each_is: "an object", read_entry: read_source },
		)?,
		stages: Lenient.read_list(
			raw.stages,
			{ list: "play: stages", each_is: "an object", read_entry: read_stage },
		)?,
	})

## A skill comes from a passive, an item of a class, or is cut from a gem.
read_source : RawSource, Str -> Try({ skill : Str, from : Play.Source }, Build.Problem)
read_source = |source, place| {
	from = match Lenient.usable(source.from, { place: "${place}: from", should_be: "text" })? {
		"cut" => Cut
		"passive" => Passive
		class => Gear(known_class(class, "${place}: from")?)
	}
	Ok({
		skill: Lenient.usable(source.skill, { place: "${place}: skill", should_be: "text" })?,
		from,
	})
}

known_class : Str, Str -> Try(Kind.Class, Build.Problem)
known_class = |class, place|
	Kind.find(class).map_err(
		|_| UnknownClass({ place, class, meant: Kind.find_meant(class).map_err(|_| NoGuess) }),
	)

read_stage : RawStage, Str -> Try(Play.Stage, Build.Problem)
read_stage = |stage, place|
	Ok({
		from_level: Lenient.usable(
			stage.from_level,
			{ place: "${place}: from_level", should_be: "a whole number" },
		)?,
		pack: Lenient.read_list(
			stage.pack,
			{ list: "${place}: pack", each_is: "an object", read_entry: read_step },
		)?,
		boss: Lenient.read_list(
			stage.boss,
			{ list: "${place}: boss", each_is: "an object", read_entry: read_step },
		)?,
	})

read_step : RawStep, Str -> Try(Play.Step, Build.Problem)
read_step = |step, place| {
	skill = Lenient.usable(step.skill, { place: "${place}: skill", should_be: "text" })?
	how = Lenient.usable(step.how, { place: "${place}: how", should_be: "text" })?
	Ok({ skill, how: if (how.is_empty()) Err(Unsaid) else Ok(how) })
}

## A stat to search for has to be one the weights name, so a typo in it isn't searched for unseen.
weighted_stat : Str, { place : Str, weights : List(Verdict.Weight) } -> Try(Str, Build.Problem)
weighted_stat = |stat, { place, weights }|
	if weights.any(|weighted| weighted.stat == stat) {
		Ok(stat)
	} else {
		Err(UnweightedStat({ place, stat }))
	}

## A skill can be an object or only an id, such as "Metadata/Items/Gem/SkillGemBoneCage", so this
## looks for the ids themselves. Only an object can have a note, or the levels it's used at. Those
## count from 0, as in [5, 100] for a skill used from level 6, so 0 is from the start.
skills_in :
	Str -> List({ name : Str, note : Try(Str, [NoNote]), from_level : U64, is_cut : Bool })
skills_in = |text| {
	noted : Try({ skills : List(Lenient({ id : Str, additional_text : Str })) }, [InvalidJson(Str)])
	noted = Json.parse(text)
	notes = noted.map_ok(|build| objects_in(build.skills)) ?? []
	timed : Try(
		{ skills : List(Lenient({ id : Str, level_interval : List(U64) })) },
		[InvalidJson(Str)],
	)
	timed = Json.parse(text)
	times = timed.map_ok(|build| objects_in(build.skills)) ?? []
	text
		.split_on("\"")
		.keep_if(|part| part.starts_with("Metadata/Items/"))
		.keep_oks(|id| id.split_first("/SkillGem").map_ok(|parts| { id, short_id: parts.after }))
		.map(
			|{ id, short_id }| {
				noted_skill = notes.find_first(|skill| skill.id == id)
				timed_skill = times.find_first(|skill| skill.id == id)
				{
					name: Skill.name_of(short_id),
					note: match noted_skill {
						Ok({ additional_text, .. }) if !additional_text.is_empty() =>
							Ok(additional_text)
						_ => Err(NoNote)
					},
					from_level: timed_skill.map_ok(
						|skill| (skill.level_interval.first() ?? 0) + 1,
					) ?? 1,

					# One id is spelled "Ascendany".
					is_cut: !short_id.starts_with("Ascendan"),
				}
			},
		)
}

## The skills written as objects, leaving out those that are only an id.
objects_in : List(Lenient(skill)) -> List(skill)
objects_in = |skills|
	skills.keep_oks(|skill| Lenient.usable(skill, { place: "skills", should_be: "an object" }))

## Whether the section doesn't say the skill comes from gear or a passive.
is_cut_by_section : Str, { granted_skills : List(Verdict.GrantedSkill), play : Play.Plan } -> Bool
is_cut_by_section = |name, { granted_skills, play }| {
	is_granted = granted_skills.any(|granted| Skill.is_same(granted.skill, name))
	match play.sources.find_first(|source| Skill.is_same(source.skill, name)) {
		Ok({ from: Gear(_), .. }) | Ok({ from: Passive, .. }) => False
		_ => !is_granted
	}
}

## Whether a skill comes from an ascendancy or another passive. Its support sockets come with the
## character's level, so no orb adds one. An orb can add one to a skill from gear.
is_from_passive :
	Str, { skills : List({ name : Str, is_cut : Bool, ..others }), play : Play.Plan } -> Bool
is_from_passive = |name, { skills, play }| {
	is_ascendancy = skills.any(|skill| Skill.is_same(skill.name, name) and !skill.is_cut)
	is_ascendancy or play.sources.any(
		|source| Skill.is_same(source.skill, name) and source.from == Passive,
	)
}

## The skills the section names come first, in its order.
in_level_order : List({ name : Str, ..others }), List(Str) -> List({ name : Str, ..others })
in_level_order = |skills, level_order| {
	is_named = |skill, name| Skill.is_same(skill.name, name)
	first = level_order.join_map(|name| skills.keep_if(|skill| is_named(skill, name)))
	first.concat(skills.drop_if(|skill| level_order.any(|name| is_named(skill, name))))
}

## What the rest of the file says about attributes. A passive can be an object or only an id too.
plan_in : Str -> Reach.Plan
plan_in = |text| {
	named : Try({ ascendancy : Str }, [InvalidJson(Str)])
	named = Json.parse(text)
	planned : Try({ passives : List(Anything) }, [InvalidJson(Str)])
	planned = Json.parse(text)
	{
		ascendancy: named.map_ok(|build| build.ascendancy).map_err(|_| NoAscendancy),
		attribute_passives: text.split_on("\"").keep_if(Reach.is_attribute_passive),
		length: planned.map_ok(|build| build.passives.len()) ?? 0,
	}
}

how_far_failed : Build.Failure -> U8
how_far_failed = |failure|
	match failure {
		NoBuildPicked => 0
		Unusable({ problem, .. }) => how_far(problem)
	}

## Builds that got further are closer to working, so their problems are the ones to show.
how_far : Build.Problem -> U8
how_far = |problem|
	match problem {
		NoFile => 1
		NoSection => 2
		NotJson => 3
		Missing(_) | WrongType(_) | UnknownClass(_) | UnknownField(_) | UnweightedStat(_) => 4
	}

file_name : Str -> Str
file_name = |path| path.split_last("/").map_ok(|parts| parts.after) ?? path

test_build : Str
test_build =
	\\{
	\\  "name": "Test",
	\\  "ascendancy": "Witch2",
	\\  "passives": [
	\\    "strength89",
	\\    { "id": "spells18", "level_interval": [0, 100] },
	\\    { "id": "attributes33" }
	\\  ],
	\\  "skills": [
	\\    "Metadata/Items/Gems/SkillGemContagion",
	\\    "Metadata/Items/Gem/SkillGemGalvanicShards",
	\\    {
	\\      "id": "Metadata/Items/Gem/SkillGemBoneCage",
	\\      "support_skills": ["Metadata/Items/Gems/SupportGemMobility"],
	\\      "additional_text": "Hits around you."
	\\    }
	\\  ],
	\\  "nevermore": {
	\\    "slots": [
	\\      { "class": "Helmets", "needs_energy_shield": true },
	\\      { "class": "Boots", "needs_energy_shield": false }
	\\    ],
	\\    "granted_skills": [],
	\\    "energy_shield_weight": 0.3,
	\\    "weights": [{ "stat": "+# to maximum Life", "weight": 0.3 }]
	\\  }
	\\}

expect profile_in(test_build) == Ok({
	slots: [
		{ class: Helmets, needs_energy_shield: True },
		{ class: Boots, needs_energy_shield: False },
	],
	later_slots: [],
	granted_skills: [],
	energy_shield_weight: 0.3,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "+# to maximum Life", weight: 0.3 }],
	search: Err(NotSet),
	skills: [
		{ name: "Contagion", note: Err(NoNote), from_level: 1, is_cut: True },
		{ name: "Shockburst Shards", note: Err(NoNote), from_level: 1, is_cut: True },
		{ name: "BoneCage", note: Ok("Hits around you."), from_level: 1, is_cut: True },
	],
	support_order: [],
	plan: {
		ascendancy: Ok("Witch2"),
		attribute_passives: ["strength89", "attributes33"],
		length: 3,
	},
	play: { sources: [], stages: [] },
})

# A build without the section is one the game made, not a mistake.
expect profile_in("{ \"name\": \"Test\" }") == Err(NoSection)

# A build can leave its passives and ascendancy out.
expect plan_in("{ \"name\": \"Test\" }") == Reach.no_plan

# The file ends early, or has a comma too many.
expect profile_in("") == Err(NotJson)
expect profile_in(test_build.drop_suffix("}")) == Err(NotJson)
expect profile_in(test_build.replace_each("0.3 }]", "0.3 },]")) == Err(NotJson)

expect profile_in("{ \"nevermore\": [] }") == Err(
	WrongType({ place: "nevermore", should_be: "an object" }),
)

# A field is left out, or spelled wrong.
expect profile_in(test_build.replace_each("\"granted_skills\": [],", "")) == Err(
	Missing({ place: "granted_skills", found_instead: Err(NothingElse) }),
)
expect profile_in(test_build.replace_each("\"weights\"", "\"weight\"")) == Err(
	Missing({ place: "weights", found_instead: Ok("weight") }),
)
expect profile_in(test_build.replace_each(", \"needs_energy_shield\": false", "")) == Err(
	Missing({ place: "slots entry 2: needs_energy_shield", found_instead: Err(NothingElse) }),
)

# An optional field is read when it's there, and a typo in its name doesn't pass for leaving it out.
with_optional : Str -> Str
with_optional = |field|
	test_build.replace_each("\"granted_skills\": [],", "\"granted_skills\": [], ${field},")

expect profile_in(with_optional("\"pure_energy_shield_after_level\": 16")).map_ok(
	|profile| profile.pure_energy_shield_after_level,
) == Ok(Ok(16))
expect profile_in(with_optional("\"pure_energy_shield_after\": 16")) == Err(
	UnknownField("pure_energy_shield_after"),
)
expect ["\"16\"", "16.5", "-1", "null"]
	.map(|level| profile_in(with_optional("\"pure_energy_shield_after_level\": ${level}")))
	.all(
		|read| read == Err(
			WrongType({ place: "pure_energy_shield_after_level", should_be: "a whole number" }),
		),
	)

# How the build is played is read when it's there.
play_section : Str
play_section =
	\\"play": {
	\\  "sources": [
	\\    { "skill": "Bone Blast", "from": "Wands" },
	\\    { "skill": "Exsanguinate", "from": "passive" },
	\\    { "skill": "Bone Cage", "from": "cut" }
	\\  ],
	\\  "stages": [
	\\    { "from_level": 1, "pack": [{ "skill": "Contagion", "how": "First" }], "boss": [] }
	\\  ]
	\\}

expect profile_in(with_optional(play_section)).map_ok(|profile| profile.play) == Ok({
	sources: [
		{ skill: "Bone Blast", from: Gear(Wands) },
		{ skill: "Exsanguinate", from: Passive },
		{ skill: "Bone Cage", from: Cut },
	],
	stages: [{ from_level: 1, pack: [{ skill: "Contagion", how: Ok("First") }], boss: [] }],
})
expect profile_in(test_build.replace_each("Hits around you.", ""))
	.map_ok(|profile| profile.skills.map(|skill| skill.note)) == Ok([
	Err(NoNote),
	Err(NoNote),
	Err(NoNote),
])
expect profile_in(with_optional(play_section.replace_each("First", "")))
	.map_ok(|profile| profile.play.stages.map(|stage| stage.pack)) == Ok([
	[{ skill: "Contagion", how: Err(Unsaid) }],
])
expect profile_in(with_optional(play_section.replace_each("\"Wands\"", "\"wand\""))) == Err(
	UnknownClass({ place: "play: sources entry 1: from", class: "wand", meant: Ok(Wands) }),
)
expect profile_in(with_optional(play_section.replace_each(", \"boss\": []", ""))) == Err(
	Missing({ place: "play: stages entry 1: boss", found_instead: Err(NothingElse) }),
)
expect profile_in(
	with_optional(play_section.replace_each("\"from_level\": 1", "\"from_level\": \"1\"")),
) == Err(
	WrongType({ place: "play: stages entry 1: from_level", should_be: "a whole number" }),
)
expect profile_in(
	with_optional(play_section.replace_each("\"how\": \"First\"", "\"how\": 1")),
) == Err(
	WrongType({ place: "play: stages entry 1: pack entry 1: how", should_be: "text" }),
)
expect profile_in(with_optional("\"play\": []")) == Err(
	WrongType({ place: "play", should_be: "an object" }),
)

# A value is the wrong kind.
expect profile_in(
	test_build.replace_each("\"energy_shield_weight\": 0.3", "\"energy_shield_weight\": \"0.3\""),
) == Err(
	WrongType({ place: "energy_shield_weight", should_be: "a number" }),
)
expect profile_in(
	test_build.replace_each("\"needs_energy_shield\": false", "\"needs_energy_shield\": \"no\""),
) == Err(
	WrongType({ place: "slots entry 2: needs_energy_shield", should_be: "true or false" }),
)
expect profile_in(test_build.replace_each("\"weight\": 0.3", "\"weight\": \"0.3\"")) == Err(
	WrongType({ place: "weights entry 1: weight", should_be: "a number" }),
)
expect profile_in(test_build.replace_each("\"slots\": [", "\"slots\": [\"Helmets\", ")) == Err(
	WrongType({ place: "slots entry 1", should_be: "an object" }),
)
expect profile_in(
	test_build.replace_each(
		"\"weights\": [{ \"stat\": \"+# to maximum Life\", \"weight\": 0.3 }]",
		"\"weights\": { \"+# to maximum Life\": 0.3 }",
	),
) == Err(
	WrongType({ place: "weights", should_be: "a list" }),
)

# A class the game doesn't have never matches an item.
expect profile_in(test_build.replace_each("Helmets", "Helmet")) == Err(
	UnknownClass({ place: "slots entry 1", class: "Helmet", meant: Ok(Helmets) }),
)
expect profile_in(test_build.replace_each("Boots", "Shoes")) == Err(
	UnknownClass({ place: "slots entry 2", class: "Shoes", meant: Err(NoGuess) }),
)
expect {
	granted =
		\\"granted_skills": [
		\\  { "class": "sceptres", "skill": "Skeletal Warrior", "bases": ["Rattling Sceptre"] }
		\\]
	profile_in(test_build.replace_each("\"granted_skills\": []", granted)) == Err(
		UnknownClass({ place: "granted_skills entry 1", class: "sceptres", meant: Ok(Sceptres) }),
	)
}
expect {
	granted =
		\\"granted_skills": [
		\\  { "class": "Sceptres", "skill": "Skeletal Warrior", "bases": ["Rattling Sceptre", 7] }
		\\]
	profile_in(test_build.replace_each("\"granted_skills\": []", granted)) == Err(
		WrongType({ place: "granted_skills entry 1: bases entry 2", should_be: "text" }),
	)
}

expect Build.active_builds(
	"[{\"character\":\"Someone\",\"path\":\"file:C:/Builds/Test one.build\",\"order\":1}]",
) == [
	{
		path: "C:/Builds/Test one.build",
		character: Ok("Someone"),
	},
]
expect Build.active_builds("[{\"path\":\"file:C:/Builds/Test one.build\"}]") == [
	{
		path: "C:/Builds/Test one.build",
		character: Err(Unnamed),
	},
]
expect Build.active_builds("") == []

# Several builds can be picked at once, and the first one that works is used.
expect Build.profile_of([]) == Err(NoBuildPicked)
expect Build.profile_of([
	{ path: "C:/Builds/One.build", character: Ok("Ann"), text: Err(NotFound) },
]) == Err(
	Unusable({ file: "One.build", problem: NoFile }),
)
expect {
	picked = Build.profile_of([
		{ path: "C:/Builds/One.build", character: Ok("Ann"), text: Ok("{}") },
		{ path: "C:/Builds/Two.build", character: Ok("Bea"), text: Ok(test_build) },
	])
	picked.map_ok(|build| build.character) == Ok(Ok("Bea"))
}

# With none that work, the one with a section is the one being fixed.
expect Build.profile_of([
	{ path: "C:/Builds/One.build", character: Err(Unnamed), text: Ok("{}") },
	{
		path: "C:/Builds/Two.build",
		character: Err(Unnamed),
		text: Ok(test_build.replace_each("Helmets", "Helmet")),
	},
	{ path: "C:/Builds/Three.build", character: Err(Unnamed), text: Err(NotFound) },
]) == Err(
	Unusable({
		file: "Two.build",
		problem: UnknownClass({ place: "slots entry 1", class: "Helmet", meant: Ok(Helmets) }),
	}),
)

# A skill says from which level it's used, and one that comes with gear, a passive or an ascendancy
# isn't cut. The section can say which to level first.
expect {
	build =
		\\{
		\\  "skills": [
		\\    { "id": "Metadata/Items/Gem/SkillGemBoneCage", "level_interval": [5, 100] },
		\\    "Metadata/Items/Gems/SkillGemSkeletalWarriorWeaponSkill",
		\\    "Metadata/Items/Gems/SkillGemExsanguinate",
		\\    {
		\\      "id": "Metadata/Items/Gem/SkillGemAscendancyLifeRemnants",
		\\      "level_interval": [0, 100]
		\\    },
		\\    "Metadata/Items/Gems/SkillGemContagion"
		\\  ],
		\\  "nevermore": {
		\\    "slots": [],
		\\    "granted_skills": [{ "class": "Sceptres", "skill": "Skeletal Warrior", "bases": [] }],
		\\    "energy_shield_weight": 0,
		\\    "weights": [],
		\\    "play": { "sources": [{ "skill": "Exsanguinate", "from": "passive" }], "stages": [] },
		\\    "level_order": ["Contagion"]
		\\  }
		\\}
	profile_in(build).map_ok(
		|profile| profile.skills.map(
			|{ name, from_level, is_cut, .. }| { name, from_level, is_cut },
		),
	) == Ok([
		{ name: "Contagion", from_level: 1, is_cut: True },
		{ name: "BoneCage", from_level: 6, is_cut: True },
		{ name: "Skeletal Warrior", from_level: 1, is_cut: False },
		{ name: "Exsanguinate", from_level: 1, is_cut: False },
		{ name: "LifeRemnants", from_level: 1, is_cut: False },
	])
}

expect profile_in(with_optional("\"level_order\": \"Contagion\"")) == Err(
	WrongType({ place: "level_order", should_be: "a list" }),
)

# Which skills get more support sockets first is read when it's there, in its own order.
expect profile_in(with_optional("\"support_order\": [\"Bone Cage\", \"Contagion\"]"))
	.map_ok(|profile| profile.support_order) == Ok(["Bone Cage", "Contagion"])
expect profile_in(with_optional("\"support_order\": [\"Bone Cage\", 3]")) == Err(
	WrongType({ place: "support_order entry 2", should_be: "text" }),
)

# One from a passive or an ascendancy is left out, because no orb gives it a socket. One from gear
# stays.
expect {
	build =
		\\{
		\\  "skills": [
		\\    "Metadata/Items/Gem/SkillGemAscendancyLifeRemnants",
		\\    "Metadata/Items/Gems/SkillGemSkeletalWarriorWeaponSkill",
		\\    "Metadata/Items/Gem/SkillGemBoneCage"
		\\  ],
		\\  "nevermore": {
		\\    "slots": [],
		\\    "granted_skills": [{ "class": "Sceptres", "skill": "Skeletal Warrior", "bases": [] }],
		\\    "energy_shield_weight": 0,
		\\    "weights": [],
		\\    "play": {
		\\      "sources": [
		\\        { "skill": "Exsanguinate", "from": "passive" },
		\\        { "skill": "Bone Blast", "from": "Wands" }
		\\      ],
		\\      "stages": []
		\\    },
		\\    "support_order": [
		\\      "Life Remnants",
		\\      "Exsanguinate",
		\\      "Bone Blast",
		\\      "Skeletal Warrior",
		\\      "Bone Cage"
		\\    ]
		\\  }
		\\}
	profile_in(build).map_ok(|profile| profile.support_order) == Ok([
		"Bone Blast",
		"Skeletal Warrior",
		"Bone Cage",
	])
}

# What to search for is read when it's there, and only names stats from the weights.
expect profile_in(with_optional("\"search\": [\"+# to maximum Life\"]"))
	.map_ok(|profile| profile.search) == Ok(Ok(["+# to maximum Life"]))
expect profile_in(with_optional("\"search\": [\"+# to maximum Lif\"]")) == Err(
	UnweightedStat({ place: "search entry 1", stat: "+# to maximum Lif" }),
)
expect profile_in(with_optional("\"search\": \"+# to maximum Life\"")) == Err(
	WrongType({ place: "search", should_be: "a list" }),
)

## The test build with another field in the slot for boots.
boots_with : Str -> Str
boots_with = |field|
	test_build.replace_each(
		"\"needs_energy_shield\": false",
		"\"needs_energy_shield\": false, ${field}",
	)

# A slot can say the level it counts from. One from level 1 is like one that doesn't say.
expect {
	slots_from = |level|
		profile_in(boots_with("\"from_level\": ${level}")).map_ok(
			|{ slots, later_slots, .. }| (slots.len(), later_slots),
		)
	boots = { class: Boots, needs_energy_shield: False }
	["1", "2", "31"].map(slots_from) == [
		Ok((2, [])),
		Ok((1, [{ slot: boots, from_level: 2 }])),
		Ok((1, [{ slot: boots, from_level: 31 }])),
	]
}
expect profile_in(boots_with("\"from_level\": \"31\"")) == Err(
	WrongType({ place: "slots entry 2: from_level", should_be: "a whole number" }),
)

# Without its right name, the slot would count from level 1.
expect profile_in(boots_with("\"starts_at\": 31")) == Err(
	UnknownField("slots entry 2: starts_at"),
)
