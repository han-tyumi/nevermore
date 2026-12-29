//! Picks builds with a `play` list in the current shape, the old one and misspelled ones. The
//! search on the clipboard tells whether a build was taken, as a refused one leaves the last one.

const std = @import("std");

const nevermore = @import("nevermore");
const press = nevermore.press;

const current_stage =
    \\{ "from_level": 1, "rule": "Curse first.", "against": [
    \\  { "what": "Yellow enemies", "seen_as": "yellow name", "use": [
    \\    { "skill": "Bone Cage", "how": "from afar" }] }],
    \\  "others": [{ "skill": "Bone Cage" }] }
;

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    try trial.writeSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"] } }
        \\
    );
    try trial.pickBuild(build("Belts", current_stage));
    try trial.startNevermore();
    try copy(&trial, "a stage that names its cases", .{ .expected = "\"s: be\"" });
    try trial.pickBuild(build("Rings", current_stage));
    try copy(&trial, "the same with rings", .{ .expected = "\"s: ri\"" });
    inline for (.{
        .{
            "the old `pack` and `boss`",
            \\{ "from_level": 1, "pack": ["Bone Cage"], "boss": ["Bone Cage"] }
        },
        .{
            "a misspelled field in a stage",
            \\{ "from_level": 1, "rul": "x", "against": [] }
        },
        .{
            "a misspelled field in a case",
            \\{ "from_level": 1, "against": [{ "what": "a", "sen_as": "b", "use": [] }] }
        },
        .{
            "a misspelled field in a skill",
            \\{ "from_level": 1, "against": [{ "what": "a", "use": [
            \\  { "skill": "Bone Cage", "hw": "b" }] }] }
        },
    }) |wrong| {
        const what, const stage = wrong;
        try trial.pickBuild(build("Belts", stage));
        try copy(&trial, what ++ " is refused", .{ .expected = "\"s: ri\"" });
    }
    try trial.pickBuild(build("Belts", current_stage));
    try copy(&trial, "put right again", .{ .expected = "\"s: be\"" });
    try trial.finish();
}

fn copy(trial: *nevermore.Trial, what: []const u8, options: struct { expected: []const u8 }) !void {
    press(&.{.F13});
    try trial.showsCard(try trial.arena.print("{s}: a card", .{what}));
    const copied = try trial.readClipboard();
    try trial.check(
        std.mem.eql(u8, copied, options.expected),
        try trial.arena.print("{s}: the clipboard has {s}", .{ what, copied }),
        .{},
    );
}

fn build(comptime class: []const u8, comptime stage: []const u8) []const u8 {
    return
    \\{ "skills": ["Metadata/Items/Gem/SkillGemBoneCage"], "nevermore": { "slots": [
    \\  { "needs_energy_shield": false, "class": "
    ++ class ++
        \\" }], "granted_skills": [], "energy_shield_weight": 0, "weights": [],
        \\  "play": { "sources": [], "stages": [
    ++ stage ++ "] } } }";
}
