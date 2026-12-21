import Fixture
import Kind
import Look
import Start
import Verdict

## Rules for the game's item filter, so what it shows matches the build.
Filter :: [].{

	## Rewrites the rules between the two marker lines, and keeps everything else.
	update : Str, Verdict.Profile, { look : Look.Choices } -> Try(Str, [NoMarkers])
	update = |filter, profile, { look }| {
		start = filter.split_first(start_marker) ? |_| NoMarkers
		end = start.after.split_first(end_marker) ? |_| NoMarkers
		newline = if (filter.contains("\r\n")) "\r\n" else "\n"
		blocks = [start_marker].concat(rules(profile, look)).append(end_marker)
		written = Str.join_with(blocks, "\n\n").replace_each("\n", newline)
		Ok("${start.before}${written}${end.after}")
	}
}

start_marker : Str
start_marker = "# NEVERMORE START"

end_marker : Str
end_marker = "# NEVERMORE END"

## Everything the build wears or holds, shown with the border colour of gear worth trying.
rules : Verdict.Profile, Look.Choices -> List(Str)
rules = |profile, look| {
	worth_trying = |worn|
		weapons(worn, look).concat(jewellery(worn, look)).concat(armour(worn, look))
	with_later(profile, worth_trying)
		.join_map(
			|gear| leftovers(look).join_map(
				|leftover| finds(look).map(|find| to_rule(look, { gear, leftover, find })),
			),
		)
		.concat(
			with_later(profile, |worn| white_jewellery(worn, look)).map(
				|gear| outline_rule(look, gear),
			),
		)
}

## Some of the build's gear, and then the same of what it only wears from a level on. A filter can't
## read the player's level, so that goes by the area's, which is close. Until then, the rest of the
## filter decides how those look. A filter can't tell skills or worn gear either, so gear that waits
## for one of those is left to the rest of the filter until it's updated after that's met.
with_later : Verdict.Profile, (Verdict.Profile -> List(Gear)) -> List(Gear)
with_later = |profile, gear_for|
	gear_for(profile).concat(
		profile.later_slots.join_map(
			|{ slot, needs }|
				match Start.only_level(needs) {
					Ok(level) => gear_for({ ..profile, slots: [slot] }).map(
						|gear| {
							..gear,
							conditions: gear.conditions.append("AreaLevel >= ${level.to_str()}"),
						},
					)
					Err(NotOnlyLevel) => []
				},
		),
	)

## Some of the build's gear, and the last area level where it's worth trying.
Gear : { name : Str, conditions : List(Str), until : U64 }

## A filter can't see which skill an item grants, so those are picked out by name.
weapons : Verdict.Profile, Look.Choices -> List(Gear)
weapons = |profile, look| {
	held = classes_worn(profile, Kind.is_held)
	granting = profile.granted_skills.keep_if(|granted| held.contains(granted.class))
	others = held.drop_if(|class| granting.any(|granted| granted.class == class))
	granting
		.map(
			|granted| {
				name: "${granted.skill} ${granted.class.name().with_ascii_lowercased()}",
				conditions: [class_is([granted.class]), "BaseType == ${quoted(granted.bases)}"],
				until: look.last_area_level,
			},
		)
		.concat(gear_of(others, { name: "weapons", conditions: [], until: look.last_area_level }))
}

jewellery : Verdict.Profile, Look.Choices -> List(Gear)
jewellery = |profile, look|
	gear_of(
		classes_worn(profile, Kind.is_jewellery),
		{ name: "jewellery", conditions: [], until: look.last_area_level },
	)

