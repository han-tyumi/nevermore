import Anything
import Kind
import Lenient
import Verdict

## The game's own build files, which can have a "nevermore" section with what items are worth.
Build := [].{

	## What's wrong with the nevermore section, or why there's none to read. Places are worded
	## the way the player wrote them, such as "slots entry 2: needs_energy_shield".
	Problem : [
		NoFile,
		NotJson,
		NoSection,
		Missing({ place : Str, found_instead : Try(Str, [NothingElse]) }),
		WrongType({ place : Str, should_be : Str }),
		UnknownClass({ place : Str, class : Str, meant : Try(Str, [NoGuess]) }),
		UnknownField(Str),
	]

	## Why no build could be used.
	Failure : [NoBuildPicked, Unusable({ file : Str, problem : Problem })]

	## Finds the files of the builds picked in the game, in its setting about them, with the
	## character each is for when the setting says.
	active_builds : Str -> List({ path : Str, character : Try(Str, [Unnamed]) })
	active_builds = |setting| {
		named : Try(List({ path : Str, character : Str }), [InvalidJson(Str)])
		named = Json.parse(setting)
		unnamed : Try(List({ path : Str }), [InvalidJson(Str)])
		unnamed = Json.parse(setting)
		match named {
			Ok(builds) => builds.map(|{ path, character }| { path: path.drop_prefix("file:"), character: Ok(character) })
			Err(_) => unnamed.ok_or([]).map(|{ path }| { path: path.drop_prefix("file:"), character: Err(Unnamed) })
		}
	}

	## Takes the profile from the first build that has a usable one, with the character it is for.
	## When none does, it reports the problem of the build that got furthest, since that's the one
	## being worked on.
	profile_of : List({ path : Str, character : Try(Str, [Unnamed]), text : Try(Str, [NotFound]) }) -> Try({ profile : Verdict.Profile, character : Try(Str, [Unnamed]) }, Failure)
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

	## The JSON parser only says "Invalid JSON" or which field is missing, so this reads the text in
	## steps, to tell where a mistake is. Adding a field to the section means adding it here, to
	## RawSection and to needed_fields. One that can be left out goes in optional_fields instead, and
	## is read like pure_energy_shield_after_level.
	profile_in : Str -> Try(Verdict.Profile, Problem)
	profile_in = |text| {
		sections : Try({ nevermore : Anything }, [InvalidJson(Str)])
		sections = Json.parse(text)
		_ = sections ? |InvalidJson(message)| if (message == "Missing field: nevermore") NoSection else NotJson

		names : Try({ nevermore : Dict(Str, Anything) }, [InvalidJson(Str)])
		names = Json.parse(text)
		{ nevermore: fields } = names ? |_| not_an_object
		check_field_names(fields.keys())?

		build : Try({ nevermore : RawSection }, [InvalidJson(Str)])
		build = Json.parse(text)
		{ nevermore } = build ? |_| not_an_object

		slots = read_list(nevermore.slots, { list: "slots", each_is: "an object", read_entry: read_slot })?
		granted_skills = read_list(nevermore.granted_skills, { list: "granted_skills", each_is: "an object", read_entry: read_granted_skill })?
		energy_shield_weight = usable(nevermore.energy_shield_weight, { place: "energy_shield_weight", should_be: "a number" })?
		weights = read_list(nevermore.weights, { list: "weights", each_is: "an object", read_entry: read_weight })?

		numbers : Try({ nevermore : Dict(Str, Lenient(U64)) }, [InvalidJson(Str)])
		numbers = Json.parse(text)
		{ nevermore: whole_numbers } = numbers ? |_| not_an_object
		pure_energy_shield_after_level = match whole_numbers.get("pure_energy_shield_after_level") {
			Ok(level) => Ok(usable(level, { place: "pure_energy_shield_after_level", should_be: "a whole number" })?)
			Err(_) => Err(NotSet)
		}
		Ok({ slots, granted_skills, energy_shield_weight, pure_energy_shield_after_level, weights, skills: skills_in(text) })
	}
}

## The section as written, where each value can be wrong without hiding the rest.
RawSection : {
	slots : Lenient(List(Lenient({ class : Lenient(Str), needs_energy_shield : Lenient(Bool) }))),
	granted_skills : Lenient(List(Lenient({ class : Lenient(Str), skill : Lenient(Str), bases : Lenient(List(Lenient(Str))) }))),
	energy_shield_weight : Lenient(Dec),
	weights : Lenient(List(Lenient({ stat : Lenient(Str), weight : Lenient(Dec) }))),
}

needed_fields : List(Str)
needed_fields = ["slots", "granted_skills", "energy_shield_weight", "weights"]

optional_fields : List(Str)
optional_fields = ["pure_energy_shield_after_level"]

profile_from_file : Try(Str, [NotFound]) -> Try(Verdict.Profile, Build.Problem)
profile_from_file = |file|
	match file {
		Ok(text) => Build.profile_in(text)
		Err(NotFound) => Err(NoFile)
	}

