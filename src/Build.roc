import Anything
import Item
import Kind
import Lenient
import Play
import Reach
import Resisted
import Skill
import Start
import Support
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
		UnknownSupport({ place : Str, id : Str }),
		UnknownSkill({ place : Str, skill : Str }),
		OldPlay(Str),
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

## What the section says about a support, which can be only a part of it.
RawSupport : {
	id : Lenient(Str),
	name : Try(Lenient(Str), [Missing]),
	gem_level : Try(Lenient(U64), [Missing]),
	attribute : Try(Lenient(Str), [Missing]),
}

RawSource : { skill : Lenient(Str), from : Lenient(Str) }

RawStep : { skill : Lenient(Str), how : Try(Lenient(Str), [Missing]) }

RawCase : {
	what : Lenient(Str),
	seen_as : Try(Lenient(Str), [Missing]),
	use : Lenient(List(Lenient(RawStep))),
}

## What a stage or a slot needs before it starts, each in a field of its own, beside the others.
RawNeeds(others) : {
	from_level : Try(Lenient(U64), [Missing]),
	from_skill : Try(Lenient(Str), [Missing]),
	from_skill_level : Try(Lenient(U64), [Missing]),
	from_gear : Try(Lenient(Str), [Missing]),
	..others,
}

RawStage : RawNeeds(
	{
		rule : Try(Lenient(Str), [Missing]),
		against : Lenient(List(Lenient(RawCase))),
		others : Try(Lenient(List(Lenient(RawStep))), [Missing]),
	},
)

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
	slot_names : Try({ nevermore : { slots : List(Names) } }, [InvalidJson(Str)])
	slot_names = Json.parse(text)
	slot_entries = slot_names.map_ok(|named| named.nevermore.slots) ?? []
	check_each(slot_entries, { list: "slots", known: slot_fields })?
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

	planned_skills = skills_in(text)
	named_skills = planned_skills.map(|skill| skill.name)
		.concat(granted_skills.map(|granted| granted.skill))
	plays : Try({ nevermore : Dict(Str, Lenient(RawPlay)) }, [InvalidJson(Str)])
	plays = Json.parse(text)
	{ nevermore: as_plays } = plays ? |_| not_an_object
	play = match as_plays.get("play") {
		Ok(raw) => {
			check_play_names(text)?
			usable = Lenient.usable(raw, { place: "play", should_be: "an object" })?
			read_play(usable, { skills: named_skills })?
		}
		Err(_) => { sources: [], stages: [] }
	}
	known_skills = named_skills.concat(play.sources.map(|source| source.skill))
	starts : Try(
		{ nevermore : { slots : Lenient(List(Lenient(RawNeeds({})))) } },
		[InvalidJson(Str)],
	)
	starts = Json.parse(text)
	{ nevermore: { slots: raw_needs } } = starts ? |_| not_an_object
	read_slot_needs = |raw, place| read_needs(raw, { place, skills: known_skills })
	slot_needs = Lenient.read_list(
		raw_needs,
		{ list: "slots", each_is: "an object", read_entry: read_slot_needs },
	)?
	waiting = slots.map2(
		slot_needs,
		|slot, needs| { slot, needs: needs.drop_if(is_from_first_level) },
	)
	is_from_start = |{ needs, .. }| needs.is_empty()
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
	is_socketed_by_level = |name| is_from_passive(name, { skills: planned_skills, play })
	planned_order = names_in("support_order")?
	support_order = planned_order.drop_if(is_socketed_by_level)
	supports = Support.in_order(read_supports(text)?, planned_order)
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
		slots: waiting.keep_if(is_from_start).map(|{ slot, .. }| slot),
		later_slots: waiting.drop_if(is_from_start),
		granted_skills,
		energy_shield_weight,
		pure_energy_shield_after_level,
		weights,
		resisted: Resisted.unknown,
		search,
		skills,
		level_order,
		support_order,
		supports,
		plan: plan_in(text),
		play,
	})
}

needed_fields : List(Str)
needed_fields = ["slots", "granted_skills", "energy_shield_weight", "weights"]

optional_fields : List(Str)
optional_fields = [
	"pure_energy_shield_after_level",
	"play",
	"level_order",
	"support_order",
	"supports",
	"search",
]

slot_fields : Known
slot_fields = { needed: ["class", "needs_energy_shield"], optional: need_fields }

