//! What trials share: starting Nevermore, watching for its cards, pressing keys and saying what was
//! seen. A trial runs inside Wine with no display, and [Trial.start] refuses to run anywhere else,
//! as it would press keys on a real desktop.

const std = @import("std");
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const win32 = @import("win32").everything;

pub const clock = @import("clock.zig");

/// The class of the card's window, and of the window Nevermore takes messages with.
const window_class = wide("RocOverlay");

const poll_milliseconds = 5;

/// How long a program that ends by itself can take, such as an editor that saves and quits.
const longest_run_milliseconds = 15000;

const shortcut_setup_milliseconds = 1000;
const longest_card_wait_milliseconds = 3000;
const longest_save_card_wait_milliseconds = 4000;

/// How long no card has to come for, to count as none coming.
const shortest_quiet_milliseconds = 900;

const longest_hide_milliseconds = 3000;
const longest_window_wait_milliseconds = 10000;
const window_poll_milliseconds = 50;
const key_hold_milliseconds = 60;
const key_settle_milliseconds = 60;
const editor_settle_milliseconds = 200;
const typing_gap_milliseconds = 4;
const clipboard_tries = 20;
const longest_file_bytes = 64 * 1024;

pub const Trial = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    output: *std.Io.Writer,
    settings_path: []const u8,

    /// Where the game keeps its settings and item filters.
    game_folder: []const u8,

    /// The card that was up at the last look, if one was.
    card: ?win32.RECT = null,

    nevermore: ?win32.HANDLE = null,

    /// Starts a trial with no settings and nothing remembered, so it depends on no other.
    /// Everything it starts ends when it does.
    pub fn start(init: std.process.Init) !Trial {
        if (!isUnderWine() or init.environ_map.get("TRIAL_SERVER") == null) {
            std.debug.print("A trial presses keys, so only `mise run trial` can run it.\n", .{});
            return error.NotClosedIn;
        }
        try endChildrenWithThisProcess();

        const arena = init.arena.allocator();
        const app_data = init.environ_map.get("LOCALAPPDATA") orelse return error.NoAppData;
        const folder = try std.Io.Dir.path.join(arena, &.{ app_data, "Nevermore" });
        try std.Io.Dir.cwd().deleteTree(init.io, folder);
        try std.Io.Dir.cwd().createDirPath(init.io, folder);

        const user = init.environ_map.get("USERPROFILE") orelse return error.NoUserFolder;
        const game_folder = try std.Io.Dir.path.join(
            arena,
            &.{ user, "Documents", "My Games", "Path of Exile 2" },
        );
        try std.Io.Dir.cwd().deleteTree(init.io, game_folder);
        try std.Io.Dir.cwd().createDirPath(init.io, game_folder);

        const writer = try arena.create(std.Io.File.Writer);
        writer.* = std.Io.File.stdout().writerStreaming(init.io, try arena.alloc(u8, 1024));
        return .{
            .io = init.io,
            .arena = arena,
            .output = &writer.interface,
            .settings_path = try std.Io.Dir.path.join(arena, &.{ folder, "settings.json" }),
            .game_folder = game_folder,
        };
    }

    /// Says that the trial got to its end, without which it counts as failed.
    pub fn finish(trial: *Trial) !void {
        try trial.say("done", .{});
    }

    pub fn startNevermore(trial: *Trial) !void {
        const child = try trial.spawn(&.{".\\nevermore.exe"});
        trial.nevermore = child.id;
        const window = waitForWindow(window_class, wide("Nevermore"));
        try trial.check(window != null, "Nevermore is running", .{});

        // It's still setting up its shortcuts when its window is there.
        win32.Sleep(shortcut_setup_milliseconds);
    }

    /// Prints a line for one check, with the card's size if one is up.
    pub fn check(
        trial: *Trial,
        passed: bool,
        what: []const u8,
        options: struct { milliseconds: ?u64 = null },
    ) !void {
        try trial.output.print("{s}  {s}", .{ if (passed) "ok  " else "FAIL", what });
        if (options.milliseconds) |milliseconds| {
            try trial.output.print(" ({d} ms)", .{milliseconds});
        }
        if (trial.card) |card| {
            try trial.output.print(" [card {d}x{d}]", .{
                card.right - card.left,
                card.bottom - card.top,
            });
        }
        try trial.say("", .{});
    }

    /// Prints a line, at once, so that it's passed on even if the trial stops after it.
    pub fn say(trial: *Trial, comptime format: []const u8, arguments: anytype) !void {
        try trial.output.print(format ++ "\n", arguments);
        try trial.output.flush();
    }

    /// Checks that a card comes, and hides it.
    pub fn showsCard(trial: *Trial, what: []const u8) !void {
        const after = trial.waitForCard(longest_card_wait_milliseconds);
        try trial.check(after != null, what, .{ .milliseconds = after });
        try trial.hideCard();
    }

    pub fn showsNothing(trial: *Trial, what: []const u8) !void {
        try trial.check(trial.waitForCard(shortest_quiet_milliseconds) == null, what, .{});
    }

    pub fn isCardUp(trial: *Trial) bool {
        trial.lookForCard();
        return trial.card != null;
    }

    /// How long until a card was up, or null if none came in `longest_milliseconds`.
    pub fn waitForCard(trial: *Trial, longest_milliseconds: u64) ?u64 {
        const started = win32.GetTickCount64();
        while (win32.GetTickCount64() - started < longest_milliseconds) {
            trial.lookForCard();
            if (trial.card != null) return win32.GetTickCount64() - started;
            win32.Sleep(poll_milliseconds);
        }
        return null;
    }

    pub fn hideCard(trial: *Trial) !void {
        try trial.runToEnd(&.{ ".\\nevermore.exe", "hide" });
        const started = win32.GetTickCount64();
        while (win32.GetTickCount64() - started < longest_hide_milliseconds) {
            trial.lookForCard();
            if (trial.card == null) return;
            win32.Sleep(poll_milliseconds);
        }
        try trial.check(false, "the card was taken down", .{});
    }

    pub fn writeSettings(trial: *Trial, json: []const u8) !void {
        try std.Io.Dir.cwd().writeFile(trial.io, .{
            .sub_path = trial.settings_path,
            .data = json,
        });
    }

    /// Saves the settings while Nevermore runs, checks that a card comes, and hides it.
    pub fn saveSettings(
        trial: *Trial,
        json: []const u8,
        options: struct { what: []const u8 },
    ) !void {
        try trial.writeSettings(json);
        const after = trial.waitForCard(longest_save_card_wait_milliseconds);
        try trial.check(after != null, options.what, .{ .milliseconds = after });
        try trial.hideCard();
    }

    pub fn readSettings(trial: *Trial) ![]const u8 {
        return std.Io.Dir.cwd().readFileAlloc(
            trial.io,
            trial.settings_path,
            trial.arena,
            .limited(longest_file_bytes),
        );
    }

    /// Writes a build with this text, and picks it and the filter `Trial.filter` in the game's own
    /// settings.
    pub fn pickBuild(trial: *Trial, build: []const u8) !void {
        const path = try trial.gameFile("Trial.build");
        try trial.writeGameFile("Trial.build", build);
        const with_slashes = try trial.arena.dupe(u8, path);
        std.mem.replaceScalar(u8, with_slashes, '\\', '/');
        try trial.writeGameFile("poe2_production_Config.ini", try trial.arena.print(
            "[UI]\r\nactive_builds=[{{\"path\":\"file:{s}\"}}]\r\nitem_filter=Trial.filter\r\n",
            .{with_slashes},
        ));
    }

    pub fn writeGameFile(trial: *Trial, name: []const u8, text: []const u8) !void {
        try std.Io.Dir.cwd().writeFile(trial.io, .{
            .sub_path = try trial.gameFile(name),
            .data = text,
        });
    }

    pub fn readGameFile(trial: *Trial, name: []const u8) ![]const u8 {
        return std.Io.Dir.cwd().readFileAlloc(
            trial.io,
            try trial.gameFile(name),
            trial.arena,
            .limited(longest_file_bytes),
        );
    }

    fn gameFile(trial: *Trial, name: []const u8) ![]const u8 {
        return std.Io.Dir.path.join(trial.arena, &.{ trial.game_folder, name });
    }

    /// The text on Wine's clipboard, which the sandbox keeps apart from the desktop's.
    pub fn readClipboard(trial: *Trial) ![]const u8 {
        for (0..clipboard_tries) |_| {
            if (win32.OpenClipboard(null) != 0) break;
            win32.Sleep(poll_milliseconds);
        } else return error.ClipboardBusy;
        defer _ = win32.CloseClipboard();
        const data = win32.GetClipboardData(@backingInt(win32.CF_UNICODETEXT)) orelse return "";
        const memory: isize = @bitCast(@intFromPtr(data));
        const locked = win32.GlobalLock(memory) orelse return error.NoText;
        defer _ = win32.GlobalUnlock(memory);
        const text: [*:0]const u16 = @ptrCast(@alignCast(locked));
        return std.unicode.utf16LeToUtf8Alloc(trial.arena, std.mem.span(text));
    }

    /// Starts a program, which is ended with the trial.
    pub fn spawn(trial: *Trial, command: []const []const u8) !std.process.Child {
        return std.process.spawn(trial.io, .{
            .argv = command,
            .stdin = .ignore,
            .stdout = .ignore,
        });
    }

    /// Runs a program that ends by itself.
    pub fn runToEnd(trial: *Trial, command: []const []const u8) !void {
        var child = try trial.spawn(command);
        const process = child.id orelse return error.NoProcess;
        if (win32.WaitForSingleObject(process, longest_run_milliseconds) != win32.WAIT_OBJECT_0) {
            child.kill(trial.io);
            return error.ProgramDidNotEnd;
        }
        _ = try child.wait(trial.io);
    }

    fn lookForCard(trial: *Trial) void {
        trial.card = null;
        _ = win32.EnumWindows(noteCard, @bitCast(@intFromPtr(&trial.card)));
    }
};