armour : Verdict.Profile, Look.Choices -> List(Gear)
armour = |profile, look| {
	worn = profile.slots.keep_if(|slot| Kind.is_armour(slot.class))
	{ pure, until } = match profile.pure_energy_shield_after_level {
		Ok(level) => { pure: worn, until: level.min(look.last_area_level) }
		Err(NotSet) => { pure: [], until: look.last_area_level }
	}
	classes = |slots| slots.map(|slot| slot.class)
	pure_armour = {
		name: "pure energy shield armour",
		conditions: ["BaseEnergyShield > 0", "BaseArmour 0", "BaseEvasion 0"],
		until: look.last_area_level,
	}
	shield_armour = { name: "energy shield armour", conditions: ["BaseEnergyShield > 0"], until }
	any_armour = { name: "any armour", conditions: [], until }
	gear_of(classes(pure), pure_armour)
		.concat(gear_of(classes(worn.keep_if(|slot| slot.needs_energy_shield)), shield_armour))
		.concat(gear_of(classes(worn.drop_if(|slot| slot.needs_energy_shield)), any_armour))
}

Leftover : { note : Str, conditions : List(Str), border : U32 }

## What an item is still good for when it's no use.
leftovers : Look.Choices -> List(Leftover)
leftovers = |look| [
	{ note: ", salvage if it's no use", conditions: ["Sockets >= 1"], border: look.salvage_color },
	{ note: ", salvage if it's no use", conditions: ["Quality >= 1"], border: look.salvage_color },
	{ note: "", conditions: [], border: look.try_color },
]

Find : { name : Str, conditions : List(Str), size : U64, signals : List(Str) }

finds : Look.Choices -> List(Find)
finds = |look| [
	{
		name: "yellow, high tier",
		conditions: ["UnidentifiedItemTier >= 3", "Rarity Rare"],
		size: look.high_tier_size,
		signals: sound(look).concat(beam(look, Steady)).concat(map_icon(look, 0)),
	},
	{
		name: "yellow",
		conditions: ["Rarity Rare"],
		size: look.yellow_size,
		signals: beam(look, Temporary).concat(map_icon(look, 1)),
	},
	{
		name: "blue",
		conditions: ["Rarity Magic"],
		size: look.blue_size,
		signals: map_icon(look, 2),
	},
]

sound : Look.Choices -> List(Str)
sound = |look|
	look.sound.map_ok(
		|number| ["PlayAlertSound ${number.to_str()} ${look.volume.to_str()}"],
	) ?? []

beam : Look.Choices, [Steady, Temporary] -> List(Str)
beam = |look, lasts|
	if look.shows_beams {
		[
			match lasts {
				Steady => "PlayEffect ${look.marker_color}"
				Temporary => "PlayEffect ${look.marker_color} Temp"
			},
		]
	} else {
		[]
	}

## The bigger the icon on the map, the smaller its size.
map_icon : Look.Choices, U64 -> List(Str)
map_icon = |look, size|
	if (look.shows_map_icons) ["MinimapIcon ${size.to_str()} ${look.marker_color} Diamond"] else []

to_rule : Look.Choices, { gear : Gear, leftover : Leftover, find : Find } -> Str
to_rule = |look, { gear, leftover, find }|
	block(
		"Try: ${gear.name}, ${find.name}${leftover.note}",
		find.conditions
			.concat(leftover.conditions)
			.concat(conditions_of(gear))
			.concat([
				"SetFontSize ${find.size.to_str()}",
				"SetBackgroundColor ${Look.in_filter(look.background_color)} 255",
				"SetBorderColor ${Look.in_filter(leftover.border)} 255",
			])
			.concat(find.signals),
	)

## White jewellery leaves what can be salvaged to the rest of the filter.
white_jewellery : Verdict.Profile, Look.Choices -> List(Gear)
white_jewellery = |profile, look|
	gear_of(
		classes_worn(profile, Kind.is_jewellery),
		{
			name: "white jewellery",
			conditions: ["Rarity Normal", "Sockets 0", "Quality 0"],
			until: look.last_area_level,
		},
	)

## White gear only gets an outline.
outline_rule : Look.Choices, Gear -> Str
outline_rule = |look, gear|
	block(
		"Try outline: ${gear.name}",
		conditions_of(gear).concat([
			"SetFontSize 36",
			"SetBorderColor ${Look.in_filter(look.white_jewellery_color)} 255",
			"SetBackgroundColor 15 5 20 220",
		]),
	)