not_an_object : Build.Problem
not_an_object = WrongType({ place: "nevermore", should_be: "an object" })

## Builds that got further are closer to working, so their problems are the ones to show.
how_far : Build.Problem -> U8
how_far = |problem|
	match problem {
		NoFile => 1
		NoSection => 2
		NotJson => 3
		_ => 4
	}

how_far_failed : Build.Failure -> U8
how_far_failed = |failure|
	match failure {
		NoBuildPicked => 0
		Unusable({ problem, .. }) => how_far(problem)
	}

file_name : Str -> Str
file_name = |path| path.split_last("/").map_ok(|parts| parts.after).ok_or(path)

check_field_names : List(Str) -> Try({}, Build.Problem)
check_field_names = |names| {
	missing = needed_fields.drop_if(|field| names.contains(field))
	extra = names.drop_if(|name| needed_fields.contains(name) or optional_fields.contains(name))
	match (missing, extra) {
		([field, ..], _) => Err(Missing({ place: field, found_instead: extra.first().map_err(|_| NothingElse) }))
		([], [name, ..]) => Err(UnknownField(name))
		([], []) => Ok({})
	}
}

usable : Lenient(a), { place : Str, should_be : Str } -> Try(a, Build.Problem)
usable = |value, { place, should_be }|
	match value {
		Fine(inside) => Ok(inside)
		Broken(message) =>
			match message.split_first("Missing field: ") {
				Ok({ after, .. }) => Err(Missing({ place: "${place}: ${after}", found_instead: Err(NothingElse) }))
				Err(NotFound) => Err(WrongType({ place, should_be }))
			}
	}

read_list : Lenient(List(Lenient(entry))), { list : Str, each_is : Str, read_entry : entry, Str -> Try(read, Build.Problem) } -> Try(List(read), Build.Problem)
read_list = |raw, { list, each_is, read_entry }| {
	entries = usable(raw, { place: list, should_be: "a list" })?
	var $read = []
	var $number = 1.U64
	for entry in entries {
		place = "${list} entry ${$number.to_str()}"
		$read = $read.append(read_entry(usable(entry, { place, should_be: each_is })?, place)?)
		$number = $number + 1
	}
	Ok($read)
}

read_class : Lenient(Str), Str -> Try(Str, Build.Problem)
read_class = |raw, place| {
	class = usable(raw, { place: "${place}: class", should_be: "text" })?
	if Kind.is_class(class) {
		Ok(class)
	} else {
		Err(UnknownClass({ place, class, meant: Kind.find_meant(class).map_err(|_| NoGuess) }))
	}
}

read_slot = |slot, place|
	Ok({
		class: read_class(slot.class, place)?,
		needs_energy_shield: usable(slot.needs_energy_shield, { place: "${place}: needs_energy_shield", should_be: "true or false" })?,
	})

read_granted_skill = |granted, place|
	Ok({
		class: read_class(granted.class, place)?,
		skill: usable(granted.skill, { place: "${place}: skill", should_be: "text" })?,
		bases: read_list(granted.bases, { list: "${place}: bases", each_is: "text", read_entry: |base, _| Ok(base) })?,
	})

read_weight = |weighted, place|
	Ok({
		stat: usable(weighted.stat, { place: "${place}: stat", should_be: "text" })?,
		weight: usable(weighted.weight, { place: "${place}: weight", should_be: "a number" })?,
	})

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
	\\    "slots": [{ "class": "Helmets", "needs_energy_shield": true }, { "class": "Boots", "needs_energy_shield": false }],
	\\    "granted_skills": [],
	\\    "energy_shield_weight": 0.3,
	\\    "weights": [{ "stat": "+# to maximum Life", "weight": 0.3 }]
	\\  }
	\\}

expect Build.profile_in(test_build) == Ok({
	slots: [{ class: "Helmets", needs_energy_shield: True }, { class: "Boots", needs_energy_shield: False }],
	granted_skills: [],
	energy_shield_weight: 0.3,
	pure_energy_shield_after_level: Err(NotSet),
	weights: [{ stat: "+# to maximum Life", weight: 0.3 }],
	skills: ["Contagion", "BoneCage"],
})

# A build without the section is one the game made, not a mistake.
expect Build.profile_in("{ \"name\": \"Test\" }") == Err(NoSection)

# The file ends early, or has a comma too many.
expect Build.profile_in("") == Err(NotJson)
expect Build.profile_in(test_build.drop_suffix("}")) == Err(NotJson)
expect Build.profile_in(test_build.replace_each("0.3 }]", "0.3 },]")) == Err(NotJson)

expect Build.profile_in("{ \"nevermore\": [] }") == Err(WrongType({ place: "nevermore", should_be: "an object" }))

# A field is left out, or spelled wrong.
expect Build.profile_in(test_build.replace_each("\"granted_skills\": [],", "")) == Err(Missing({ place: "granted_skills", found_instead: Err(NothingElse) }))
expect Build.profile_in(test_build.replace_each("\"weights\"", "\"weight\"")) == Err(Missing({ place: "weights", found_instead: Ok("weight") }))
expect Build.profile_in(test_build.replace_each(", \"needs_energy_shield\": false", "")) == Err(Missing({ place: "slots entry 2: needs_energy_shield", found_instead: Err(NothingElse) }))

