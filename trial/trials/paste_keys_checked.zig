//! Saves keys for `paste_search` that would spoil a paste, along with a new key for another
//! shortcut, so that key tells whether the settings were taken. Ctrl+V is refused for any shortcut.
//! `paste_search` itself is never pressed.

const std = @import("std");

const nevermore = @import("nevermore");
const press = nevermore.press;

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    const good_settings =
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"] } }
        \\
    ;
    try trial.writeSettings(good_settings);
    try trial.startNevermore();
    inline for (.{
        .{
            "`paste_search` on Ctrl+Alt+V",
            \\{ "shortcuts": { "copy_search": ["F16"], "paste_search": ["Ctrl+Alt+V"] } }
        },
        .{
            "`paste_search` on Shift+F7",
            \\{ "shortcuts": { "copy_search": ["F16"], "paste_search": ["Shift+F7"] } }
        },
        .{
            "`paste_search` on Ctrl+V",
            \\{ "shortcuts": { "copy_search": ["F16"], "paste_search": ["Ctrl+V"] } }
        },
        .{
            "`copy_search` on Ctrl+V",
            \\{ "shortcuts": { "copy_search": ["F16", "Ctrl+V"] } }
        },
    }) |spoiling| {
        const what, const settings = spoiling;
        try trial.saveSettings(settings, .{ .what = what ++ ": saving it brings a card" });
        press(&.{.F16});
        try trial.showsNothing(what ++ " is refused: the new key does nothing");
        press(&.{.F13});
        try trial.showsCard(what ++ " is refused: the key before it still works");

        // A wrong one that was taken would otherwise fail the cases after it.
        try trial.saveSettings(good_settings, .{
            .what = what ++ ": saving the good settings again brings a card",
        });
    }
    try trial.saveSettings(
        \\{ "shortcuts": { "copy_search": ["F16"], "paste_search": ["F15"] } }
    , .{ .what = "`paste_search` on F15: saving it brings a card" });
    press(&.{.F16});
    try trial.showsCard("`paste_search` on F15 is taken: the new key works");
    try trial.finish();
}
