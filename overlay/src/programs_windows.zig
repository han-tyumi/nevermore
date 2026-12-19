//! Finding, opening, copying from, pasting into and making way for other programs on Windows.

const std = @import("std");
const Allocator = std.mem.Allocator;
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const win32 = @import("win32").everything;

const window = @import("window_windows.zig");

const copy_wait_milliseconds = 500;
const copy_check_milliseconds = 10;

/// Long enough for the program in front to notice the keys.
const press_milliseconds = 50;

/// The keyboard every program hears. A test has its own instead, so it never presses anything.
pub const Keyboard = struct {
    fn isHeld(_: Keyboard, key: win32.VIRTUAL_KEY) bool {
        return win32.GetAsyncKeyState(@backingInt(key)) < 0;
    }

    fn send(_: Keyboard, inputs: []const win32.INPUT) void {
        _ = win32.SendInput(@intCast(inputs.len), @constCast(inputs.ptr), @sizeOf(win32.INPUT));
    }
};

/// Any window can have the same title, such as a folder's, so its class can be asked for too.
const Target = struct { title: []const u8, class: ?[]const u8 = null };

/// Presses Ctrl+C in the window with this title, but only if it's in front.
pub fn copyFrom(allocator: Allocator, title: []const u8) ![]u8 {
    _ = try frontWindow(allocator, .{ .title = title });
    const sequence_before = win32.GetClipboardSequenceNumber();
    pressWithControl(Keyboard{}, win32.VK_C);
    var waited: u32 = 0;
    while (win32.GetClipboardSequenceNumber() == sequence_before) {
        if (waited >= copy_wait_milliseconds) return error.NothingCopied;
        win32.Sleep(copy_check_milliseconds);
        waited += copy_check_milliseconds;
    }
    return window.clipboardText(allocator);
}

/// Presses Ctrl+V once in this window, but only if it's in front.
pub fn pasteInto(allocator: Allocator, keyboard: anytype, target: Target) !void {
    _ = try frontWindow(allocator, target);
    pressWithControl(keyboard, win32.VK_V);
}

pub fn frontWindow(allocator: Allocator, target: Target) !win32.HWND {
    const front = win32.GetForegroundWindow() orelse return error.NotInFront;
    if (front != try findWindow(allocator, target)) return error.NotInFront;
    return front;
}

/// Presses Ctrl and this key once. The shortcut's own keys are usually still held. Alt and Shift
/// would turn it into something else, so they're lifted, and put back if Ctrl is held too. Without
/// Ctrl, the keys stay down long enough to be noticed, and whatever was lifted could be let go in
/// that time, so it stays up.
fn pressWithControl(keyboard: anytype, pressed: win32.VIRTUAL_KEY) void {
    const in_the_way = [_]win32.VIRTUAL_KEY{ win32.VK_MENU, win32.VK_SHIFT };
    const are_held = [_]bool{
        keyboard.isHeld(win32.VK_MENU),
        keyboard.isHeld(win32.VK_SHIFT),
    };
    var buffer: [2 * in_the_way.len + 2]win32.INPUT = undefined;
    var inputs: std.ArrayList(win32.INPUT) = .initBuffer(&buffer);
    for (in_the_way, are_held) |key, is_held| {
        if (is_held) inputs.appendAssumeCapacity(keyInput(key, .up));
    }
    if (keyboard.isHeld(win32.VK_CONTROL)) {
        inputs.appendSliceAssumeCapacity(&.{
            keyInput(pressed, .down),
            keyInput(pressed, .up),
        });
        for (in_the_way, are_held) |key, is_held| {
            if (is_held) inputs.appendAssumeCapacity(keyInput(key, .down));
        }
        keyboard.send(inputs.items);
    } else {
        inputs.appendSliceAssumeCapacity(&.{
            keyInput(win32.VK_CONTROL, .down),
            keyInput(pressed, .down),
        });
        keyboard.send(inputs.items);
        win32.Sleep(press_milliseconds);
        keyboard.send(&.{ keyInput(pressed, .up), keyInput(win32.VK_CONTROL, .up) });
    }
}