## A slot from level 1 is one from the start, which is the same while the level isn't known.
is_from_first_level : Start.Need -> Bool
is_from_first_level = |need|
	match need {
		Level(level) => level <= 1
		Skill(_) | Gear(_) => False
	}

read_slot : RawSlot, Str -> Try(Verdict.Slot, Build.Problem)
read_slot = |slot, place|
	Ok({
		class: read_class(slot.class, place)?,
		needs_energy_shield: Lenient.usable(
			slot.needs_energy_shield,
			{ place: "${place}: needs_energy_shield", should_be: "true or false" },
		)?,
	})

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

## The fields of an object, by name.
Names : Dict(Str, Anything)

## The stages of play, read as one shape, when the file has them in that shape.
PlayAs(stage) : Try({ nevermore : { play : { stages : List(stage) } } }, [InvalidJson(Str)])

## Finds a field of a stage, case or skill in play that's misspelled, missing, or from before stages
## had cases, which the parser would pass over. Where play isn't the shape to look in, the read that
## follows says what's wrong.
check_play_names : Str -> Try({}, Build.Problem)
check_play_names = |text| {
	staged : PlayAs(Names)
	staged = Json.parse(text)
	var $number = 1.U64
	for fields in staged.map_ok(|build| build.nevermore.play.stages) ?? [] {
		place = "play: stages entry ${$number.to_str()}"
		if fields.contains("pack") or fields.contains("boss") {
			return Err(OldPlay(place))
		}
		check_names(fields, { place, known: stage_fields })?
		$number = $number + 1
	}

	cased : PlayAs({ against : List(Names), others : Try(List(Names), [Missing]) })
	cased = Json.parse(text)
	$number = 1
	for { against, others } in cased.map_ok(|build| build.nevermore.play.stages) ?? [] {
		place = "play: stages entry ${$number.to_str()}"
		check_each(against, { list: "${place}: against", known: case_fields })?
		check_each(others ?? [], { list: "${place}: others", known: step_fields })?
		$number = $number + 1
	}

	used : PlayAs({ against : List({ use : List(Names) }) })
	used = Json.parse(text)
	$number = 1
	for { against } in used.map_ok(|build| build.nevermore.play.stages) ?? [] {
		var $case_number = 1.U64
		for { use } in against {
			stage = "play: stages entry ${$number.to_str()}"
			list = "${stage}: against entry ${$case_number.to_str()}: use"
			check_each(use, { list, known: step_fields })?
			$case_number = $case_number + 1
		}
		$number = $number + 1
	}
	Ok({})
}

## The fields an object needs, and those it can leave out.
Known : { needed : List(Str), optional : List(Str) }

stage_fields : Known
stage_fields = { needed: ["against"], optional: ["rule", "others"].concat(need_fields) }

## The fields that say what a stage or a slot needs before it starts.
need_fields : List(Str)
need_fields = ["from_level", "from_skill", "from_skill_level", "from_gear"]

case_fields : Known
case_fields = { needed: ["what", "use"], optional: ["seen_as"] }

step_fields : Known
step_fields = { needed: ["skill"], optional: ["how"] }

## Reads how the build is played. The skills it names are the ones a stage can wait for, along with
## those in its sources.
read_play : RawPlay, { skills : List(Str) } -> Try(Play.Plan, Build.Problem)
read_play = |raw, { skills }| {
	sources = Lenient.read_list(
		raw.sources,
		{ list: "play: sources", each_is: "an object", read_entry: read_source },
	)?
	known_skills = skills.concat(sources.map(|source| source.skill))
	read_entry = |stage, place| read_stage(stage, { place, skills: known_skills })
	Ok({
		sources,
		stages: Lenient.read_list(
			raw.stages,
			{ list: "play: stages", each_is: "an object", read_entry },
		)?,
	})
}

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

## A stage has to say when it starts.
read_stage : RawStage, { place : Str, skills : List(Str) } -> Try(Play.Stage, Build.Problem)
read_stage = |stage, { place, skills }| {
	needs = read_needs(stage, { place, skills })?
	if needs.is_empty() {
		return Err(Missing({ place: "${place}: from_level", found_instead: Err(NothingElse) }))
	}
	Ok({
		needs,
		rule: said_in(stage.rule, "${place}: rule")?,
		against: Lenient.read_list(
			stage.against,
			{ list: "${place}: against", each_is: "an object", read_entry: read_case },
		)?,
		others: match stage.others {
			Ok(raw_others) =>
				Lenient.read_list(
					raw_others,
					{ list: "${place}: others", each_is: "an object", read_entry: read_step },
				)?
			Err(Missing) => []
		},
	})
}