## Nothing when there are no classes, since a rule without them would match every item.
gear_of : List(Kind.Class), Gear -> List(Gear)
gear_of = |classes, gear|
	if classes.is_empty() {
		[]
	} else {
		[{ ..gear, conditions: [class_is(classes)].concat(gear.conditions) }]
	}

class_is : List(Kind.Class) -> Str
class_is = |classes| "Class == ${quoted(classes.map(|class| class.name()))}"

quoted : List(Str) -> Str
quoted = |names| names.map(|name| "\"${name}\"") |> Str.join_with(" ")

classes_worn : Verdict.Profile, (Kind.Class -> Bool) -> List(Kind.Class)
classes_worn = |profile, is_kind| profile.slots.map(|slot| slot.class).keep_if(is_kind)

block : Str, List(Str) -> Str
block = |name, lines|
	["Show # ${name}"].concat(lines.map(|line| "\t${line}")) |> Str.join_with("\n")

conditions_of : Gear -> List(Str)
conditions_of = |gear| gear.conditions.append("AreaLevel <= ${gear.until.to_str()}")

Drop : { class : Kind.Class, traits : List(Str), area_level : U64 }

shown_as : Verdict.Profile, Drop -> Str
shown_as = |profile, drop| shown_with(drop, { look: Look.defaults, profile })

## The game uses the first rule that fits, so this finds the one a drop would get. A drop's traits
## are the conditions it meets, besides its class and where it is.
shown_with : Drop, { look : Look.Choices, profile : Verdict.Profile } -> Str
shown_with = |{ class, traits, area_level }, { look, profile }| {
	fits = |line|
		if line.starts_with("Class == ") {
			line.contains("\"${class.name()}\"")
		} else if line.starts_with("AreaLevel <= ") {
			area_level <= (U64.from_str(line.drop_prefix("AreaLevel <= ")) ?? 0)
		} else if line.starts_with("AreaLevel >= ") {
			area_level >= (U64.from_str(line.drop_prefix("AreaLevel >= ")) ?? 0)
		} else {
			is_shown = ["Show", "Set", "Play", "Minimap"].any(|start| line.starts_with(start))
			is_shown or traits.contains(line)
		}
	rules(profile, look)
		.find_first(|rule| rule.split_on("\n").all(|line| fits(line.trim())))
		.map_ok(|rule| (rule.split_on("\n").first() ?? "").drop_prefix("Show # "))
		?? "not shown"
}

test_profile : Verdict.Profile
test_profile = {
	..Fixture.profile,
	slots: [
		{ class: Wands, needs_energy_shield: False },
		{ class: Sceptres, needs_energy_shield: False },
		{ class: Rings, needs_energy_shield: False },
		{ class: Boots, needs_energy_shield: False },
		{ class: Helmets, needs_energy_shield: True },
		{ class: LifeFlasks, needs_energy_shield: False },
	],
	granted_skills: [
		{
			class: Sceptres,
			skill: "Skeletal Warrior",
			bases: ["Rattling Sceptre", "Lupine Sceptre"],
		},
	],
	pure_energy_shield_after_level: Ok(16),
}

yellow : Kind.Class, { traits : List(Str), area_level : U64 } -> Drop
yellow = |class, { traits, area_level }| { class, traits: traits.append("Rarity Rare"), area_level }

# The best of a drop decides how it looks.
expect shown_as(
	test_profile,
	yellow(Rings, { traits: ["UnidentifiedItemTier >= 3", "Quality >= 1"], area_level: 64 }),
) == "Try: jewellery, yellow, high tier, salvage if it's no use"
expect shown_as(
	test_profile,
	yellow(Rings, { traits: ["UnidentifiedItemTier >= 3"], area_level: 64 }),
) == "Try: jewellery, yellow, high tier"
expect shown_as(
	test_profile,
	yellow(Rings, { traits: ["Sockets >= 1"], area_level: 64 }),
) == "Try: jewellery, yellow, salvage if it's no use"
expect shown_as(
	test_profile,
	{ class: Rings, traits: ["Rarity Magic"], area_level: 64 },
) == "Try: jewellery, blue"

