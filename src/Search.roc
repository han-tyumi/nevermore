import Affixes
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

	## The stats are the words looked for, most valuable first, each on its own even where the text
	## has them in one pattern.
	Copied : { text : Str, stats : List(Str) }

	## The skills that some kinds of gear have to come with go first, because those kinds are no
	## use without them. Then come the stats the build names to search for, or else the ones a
	## usual roll of is worth most, as many as fit. Gear the build only wears from a later level is
	## left out. Without the build naming them, so are flasks and charms that can't have any of the
	## stats, and stats that end the same share that ending.
	for_build : Verdict.Profile -> Try(Copied, [NoGear])
	for_build = |profile| {
		if profile.slots.is_empty() {
			return Err(NoGear)
		}
		classes = profile.slots.map(|slot| slot.class)
		skills = profile.granted_skills.map(|wanted| Skill(wanted.skill.with_ascii_lowercased()))
		{ stats, picked_by } = match profile.search {
			Ok(named) => { stats: named, picked_by: TheBuild }
			Err(NotSet) => { stats: most_valuable(profile.weights), picked_by: Weight }
		}
		text_of = |wanted| search_text(wanted, { classes, picked_by })
		kept = skills.concat(stats.map(|stat| Stat(stat))).fold(
			[],
			|so_far, next| {
				with_next = so_far.append(next)
				if (text_of(with_next).count_utf8_bytes() <= longest) with_next else so_far
			},
		)
		Ok({ text: text_of(kept), stats: kept.map(looked_for) })
	}
}

## A skill, by the name looked for, or a stat, as the build names it.
Wanted : [Skill(Str), Stat(Str)]

search_text : List(Wanted), { classes : List(Kind.Class), picked_by : [TheBuild, Weight] } -> Str
search_text = |wanted, { classes, picked_by }| {
	{ kinds, terms } = match picked_by {
		TheBuild => { kinds: classes, terms: wanted.map(looked_for) }
		Weight => {
			skills = wanted.keep_if(is_skill).map(looked_for)
			stats = wanted.drop_if(is_skill)
			shared = skills.concat(merged(stats.map(looked_for)))
			{ kinds: able_to_have(classes, stats), terms: shared }
		}
	}
	kinds_part = kinds_term(kinds.map(short_class))
	if (terms.is_empty()) kinds_part else "${kinds_part} ${quoted(Str.join_with(terms, "|"))}"
}

is_skill : Wanted -> Bool
is_skill = |wanted|
	match wanted {
		Skill(_) => True
		Stat(_) => False
	}

## Leaves out flasks and charms that can't have any of the stats, unless nothing else is worn.
able_to_have : List(Kind.Class), List(Wanted) -> List(Kind.Class)
able_to_have = |classes, wanted| {
	is_useless = |class|
		(Kind.is_flask(class) or class == Charms) and !wanted.any(
			|entry|
				match entry {
					Stat(stat) => Affixes.can_be_on(stat, class)
					Skill(_) => False
				},
		)
	useful = classes.drop_if(is_useless)
	if (useful.is_empty()) classes else useful
}

## Puts terms that end in the same word into one, such as "to (fire|cold) resistance", where the
## first of them was. It finds just the lines they found, as only what they share is written once.
merged : List(Str) -> List(Str)
merged = |terms| {
	distinct = terms.fold([], |kept, term| if (kept.contains(term)) kept else kept.append(term))
	ending = |term| term.split_on(" ").last() ?? term
	distinct
		.map(|term| { term, alike: distinct.keep_if(|other| ending(other) == ending(term)) })
		.keep_if(|{ term, alike }| alike.first() == Ok(term))
		.map(|{ alike, .. }| as_one(alike))
}

