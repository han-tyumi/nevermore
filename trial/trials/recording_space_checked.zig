//! Saves `recording_space_gb` along with a new key, so the key tells whether the settings were
//! taken. Settings out of its limits are refused, and the last good ones stay.

const std = @import("std");

const nevermore = @import("nevermore");
const press = nevermore.press;

const save_card_wait_milliseconds = 4000;

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    try trial.writeSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"] } }
        \\
    );
    try trial.startNevermore();
    try save(&trial, "1", .{ .key = "F14" });
    press(&.{.F14});
    try trial.showsCard("1 is taken: its key shows a card");
    try save(&trial, "1000", .{ .key = "F15" });
    press(&.{.F15});
    try trial.showsCard("1000 is taken: its key shows a card");
    inline for (.{ "0", "1001", "2.5", "-1", "\"2\"" }) |wrong| {
        try save(&trial, wrong, .{ .key = "F16" });
        press(&.{.F16});
        try trial.showsNothing(wrong ++ " is refused: its key does nothing");
        press(&.{.F15});
        try trial.showsCard(wrong ++ " is refused: the key before it still works");
    }
    try trial.finish();
}

fn save(
    trial: *nevermore.Trial,
    comptime space: []const u8,
    comptime options: struct { key: []const u8 },
) !void {
    try trial.writeSettings("{ \"recording_space_gb\": " ++ space ++
        ", \"shortcuts\": { \"look\": [\"F9\"], \"copy_search\": [\"" ++ options.key ++
        "\"] } }\n");
    const after = trial.waitForCard(save_card_wait_milliseconds);
    try trial.check(after != null, "saving " ++ space ++ " brings a card", .{
        .milliseconds = after,
    });
    try trial.hideCard();
}