## What a stage or a slot needs before it starts. A skill has to be one the build names, so a typo
## in it can't keep the change from ever starting, and a level of a skill needs the skill.
read_needs :
	RawNeeds(others), { place : Str, skills : List(Str) } -> Try(List(Start.Need), Build.Problem)
read_needs = |raw, { place, skills }| {
	whole_number = "a whole number"
	level = match raw.from_level {
		Ok(lenient) => {
			level_place = "${place}: from_level"
			[Level(Lenient.usable(lenient, { place: level_place, should_be: whole_number })?)]
		}
		Err(Missing) => []
	}
	skill_level = match raw.from_skill_level {
		Ok(lenient) => {
			should_be = whole_number
			Ok(Lenient.usable(lenient, { place: "${place}: from_skill_level", should_be })?)
		}
		Err(Missing) => Err(AnyLevel)
	}
	skill = match (raw.from_skill, skill_level) {
		(Ok(lenient), _) => {
			skill_place = "${place}: from_skill"
			name = Lenient.usable(lenient, { place: skill_place, should_be: "text" })?
			if !skills.any(|known| Skill.is_same(known, name)) {
				return Err(UnknownSkill({ place: skill_place, skill: name }))
			}
			[Skill({ skill: name, level: skill_level })]
		}
		(Err(Missing), Ok(_)) => {
			return Err(Missing({ place: "${place}: from_skill", found_instead: Err(NothingElse) }))
		}
		(Err(Missing), Err(AnyLevel)) => []
	}
	gear = match raw.from_gear {
		Ok(lenient) => {
			gear_place = "${place}: from_gear"
			class = Lenient.usable(lenient, { place: gear_place, should_be: "text" })?
			[Gear(known_class(class, gear_place)?)]
		}
		Err(Missing) => []
	}
	Ok(level.concat(skill).concat(gear))
}

known_class : Str, Str -> Try(Kind.Class, Build.Problem)
known_class = |class, place|
	Kind.find(class).map_err(
		|_| UnknownClass({ place, class, meant: Kind.find_meant(class).map_err(|_| NoGuess) }),
	)

read_case : RawCase, Str -> Try(Play.Case, Build.Problem)
read_case = |planned, place|
	Ok({
		what: Lenient.usable(planned.what, { place: "${place}: what", should_be: "text" })?,
		seen_as: said_in(planned.seen_as, "${place}: seen_as")?,
		use: Lenient.read_list(
			planned.use,
			{ list: "${place}: use", each_is: "an object", read_entry: read_step },
		)?,
	})

read_step : RawStep, Str -> Try(Play.Step, Build.Problem)
read_step = |step, place|
	Ok({
		skill: Lenient.usable(step.skill, { place: "${place}: skill", should_be: "text" })?,
		how: said_in(step.how, "${place}: how")?,
	})

## The supports for each skill, with what the section says about them.
read_supports : Str -> Try(List(Support.InSkill), Build.Problem)
read_supports = |text| {
	planned = supports_in(text)
	named : Try({ nevermore : { supports : List(Names) } }, [InvalidJson(Str)])
	named = Json.parse(text)
	entries = named.map_ok(|build| build.nevermore.supports) ?? []
	check_each(entries, { list: "supports", known: support_fields })?
	tables : Try(
		{ nevermore : Dict(Str, Lenient(List(Lenient(RawSupport)))) },
		[InvalidJson(Str)],
	)
	tables = Json.parse(text)
	{ nevermore: as_tables } = tables ? |_| not_an_object
	table = match as_tables.get("supports") {
		Ok(raw) => {
			read_entry = |support, place| read_support(support, { place, planned })
			Lenient.read_list(raw, { list: "supports", each_is: "an object", read_entry })?
		}
		Err(_) => []
	}
	describe = |support|
		match table.find_first(|entry| entry.id == support.id) {
			Ok({ name, gem_level, attribute, .. }) =>
				{ ..support, name: name ?? support.name, gem_level, attribute }
			Err(NotFound) => support
		}
	Ok(planned.map(|{ skill, wanted }| { skill, wanted: wanted.map(describe) }))
}