/// Waits up to `longest_window_wait_milliseconds` for a window of this class, with this title if
/// one is given.
pub fn waitForWindow(class: [*:0]const u16, title: ?[*:0]const u16) ?win32.HWND {
    for (0..longest_window_wait_milliseconds / window_poll_milliseconds) |_| {
        if (win32.FindWindowW(class, title)) |window| return window;
        win32.Sleep(window_poll_milliseconds);
    }
    return null;
}

/// Presses the keys together, as a shortcut is pressed, then lets them go in reverse.
pub fn press(keys: []const win32.VIRTUAL_KEY) void {
    for (keys) |key| sendKey(.{ .key = key, .flags = .{} });
    win32.Sleep(key_hold_milliseconds);
    var index = keys.len;
    while (index > 0) {
        index -= 1;
        sendKey(.{ .key = keys[index], .flags = .{ .KEYUP = 1 } });
    }
}

/// Replaces all the text of the window's editor with `text`.
pub fn replaceText(window: win32.HWND, text: []const u8) !void {
    _ = win32.SetForegroundWindow(window);
    win32.Sleep(editor_settle_milliseconds);
    press(&.{ .CONTROL, .A });
    win32.Sleep(key_settle_milliseconds);
    press(&.{.DELETE});
    win32.Sleep(key_settle_milliseconds);

    var characters = (try std.unicode.Utf8View.init(text)).iterator();
    while (characters.nextCodepoint()) |character| {
        const unit = std.math.cast(u16, character) orelse return error.CharacterTooHighToType;
        sendKey(.{ .character = unit, .flags = .{ .UNICODE = 1 } });
        sendKey(.{ .character = unit, .flags = .{ .UNICODE = 1, .KEYUP = 1 } });
        win32.Sleep(typing_gap_milliseconds);
    }
    win32.Sleep(editor_settle_milliseconds);
}