## Terms that end alike as one, with what they all start and end with outside the parentheses. Each
## keeps a word of its own inside them, so one that has none to spare leaves them apart.
as_one : List(Str) -> Str
as_one = |terms| {
	split = terms.map(|term| term.split_on(" "))
	spare = (split.map(|words| words.len()).min() ?? 1) - 1
	at_end = shared_at_start(split.map(|words| words.rev()), spare)
	if terms.len() == 1 or at_end == 0 {
		return Str.join_with(terms, "|")
	}
	at_start = shared_at_start(split, spare - at_end)
	own = split.map(|words| Str.join_with(words.drop_first(at_start).drop_last(at_end), " "))
	first = split.first() ?? []
	start = first.take_first(at_start)
	end = first.take_last(at_end)
	Str.join_with(start.append("(${Str.join_with(own, "|")})").concat(end), " ")
}

## How many words all of them start with, up to a limit.
shared_at_start : List(List(Str)), U64 -> U64
shared_at_start = |lists, limit| {
	var $count = 0
	while $count < limit {
		words = lists.map(|list| list.get($count))
		if !words.all(|word| Ok(word) == words.first()) {
			break
		}
		$count = $count + 1
	}
	$count
}

looked_for : Wanted -> Str
looked_for = |wanted|
	match wanted {
		Skill(name) => name
		Stat(stat) => words_of(stat)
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

## The stats a usual roll of is worth most. A stat with no typical roll can't be compared with
## them, so those go in the middle, by weight. Those only flasks and charms have are left out, as
## the search is for gear.
most_valuable : List(Verdict.Weight) -> List(Str)
most_valuable = |weights| {
	wanted = weights
		.keep_if(|entry| entry.weight > 0 and !is_flask_or_charm_stat(entry.stat))
		.sort_by_reversed(|entry| entry.weight)
	worth = |entry| Affixes.typical_roll(entry.stat).map_ok(|roll| entry.weight * roll)
	listed = wanted
		.keep_if(|entry| worth(entry).is_ok())
		.sort_by_reversed(|entry| worth(entry) ?? 0)
	unlisted = wanted.drop_if(|entry| worth(entry).is_ok())
	above = (listed.len() + 1) // 2
	listed.take_first(above)
		.concat(unlisted)
		.concat(listed.drop_first(above))
		.map(|entry| entry.stat)
}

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
	stats = "more spell damage|recovery from flasks|mana regeneration rate"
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

# The stats worth most a usual roll come first, and the rest are left out once there's no room.
# Life rolls in the hundreds, so it beats a stat worth more a point.
expect {
	copied = with_weights([
		{ stat: "+# to maximum Life", weight: 0.3 },
		{ stat: "#% increased ${"x".repeat(240)} Spell Damage", weight: 0.5 },
		{ stat: "#% increased Cast Speed", weight: 1 },
	])?
	copied.stats == ["to maximum life", "increased cast speed"]
}

# A stat with no typical roll goes in the middle, however much a point of it is worth.
expect {
	copied = with_weights([
		{ stat: "+#% to maximum Fire Resistance", weight: 5 },
		{ stat: "+# to Level of all Spell Skills", weight: 10 },
		{ stat: "+# to maximum Life", weight: 0.3 },
		{ stat: "+#% to Fire Resistance", weight: 0.8 },
	])?
	copied.stats == [
		"to maximum life",
		"to fire resistance",
		"maximum fire resistance",
		"all spell skills",
	]
}

# Stats that end the same share the ending, where the first of them was.
expect {
	copied = with_weights([
		{ stat: "+#% to Fire Resistance", weight: 3 },
		{ stat: "+# to Spirit", weight: 1 },
		{ stat: "+#% to Cold Resistance", weight: 1 },
		{ stat: "+#% to Lightning Resistance", weight: 0.5 },
	])?
	copied.text == "\"s: (wa|be)\" \"to (fire|cold|lightning) resistance|to spirit\""
}

expect {
	terms = ["all spell skills", "fire spell skills", "all melee skills"]
	merged(terms) == ["(all spell|fire spell|all melee) skills"]
}

expect merged(["all spell skills", "all melee skills"]) == ["all (spell|melee) skills"]

# A term with no word to spare keeps the others to sharing less.
expect merged(["fire damage", "extra fire damage"]) == ["(fire|extra fire) damage"]

# The same words are looked for once.
expect merged(["damage to attacks", "damage to attacks"]) == ["damage to attacks"]

expect merged(["to spirit", "maximum life"]) == ["to spirit", "maximum life"]

# Life rolls in the hundreds, so it's looked for where a point-by-point order would have left it
# out for want of room.
expect {
	stats = [
		"#% increased Critical Spell Damage Bonus",
		"#% increased Critical Hit Chance for Spells",
		"#% increased Elemental Damage with Attacks",
		"#% increased Energy Shield Recharge Rate",
		"#% increased Mana Regeneration Rate",
		"#% increased Rarity of Items found",
		"+# to Level of all Projectile Skills",
		"#% increased Flask Charges gained",
		"# Life Regeneration per second",
		"#% increased Movement Speed",
		"+# to all Attributes",
		"+# to Accuracy Rating",
		"+# to maximum Life",
	]
	weights = stats.map_with_index(|stat, index| { stat, weight: if (index < 12) 1 else 0.9 })
	by_the_point = Search.for_build(
		{ ..Fixture.wand_and_belt_profile, weights, search: Ok(stats) },
	)?
	by_the_roll = with_weights(weights)?
	[by_the_point, by_the_roll].map(|copied| copied.stats.contains("to maximum life")) == [
		False,
		True,
	]
}

# The box takes 250 characters, quotes and all.
expect {
	stats_of_length = |length| {
		weights = [{ stat: "+# ${"x".repeat(length)}", weight: 1 }]
		with_weights(weights).map_ok(|copied| copied.stats.len())
	}
	[stats_of_length(235), stats_of_length(236)] == [Ok(1), Ok(0)]
}

# The quotes and all of a text with shared endings are still no more than 250.
expect {
	weights = List.repeat({}, 40).map_with_index(
		|_, index| { stat: "+# to ${"x".repeat(index)} Resistance", weight: 1 },
	)
	copied = with_weights(weights)?
	[copied.text.count_utf8_bytes() <= 250, copied.stats.len() > 5] == [True, True]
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

worn : List(Kind.Class) -> List(Verdict.Slot)
worn = |classes| classes.map(|class| { class, needs_energy_shield: False })

# Flasks and charms are left out when they can't have any of the stats looked for.
expect {
	slots = worn([Belts, LifeFlasks, ManaFlasks, Charms])
	kinds_of = |stat| {
		weights = [{ stat, weight: 1 }]
		copied = Search.for_build({ ..Fixture.profile, slots, weights })
		copied.map_ok(|{ text, .. }| text.split_first("\" ").map_ok(|parts| parts.before))
	}
	[kinds_of("+# to maximum Life"), kinds_of("#% increased Life Recovered")] == [
		Ok(Ok("\"s: be")),
		Ok(Ok("\"s: (be|li)")),
	]
}

# A build that only wears flasks and charms still searches them.
expect {
	weights = [{ stat: "+# to maximum Life", weight: 1 }]
	copied = Search.for_build({ ..Fixture.profile, slots: worn([Charms]), weights })?
	copied.text == "\"s: ch\" \"to maximum life\""
}

# A search the build names keeps every kind, its own order and each stat on its own.
expect {
	slots = worn([Belts, LifeFlasks, Charms])
	search = Ok(["+#% to Cold Resistance", "+# to maximum Life", "+#% to Fire Resistance"])
	copied = Search.for_build({ ..Fixture.profile, slots, search })?
	stats = "to cold resistance|to maximum life|to fire resistance"
	copied.text == "\"s: (be|li|ch)\" \"${stats}\""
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