not_an_object : Build.Problem
not_an_object = WrongType({ place: "nevermore", should_be: "an object" })

support_fields : Known
support_fields = { needed: ["id"], optional: ["name", "gem_level", "attribute"] }

## A support has to be one that a skill in the build gets, so a typo in its id doesn't go unseen.
read_support :
	RawSupport,
	{ place : Str, planned : List(Support.InSkill) } -> Try(
		{
			id : Str,
			name : Try(Str, [Unsaid]),
			gem_level : Try(U64, [Unsaid]),
			attribute : Try(Item.Attribute, [Unsaid]),
		},
		Build.Problem,
	)
read_support = |support, { place, planned }| {
	written = Lenient.usable(support.id, { place: "${place}: id", should_be: "text" })?
	unknown = UnknownSupport({ place, id: written })
	id = Support.short_id(written) ? |_| unknown
	if !planned.any(|{ wanted, .. }| wanted.any(|known| known.id == id)) {
		return Err(unknown)
	}
	gem_level = match support.gem_level {
		Ok(raw) => {
			should_be = "a whole number"
			Ok(Lenient.usable(raw, { place: "${place}: gem_level", should_be })?)
		}
		Err(Missing) => Err(Unsaid)
	}
	attribute = match said_in(support.attribute, "${place}: attribute")? {
		Ok(name) => Ok(known_attribute(name, "${place}: attribute")?)
		Err(Unsaid) => Err(Unsaid)
	}
	Ok({ id, name: said_in(support.name, "${place}: name")?, gem_level, attribute })
}

check_each : List(Names), { list : Str, known : Known } -> Try({}, Build.Problem)
check_each = |objects, { list, known }| {
	var $number = 1.U64
	for fields in objects {
		check_names(fields, { place: "${list} entry ${$number.to_str()}", known })?
		$number = $number + 1
	}
	Ok({})
}

check_names : Names, { place : Str, known : Known } -> Try({}, Build.Problem)
check_names = |fields, { place, known }|
	match Lenient.check_field_names(fields.keys(), known) {
		Ok({}) => Ok({})
		Err(Missing(gap)) => Err(Missing({ ..gap, place: "${place}: ${gap.place}" }))
		Err(UnknownField(name)) => Err(UnknownField("${place}: ${name}"))
	}

known_attribute : Str, Str -> Try(Item.Attribute, Build.Problem)
known_attribute = |name, place|
	Reach.attributes
		.find_first(|attribute| Item.attribute_name(attribute) == name)
		.map_err(|_| WrongType({ place, should_be: "Strength, Dexterity or Intelligence" }))