# An optional field is read when it's there, and a typo in its name doesn't pass for leaving it out.
with_optional : Str -> Str
with_optional = |field| test_build.replace_each("\"granted_skills\": [],", "\"granted_skills\": [], ${field},")

expect Build.profile_in(with_optional("\"pure_energy_shield_after_level\": 16")).map_ok(|profile| profile.pure_energy_shield_after_level) == Ok(Ok(16))
expect Build.profile_in(with_optional("\"pure_energy_shield_after\": 16")) == Err(UnknownField("pure_energy_shield_after"))
expect ["\"16\"", "16.5", "-1", "null"].map(|level| Build.profile_in(with_optional("\"pure_energy_shield_after_level\": ${level}"))).all(|read| read == Err(WrongType({ place: "pure_energy_shield_after_level", should_be: "a whole number" })))

# A value is the wrong kind.
expect Build.profile_in(test_build.replace_each("\"energy_shield_weight\": 0.3", "\"energy_shield_weight\": \"0.3\"")) == Err(WrongType({ place: "energy_shield_weight", should_be: "a number" }))
expect Build.profile_in(test_build.replace_each("\"needs_energy_shield\": false", "\"needs_energy_shield\": \"no\"")) == Err(WrongType({ place: "slots entry 2: needs_energy_shield", should_be: "true or false" }))
expect Build.profile_in(test_build.replace_each("\"weight\": 0.3", "\"weight\": \"0.3\"")) == Err(WrongType({ place: "weights entry 1: weight", should_be: "a number" }))
expect Build.profile_in(test_build.replace_each("\"slots\": [", "\"slots\": [\"Helmets\", ")) == Err(WrongType({ place: "slots entry 1", should_be: "an object" }))
expect Build.profile_in(test_build.replace_each("\"weights\": [{ \"stat\": \"+# to maximum Life\", \"weight\": 0.3 }]", "\"weights\": { \"+# to maximum Life\": 0.3 }")) == Err(WrongType({ place: "weights", should_be: "a list" }))

# A class the game doesn't have never matches an item.
expect Build.profile_in(test_build.replace_each("Helmets", "Helmet")) == Err(UnknownClass({ place: "slots entry 1", class: "Helmet", meant: Ok("Helmets") }))
expect Build.profile_in(test_build.replace_each("Boots", "Shoes")) == Err(UnknownClass({ place: "slots entry 2", class: "Shoes", meant: Err(NoGuess) }))
expect Build.profile_in(test_build.replace_each("\"granted_skills\": []", "\"granted_skills\": [{ \"class\": \"sceptres\", \"skill\": \"Skeletal Warrior\", \"bases\": [\"Rattling Sceptre\"] }]")) == Err(UnknownClass({ place: "granted_skills entry 1", class: "sceptres", meant: Ok("Sceptres") }))
expect Build.profile_in(test_build.replace_each("\"granted_skills\": []", "\"granted_skills\": [{ \"class\": \"Sceptres\", \"skill\": \"Skeletal Warrior\", \"bases\": [\"Rattling Sceptre\", 7] }]")) == Err(WrongType({ place: "granted_skills entry 1: bases entry 2", should_be: "text" }))

expect Build.active_builds("[{\"character\":\"Someone\",\"path\":\"file:C:/Builds/Test one.build\",\"order\":1}]") == [{ path: "C:/Builds/Test one.build", character: Ok("Someone") }]
expect Build.active_builds("[{\"path\":\"file:C:/Builds/Test one.build\"}]") == [{ path: "C:/Builds/Test one.build", character: Err(Unnamed) }]
expect Build.active_builds("") == []

# Several builds can be picked at once, and the first one that works is used.
expect Build.profile_of([]) == Err(NoBuildPicked)
expect Build.profile_of([{ path: "C:/Builds/One.build", character: Ok("Ann"), text: Err(NotFound) }]) == Err(Unusable({ file: "One.build", problem: NoFile }))
expect Build.profile_of([{ path: "C:/Builds/One.build", character: Ok("Ann"), text: Ok("{}") }, { path: "C:/Builds/Two.build", character: Ok("Bea"), text: Ok(test_build) }]).map_ok(|picked| picked.character) == Ok(Ok("Bea"))

# With none that work, the one with a section is the one being fixed.
expect Build.profile_of([
	{ path: "C:/Builds/One.build", character: Err(Unnamed), text: Ok("{}") },
	{ path: "C:/Builds/Two.build", character: Err(Unnamed), text: Ok(test_build.replace_each("Helmets", "Helmet")) },
	{ path: "C:/Builds/Three.build", character: Err(Unnamed), text: Err(NotFound) },
]) == Err(Unusable({ file: "Two.build", problem: UnknownClass({ place: "slots entry 1", class: "Helmet", meant: Ok("Helmets") }) }))
