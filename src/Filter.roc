import Gear
import Verdict

## Rules for the game's item filter, so what it shows matches the build.
Filter := [].{

	## Rewrites the rules between the two marker lines, and keeps everything else.
	update : Str, Verdict.Profile -> Try(Str, [NoMarkers])
	update = |filter, profile| {
		start = filter.split_first(start_marker) ? |_| NoMarkers
		end = start.after.split_first(end_marker) ? |_| NoMarkers
		newline = if (filter.contains("\r\n")) "\r\n" else "\n"
		written = ([start_marker].concat(weapon_rules(profile)).append(end_marker) |> Str.join_with("\n\n")).replace_each("\n", newline)
		Ok("${start.before}${written}${end.after}")
	}
}

start_marker = "# NEVERMORE START"

end_marker = "# NEVERMORE END"

## The build's weapons and off hands, shown in purple as worth trying. A filter can't see which
## skill an item grants, so those are picked out by name.
weapon_rules : Verdict.Profile -> List(Str)
weapon_rules = |profile| {
	held = profile.slots.map(|slot| slot.class).keep_if(Gear.is_held)
	granting = profile.granted_skills.keep_if(|granted| held.contains(granted.class))
	others = held.drop_if(|class| granting.any(|granted| granted.class == class))
	any_kind = if (others.is_empty()) [] else [{ name: "weapons", conditions: ["Class == ${quoted(others)}"] }]
	granting
		.map(|granted| { name: "${granted.skill} ${granted.class.with_ascii_lowercased()}", conditions: ["Class == ${quoted([granted.class])}", "BaseType == ${quoted(granted.bases)}"] })
		.concat(any_kind)
		.join_map(|gear| leftovers.join_map(|leftover| finds.map(|find| to_rule(gear, leftover, find))))
}

to_rule = |gear, leftover, find|
	["Show # Purple: ${gear.name}, ${find.name}${leftover.note}"]
		.concat(
			find.conditions
				.concat(leftover.conditions)
				.concat(gear.conditions)
				.concat(["AreaLevel <= 64", "SetFontSize ${find.font_size}", "SetBackgroundColor 62 0 92 255", "SetBorderColor ${leftover.border} 255"])
				.concat(find.signals)
				.map(|line| "\t${line}"),
		)
		|> Str.join_with("\n")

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
	slots: ["Wands", "Sceptres", "Rings"].map(|class| { class, needs_energy_shield: False }),
	granted_skills: [{ class: "Sceptres", skill: "Skeletal Warrior", bases: ["Rattling Sceptre", "Lupine Sceptre"] }],
	energy_shield_weight: 0,
	weights: [],
	skills: [],
}

last_rule =
	\\Show # Purple: weapons, blue
	\\	Rarity Magic
	\\	Class == "Wands"
	\\	AreaLevel <= 64
	\\	SetFontSize 39
	\\	SetBackgroundColor 62 0 92 255
	\\	SetBorderColor 205 90 255 255
	\\	MinimapIcon 2 Purple Diamond

expect weapon_rules(test_profile).len() == 18
expect weapon_rules(test_profile).last() == Ok(last_rule)
expect weapon_rules(test_profile).first().map_ok(|rule| rule.contains("\tClass == \"Sceptres\"\n\tBaseType == \"Rattling Sceptre\" \"Lupine Sceptre\"\n")) == Ok(True)
expect Filter.update("Show", test_profile) == Err(NoMarkers)
expect Filter.update("a\n# NEVERMORE START\nold\n# NEVERMORE END\nb", { ..test_profile, slots: [] }) == Ok("a\n# NEVERMORE START\n\n# NEVERMORE END\nb")
expect {
	updated = Filter.update("a\r\n# NEVERMORE START\r\n# NEVERMORE END\r\nb", test_profile)
	updated.map_ok(|filter| Filter.update(filter, test_profile)) == Ok(updated) and updated.map_ok(|filter| filter.split_on("\n").drop_last(1).all(|line| line.ends_with("\r"))) == Ok(True)
}