## Text that can be left out, or left empty, to say nothing.
said_in : Try(Lenient(Str), [Missing]), Str -> Try(Try(Str, [Unsaid]), Build.Problem)
said_in = |raw, place|
	match raw {
		Ok(lenient) => {
			text = Lenient.usable(lenient, { place, should_be: "text" })?
			Ok(if (text.is_empty()) Err(Unsaid) else Ok(text))
		}
		Err(Missing) => Ok(Err(Unsaid))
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

## A support for some levels only, when it says which.
TimedSupport : { id : Str, level_interval : Try(List(U64), [Missing]) }

## The supports each skill gets, as the game's own part of the file has them. Like a skill, one can
## be an object or only an id. A skill that's there more than once gets all its supports together.
supports_in : Str -> List(Support.InSkill)
supports_in = |text| {
	timed : Try(
		{
			skills : List(
				Lenient(
					{
						id : Str,
						support_skills : List(
							Lenient(TimedSupport),
						),
					},
				),
			),
		},
		[InvalidJson(Str)],
	)
	timed = Json.parse(text)
	untimed : Try(
		{ skills : List(Lenient({ id : Str, support_skills : List(Lenient(Str)) })) },
		[InvalidJson(Str)],
	)
	untimed = Json.parse(text)
	as_ids = untimed.map_ok(|build| objects_in(build.skills)) ?? []
	named = (timed.map_ok(|build| objects_in(build.skills)) ?? []).map2(
		as_ids,
		|{ id, support_skills }, { support_skills: only_ids, .. }| {
			skill: Skill.name_of(
				id.split_last("/SkillGem").map_ok(|parts| parts.after) ?? id,
			),
			wanted: support_skills.map2(only_ids, support_from).keep_oks(|support| support),
		},
	)
	named.fold(
		[],
		|skills, { skill, wanted }| if skills.any(|other| other.skill == skill) {
			skills.map(
				|other| if other.skill == skill {
					{ skill, wanted: other.wanted.concat(wanted) }
				} else {
					other
				},
			)
		} else {
			skills.append({ skill, wanted })
		},
	)
}

## Reads a support that's written as an object or as only an id.
support_from :
	Lenient(TimedSupport), Lenient(Str) -> Try(Support.Wanted, [NotASupport])
support_from = |as_object, as_id| {
	place = { place: "support_skills", should_be: "an object" }
	{ written, interval } = match (Lenient.usable(as_object, place), Lenient.usable(as_id, place)) {
		(Ok({ id, level_interval }), _) => { written: id, interval: level_interval ?? [] }
		(_, Ok(id)) => { written: id, interval: [] }
		_ => return Err(NotASupport)
	}
	id = Support.short_id(written)?
	Ok({
		id,
		name: Support.name_from(id),
		from_level: (interval.first() ?? 0) + 1,
		to_level: interval.get(1) ?? 100,
		gem_level: Err(Unsaid),
		attribute: Err(Unsaid),
	})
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
		Missing(_)
		| WrongType(_)
		| UnknownClass(_)
		| UnknownField(_)
		| UnweightedStat(_)
		| UnknownSupport(_)
		| UnknownSkill(_)
		| OldPlay(_) => 4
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
	resisted: Resisted.unknown,
	search: Err(NotSet),
	skills: [
		{ name: "Contagion", note: Err(NoNote), from_level: 1, is_cut: True },
		{ name: "Shockburst Shards", note: Err(NoNote), from_level: 1, is_cut: True },
		{ name: "BoneCage", note: Ok("Hits around you."), from_level: 1, is_cut: True },
	],
	level_order: [],
	support_order: [],
	supports: [
		{
			skill: "BoneCage",
			wanted: [
				{
					id: "Mobility",
					name: "Mobility",
					from_level: 1,
					to_level: 100,
					gem_level: Err(Unsaid),
					attribute: Err(Unsaid),
				},
			],
		},
	],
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
	\\    {
	\\      "from_level": 1,
	\\      "rule": "Spread it, then wait",
	\\      "against": [
	\\        {
	\\          "what": "Packs",
	\\          "seen_as": "white and blue names",
	\\          "use": [{ "skill": "Contagion", "how": "First" }, { "skill": "Unearth" }]
	\\        },
	\\        { "what": "Bosses", "use": [] }
	\\      ],
	\\      "others": [{ "skill": "Bone Cage", "how": "To pin one" }]
	\\    }
	\\  ]
	\\}

expect profile_in(with_optional(play_section)).map_ok(|profile| profile.play) == Ok({
	sources: [
		{ skill: "Bone Blast", from: Gear(Wands) },
		{ skill: "Exsanguinate", from: Passive },
		{ skill: "Bone Cage", from: Cut },
	],
	stages: [
		{
			needs: [Level(1)],
			rule: Ok("Spread it, then wait"),
			against: [
				{
					what: "Packs",
					seen_as: Ok("white and blue names"),
					use: [
						{ skill: "Contagion", how: Ok("First") },
						{ skill: "Unearth", how: Err(Unsaid) },
					],
				},
				{ what: "Bosses", seen_as: Err(Unsaid), use: [] },
			],
			others: [{ skill: "Bone Cage", how: Ok("To pin one") }],
		},
	],
})
expect profile_in(test_build.replace_each("Hits around you.", ""))
	.map_ok(|profile| profile.skills.map(|skill| skill.note)) == Ok([
	Err(NoNote),
	Err(NoNote),
	Err(NoNote),
])

# Empty text says nothing, as leaving it out does.
play_changed : Str, Str -> Try(Verdict.Profile, Build.Problem)
play_changed = |written, instead|
	profile_in(with_optional(play_section.replace_each(written, instead)))

