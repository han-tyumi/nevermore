import Kind
import Verdict

## Rules for the game's item filter, so what it shows matches the build.
Filter := [].{

	## Rewrites the rules between the two marker lines, and keeps everything else.
	update : Str, Verdict.Profile -> Try(Str, [NoMarkers])
	update = |filter, profile| {
		start = filter.split_first(start_marker) ? |_| NoMarkers
		end = start.after.split_first(end_marker) ? |_| NoMarkers
		newline = if (filter.contains("\r\n")) "\r\n" else "\n"
		written = ([start_marker].concat(rules(profile)).append(end_marker) |> Str.join_with("\n\n")).replace_each("\n", newline)
		Ok("${start.before}${written}${end.after}")
	}
}

start_marker = "# NEVERMORE START"

end_marker = "# NEVERMORE END"

## Later on, the rest of the filter takes over.
last_area_level : U64
last_area_level = 64

## Everything the build wears or holds, shown in purple as worth trying.
rules : Verdict.Profile -> List(Str)
rules = |profile|
	weapons(profile)
		.concat(jewellery(profile))
		.concat(armour(profile))
		.join_map(|gear| leftovers.join_map(|leftover| finds.map(|find| to_rule(gear, leftover, find))))
		.concat(white_jewellery(profile))

## Some of the build's gear, and the last area level where it's worth trying.
Gear : { name : Str, conditions : List(Str), until : U64 }

## A filter can't see which skill an item grants, so those are picked out by name.
weapons : Verdict.Profile -> List(Gear)
weapons = |profile| {
	held = classes_worn(profile, Kind.is_held)
	granting = profile.granted_skills.keep_if(|granted| held.contains(granted.class))
	others = held.drop_if(|class| granting.any(|granted| granted.class == class))
	granting
		.map(|granted| { name: "${granted.skill} ${granted.class.with_ascii_lowercased()}", conditions: [class_is([granted.class]), "BaseType == ${quoted(granted.bases)}"], until: last_area_level })
		.concat(gear_of(others, { name: "weapons", conditions: [], until: last_area_level }))
}

jewellery : Verdict.Profile -> List(Gear)
jewellery = |profile| gear_of(classes_worn(profile, Kind.is_jewellery), { name: "jewellery", conditions: [], until: last_area_level })

armour : Verdict.Profile -> List(Gear)
armour = |profile| {
	worn = profile.slots.keep_if(|slot| Kind.is_armour(slot.class))
	{ pure, until } = match profile.pure_energy_shield_after_level {
		Ok(level) => { pure: worn, until: U64.min(level, last_area_level) }
		Err(NotSet) => { pure: [], until: last_area_level }
	}
	classes = |slots| slots.map(|slot| slot.class)
	gear_of(classes(pure), { name: "pure energy shield armour", conditions: ["BaseEnergyShield > 0", "BaseArmour 0", "BaseEvasion 0"], until: last_area_level })
		.concat(gear_of(classes(worn.keep_if(|slot| slot.needs_energy_shield)), { name: "energy shield armour", conditions: ["BaseEnergyShield > 0"], until }))
		.concat(gear_of(classes(worn.drop_if(|slot| slot.needs_energy_shield)), { name: "any armour", conditions: [], until }))
}

## White jewellery only gets an outline, and leaves what can be salvaged to the rest of the filter.
white_jewellery : Verdict.Profile -> List(Str)
white_jewellery = |profile|
	gear_of(classes_worn(profile, Kind.is_jewellery), { name: "white jewellery", conditions: ["Rarity Normal", "Sockets 0", "Quality 0"], until: last_area_level })
		.map(|gear| block("Purple outline: ${gear.name}", conditions_of(gear).concat(["SetFontSize 36", "SetBorderColor 150 70 190 255", "SetBackgroundColor 15 5 20 220"])))

classes_worn : Verdict.Profile, (Str -> Bool) -> List(Str)
classes_worn = |profile, is_kind| profile.slots.map(|slot| slot.class).keep_if(is_kind)

