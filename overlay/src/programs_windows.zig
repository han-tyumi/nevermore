//! Finding, opening, copying from and making way for other programs on Windows.

const std = @import("std");
const Allocator = std.mem.Allocator;
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const win32 = @import("win32").everything;

const window = @import("window_windows.zig");

const copy_wait_milliseconds = 500;
const copy_check_milliseconds = 10;

/// Long enough for the program in front to notice Ctrl+C.
const copy_press_milliseconds = 50;

/// Presses Ctrl+C in the window with this title, but only if it's in front.
pub fn copyFrom(allocator: Allocator, title: []const u8) ![]u8 {
    _ = try frontWindow(allocator, title);
    const sequence_before = win32.GetClipboardSequenceNumber();
    pressCopy();
    var waited: u32 = 0;
    while (win32.GetClipboardSequenceNumber() == sequence_before) {
        if (waited >= copy_wait_milliseconds) return error.NothingCopied;
        win32.Sleep(copy_check_milliseconds);
        waited += copy_check_milliseconds;
    }
    return window.clipboardText(allocator);
}

pub fn frontWindow(allocator: Allocator, title: []const u8) !win32.HWND {
    const front = win32.GetForegroundWindow() orelse return error.NotInFront;
    if (front != try findWindow(allocator, title)) return error.NotInFront;
    return front;
}

/// The shortcut's own keys are usually still held. Alt and Shift would change what's copied, so
/// they're lifted, and put back if Ctrl is held too. Without Ctrl, the keys stay down long enough
/// to be noticed, and whatever was lifted could be let go in that time, so it stays up.
fn pressCopy() void {
    const in_the_way = [_]win32.VIRTUAL_KEY{ win32.VK_MENU, win32.VK_SHIFT };
    const are_held = [_]bool{ isHeld(win32.VK_MENU), isHeld(win32.VK_SHIFT) };
    var buffer: [2 * in_the_way.len + 2]win32.INPUT = undefined;
    var inputs: std.ArrayList(win32.INPUT) = .initBuffer(&buffer);
    for (in_the_way, are_held) |key, is_held| {
        if (is_held) inputs.appendAssumeCapacity(keyInput(key, .up));
    }
    if (isHeld(win32.VK_CONTROL)) {
        inputs.appendSliceAssumeCapacity(&.{
            keyInput(win32.VK_C, .down),
            keyInput(win32.VK_C, .up),
        });
        for (in_the_way, are_held) |key, is_held| {
            if (is_held) inputs.appendAssumeCapacity(keyInput(key, .down));
        }
        send(inputs.items);
    } else {
        inputs.appendSliceAssumeCapacity(&.{
            keyInput(win32.VK_CONTROL, .down),
            keyInput(win32.VK_C, .down),
        });
        send(inputs.items);
        win32.Sleep(copy_press_milliseconds);
        send(&.{ keyInput(win32.VK_C, .up), keyInput(win32.VK_CONTROL, .up) });
    }
}

fn send(inputs: []const win32.INPUT) void {
    _ = win32.SendInput(@intCast(inputs.len), @constCast(inputs.ptr), @sizeOf(win32.INPUT));
}

fn isHeld(key: win32.VIRTUAL_KEY) bool {
    return win32.GetAsyncKeyState(@backingInt(key)) < 0;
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
    const owner = try findWindow(allocator, title) orelse return error.NotRunning;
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

fn findWindow(allocator: Allocator, title: []const u8) !?win32.HWND {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    return win32.FindWindowW(null, wide_title);
}

test "the documents folder is one that's there" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const documents = try documentsFolder(allocator);
    defer allocator.free(documents);
    var opened = try std.Io.Dir.openDirAbsolute(io, documents, .{});
    opened.close(io);
}