expect {
	used_in = |stage| stage.against.join_map(|planned| planned.use)
	play_changed("First", "").map_ok(|profile| profile.play.stages.join_map(used_in)) == Ok([
		{ skill: "Contagion", how: Err(Unsaid) },
		{ skill: "Unearth", how: Err(Unsaid) },
	])
}
expect {
	others =
		\\,
		\\      "others": [{ "skill": "Bone Cage", "how": "To pin one" }]
	without_optional = play_section
		.replace_each("\"rule\": \"Spread it, then wait\",", "")
		.replace_each("\"seen_as\": \"white and blue names\",", "")
		.replace_each(others, "")
	unsaid = |stage| (stage.rule, stage.others, stage.against.map(|planned| planned.seen_as))
	profile_in(with_optional(without_optional)).map_ok(|profile| profile.play.stages.map(unsaid))
		== Ok([(Err(Unsaid), [], [Err(Unsaid), Err(Unsaid)])])
}

# A build file from before cases says what to write now, instead of losing its play.
expect {
	old_stage =
		\\{ "from_level": 1, "pack": [{ "skill": "Contagion", "how": "" }], "boss": [] }
	profile_in(with_optional("\"play\": { \"sources\": [], \"stages\": [${old_stage}] }")) == Err(
		OldPlay("play: stages entry 1"),
	)
}

# A misspelled field is found, wherever in play it is, and isn't taken for one left out.
expect play_changed("\"against\"", "\"enemies\"") == Err(
	Missing({ place: "play: stages entry 1: against", found_instead: Ok("enemies") }),
)
expect play_changed("\"rule\"", "\"rules\"") == Err(UnknownField("play: stages entry 1: rules"))
expect play_changed("\"seen_as\"", "\"seen as\"") == Err(
	UnknownField("play: stages entry 1: against entry 1: seen as"),
)
expect play_changed("\"how\": \"First\"", "\"hwo\": \"First\"") == Err(
	UnknownField("play: stages entry 1: against entry 1: use entry 1: hwo"),
)
expect play_changed("\"how\": \"To pin one\"", "\"for\": \"To pin one\"") == Err(
	UnknownField("play: stages entry 1: others entry 1: for"),
)
expect play_changed("{ \"what\": \"Bosses\", ", "{ ") == Err(
	Missing({
		place: "play: stages entry 1: against entry 2: what",
		found_instead: Err(NothingElse),
	}),
)

expect play_changed("\"Wands\"", "\"wand\"") == Err(
	UnknownClass({ place: "play: sources entry 1: from", class: "wand", meant: Ok(Wands) }),
)
expect play_changed("\"from_level\": 1", "\"from_level\": \"1\"") == Err(
	WrongType({ place: "play: stages entry 1: from_level", should_be: "a whole number" }),
)
expect play_changed("\"how\": \"First\"", "\"how\": 1") == Err(
	WrongType({
		place: "play: stages entry 1: against entry 1: use entry 1: how",
		should_be: "text",
	}),
)
expect play_changed("\"Spread it, then wait\"", "[]") == Err(
	WrongType({ place: "play: stages entry 1: rule", should_be: "text" }),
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
		\\    "play": { "sources": [{ "skill": "Exsanguinate", "from": "passive" }], "stages": [] }
		\\  }
		\\}
	profile_in(build).map_ok(
		|profile| profile.skills.map(
			|{ name, from_level, is_cut, .. }| { name, from_level, is_cut },
		),
	) == Ok([
		{ name: "BoneCage", from_level: 6, is_cut: True },
		{ name: "Skeletal Warrior", from_level: 1, is_cut: False },
		{ name: "Exsanguinate", from_level: 1, is_cut: False },
		{ name: "LifeRemnants", from_level: 1, is_cut: False },
		{ name: "Contagion", from_level: 1, is_cut: True },
	])
}

# Which skills to level first is read when it's there.
expect profile_in(with_optional("\"level_order\": [\"Contagion\"]"))
	.map_ok(|profile| profile.level_order) == Ok(["Contagion"])

expect profile_in(with_optional("\"level_order\": \"Contagion\"")) == Err(
	WrongType({ place: "level_order", should_be: "a list" }),
)

# Which skills get more support sockets first is read when it's there, in its own order.
expect profile_in(with_optional("\"support_order\": [\"Bone Cage\", \"Contagion\"]"))
	.map_ok(|profile| profile.support_order) == Ok(["Bone Cage", "Contagion"])
