//! Saves `settings.json` with real editors while Nevermore runs, and presses the shortcuts each
//! save sets. After a save a card comes by itself, and only one. A file with a mistake keeps the
//! last good shortcuts.

const std = @import("std");
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const nevermore = @import("nevermore");
const press = nevermore.press;
const win32 = @import("win32").everything;

const vim = ".\\editors\\vim\\vim\\vim92\\vim.exe";
const notepad_plus_plus = ".\\editors\\npp\\notepad++.exe";

const editor_load_milliseconds = 2000;
const longest_save_card_wait_milliseconds = 4000;
const second_card_wait_milliseconds = 1200;
const longest_quit_milliseconds = 5000;

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    try trial.writeSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"] } }
        \\
    );
    try trial.startNevermore();
    press(&.{.F13});
    try trial.showsCard("F13 from the first file shows a card");
    press(&.{.F14});
    try trial.showsNothing("F14 does nothing before it's set");

    try saveWithVim(&trial, .{ .change = "s/F13/F14/" });
    try checkSave(&trial, "Vim, as it comes");
    press(&.{.F13});
    try trial.showsNothing("F13 does nothing any more");
    press(&.{.F14});
    try trial.showsCard("F14, newly set, shows a card");

    try saveWithVim(&trial, .{
        .change = "s/F14/Ctrl+Shift+F6/",
        .first = "set writebackup backupcopy=no",
    });
    try checkSave(&trial, "Vim, renaming the old file");
    press(&.{.F14});
    try trial.showsNothing("F14 does nothing any more");
    press(&.{ .CONTROL, .SHIFT, .F6 });
    try trial.showsCard("Ctrl+Shift+F6, newly set, shows a card");

    try saveWithVim(&trial, .{
        .change = "s/Ctrl+Shift+F6/F15/",
        .first = "set writebackup backupcopy=yes",
    });
    try checkSave(&trial, "Vim, writing over the file");
    press(&.{ .CONTROL, .SHIFT, .F6 });
    try trial.showsNothing("Ctrl+Shift+F6 does nothing any more");
    press(&.{.F15});
    try trial.showsCard("F15, newly set, shows a card");

    try tryNotepadPlusPlus(&trial);
    try trial.finish();
}

fn tryNotepadPlusPlus(trial: *nevermore.Trial) !void {
    _ = try trial.spawn(&.{
        notepad_plus_plus,
        "-multiInst",
        "-nosession",
        "-noPlugin",
        trial.settings_path,
    });
    const editor = nevermore.waitForWindow(wide("Notepad++"), null);
    try trial.check(editor != null, "Notepad++ is open", .{});
    const window = editor orelse return;

    // Its window is there before it has read the file.
    win32.Sleep(editor_load_milliseconds);

    try saveWithNotepadPlusPlus(trial, .{
        .window = window,
        .text =
        \\{ "shortcuts": { "copy_search": ["F16"] } }
        ,
    });
    try checkSave(trial, "Notepad++");
    press(&.{.F15});
    try trial.showsNothing("F15 does nothing any more");
    press(&.{.F16});
    try trial.showsCard("F16, newly set, shows a card");

    // The list of shortcuts isn't closed.
    try saveWithNotepadPlusPlus(trial, .{
        .window = window,
        .text =
        \\{ "shortcuts": { "copy_search": ["F17" } }
        ,
    });
    try checkSave(trial, "Notepad++, with a mistake");
    press(&.{.F17});
    try trial.showsNothing("F17 from the file with a mistake does nothing");
    press(&.{.F16});
    try trial.showsCard("F16 still shows a card");

    try saveWithNotepadPlusPlus(trial, .{
        .window = window,
        .text =
        \\{ "shortcuts": { "quit": ["F18"] } }
        ,
    });
    try checkSave(trial, "Notepad++, mistake fixed");
    try checkQuit(trial);
}

fn saveWithVim(
    trial: *nevermore.Trial,
    options: struct { change: []const u8, first: ?[]const u8 = null },
) !void {
    var command: std.ArrayList([]const u8) = .empty;
    try command.appendSlice(trial.arena, &.{ vim, "-u", "NONE", "-i", "NONE", "-n", "-es" });
    if (options.first) |first| try command.appendSlice(trial.arena, &.{ "-c", first });
    try command.appendSlice(trial.arena, &.{
        "-c",
        options.change,
        "-c",
        "wq",
        trial.settings_path,
    });
    try trial.runToEnd(command.items);
}

fn saveWithNotepadPlusPlus(
    trial: *nevermore.Trial,
    options: struct { window: win32.HWND, text: []const u8 },
) !void {
    try nevermore.replaceText(options.window, options.text);
    try trial.showsNothing("Notepad++: typing without saving changes nothing");
    press(&.{ .CONTROL, .S });
}

/// Checks that the save just made brings one card by itself.
fn checkSave(trial: *nevermore.Trial, how: []const u8) !void {
    const after = trial.waitForCard(longest_save_card_wait_milliseconds);
    try trial.check(
        after != null,
        try trial.arena.print("{s}: a card comes by itself", .{how}),
        .{ .milliseconds = after },
    );
    const settings = std.mem.trimEnd(u8, try trial.readSettings(), "\r\n");
    try trial.say("      settings.json: {s}", .{settings});
    try trial.hideCard();
    try trial.check(
        trial.waitForCard(second_card_wait_milliseconds) == null,
        try trial.arena.print("{s}: and only one", .{how}),
        .{},
    );
}

fn checkQuit(trial: *nevermore.Trial) !void {
    const process = trial.nevermore orelse return error.NoProcess;
    const is_running = win32.WaitForSingleObject(process, 0) == win32.WAIT_TIMEOUT;
    try trial.check(is_running, "Nevermore is still running", .{});

    press(&.{.F18});
    const started = win32.GetTickCount64();
    const wait = win32.WaitForSingleObject(process, longest_quit_milliseconds);
    const has_ended = wait == win32.WAIT_OBJECT_0;
    var exit_code: u32 = 0;
    _ = win32.GetExitCodeProcess(process, &exit_code);
    try trial.check(
        has_ended and exit_code == 0,
        "F18, newly set to quit, closes Nevermore",
        .{ .milliseconds = win32.GetTickCount64() - started },
    );
}