pub fn sendKey(options: struct {
    key: ?win32.VIRTUAL_KEY = null,
    character: u16 = 0,
    flags: win32.KEYBD_EVENT_FLAGS,
}) void {
    // A typed character has no virtual key, and `VIRTUAL_KEY` has no value for none, so the input
    // starts as zeroes and only a pressed key sets one.
    var input: win32.INPUT = undefined;
    @memset(std.mem.asBytes(&input), 0);
    input.type = .KEYBOARD;
    if (options.key) |key| input.Anonymous.ki.wVk = key;
    input.Anonymous.ki.wScan = options.character;
    input.Anonymous.ki.dwFlags = options.flags;
    _ = win32.SendInput(1, @ptrCast(&input), @sizeOf(win32.INPUT));
}

/// Wine exports a function from `ntdll` that Windows doesn't have.
fn isUnderWine() bool {
    const ntdll = win32.GetModuleHandleW(wide("ntdll.dll")) orelse return false;
    return win32.GetProcAddress(ntdll, "wine_get_version") != null;
}

/// Puts this process in a job that ends its processes when the last handle to it closes, which is
/// when this one ends, however it does.
fn endChildrenWithThisProcess() !void {
    const job = win32.CreateJobObjectW(null, null) orelse return error.NoJob;
    var limits = std.mem.zeroes(win32.JOBOBJECT_EXTENDED_LIMIT_INFORMATION);
    limits.BasicLimitInformation.LimitFlags = win32.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    const is_set = win32.SetInformationJobObject(
        job,
        .JobObjectExtendedLimitInformation,
        &limits,
        @sizeOf(win32.JOBOBJECT_EXTENDED_LIMIT_INFORMATION),
    );
    if (is_set == 0) return error.NoJobLimit;
    if (win32.AssignProcessToJobObject(job, win32.GetCurrentProcess()) == 0) {
        return error.NotInJob;
    }
}

/// Writes the card's place to the `?win32.RECT` that `found` points to, if this window is one.
fn noteCard(window: win32.HWND, found: win32.LPARAM) callconv(.winapi) win32.BOOL {
    var name: [64:0]u16 = undefined;
    const length = win32.GetClassNameW(window, &name, name.len);
    if (length <= 0) return win32.TRUE;
    const is_overlay = std.mem.eql(u16, name[0..@intCast(length)], window_class);
    if (!is_overlay or win32.IsWindowVisible(window) == 0) return win32.TRUE;

    var area: win32.RECT = undefined;
    if (win32.GetWindowRect(window, &area) != 0) {
        const card: *?win32.RECT = @ptrFromInt(@as(usize, @bitCast(found)));
        card.* = area;
    }
    return win32.TRUE;
}