expect profile_in(with_optional("\"support_order\": [\"Bone Cage\", 3]")) == Err(
	WrongType({ place: "support_order entry 2", should_be: "text" }),
)

## A build whose skills get supports at different levels, with this in its section.
build_with_supports : Str -> Str
build_with_supports = |field|
	\\{
	\\  "skills": [
	\\    "Metadata/Items/Gems/SkillGemUnearth",
	\\    {
	\\      "id": "Metadata/Items/Gems/SkillGemContagion",
	\\      "support_skills": ["Metadata/Items/Gems/SupportGemArcaneTempo"]
	\\    },
	\\    {
	\\      "id": "Metadata/Items/Gem/SkillGemBoneCage",
	\\      "level_interval": [5, 100],
	\\      "support_skills": [
	\\        { "id": "Metadata/Items/Gems/SupportGemBrutality", "level_interval": [0, 25] },
	\\        { "id": "Metadata/Items/Gem/SupportGemBrutalityTwo", "level_interval": [14, 100] }
	\\      ]
	\\    },
	\\    {
	\\      "id": "Metadata/Items/Gem/SkillGemBoneCage",
	\\      "support_skills": [{ "id": "Metadata/Items/Gems/SupportGemHeft" }]
	\\    }
	\\  ],
	\\  "nevermore": {
	\\    ${field}
	\\    "slots": [],
	\\    "granted_skills": [],
	\\    "energy_shield_weight": 0,
	\\    "weights": []
	\\  }
	\\}

# Each skill gets its supports in the file's order, with the levels they're for.
expect {
	brief = |{ skill, wanted }| {
		skill,
		wanted: wanted.map(|{ name, from_level, to_level, .. }| (name, from_level, to_level)),
	}
	contagion = { skill: "Contagion", wanted: [("Arcane Tempo", 1, 100)] }
	bone_cage = {
		skill: "BoneCage",
		wanted: [("Brutality", 1, 25), ("Brutality II", 15, 100), ("Heft", 1, 100)],
	}
	["", "\"support_order\": [\"Bone Cage\"],"].map(
		|field| profile_in(build_with_supports(field)).map_ok(
			|{ supports, .. }| supports.map(brief),
		),
	) == [Ok([contagion, bone_cage]), Ok([bone_cage, contagion])]
}

# The section adds what it says about a support, which can be only a part.
expect {
	table =
		\\"supports": [
		\\  {
		\\    "id": "SupportGemArcaneTempo",
		\\    "name": "Rapid Casting I",
		\\    "gem_level": 1,
		\\    "attribute": "Intelligence"
		\\  },
		\\  { "id": "SupportGemHeft", "gem_level": 5 }
		\\],
	brief = |{ name, gem_level, attribute, .. }| (name, gem_level, attribute)
	profile_in(build_with_supports(table)).map_ok(
		|{ supports, .. }| supports.join_map(|{ wanted, .. }| wanted.map(brief)),
	) == Ok([
		("Rapid Casting I", Ok(1), Ok(Intelligence)),
		("Brutality", Err(Unsaid), Err(Unsaid)),
		("Brutality II", Err(Unsaid), Err(Unsaid)),
		("Heft", Ok(5), Err(Unsaid)),
	])
}

# A mistake in it is named.
expect {
	problem_with = |entry|
		profile_in(build_with_supports("\"supports\": [${entry}],")).map_ok(|_| {})
	[
		problem_with("{ \"id\": \"SupportGemHefty\" }"),
		problem_with("{ \"id\": \"Heft\" }"),
		problem_with("{ \"ids\": \"SupportGemHeft\" }"),
		problem_with("{ \"id\": \"SupportGemHeft\", \"level\": 5 }"),
		problem_with("{ \"id\": \"SupportGemHeft\", \"gem_level\": \"5\" }"),
		problem_with("{ \"id\": \"SupportGemHeft\", \"attribute\": \"Str\" }"),
		problem_with("7"),
	] == [
		Err(UnknownSupport({ place: "supports entry 1", id: "SupportGemHefty" })),
		Err(UnknownSupport({ place: "supports entry 1", id: "Heft" })),
		Err(Missing({ place: "supports entry 1: id", found_instead: Ok("ids") })),
		Err(UnknownField("supports entry 1: level")),
		Err(WrongType({ place: "supports entry 1: gem_level", should_be: "a whole number" })),
		Err(
			WrongType({
				place: "supports entry 1: attribute",
				should_be: "Strength, Dexterity or Intelligence",
			}),
		),
		Err(WrongType({ place: "supports entry 1", should_be: "an object" })),
	]
}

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
		Ok((1, [{ slot: boots, needs: [Level(2)] }])),
		Ok((1, [{ slot: boots, needs: [Level(31)] }])),
	]
}