# White jewellery that can be salvaged is left for the rest of the filter.
expect shown_as(
	test_profile,
	{ class: Rings, traits: ["Rarity Normal", "Sockets 0", "Quality 0"], area_level: 64 },
) == "Try outline: white jewellery"
expect shown_as(
	test_profile,
	{ class: Rings, traits: ["Rarity Normal", "Sockets 0", "Quality >= 1"], area_level: 64 },
) == "not shown"

mixed : List(Str)
mixed = ["BaseEnergyShield > 0", "BaseArmour 0"]

# Mixed armour, and boots without energy shield, stop being worth a look after the level set.
expect [16, 17, 64, 65].map(
	|level| shown_as(test_profile, yellow(Helmets, { traits: mixed, area_level: level })),
) == ["Try: energy shield armour, yellow", "not shown", "not shown", "not shown"]
expect [16, 17].map(
	|level| shown_as(
		test_profile,
		yellow(Boots, { traits: ["BaseArmour 0"], area_level: level }),
	),
) == ["Try: any armour, yellow", "not shown"]

pure : List(Str)
pure = ["BaseEnergyShield > 0", "BaseArmour 0", "BaseEvasion 0"]

expect [16, 17, 64, 65].map(
	|level| shown_as(
		test_profile,
		yellow(Helmets, { traits: pure, area_level: level }),
	) != "not shown",
) == [True, True, True, False]
expect shown_as(
	test_profile,
	yellow(Boots, { traits: pure, area_level: 64 }),
) == "Try: pure energy shield armour, yellow"
expect shown_as(
	test_profile,
	yellow(Helmets, { traits: ["BaseArmour 0"], area_level: 1 }),
) == "not shown"

unset : Verdict.Profile
unset = { ..test_profile, pure_energy_shield_after_level: Err(NotSet) }

# Without a level set, they never do. One set too high doesn't carry on past the other rules.
expect [64, 65].map(
	|level| shown_as(unset, yellow(Helmets, { traits: mixed, area_level: level })),
) == ["Try: energy shield armour, yellow", "not shown"]
expect [64, 65].map(
	|level| shown_as(
		{ ..test_profile, pure_energy_shield_after_level: Ok(90) },
		yellow(Boots, { traits: [], area_level: level }),
	),
) == ["Try: any armour, yellow", "not shown"]

# Only what the build uses is shown.
expect shown_as(
	test_profile,
	yellow(
		Sceptres,
		{ traits: ["BaseType == \"Rattling Sceptre\" \"Lupine Sceptre\""], area_level: 1 },
	),
) == "Try: Skeletal Warrior sceptres, yellow"
expect [Sceptres, Gloves, Amulets, LifeFlasks].all(
	|class| shown_as(test_profile, yellow(class, { traits: pure, area_level: 1 })) == "not shown",
)

blue_wand_rule : Str
blue_wand_rule =
	\\Show # Try: weapons, blue
	\\	Rarity Magic
	\\	Class == "Wands"
	\\	AreaLevel <= 64
	\\	SetFontSize 39
	\\	SetBackgroundColor 62 0 92 255
	\\	SetBorderColor 205 90 255 255
	\\	MinimapIcon 2 Purple Diamond

expect rules(test_profile, Look.defaults).contains(blue_wand_rule)
expect Filter.update("Show", test_profile, { look: Look.defaults }) == Err(NoMarkers)
expect Filter.update(
	"a\n# NEVERMORE START\nold\n# NEVERMORE END\nb",
	{ ..test_profile, slots: [] },
	{ look: Look.defaults },
) == Ok(
	\\a
	\\# NEVERMORE START
	\\
	\\# NEVERMORE END
	\\b
)
expect {
	updated = Filter.update(
		"a\r\n# NEVERMORE START\r\n# NEVERMORE END\r\nb",
		test_profile,
		{ look: Look.defaults },
	)
	again = updated.map_ok(|filter| Filter.update(filter, test_profile, { look: Look.defaults }))
	again == Ok(updated)
}
expect {
	updated = Filter.update(
		"a\r\n# NEVERMORE START\r\n# NEVERMORE END\r\nb",
		test_profile,
		{ look: Look.defaults },
	)
	updated.map_ok(
		|filter| filter.split_on("\n").drop_last(1).all(|line| line.ends_with("\r")),
	) == Ok(True)
}