## Nothing when there are no classes, since a rule without them would match every item.
gear_of : List(Str), Gear -> List(Gear)
gear_of = |classes, gear| if (classes.is_empty()) [] else [{ ..gear, conditions: [class_is(classes)].concat(gear.conditions) }]

class_is : List(Str) -> Str
class_is = |classes| "Class == ${quoted(classes)}"

conditions_of : Gear -> List(Str)
conditions_of = |gear| gear.conditions.append("AreaLevel <= ${gear.until.to_str()}")

to_rule = |gear, leftover, find|
	block(
		"Purple: ${gear.name}, ${find.name}${leftover.note}",
		find.conditions
			.concat(leftover.conditions)
			.concat(conditions_of(gear))
			.concat(["SetFontSize ${find.font_size}", "SetBackgroundColor 62 0 92 255", "SetBorderColor ${leftover.border} 255"])
			.concat(find.signals),
	)

block : Str, List(Str) -> Str
block = |name, lines| ["Show # ${name}"].concat(lines.map(|line| "\t${line}")) |> Str.join_with("\n")

## What an item is still good for when it's no use.
leftovers : List({ note : Str, conditions : List(Str), border : Str })
leftovers = [
	{ note: ", green border: salvage if it's no use", conditions: ["Sockets >= 1"], border: "70 220 95" },
	{ note: ", green border: salvage if it's no use", conditions: ["Quality >= 1"], border: "70 220 95" },
	{ note: "", conditions: [], border: "205 90 255" },
]

finds : List({ name : Str, conditions : List(Str), font_size : Str, signals : List(Str) })
finds = [
	{ name: "yellow, high tier", conditions: ["UnidentifiedItemTier >= 3", "Rarity Rare"], font_size: "45", signals: ["PlayAlertSound 3 300", "PlayEffect Purple", "MinimapIcon 0 Purple Diamond"] },
	{ name: "yellow", conditions: ["Rarity Rare"], font_size: "43", signals: ["PlayEffect Purple Temp", "MinimapIcon 1 Purple Diamond"] },
	{ name: "blue", conditions: ["Rarity Magic"], font_size: "39", signals: ["MinimapIcon 2 Purple Diamond"] },
]

quoted : List(Str) -> Str
quoted = |names| names.map(|name| "\"${name}\"") |> Str.join_with(" ")

test_profile : Verdict.Profile
test_profile = {
	slots: [
		{ class: "Wands", needs_energy_shield: False },
		{ class: "Sceptres", needs_energy_shield: False },
		{ class: "Rings", needs_energy_shield: False },
		{ class: "Boots", needs_energy_shield: False },
		{ class: "Helmets", needs_energy_shield: True },
		{ class: "Life Flasks", needs_energy_shield: False },
	],
	granted_skills: [{ class: "Sceptres", skill: "Skeletal Warrior", bases: ["Rattling Sceptre", "Lupine Sceptre"] }],
	energy_shield_weight: 0,
	pure_energy_shield_after_level: Ok(16),
	weights: [],
	skills: [],
}

Drop : { class : Str, traits : List(Str), area_level : U64 }

## The game uses the first rule that fits, so this finds the one a drop would get. A drop's traits
## are the conditions it meets, besides its class and where it is.
shown_as : Verdict.Profile, Drop -> Str
shown_as = |profile, { class, traits, area_level }| {
	fits = |line|
		if line.starts_with("Class == ") {
			line.contains("\"${class}\"")
		} else if line.starts_with("AreaLevel <= ") {
			area_level <= U64.from_str(line.drop_prefix("AreaLevel <= ")).ok_or(0)
		} else {
			["Show", "Set", "Play", "Minimap"].any(|start| line.starts_with(start)) or traits.contains(line)
		}
	rules(profile)
		.find_first(|rule| rule.split_on("\n").all(|line| fits(line.trim())))
		.map_ok(|rule| rule.split_on("\n").first().ok_or("").drop_prefix("Show # "))
		.ok_or("not shown")
}

yellow : Str, List(Str), U64 -> Drop
yellow = |class, traits, area_level| { class, traits: traits.append("Rarity Rare"), area_level }

pure = ["BaseEnergyShield > 0", "BaseArmour 0", "BaseEvasion 0"]

