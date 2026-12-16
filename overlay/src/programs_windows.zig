//! Finding and copying from other programs on Windows.
const std = @import("std");
const win32 = @import("win32").everything;
const window = @import("window_windows.zig");

const Allocator = std.mem.Allocator;
const copy_wait_milliseconds = 500;

/// Presses Ctrl+C in the window with this title, but only if it's in front.
pub fn copyFrom(allocator: Allocator, title: []const u8) ![]u8 {
    _ = try frontWindow(allocator, title);
    const sequence_before = win32.GetClipboardSequenceNumber();
    pressCopy();
    var waited: u32 = 0;
    while (win32.GetClipboardSequenceNumber() == sequence_before) : (waited += 10) {
        if (waited >= copy_wait_milliseconds) return error.NothingCopied;
        win32.Sleep(10);
    }
    return window.clipboardText(allocator);
}

pub fn frontWindow(allocator: Allocator, title: []const u8) !win32.HWND {
    const front = win32.GetForegroundWindow() orelse return error.NotInFront;
    if (front != try findWindow(allocator, title)) return error.NotInFront;
    return front;
}

/// The shortcut's own keys are usually still held, so Alt is lifted around the press and put
/// back. Without them the keys stay down long enough to be noticed.
fn pressCopy() void {
    if (isHeld(win32.VK_CONTROL)) {
        if (isHeld(win32.VK_MENU)) {
            send(&.{ keyInput(win32.VK_MENU, .up), keyInput(win32.VK_C, .down), keyInput(win32.VK_C, .up), keyInput(win32.VK_MENU, .down) });
        } else {
            send(&.{ keyInput(win32.VK_C, .down), keyInput(win32.VK_C, .up) });
        }
    } else {
        send(&.{ keyInput(win32.VK_CONTROL, .down), keyInput(win32.VK_C, .down) });
        win32.Sleep(50);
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

pub fn programFolder(allocator: Allocator, title: []const u8) ![]u8 {
    const owner = try findWindow(allocator, title) orelse return error.NotRunning;
    var process_id: u32 = 0;
    _ = win32.GetWindowThreadProcessId(owner, &process_id);
    const process = win32.OpenProcess(.{ .QUERY_LIMITED_INFORMATION = 1 }, 0, process_id) orelse return error.NotRunning;
    defer _ = win32.CloseHandle(process);

    var buffer: [std.os.windows.PATH_MAX_WIDE:0]u16 = undefined;
    var length: u32 = buffer.len;
    if (win32.QueryFullProcessImageNameW(process, win32.PROCESS_NAME_WIN32, &buffer, &length) == 0) return error.NotRunning;
    const program = try std.unicode.utf16LeToUtf8Alloc(allocator, buffer[0..length]);
    defer allocator.free(program);
    return allocator.dupe(u8, std.fs.path.dirname(program) orelse return error.NotRunning);
}

pub fn documentsFolder(allocator: Allocator) ![]u8 {
    var buffer: [win32.MAX_PATH]u16 = undefined;
    if (win32.SHGetFolderPathW(null, win32.CSIDL_PERSONAL, null, 0, &buffer).failed) return error.NoDocumentsFolder;
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.sliceTo(&buffer, 0));
}

pub fn statePath(allocator: Allocator, app_name: []const u8) ![]u8 {
    var buffer: [std.os.windows.PATH_MAX_WIDE:0]u16 = undefined;
    const length = win32.GetEnvironmentVariableW(std.unicode.utf8ToUtf16LeStringLiteral("LOCALAPPDATA"), &buffer, buffer.len);
    if (length == 0 or length >= buffer.len) return error.NoAppDataFolder;
    const folder = try std.unicode.utf16LeToUtf8Alloc(allocator, buffer[0..length]);
    defer allocator.free(folder);
    return std.fs.path.join(allocator, &.{ folder, app_name, "state.json" });
}

fn findWindow(allocator: Allocator, title: []const u8) !?win32.HWND {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    return win32.FindWindowW(null, wide_title);
}
