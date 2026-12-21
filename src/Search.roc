import Fixture
import Kind
import Verdict

## A search to paste into the box that searches a seller's window or the stash. It lights up the
## kinds of gear the build wears that have a stat it wants.
##
## The box takes words in quotes, a `|` between ones that may match instead, and patterns. It
## ignores case. An item matches when each quoted part matches a line of its copied text, such
## as "Item Class: Wands".
Search :: [].{

	## The stats are the words looked for, most valuable first.
	Copied : { text : Str, stats : List(Str) }

	## The skills that some kinds of gear have to come with go first, because those kinds are no
	## use without them. Then come the stats the build names to search for, or else the ones it
	## weighs most, as many as fit. Gear the build only wears from a later level is left out.
	for_build : Verdict.Profile -> Try(Copied, [NoGear])
	for_build = |profile| {
		if profile.slots.is_empty() {
			return Err(NoGear)
		}
		kinds = kinds_term(profile.slots.map(|slot| short_class(slot.class)))
		skills = profile.granted_skills.map(|wanted| wanted.skill.with_ascii_lowercased())
		searched = (profile.search ?? most_weighed(profile.weights)).map(words_of)
		fits = |stats| search_text(kinds, stats).count_utf8_bytes() <= longest
		stats = skills.concat(searched).fold(
			[],
			|kept, stat| if (fits(kept.append(stat))) kept.append(stat) else kept,
		)
		Ok({ text: search_text(kinds, stats), stats })
	}
}

## Matches the line "Item Class: Wands" by its end.
kinds_term : List(Str) -> Str
kinds_term = |classes|
	match classes {
		[only] => quoted("s: ${only}")
		_ => quoted("s: (${Str.join_with(classes, "|")})")
	}

## The start of a class's name that no other class starts with, not even that of runes, which can
## have the same stats as gear. It's at least two letters,
## because "Requires: Level" also has "s: l" in it.
short_class : Kind.Class -> Str
short_class = |class| {
	name = class.name().with_ascii_lowercased()
	others = Kind.all_classes
		.append(StackableCurrency)
		.map(|other| other.name().with_ascii_lowercased())
		.drop_if(|other| other == name)
	unique_start(name, { others, length: 2 })
}

unique_start : Str, { others : List(Str), length : U64 } -> Str
unique_start = |name, { others, length }| {
	start = Str.from_utf8(name.to_utf8().take_first(length)) ?? name
	if start == name or !others.any(|other| other.starts_with(start)) {
		start
	} else {
		unique_start(name, { others, length: length + 1 })
	}
}

## The stats worth most a point. Those only flasks and charms have are left out, because their
## numbers are small, so a point of them is worth a lot, and they would push out the gear's.
most_weighed : List(Verdict.Weight) -> List(Str)
most_weighed = |weights|
	weights
		.keep_if(|entry| entry.weight > 0 and !is_flask_or_charm_stat(entry.stat))
		.sort_by_reversed(|entry| entry.weight)
		.map(|entry| entry.stat)

## Flasks and charms have stats about their own charges, recovery and duration that don't say
## whose they are, such as "#% increased Charges gained", where a belt's says "Flask Charges".
## The word before what such a stat is about is its number, or says how much.
is_flask_or_charm_stat : Str -> Bool
is_flask_or_charm_stat = |stat| {
	words = stat.split_on(" ").map(|word| word.with_ascii_lowercased())
	about_the_item = ["charges", "recovery", "recovered", "duration"]
	how_much = ["increased", "reduced", "maximum", "amount", "of"]
	match words.find_first_index(|word| about_the_item.contains(word)) {
		Err(NotFound) => False
		Ok(0) => True
		Ok(index) =>
			words.get(index - 1).map_ok(
				|before| before.contains("#") or how_much.contains(before),
			) ?? False
	}
}

## The last three words of a stat, after its number, such as "all spell skills" for "+# to Level
## of all Spell Skills". That tells most stats apart, in less room than the whole of it.
words_of : Str -> Str
words_of = |stat| {
	after_number = stat.split_last("#").map_ok(|parts| parts.after) ?? stat
	words = after_number.drop_prefix("%").split_on(" ").drop_if(|word| word.is_empty())
	Str.join_with(words.take_last(3), " ").with_ascii_lowercased()
}

search_text : Str, List(Str) -> Str
search_text = |kinds, stats|
	if (stats.is_empty()) kinds else "${kinds} ${quoted(Str.join_with(stats, "|"))}"

quoted : Str -> Str
quoted = |text| "\"${text}\""

## The most the box takes, quotes and all.
longest : U64
longest = 250

expect words_of("+# to Level of all Spell Skills") == "all spell skills"
expect words_of("Gain #% of Damage as Extra Fire Damage") == "extra fire damage"
expect words_of("Level # Bone Blast") == "bone blast"
expect words_of("#% increased Cast Speed") == "increased cast speed"

expect {
	classes = [Boots, Bows, BodyArmours, Wands, Talismans]
	classes.map(short_class) == ["boo", "bow", "bod", "wa", "tal"]
}