rule_named : Look.Choices, Str -> Str
rule_named = |look, name| {
	is_named = |rule| lines_of(rule).first() == Ok("Show # ${name}")
	rules(test_profile, look).find_first(is_named) ?? ""
}

lines_of : Str -> List(Str)
lines_of = |rule| rule.split_on("\n").map(|line| line.trim())

# One choice of colour is written to every rule that means it, and the rest are left alone.
expect {
	orange_look = {
		..Look.defaults,
		try_color: 0xff8800,
		salvage_color: 0x0044ff,
		background_color: 0x101010,
		marker_color: "Orange",
	}
	salvage_ring = lines_of(
		rule_named(orange_look, "Try: jewellery, yellow, salvage if it's no use"),
	)
	wanted = [
		"SetBorderColor 0 68 255 255",
		"SetBackgroundColor 16 16 16 255",
		"PlayEffect Orange Temp",
		"MinimapIcon 1 Orange Diamond",
	]
	wanted.all(|line| salvage_ring.contains(line))
}
expect {
	orange_look = {
		..Look.defaults,
		try_color: 0xff8800,
		salvage_color: 0x0044ff,
		background_color: 0x101010,
		marker_color: "Orange",
	}
	plain_ring = lines_of(rule_named(orange_look, "Try: jewellery, yellow"))
	wanted = [
		"SetBorderColor 255 136 0 255",
		"SetBackgroundColor 16 16 16 255",
		"PlayEffect Orange Temp",
	]
	wanted.all(|line| plain_ring.contains(line))
}

# White jewellery has a colour of its own.
expect {
	look = { ..Look.defaults, white_jewellery_color: 0x112233 }
	white = lines_of(rule_named(look, "Try outline: white jewellery"))
	white.contains("SetBorderColor 17 34 51 255")
}

# The comments in the rules name what the rule is for, not a colour, so they stay true.
expect rules(test_profile, Look.defaults).all(
	|rule| (lines_of(rule).first() ?? "").drop_prefix("Show # ").starts_with("Try"),
)

# Sizes, the sound and its volume are written as chosen.
expect {
	look = {
		..Look.defaults,
		high_tier_size: 30,
		yellow_size: 25,
		blue_size: 18,
		sound: Ok(9),
		volume: 120,
	}
	high_tier = lines_of(rule_named(look, "Try: jewellery, yellow, high tier"))
	high_tier.contains("SetFontSize 30")
}
expect {
	look = {
		..Look.defaults,
		high_tier_size: 30,
		yellow_size: 25,
		blue_size: 18,
		sound: Ok(9),
		volume: 120,
	}
	high_tier = lines_of(rule_named(look, "Try: jewellery, yellow, high tier"))
	high_tier.contains("PlayAlertSound 9 120")
}
expect {
	look = {
		..Look.defaults,
		high_tier_size: 30,
		yellow_size: 25,
		blue_size: 18,
		sound: Ok(9),
		volume: 120,
	}
	lines_of(rule_named(look, "Try: jewellery, yellow")).contains("SetFontSize 25")
}
expect {
	look = {
		..Look.defaults,
		high_tier_size: 30,
		yellow_size: 25,
		blue_size: 18,
		sound: Ok(9),
		volume: 120,
	}
	lines_of(rule_named(look, "Try: jewellery, blue")).contains("SetFontSize 18")
}