mixed = ["BaseEnergyShield > 0", "BaseArmour 0"]

unset : Verdict.Profile
unset = { ..test_profile, pure_energy_shield_after_level: Err(NotSet) }

# The best of a drop decides how it looks.
expect shown_as(test_profile, yellow("Rings", ["UnidentifiedItemTier >= 3", "Quality >= 1"], 64)) == "Purple: jewellery, yellow, high tier, green border: salvage if it's no use"
expect shown_as(test_profile, yellow("Rings", ["UnidentifiedItemTier >= 3"], 64)) == "Purple: jewellery, yellow, high tier"
expect shown_as(test_profile, yellow("Rings", ["Sockets >= 1"], 64)) == "Purple: jewellery, yellow, green border: salvage if it's no use"
expect shown_as(test_profile, { class: "Rings", traits: ["Rarity Magic"], area_level: 64 }) == "Purple: jewellery, blue"

# White jewellery that can be salvaged is left for the rest of the filter.
expect shown_as(test_profile, { class: "Rings", traits: ["Rarity Normal", "Sockets 0", "Quality 0"], area_level: 64 }) == "Purple outline: white jewellery"
expect shown_as(test_profile, { class: "Rings", traits: ["Rarity Normal", "Sockets 0", "Quality >= 1"], area_level: 64 }) == "not shown"

# Mixed armour, and boots without energy shield, stop being worth a look after the level set.
expect [16, 17, 64, 65].map(|level| shown_as(test_profile, yellow("Helmets", mixed, level))) == ["Purple: energy shield armour, yellow", "not shown", "not shown", "not shown"]
expect [16, 17].map(|level| shown_as(test_profile, yellow("Boots", ["BaseArmour 0"], level))) == ["Purple: any armour, yellow", "not shown"]
expect [16, 17, 64, 65].map(|level| shown_as(test_profile, yellow("Helmets", pure, level)) != "not shown") == [True, True, True, False]
expect shown_as(test_profile, yellow("Boots", pure, 64)) == "Purple: pure energy shield armour, yellow"
expect shown_as(test_profile, yellow("Helmets", ["BaseArmour 0"], 1)) == "not shown"

# Without a level set, they never do. One set too high doesn't carry on past the other rules.
expect [64, 65].map(|level| shown_as(unset, yellow("Helmets", mixed, level))) == ["Purple: energy shield armour, yellow", "not shown"]
expect [64, 65].map(|level| shown_as({ ..test_profile, pure_energy_shield_after_level: Ok(90) }, yellow("Boots", [], level))) == ["Purple: any armour, yellow", "not shown"]

# Only what the build uses is shown.
expect shown_as(test_profile, yellow("Sceptres", ["BaseType == \"Rattling Sceptre\" \"Lupine Sceptre\""], 1)) == "Purple: Skeletal Warrior sceptres, yellow"
expect ["Sceptres", "Gloves", "Amulets", "Life Flasks"].all(|class| shown_as(test_profile, yellow(class, pure, 1)) == "not shown")

blue_wand_rule =
	\\Show # Purple: weapons, blue
	\\	Rarity Magic
	\\	Class == "Wands"
	\\	AreaLevel <= 64
	\\	SetFontSize 39
	\\	SetBackgroundColor 62 0 92 255
	\\	SetBorderColor 205 90 255 255
	\\	MinimapIcon 2 Purple Diamond

expect rules(test_profile).contains(blue_wand_rule)
expect Filter.update("Show", test_profile) == Err(NoMarkers)
expect Filter.update("a\n# NEVERMORE START\nold\n# NEVERMORE END\nb", { ..test_profile, slots: [] }) == Ok("a\n# NEVERMORE START\n\n# NEVERMORE END\nb")
expect {
	updated = Filter.update("a\r\n# NEVERMORE START\r\n# NEVERMORE END\r\nb", test_profile)
	updated.map_ok(|filter| Filter.update(filter, test_profile)) == Ok(updated) and updated.map_ok(|filter| filter.split_on("\n").drop_last(1).all(|line| line.ends_with("\r"))) == Ok(True)
}