fn keyInput(key: win32.VIRTUAL_KEY, direction: enum { down, up }) win32.INPUT {
    return .{ .type = .KEYBOARD, .Anonymous = .{ .ki = .{
        .wVk = key,
        .wScan = @intCast(win32.MapVirtualKeyW(@backingInt(key), win32.MAPVK_VK_TO_VSC)),
        .dwFlags = .{ .KEYUP = @intFromBool(direction == .up) },
        .time = 0,
        .dwExtraInfo = 0,
    } } };
}

pub fn folder(allocator: Allocator, title: []const u8) ![]u8 {
    const owner = try findWindow(allocator, .{ .title = title }) orelse return error.NotRunning;
    var process_id: u32 = 0;
    _ = win32.GetWindowThreadProcessId(owner, &process_id);
    const process = win32.OpenProcess(
        .{ .QUERY_LIMITED_INFORMATION = 1 },
        win32.FALSE,
        process_id,
    ) orelse return error.NotRunning;
    defer _ = win32.CloseHandle(process);

    var buffer: [std.os.windows.PATH_MAX_WIDE:0]u16 = undefined;
    var length: u32 = buffer.len;
    if (win32.QueryFullProcessImageNameW(
        process,
        win32.PROCESS_NAME_WIN32,
        &buffer,
        &length,
    ) == 0) return error.NotRunning;
    const program = try std.unicode.utf16LeToUtf8Alloc(allocator, buffer[0..length]);
    defer allocator.free(program);
    return allocator.dupe(u8, std.Io.Dir.path.dirname(program) orelse return error.NotRunning);
}

/// Opens a file in the program this person uses for it, or in Notepad if there's none.
pub fn openFile(allocator: Allocator, path: []const u8) !void {
    const file = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(file);
    std.mem.replaceScalar(u16, file, '/', '\\');
    if (start(file, null)) return;

    const quote = wide("\"");
    const quoted_file = try std.mem.concatWithSentinel(allocator, u16, &.{ quote, file, quote }, 0);
    defer allocator.free(quoted_file);
    if (!start(wide("notepad.exe"), quoted_file)) return error.NotOpened;
}

fn start(file: [*:0]const u16, arguments: ?[*:0]const u16) bool {
    const largest_problem = 32;
    const verb = wide("open");
    const result = win32.ShellExecuteW(null, verb, file, arguments, null, win32.SW_SHOWNORMAL);
    return @intFromPtr(result) > largest_problem;
}

pub fn documentsFolder(allocator: Allocator) ![]u8 {
    var path: ?[*:0]u16 = null;
    defer win32.CoTaskMemFree(path);
    if (win32.SHGetKnownFolderPath(
        &win32.FOLDERID_Documents,
        win32.KF_FLAG_DEFAULT,
        null,
        &path,
    ).failed) return error.NoDocumentsFolder;
    return std.unicode.utf16LeToUtf8Alloc(
        allocator,
        std.mem.span(path orelse return error.NoDocumentsFolder),
    );
}

pub fn appDataFolder(allocator: Allocator) ![]u8 {
    var buffer: [std.os.windows.PATH_MAX_WIDE:0]u16 = undefined;
    const length = win32.GetEnvironmentVariableW(wide("LOCALAPPDATA"), &buffer, buffer.len);
    if (length == 0 or length >= buffer.len) return error.NoAppDataFolder;
    return std.unicode.utf16LeToUtf8Alloc(allocator, buffer[0..length]);
}

/// Lets other programs go first whenever they and this thread both have something to do.
pub fn yieldToOthers() void {
    _ = win32.SetThreadPriority(win32.GetCurrentThread(), win32.THREAD_PRIORITY_BELOW_NORMAL);
}

pub fn localTime(buffer: *[32]u8) []const u8 {
    var time: win32.SYSTEMTIME = undefined;
    win32.GetLocalTime(&time);
    return std.mem.print(
        buffer,
        "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}",
        .{
            time.wYear,
            time.wMonth,
            time.wDay,
            time.wHour,
            time.wMinute,
            time.wSecond,
            time.wMilliseconds,
        },
    ) catch unreachable;
}

fn findWindow(allocator: Allocator, target: Target) !?win32.HWND {
    const title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, target.title);
    defer allocator.free(title);
    const class = if (target.class) |name|
        try std.unicode.utf8ToUtf16LeAllocZ(allocator, name)
    else
        null;
    defer if (class) |name| allocator.free(name);
    return win32.FindWindowW(if (class) |name| name.ptr else null, title);
}