# The sound, the beams and the map icons can each be left out, and nothing else goes with them.
expect {
	signal_lines = |look, name|
		lines_of(rule_named(look, name)).keep_if(
			|line| line.starts_with("Play") or line.starts_with("Minimap"),
		)
	high_tier = "Try: jewellery, yellow, high tier"
	signal_lines(Look.defaults, high_tier) == [
		"PlayAlertSound 3 300",
		"PlayEffect Purple",
		"MinimapIcon 0 Purple Diamond",
	]
}
expect {
	signal_lines = |look, name|
		lines_of(rule_named(look, name)).keep_if(
			|line| line.starts_with("Play") or line.starts_with("Minimap"),
		)
	high_tier = "Try: jewellery, yellow, high tier"
	signal_lines({ ..Look.defaults, sound: Err(Silent) }, high_tier) == [
		"PlayEffect Purple",
		"MinimapIcon 0 Purple Diamond",
	]
}
expect {
	signal_lines = |look, name|
		lines_of(rule_named(look, name)).keep_if(
			|line| line.starts_with("Play") or line.starts_with("Minimap"),
		)
	high_tier = "Try: jewellery, yellow, high tier"
	signal_lines({ ..Look.defaults, shows_beams: False }, high_tier) == [
		"PlayAlertSound 3 300",
		"MinimapIcon 0 Purple Diamond",
	]
}
expect {
	signal_lines = |look, name|
		lines_of(rule_named(look, name)).keep_if(
			|line| line.starts_with("Play") or line.starts_with("Minimap"),
		)
	high_tier = "Try: jewellery, yellow, high tier"
	signal_lines({ ..Look.defaults, shows_map_icons: False }, high_tier) == [
		"PlayAlertSound 3 300",
		"PlayEffect Purple",
	]
}
expect {
	signal_lines = |look, name|
		lines_of(rule_named(look, name)).keep_if(
			|line| line.starts_with("Play") or line.starts_with("Minimap"),
		)
	signal_lines(
		{ ..Look.defaults, shows_beams: False, shows_map_icons: False },
		"Try: jewellery, blue",
	) == []
}

# The last area level moves where the rules stop, and armour still stops sooner if the build says
# so.
expect {
	shown = |profile, drop|
		shown_with(drop, { look: { ..Look.defaults, last_area_level: 30 }, profile })
	[30, 31].map(
		|level| shown(test_profile, yellow(Rings, { traits: [], area_level: level })),
	) == [
		"Try: jewellery, yellow",
		"not shown",
	]
}
expect {
	shown = |profile, drop|
		shown_with(drop, { look: { ..Look.defaults, last_area_level: 30 }, profile })
	[16, 17, 30, 31].map(
		|level| shown(test_profile, yellow(Helmets, { traits: pure, area_level: level })),
	) == [
		"Try: pure energy shield armour, yellow",
		"Try: pure energy shield armour, yellow",
		"Try: pure energy shield armour, yellow",
		"not shown",
	]
}

# Gear for a later level is shown from areas of that level on, and the rest as before.
expect {
	staves = { class: Staves, needs_energy_shield: False }
	amulets = { class: Amulets, needs_energy_shield: False }
	profile = {
		..test_profile,
		later_slots: [staves, amulets].map(|slot| { slot, needs: [Level(31)] }),
	}
	white = { class: Amulets, traits: ["Rarity Normal", "Sockets 0", "Quality 0"], area_level: 0 }
	shown_at = |area_level| [
		shown_as(profile, yellow(Staves, { traits: [], area_level })),
		shown_as(profile, { ..white, area_level }),
		shown_as(profile, yellow(Wands, { traits: [], area_level })),
	]
	[30, 31].map(shown_at) == [
		["not shown", "not shown", "Try: weapons, yellow"],
		["Try: weapons, yellow", "Try outline: white jewellery", "Try: weapons, yellow"],
	]
}

# Gear that waits for a skill or other gear is left to the rest of the filter, since the filter
# can't tell when that's met.
expect {
	staves = { class: Staves, needs_energy_shield: False }
	skill = Skill({ skill: "Exsanguinate", level: Err(AnyLevel) })
	waiting = |needs| { ..test_profile, later_slots: [{ slot: staves, needs }] }
	[[skill], [Level(31), skill], [Level(31)]].map(
		|needs| shown_as(waiting(needs), yellow(Staves, { traits: [], area_level: 40 })),
	) == ["not shown", "not shown", "Try: weapons, yellow"]
}
