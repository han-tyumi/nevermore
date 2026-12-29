//! Writes the item filter from a build whose rings wait for a level, a skill or gear, and reads the
//! filter. A condition that's wrong leaves the file as it was.

const std = @import("std");

const nevermore = @import("nevermore");
const press = nevermore.press;

const filter =
    \\Show # mine, before
    \\# NEVERMORE START
    \\# NEVERMORE END
    \\Show # mine, after
    \\
;

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    try trial.writeSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"], "update_filter": ["F14"] } }
        \\
    );
    try trial.writeGameFile("Trial.filter", filter);
    try trial.pickBuild(build(""));
    try trial.startNevermore();
    try update(&trial, "no condition");
    try checkFilter(&trial, "\"Rings\"", .{ .is_there = true });
    try checkFilter(&trial, "AreaLevel >=", .{ .is_there = false });
    try update(&trial, "again, with nothing new");

    try trial.pickBuild(build(
        \\, "from_level": 45
    ));
    try update(&trial, "from level 45");
    try checkFilter(&trial, "\"Rings\"", .{ .is_there = true });
    try checkFilter(&trial, "AreaLevel >= 45", .{ .is_there = true });
    try checkFilter(&trial, "Show # mine, before", .{ .is_there = true });
    try checkFilter(&trial, "Show # mine, after", .{ .is_there = true });

    try trial.pickBuild(build(
        \\, "from_level": 45, "from_skill": "Bone Cage"
    ));
    try update(&trial, "from a level and a skill");
    try checkFilter(&trial, "\"Rings\"", .{ .is_there = false });
    try checkFilter(&trial, "\"Belts\"", .{ .is_there = true });

    try putRingsBack(&trial);
    try trial.pickBuild(build(
        \\, "from_gear": "Wands"
    ));
    try update(&trial, "from gear");
    try checkFilter(&trial, "\"Rings\"", .{ .is_there = false });

    try tryWrongConditions(&trial);
    try trial.finish();
}

/// Puts rings in the filter, so that the next build shows whether it was taken: taking one that
/// leaves them out changes the file, and refusing one leaves the file as it was.
fn putRingsBack(trial: *nevermore.Trial) !void {
    try trial.pickBuild(build(
        \\, "from_level": 45
    ));
    try update(trial, "from level 45 again");
    try checkFilter(trial, "\"Rings\"", .{ .is_there = true });
}

fn tryWrongConditions(trial: *nevermore.Trial) !void {
    inline for (.{
        .{
            "a skill the build doesn't name",
            \\, "from_skill": "Bone Cgae"
        },
        .{
            "a misspelled field",
            \\, "form_level": 45
        },
        .{
            "a skill's level without the skill",
            \\, "from_skill_level": 5
        },
        .{
            "a class there isn't",
            \\, "from_gear": "Wnads"
        },
    }) |wrong| {
        const what, const condition = wrong;
        try putRingsBack(trial);
        const before = try trial.readGameFile("Trial.filter");
        try trial.pickBuild(build(condition));
        try update(trial, what);
        const after = try trial.readGameFile("Trial.filter");
        try trial.check(
            std.mem.eql(u8, before, after),
            what ++ ": the filter is as it was",
            .{},
        );
    }
}

fn update(trial: *nevermore.Trial, comptime what: []const u8) !void {
    press(&.{.F14});
    try trial.showsCard(what ++ ": a card");
}

fn checkFilter(
    trial: *nevermore.Trial,
    text: []const u8,
    options: struct { is_there: bool },
) !void {
    const written = try trial.readGameFile("Trial.filter");
    const found = std.mem.find(u8, written, text) != null;
    try trial.check(found == options.is_there, try trial.arena.print("{s} is {s}in the filter", .{
        text,
        if (options.is_there) "" else "not ",
    }), .{});
}

/// A build that wears belts and rings, with `condition` added to the rings.
fn build(comptime condition: []const u8) []const u8 {
    return
    \\{ "skills": ["Metadata/Items/Gem/SkillGemBoneCage"], "nevermore": { "slots": [
    \\  { "class": "Belts", "needs_energy_shield": false },
    \\  { "class": "Rings", "needs_energy_shield": false
    ++ condition ++
        \\ }
        \\], "granted_skills": [], "energy_shield_weight": 0, "weights": [] } }
    ;
}