# A slot can wait for a skill the build names, at a level of its own if it says, or for gear.
# Level 1 goes without saying.
expect {
	needs_of = |fields|
		profile_in(boots_with(fields)).map_ok(
			|{ later_slots, .. }| later_slots.map(|{ needs, .. }| needs),
		)
	[
		needs_of("\"from_skill\": \"Contagion\""),
		needs_of("\"from_skill\": \"Bone Cage\", \"from_skill_level\": 5"),
		needs_of("\"from_level\": 1, \"from_gear\": \"Staves\""),
		needs_of("\"from_level\": 20, \"from_skill\": \"Contagion\""),
	] == [
		Ok([[Skill({ skill: "Contagion", level: Err(AnyLevel) })]]),
		Ok([[Skill({ skill: "Bone Cage", level: Ok(5) })]]),
		Ok([[Gear(Staves)]]),
		Ok([[Level(20), Skill({ skill: "Contagion", level: Err(AnyLevel) })]]),
	]
}

# A skill the build names can come from a source of play or from gear that grants it.
expect {
	needs_in = |build|
		profile_in(build).map_ok(
			|{ later_slots, .. }| later_slots.map(|{ needs, .. }| needs),
		)
	waits_for_skill = "\"needs_energy_shield\": false, \"from_skill\": \"Exsanguinate\""
	from_source = with_optional(play_section)
		.replace_each("\"needs_energy_shield\": false", waits_for_skill)
	granted =
		\\"granted_skills": [{ "class": "Sceptres", "skill": "Skeletal Warrior", "bases": [] }]
	from_gear = boots_with("\"from_skill\": \"Skeletal Warrior\"")
		.replace_each("\"granted_skills\": []", granted)
	[needs_in(from_source), needs_in(from_gear)] == [
		Ok([[Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })]]),
		Ok([[Skill({ skill: "Skeletal Warrior", level: Err(AnyLevel) })]]),
	]
}

# A skill the build doesn't name would never be seen, and a skill's level needs the skill.
expect profile_in(boots_with("\"from_skill\": \"Bonestorm\"")) == Err(
	UnknownSkill({ place: "slots entry 2: from_skill", skill: "Bonestorm" }),
)
expect profile_in(boots_with("\"from_skill_level\": 5")) == Err(
	Missing({ place: "slots entry 2: from_skill", found_instead: Err(NothingElse) }),
)
expect profile_in(boots_with("\"from_gear\": \"Stave\"")) == Err(
	UnknownClass({ place: "slots entry 2: from_gear", class: "Stave", meant: Ok(Staves) }),
)
expect profile_in(boots_with("\"from_skill\": 5")) == Err(
	WrongType({ place: "slots entry 2: from_skill", should_be: "text" }),
)

# A stage can wait for a skill from its sources, and has to say when it starts.
expect play_changed("\"from_level\": 1", "\"from_skill\": \"Exsanguinate\"").map_ok(
	|profile| profile.play.stages.map(|stage| stage.needs),
) == Ok([[Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })]])
expect play_changed("\"from_level\": 1", "\"from_skill\": \"Exsanguinat\"") == Err(
	UnknownSkill({ place: "play: stages entry 1: from_skill", skill: "Exsanguinat" }),
)
expect play_changed("\"from_level\": 1,", "") == Err(
	Missing({ place: "play: stages entry 1: from_level", found_instead: Err(NothingElse) }),
)
expect play_changed("\"from_level\": 1", "\"from_levels\": 1") == Err(
	UnknownField("play: stages entry 1: from_levels"),
)
expect profile_in(boots_with("\"from_level\": \"31\"")) == Err(
	WrongType({ place: "slots entry 2: from_level", should_be: "a whole number" }),
)

# Without its right name, the slot would count from level 1.
expect profile_in(boots_with("\"starts_at\": 31")) == Err(
	UnknownField("slots entry 2: starts_at"),
)