expect short_class(LifeFlasks) == "li"

expect {
	copied = Search.for_build(Fixture.wand_and_belt_profile)?
	stats = "more spell damage|mana regeneration rate|recovery from flasks"
	copied.text == "\"s: (wa|be)\" \"${stats}\""
}

expect {
	wand = { class: Wands, needs_energy_shield: False }
	copied = Search.for_build({ ..Fixture.profile, slots: [wand] })?
	copied.text == "\"s: wa\""
}

expect Search.for_build(Fixture.profile) == Err(NoGear)

with_weights : List(Verdict.Weight) -> Try(Search.Copied, [NoGear])
with_weights = |weights| Search.for_build({ ..Fixture.wand_and_belt_profile, weights })

# A stat with no weight, or less than none, isn't looked for.
expect {
	copied = with_weights([
		{ stat: "+# to maximum Life", weight: 0 },
		{ stat: "#% reduced Light Radius", weight: -1 },
		{ stat: "+# to Spirit", weight: 1 },
	])?
	copied.stats == ["to spirit"]
}

# The most valuable stats come first, and the rest are left out once there's no room.
expect {
	copied = with_weights([
		{ stat: "+# to maximum Life", weight: 0.3 },
		{ stat: "#% increased ${"x".repeat(240)} Spell Damage", weight: 0.5 },
		{ stat: "#% increased Cast Speed", weight: 1 },
	])?
	copied.stats == ["increased cast speed", "to maximum life"]
}

# The box takes 250 characters, quotes and all.
expect {
	stats_of_length = |length| {
		weights = [{ stat: "+# ${"x".repeat(length)}", weight: 1 }]
		with_weights(weights).map_ok(|copied| copied.stats.len())
	}
	[stats_of_length(235), stats_of_length(236)] == [Ok(1), Ok(0)]
}

# A sceptre has to come with the skill the build wants from it, which has no weight of its own.
expect {
	granted_skills = [{ class: Sceptres, skill: "Skeletal Warrior", bases: [] }]
	weights = [{ stat: "+# to Spirit", weight: 1 }]
	copied = Search.for_build({ ..Fixture.wand_and_belt_profile, granted_skills, weights })?
	copied.stats == ["skeletal warrior", "to spirit"]
}

# The build can say what to search for, in its own order, after the skills.
expect {
	granted_skills = [{ class: Sceptres, skill: "Skeletal Warrior", bases: [] }]
	weights = [
		{ stat: "#% increased Cast Speed", weight: 1 },
		{ stat: "+# to maximum Life", weight: 0.3 },
	]
	search = Ok(["+# to maximum Life", "#% increased Cast Speed"])
	copied = Search.for_build({ ..Fixture.wand_and_belt_profile, granted_skills, weights, search })?
	copied.stats == ["skeletal warrior", "to maximum life", "increased cast speed"]
}

# A build that names no stats to search for gets none.
expect {
	copied = Search.for_build({ ..Fixture.wand_and_belt_profile, search: Ok([]) })?
	copied.stats == []
}

# Without the build saying, the stats only flasks and charms have aren't searched for, however
# much a point of them is worth.
expect {
	copied = with_weights([
		{ stat: "Gains # Charges per Second", weight: 5 },
		{ stat: "#% increased Life Recovery from Flasks", weight: 0.1 },
	])?
	copied.stats == ["recovery from flasks"]
}

expect {
	flask_or_charm = [
		"#% increased Charges gained",
		"#% increased Maximum Charges",
		"Gains # Charges per Second",
		"#% increased Recovery rate",
		"#% increased Amount Recovered",
		"#% of Recovery applied Instantly",
		"#% increased Duration",
	]
	flask_or_charm.all(is_flask_or_charm_stat)
}

expect {
	gear = [
		"#% increased Flask Charges gained",
		"+# to Maximum Power Charges",
		"#% increased Life Recovery from Flasks",
		"#% increased Mana Regeneration Rate",
		"#% increased Skill Effect Duration",
		"Recover #% of maximum Life on Kill",
		"+# to maximum Life",
	]
	!gear.any(is_flask_or_charm_stat)
}

# A stat that starts with such a word has nothing before it to say whose it is.
expect is_flask_or_charm_stat("Recovery applied Instantly")

# "Stackable Currency" starts like "Staves", and runes can have the same stats.
expect short_class(Staves) == "stav"

# Gear for a later level isn't searched for until then.
expect {
	slot = { class: Staves, needs_energy_shield: False }
	profile = { ..Fixture.wand_and_belt_profile, later_slots: [{ slot, needs: [Level(31)] }] }
	kinds_at = |level| {
		copied = Search.for_build(Verdict.wanted_now(profile, { level, skills: [], worn: [] }))
		copied.map_ok(|{ text, .. }| text.split_first("\" ").map_ok(|parts| parts.before))
	}
	[Ok(30), Ok(31)].map(kinds_at) == [Ok(Ok("\"s: (wa|be)")), Ok(Ok("\"s: (wa|be|stav)"))]
}
