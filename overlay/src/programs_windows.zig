//! Finding and copying from other programs on Windows.
const std = @import("std");
const window = @import("window_windows.zig");

const Allocator = std.mem.Allocator;
const Handle = ?*anyopaque;
const KeyInput = extern struct { key: u16, scan_code: u16, flags: u32, time: u32 = 0, extra: usize = 0 };

/// The padding covers the mouse form of the same structure, which is larger.
const Input = extern struct { kind: u32 = 1, keyboard: KeyInput, padding: [8]u8 = @splat(0) };

extern "kernel32" fn CloseHandle(Handle) callconv(.winapi) i32;
extern "kernel32" fn GetEnvironmentVariableW([*:0]const u16, [*]u16, u32) callconv(.winapi) u32;
extern "kernel32" fn OpenProcess(u32, i32, u32) callconv(.winapi) Handle;
extern "kernel32" fn QueryFullProcessImageNameW(Handle, u32, [*]u16, *u32) callconv(.winapi) i32;
extern "kernel32" fn Sleep(u32) callconv(.winapi) void;
extern "shell32" fn SHGetFolderPathW(Handle, i32, Handle, u32, *[260:0]u16) callconv(.winapi) i32;
extern "user32" fn FindWindowW(?[*:0]const u16, [*:0]const u16) callconv(.winapi) Handle;
extern "user32" fn GetAsyncKeyState(i32) callconv(.winapi) i16;
extern "user32" fn GetClipboardSequenceNumber() callconv(.winapi) u32;
extern "user32" fn GetForegroundWindow() callconv(.winapi) Handle;
extern "user32" fn GetWindowThreadProcessId(Handle, *u32) callconv(.winapi) u32;
extern "user32" fn MapVirtualKeyW(u32, u32) callconv(.winapi) u32;
extern "user32" fn SendInput(u32, [*]const Input, i32) callconv(.winapi) u32;

const control_key = 0x11;
const alt_key = 0x12;
const copy_wait_milliseconds = 500;

/// Presses Ctrl+C in the window with this title, but only if it's in front.
pub fn copyFrom(allocator: Allocator, title: []const u8) ![]u8 {
    _ = try frontWindow(allocator, title);
    const sequence_before = GetClipboardSequenceNumber();
    pressCopy();
    var waited: u32 = 0;
    while (GetClipboardSequenceNumber() == sequence_before) : (waited += 10) {
        if (waited >= copy_wait_milliseconds) return error.NothingCopied;
        Sleep(10);
    }
    return window.clipboardText(allocator);
}

pub fn frontWindow(allocator: Allocator, title: []const u8) !Handle {
    const front = GetForegroundWindow() orelse return error.NotInFront;
    if (front != try findWindow(allocator, title)) return error.NotInFront;
    return front;
}

/// The shortcut's own keys are usually still held, so Alt is lifted around the press and put
/// back. Without them the keys stay down long enough to be noticed.
fn pressCopy() void {
    if (isHeld(control_key)) {
        if (isHeld(alt_key)) {
            send(&.{ keyInput(alt_key, .up), keyInput('C', .down), keyInput('C', .up), keyInput(alt_key, .down) });
        } else {
            send(&.{ keyInput('C', .down), keyInput('C', .up) });
        }
    } else {
        send(&.{ keyInput(control_key, .down), keyInput('C', .down) });
        Sleep(50);
        send(&.{ keyInput('C', .up), keyInput(control_key, .up) });
    }
}

fn send(inputs: []const Input) void {
    _ = SendInput(@intCast(inputs.len), inputs.ptr, @sizeOf(Input));
}

fn isHeld(key: i32) bool {
    return GetAsyncKeyState(key) < 0;
}

fn keyInput(key: u16, direction: enum { down, up }) Input {
    const key_up_flag = 2;
    return .{ .keyboard = .{
        .key = key,
        .scan_code = @intCast(MapVirtualKeyW(key, 0)),
        .flags = if (direction == .up) key_up_flag else 0,
    } };
}

pub fn programFolder(allocator: Allocator, title: []const u8) ![]u8 {
    const owner = try findWindow(allocator, title) orelse return error.NotRunning;
    var process_id: u32 = 0;
    _ = GetWindowThreadProcessId(owner, &process_id);
    const limited_query = 0x1000;
    const process = OpenProcess(limited_query, 0, process_id) orelse return error.NotRunning;
    defer _ = CloseHandle(process);

    var buffer: [std.os.windows.PATH_MAX_WIDE]u16 = undefined;
    var length: u32 = buffer.len;
    if (QueryFullProcessImageNameW(process, 0, &buffer, &length) == 0) return error.NotRunning;
    const program = try std.unicode.utf16LeToUtf8Alloc(allocator, buffer[0..length]);
    defer allocator.free(program);
    return allocator.dupe(u8, std.fs.path.dirname(program) orelse return error.NotRunning);
}

pub fn documentsFolder(allocator: Allocator) ![]u8 {
    var buffer: [260:0]u16 = undefined;
    const documents = 5;
    if (SHGetFolderPathW(null, documents, null, 0, &buffer) != 0) return error.NoDocumentsFolder;
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.sliceTo(&buffer, 0));
}

pub fn statePath(allocator: Allocator, app_name: []const u8) ![]u8 {
    var buffer: [std.os.windows.PATH_MAX_WIDE]u16 = undefined;
    const length = GetEnvironmentVariableW(std.unicode.utf8ToUtf16LeStringLiteral("LOCALAPPDATA"), &buffer, buffer.len);
    if (length == 0 or length >= buffer.len) return error.NoAppDataFolder;
    const folder = try std.unicode.utf16LeToUtf8Alloc(allocator, buffer[0..length]);
    defer allocator.free(folder);
    return std.fs.path.join(allocator, &.{ folder, app_name, "state.json" });
}

fn findWindow(allocator: Allocator, title: []const u8) !Handle {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    return FindWindowW(null, wide_title);
}

test "the input structure is the size Windows expects" {
    try std.testing.expectEqual(40, @sizeOf(Input));
}