/// Follows which keys are down and counts the pastes, instead of pressing anything.
const TestKeyboard = struct {
    letter: bool = false,
    control: bool = false,
    alt: bool = false,
    shift: bool = false,
    pastes: u32 = 0,
    inputs: u32 = 0,
    sends_others: bool = false,

    fn isHeld(keyboard: *TestKeyboard, key: win32.VIRTUAL_KEY) bool {
        return switch (key) {
            win32.VK_CONTROL => keyboard.control,
            win32.VK_MENU => keyboard.alt,
            win32.VK_SHIFT => keyboard.shift,
            else => false,
        };
    }

    fn send(keyboard: *TestKeyboard, inputs: []const win32.INPUT) void {
        for (inputs) |input| {
            keyboard.inputs += 1;
            const is_down = input.Anonymous.ki.dwFlags.KEYUP == 0;
            switch (input.Anonymous.ki.wVk) {
                win32.VK_CONTROL => keyboard.control = is_down,
                win32.VK_MENU => keyboard.alt = is_down,
                win32.VK_SHIFT => keyboard.shift = is_down,
                win32.VK_V => {
                    keyboard.letter = is_down;
                    if (!is_down) continue;
                    const is_paste = keyboard.control and !keyboard.alt and !keyboard.shift;
                    if (is_paste) keyboard.pastes += 1 else keyboard.sends_others = true;
                },
                else => keyboard.sends_others = true,
            }
        }
    }
};

test "one press pastes once and sends nothing else, whichever of the shortcut's keys are held" {
    for (0..8) |held| {
        const control = held & 1 != 0;
        const alt = held & 2 != 0;
        const shift = held & 4 != 0;
        var keyboard: TestKeyboard = .{ .control = control, .alt = alt, .shift = shift };
        pressWithControl(&keyboard, win32.VK_V);
        try std.testing.expectEqual(1, keyboard.pastes);
        try std.testing.expect(!keyboard.sends_others);
        try std.testing.expect(!keyboard.letter);
        try std.testing.expectEqual(control, keyboard.control);
        try std.testing.expectEqual(control and alt, keyboard.alt);
        try std.testing.expectEqual(control and shift, keyboard.shift);
    }
}

test "nothing is pressed while the window to paste into isn't in front, or isn't there" {
    const allocator = std.testing.allocator;
    const title = "A window that stays behind";
    for ([_]bool{ false, true }) |is_there| {
        if (is_there) try window.open(allocator, title);
        defer window.close();
        const target: Target = .{ .title = title };
        try std.testing.expectEqual(is_there, try findWindow(allocator, target) != null);
        var keyboard: TestKeyboard = .{};
        const result = pasteInto(allocator, &keyboard, target);
        try std.testing.expectError(error.NotInFront, result);
        try std.testing.expectEqual(0, keyboard.inputs);
    }
}

test "a window in front is pasted into once, but not one of another class with the same title" {
    const allocator = std.testing.allocator;
    const front = win32.GetForegroundWindow() orelse return error.SkipZigTest;
    var title_buffer: [512:0]u16 = undefined;
    var class_buffer: [256:0]u16 = undefined;
    _ = win32.GetWindowTextW(front, &title_buffer, title_buffer.len);
    _ = win32.GetClassNameW(front, &class_buffer, class_buffer.len);
    const title = try std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.sliceTo(&title_buffer, 0));
    defer allocator.free(title);
    const class = try std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.sliceTo(&class_buffer, 0));
    defer allocator.free(class);

    var keyboard: TestKeyboard = .{};
    const other: Target = .{ .title = title, .class = "Another class" };
    try std.testing.expectError(error.NotInFront, pasteInto(allocator, &keyboard, other));
    try std.testing.expectEqual(0, keyboard.inputs);

    // Another window can come to the front at any time, or have the same title and class.
    const itself: Target = .{ .title = title, .class = class };
    pasteInto(allocator, &keyboard, itself) catch |problem| switch (problem) {
        error.NotInFront => return error.SkipZigTest,
        else => |unexpected| return unexpected,
    };
    try std.testing.expectEqual(1, keyboard.pastes);
}

test "the documents folder is one that's there" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const documents = try documentsFolder(allocator);
    defer allocator.free(documents);
    var opened = try std.Io.Dir.openDirAbsolute(io, documents, .{});
    opened.close(io);
}
