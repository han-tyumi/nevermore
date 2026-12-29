//! Makes a search from a build's weights or its `search` list, and reads it from the clipboard.

const std = @import("std");

const nevermore = @import("nevermore");
const press = nevermore.press;

/// The most a search can be to fit the game's search box.
const longest_search = 250;

/// A search this long left out stats only for lack of room.
const nearly_full_search = 200;

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    try trial.writeSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"] } }
        \\
    );
    try trial.pickBuild(build(
        \\{ "stat": "#% increased Cast Speed", "weight": 1 },
        \\{ "stat": "+# to maximum Life", "weight": 0.3 }
    , ""));
    try trial.startNevermore();
    try copy(&trial, "a search made from the weights shows a card");
    try checkClipboard(&trial, "\"s: (wa|be)\" \"to maximum life|increased cast speed\"");

    try trial.pickBuild(build(
        \\{ "stat": "#% increased Cast Speed", "weight": 1 },
        \\{ "stat": "+# to maximum Life", "weight": 0.3 }
    ,
        \\, "search": ["#% increased Cast Speed"]
    ));
    try copy(&trial, "a search the build names shows a card");
    try checkClipboard(&trial, "\"s: (wa|be)\" \"increased cast speed\"");

    try trial.pickBuild(build(
        \\{ "stat": "+# to maximum Life", "weight": 0.3 }
    ,
        \\, "search": ["+# to maximum Lief"]
    ));
    try copy(&trial, "a stat to search for that has no weight shows a card");
    try checkClipboard(&trial, "\"s: (wa|be)\" \"increased cast speed\"");

    try tryMoreStatsThanFit(&trial);
    try tryFlaskStat(&trial);
    try trial.finish();
}

fn tryMoreStatsThanFit(trial: *nevermore.Trial) !void {
    try trial.pickBuild(build(
        \\{ "stat": "#% increased Cast Speed", "weight": 1 },
        \\{ "stat": "+# to maximum Life", "weight": 0.3 },
        \\{ "stat": "+# to maximum Mana", "weight": 0.3 },
        \\{ "stat": "+# to maximum Energy Shield", "weight": 0.3 },
        \\{ "stat": "#% increased Critical Hit Chance for Spells", "weight": 1 },
        \\{ "stat": "#% increased Critical Spell Damage Bonus", "weight": 1 },
        \\{ "stat": "#% increased Mana Regeneration Rate", "weight": 1 },
        \\{ "stat": "#% increased Rarity of Items found", "weight": 1 },
        \\{ "stat": "#% increased Movement Speed", "weight": 1 },
        \\{ "stat": "#% increased Spell Damage", "weight": 1 },
        \\{ "stat": "+# to Level of all Spell Skills", "weight": 9 },
        \\{ "stat": "# Life Regeneration per second", "weight": 1 },
        \\{ "stat": "+# to all Attributes", "weight": 1 },
        \\{ "stat": "+# to Intelligence", "weight": 1 },
        \\{ "stat": "+# to Spirit", "weight": 1 }
    , ""));
    try copy(trial, "a search with more stats than fit shows a card");
    const search = try trial.readClipboard();
    try trial.say("      {d} long: {s}", .{ search.len, search });
    try trial.check(
        search.len > nearly_full_search and search.len <= longest_search,
        "it's nearly full, and at most 250 long",
        .{},
    );
}

fn tryFlaskStat(trial: *nevermore.Trial) !void {
    try trial.pickBuild(
        \\{ "nevermore": { "slots": [
        \\  { "class": "Belts", "needs_energy_shield": false },
        \\  { "class": "Life Flasks", "needs_energy_shield": false }
        \\], "granted_skills": [], "energy_shield_weight": 0, "weights": [
        \\  { "stat": "#% increased Charges gained", "weight": 5 },
        \\  { "stat": "+# to maximum Life", "weight": 0.3 }] } }
    );
    try copy(trial, "a weight for a stat only a flask has shows a card");
    try checkClipboard(trial, "\"s: be\" \"to maximum life\"");
}

fn copy(trial: *nevermore.Trial, what: []const u8) !void {
    press(&.{.F13});
    try trial.showsCard(what);
}

fn checkClipboard(trial: *nevermore.Trial, expected: []const u8) !void {
    const copied = try trial.readClipboard();
    try trial.say("      clipboard: {s}", .{copied});
    try trial.check(std.mem.eql(u8, copied, expected), "the clipboard has the search", .{});
}

fn build(comptime weights: []const u8, comptime more: []const u8) []const u8 {
    return
    \\{ "nevermore": { "slots": [
    \\  { "class": "Wands", "needs_energy_shield": false },
    \\  { "class": "Belts", "needs_energy_shield": false }
    \\], "granted_skills": [], "energy_shield_weight": 0, "weights": [
    ++ weights ++ "]" ++ more ++ "} }";
}
