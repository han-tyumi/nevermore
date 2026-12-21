//! The card and the outlines on Windows: on top, see-through to clicks, and never focused. The
//! card's background can be see-through too, while its text and border stay solid.

const std = @import("std");
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const win32 = @import("win32").everything;

const History = @import("history.zig").History;
const held_shortcuts = @import("holds.zig");
const keys = @import("keys_windows.zig");
const menu = @import("menu_windows.zig");
const abi = @import("roc_platform_abi.zig");
const saves = @import("saves_windows.zig");

pub const Rect = win32.RECT;

/// How an outline is drawn, so that it's told from others by more than its colour.
pub const Style = abi.CornerMarksOrDashedOrFilledCornerOrPlain;

/// What a line of a row has before its text: a small outline, or a filled dot.
pub const Mark = union(enum) { dot, frame: Style, top_edge: Style };

const class_name = wide("RocOverlay");
const hide_timer = 1;
const hold_timer = 2;
const hold_check_milliseconds = 15;

/// A key let go this soon after the card shows was held until it came, not to keep it up.
const longest_tap_milliseconds = 500;

const longest_close_milliseconds = 10000;
const width = 340;
const margin = 24;
const padding = 16;
const line_gap = 5;
const row_gap = 10;

/// How far inside its area an outline is drawn, and how thick. Squares of the bag touch, so without
/// room between them, two outlines side by side look like one, and four corner marks like a cross.
/// Together they stay left of the number on a stack.
const outline_inset = 1;
const outline_thickness = 2;

/// About how long each dash of an outline is, and each gap. A square of the bag is 80 pixels wide
/// on a screen 1600 pixels tall, so at 200% scaling each side has three dashes and two gaps.
const dash_length = 8;

/// Three dashes and the two gaps between them, however short a side is.
const fewest_dashes_and_gaps = 5;

/// How far corner marks go along each side. On a square of the bag, that leaves half of the side
/// open, where a dashed one has a dash.
const corner_mark_length = 9;

/// How far a filled corner goes along both of its sides at most. It's at the top right, because the
/// game writes how many are in a stack at the top left, and the level of a gem at the bottom right.
const filled_corner_length = 28;

/// The part of its shortest side that a filled corner can take up. On one square of the bag, that
/// leaves room for a stack's number of three digits.
const filled_corner_part = .{ .of = 40, .taken = 21 };

/// How much of a filled corner is a dark edge, which tells it from a picture of the same colour.
const parts_to_an_edge = 7;
const corner_edge_color = 0x000000;

/// The mark before a line of a row.
const mark_size = 14;
const mark_dot_size = 10;
const mark_thickness = 2;
const mark_gap = 5;

/// The top edge of an outline is drawn wider and thicker than a small outline, so that it isn't
/// taken for one, and its dashes aren't taken for corners.
const edge_width = 28;
const edge_height = 10;
const edge_thickness = 3;
const edge_dash_length = 5;
const edge_corner_mark_length = 8;

/// The card is drawn with corners and a border like the ones Windows gives small windows.
const corner_radius = 8;
const border_thickness = 1;

/// The sign that a press was noticed is a row of dots.
const sign_dots = 3;
const sign_dot_size = 4;
const sign_dot_gap = 6;
const sign_padding = 10;
const sign_background = 0x101010;
const sign_color = 0xa0a0a0;

/// How Windows writes fully solid in a see-through window, from 0 for nothing to see.
const solid = 255;

const font_face = wide("Segoe UI");

/// Another program may be holding the clipboard for a moment.
const clipboard_attempts = 10;
const clipboard_retry_milliseconds = 10;

/// Only the lines of a row have a mark.
const LineStyle = struct {
    color: u32,
    size: u32,
    is_bold: bool,
    mark: ?Mark = null,
    starts_row: bool = false,
};

/// The area is where the line was put the last time the card was laid out.
const Line = struct { text: [:0]const u16, style: LineStyle, area: Rect = undefined };
const Outline = struct { area: Rect, color: u32, style: Style };
const CardStyle = struct { background: u32, border: u32, seconds: u32 };
pub const Shortcut = held_shortcuts.Shortcut;
const Choice = union(enum) {
    shortcut: struct { keys: Shortcut, is_double: bool },
    menu_entry: u32,
    file_saved,
    watch_over,
};

/// A shortcut's id has its modifiers in the byte above its key.
const key_bits = 8;

/// Posted when the watch for a second press is over, because there was one or it's too late.
const watch_ended = win32.WM_APP + 2;

/// Posted by another program to take the card off the screen.
const hide_asked = win32.WM_APP + 3;

var handle: ?win32.HWND = null;
var outline_handle: ?win32.HWND = null;
var card_memory: std.heap.ArenaAllocator = undefined;
var lines: std.ArrayList(Line) = .empty;
var outlines: std.ArrayList(Outline) = .empty;
var card_background: u32 = 0;
var card_border: u32 = 0;

var card_milliseconds: u32 = 0;
var card_shown_at: u64 = 0;

/// How solid the background of the card and the sign is, from 0 to 255.
var background_opacity: u8 = solid;

/// Whether the card is drawn the way Windows draws other windows, solid, because it couldn't be
/// drawn see-through. A window drawn that way can't go back.
var draws_solid = false;

/// Whether the card's window has the sign in it instead.
var shows_sign = false;

var hold_buffer: [8]held_shortcuts.Hold = undefined;
var holds: std.ArrayList(held_shortcuts.Hold) = .initBuffer(&hold_buffer);

/// What's seen of the keys that can be pressed twice, and the thread that watches them. While that
/// runs, only it changes the presses.
var watch: held_shortcuts.Watch = .{};
var watch_clock: keys.Clock = undefined;
var watcher: ?std.Thread = null;
var stops_watching: std.atomic.Value(bool) = .init(false);
var is_watch_over: std.atomic.Value(bool) = .init(false);

/// Whether a press is being handled, or others that came meanwhile are still waiting. The watch
/// goes on as long, as any of them can be the first of a double one.
var is_handling: std.atomic.Value(bool) = .init(false);

/// The last shortcut, unless something from the menu came after it, and the one that keeps the card
/// up while it's held.
var last_shortcut: ?Shortcut = null;
var card_holder: ?Shortcut = null;

/// What was seen of the shortcuts' keys lately, and the shortcut that was returned last, until it
/// has been handled.
var history: History = .{};
var being_handled: ?Shortcut = null;

var watched: ?saves.Watch = null;

/// Replaces the one this program has open. Without a title, it isn't counted as open by others.
pub fn open(allocator: std.mem.Allocator, title: []const u8) !void {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    const is_open = title.len > 0 and win32.FindWindowW(class_name, wide_title) != null;
    if (is_open) return error.AlreadyOpen;

    close();
    card_memory = .init(allocator);
    draws_solid = false;

    // Before Windows 11 24H2, opening it outside a terminal gives it a console of its own.
    var console_users: [2]u32 = undefined;
    const console_user_count = win32.GetConsoleProcessList(&console_users, console_users.len);
    if (console_user_count == 1) _ = win32.FreeConsole();

    _ = win32.SetProcessDpiAwarenessContext(win32.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

    const instance = win32.GetModuleHandleW(null);
    var class = std.mem.zeroes(win32.WNDCLASSEXW);
    class.cbSize = @sizeOf(win32.WNDCLASSEXW);
    class.lpfnWndProc = &handleMessage;
    class.hInstance = instance;
    class.lpszClassName = class_name;
    if (win32.RegisterClassExW(&class) == 0) return error.ClassNotRegistered;
    errdefer _ = win32.UnregisterClassW(class_name, instance);

    const windows = [_]*?win32.HWND{ &handle, &outline_handle };
    errdefer for (windows) |created| {
        if (created.*) |window| _ = win32.DestroyWindow(window);
        created.* = null;
    };
    for (windows) |created| {
        const see_through_to_clicks: win32.WINDOW_EX_STYLE = .{
            .LAYERED = 1,
            .TRANSPARENT = 1,
            .TOPMOST = 1,
            .TOOLWINDOW = 1,
            .NOACTIVATE = 1,
        };
        created.* = win32.CreateWindowExW(
            see_through_to_clicks,
            class_name,
            wide_title,
            win32.WS_POPUP,
            0,
            0,
            width,
            width,
            null,
            null,
            instance,
            null,
        ) orelse return error.WindowNotCreated;
    }

    // The card brings its own see-through picture each time it's shown.
    _ = win32.SetLayeredWindowAttributes(outline_handle, .black, solid, win32.LWA_ALPHA);
}

pub fn close() void {
    if (handle == null) return;
    if (watched) |file_watch| file_watch.stop();
    watched = null;
    stopWatching();
    watch = .{};
    menu.close();
    _ = win32.DestroyWindow(handle);
    _ = win32.DestroyWindow(outline_handle);
    _ = win32.UnregisterClassW(class_name, win32.GetModuleHandleW(null));
    handle = null;
    outline_handle = null;
    card_memory.deinit();
}

/// Asks the overlay with this title in another program to close, and waits until it's gone.
pub fn closeOther(allocator: std.mem.Allocator, title: []const u8) !void {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    const other = win32.FindWindowW(class_name, wide_title) orelse return error.NotRunning;
    var process_id: u32 = 0;
    _ = win32.GetWindowThreadProcessId(other, &process_id);
    const process = win32.OpenProcess(
        .{ .SYNCHRONIZE = 1 },
        win32.FALSE,
        process_id,
    ) orelse return error.StillRunning;
    defer _ = win32.CloseHandle(process);
    if (win32.PostMessageW(other, win32.WM_CLOSE, 0, 0) == 0) return error.StillRunning;
    const waited = win32.WaitForSingleObject(process, longest_close_milliseconds);
    if (waited != win32.WAIT_OBJECT_0) return error.StillRunning;
}

/// Asks the overlay with this title in another program to take its card off the screen.
pub fn hideOther(allocator: std.mem.Allocator, title: []const u8) !void {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    const other = win32.FindWindowW(class_name, wide_title) orelse return error.NotRunning;
    if (win32.PostMessageW(other, hide_asked, 0, 0) == 0) return error.NotRunning;
}

pub fn requestClose() void {
    win32.PostQuitMessage(0);
}

pub fn registerShortcut(shortcut: Shortcut) bool {
    var held: win32.HOT_KEY_MODIFIERS = @bitCast(shortcut.modifiers);
    held.NOREPEAT = 1;
    return win32.RegisterHotKey(handle, shortcutId(shortcut), held, shortcut.key) != 0;
}

pub fn unregisterShortcut(shortcut: Shortcut) void {
    _ = win32.UnregisterHotKey(handle, shortcutId(shortcut));
}

/// Windows gives a shortcut's id back when it's pressed.
fn shortcutId(shortcut: Shortcut) i32 {
    return @intCast(shortcut.modifiers << key_bits | shortcut.key);
}

/// Makes `nextChoice` tell when this file is saved with something new in it, instead of any other.
/// Without its folder, nothing is watched.
pub fn watchFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8) void {
    if (watched) |file_watch| file_watch.stop();
    watched = saves.Watch.start(allocator, io, path) catch null;
}

pub fn showIcon(allocator: std.mem.Allocator, tooltip: []const u8) !void {
    try menu.showIcon(allocator, handle, tooltip);
}

/// From 0 for a background that can't be seen to 100 for a solid one.
pub fn setBackgroundOpacity(percent: u8) void {
    background_opacity = @intCast(@as(u32, @min(percent, 100)) * solid / 100);
}

pub fn isCardUp() bool {
    return win32.IsWindowVisible(handle) != 0 and !shows_sign;
}

/// Waits for a new press of a shortcut or a menu entry, keeping the card drawn and hiding it once
/// its time is up or its shortcut is let go. Only the given shortcuts can be pressed twice. Null
/// means the window closed.
pub fn nextChoice(can_double: []const Shortcut) ?Choice {
    menu.leaveFront();
    if (being_handled) |shortcut| {
        history.add(.{ .at = win32.GetTickCount64(), .key = shortcut.key, .what = .handled });
        being_handled = null;
    }
    if (watch.taken()) |press| {
        const shortcut = press.shortcut;
        if (isPressedTwice()) return secondPress(shortcut, can_double);
    }
    if (shows_sign) hide();
    var message: win32.MSG = undefined;
    while (true) {
        switch (nextMessage(&message)) {
            .closed => return null,
            .file_saved => {
                last_shortcut = null;
                return .file_saved;
            },
            .message => {},
        }
        if (message.message == win32.WM_HOTKEY) {
            const shortcut = shortcutOf(message.wParam);
            const pressed_at = timeOf(message);
            const kind = held_shortcuts.kindOf(
                &holds,
                shortcut,
                .{ .pressed_at = pressed_at, .before = watch.taken() },
            );
            history.add(.{
                .at = win32.GetTickCount64(),
                .key = shortcut.key,
                .what = .{ .pressed = .{ .at = pressed_at, .taken_as = kind } },
            });
            switch (kind) {
                .repeated => continue,
                .second => return secondPress(shortcut, can_double),
                .new => {},
            }
            _ = win32.SetTimer(handle, hold_timer, hold_check_milliseconds, null);
            last_shortcut = shortcut;
            being_handled = shortcut;
            const taken: Taken = .{ .shortcut = shortcut, .pressed_at = pressed_at };
            watchKeys(can_double, .{ .taken = taken });
            return .{ .shortcut = .{ .keys = shortcut, .is_double = false } };
        }
        if (message.message == watch_ended) return .watch_over;
        if (message.message == menu.entry_picked) {
            last_shortcut = null;
            return .{ .menu_entry = @intCast(message.wParam) };
        }
        _ = win32.DispatchMessageW(&message);
    }
}

/// Like `GetMessageW`, but it also wakes up when the watched file is saved.
fn nextMessage(message: *win32.MSG) enum { message, file_saved, closed } {
    while (win32.PeekMessageW(message, null, 0, 0, win32.PM_REMOVE) == 0) {
        is_handling.store(false, .release);
        if (watched) |*file_watch| {
            if (file_watch.waitForMessageOrSave()) return .file_saved;
        } else _ = win32.WaitMessage();
    }
    return if (message.message == win32.WM_QUIT) .closed else .message;
}

fn shortcutOf(id: usize) Shortcut {
    return .{ .modifiers = @intCast(id >> key_bits), .key = @intCast(id % (1 << key_bits)) };
}

/// Whether the last press is or can still become a double one, which the watch goes on for.
pub fn canBeDouble() bool {
    if (watch.taken() == null) return false;
    return isPressedTwice() or !is_watch_over.load(.acquire);
}

/// Whether the last shortcut has been pressed again since, which makes it a double press.
pub fn isPressedTwice() bool {
    const press = watch.taken() orelse return false;
    return press.has_second.load(.acquire);
}

fn secondPress(shortcut: Shortcut, can_double: []const Shortcut) Choice {
    watchKeys(can_double, .{ .taken = null });
    _ = win32.SetTimer(handle, hold_timer, hold_check_milliseconds, null);
    last_shortcut = shortcut;
    being_handled = shortcut;
    return .{ .shortcut = .{ .keys = shortcut, .is_double = true } };
}

const Taken = struct { shortcut: Shortcut, pressed_at: u64 };

/// Watches the keys that can be pressed twice while a press is handled, and for the second press of
/// the one that was taken. If the last watch is still going, this goes on with what it saw, such as
/// a press that was waiting to be taken. Without a thread for it, no press can become a double one.
fn watchKeys(can_double: []const Shortcut, options: struct { taken: ?Taken }) void {
    const goes_on = watcher != null and !is_watch_over.load(.acquire);
    stopWatching();
    if (options.taken == null) watch.drop(&holds);
    if (!goes_on or !watch.isOf(can_double)) {
        watch = .of(can_double);
        watch_clock = .start();
    }
    if (options.taken) |taken| watch.take(taken.shortcut, .{ .pressed_at = taken.pressed_at });
    if (can_double.len > 0) startWatching();
}

fn startWatching() void {
    stops_watching.store(false, .release);
    is_watch_over.store(false, .release);
    is_handling.store(true, .release);
    watcher = std.Thread.spawn(.{}, checkKeys, .{}) catch null;
    if (watcher == null) watch = .{};
}

fn stopWatching() void {
    const thread = watcher orelse return;
    stops_watching.store(true, .release);
    thread.join();
    watcher = null;
    for (watch.keys()) |*key| {
        const press = if (key.press) |*seen| seen else continue;
        history.addWatch(press);
        press.sighting_count = 0;
    }
}

/// Writes what was seen of the shortcuts' keys lately, and what each press was taken for.
pub fn writeHistory(writer: *std.Io.Writer) !void {
    if (is_watch_over.load(.acquire)) stopWatching();
    try history.write(writer, win32.GetTickCount64());
}

fn checkKeys() void {
    defer _ = win32.PostMessageW(handle, watch_ended, 0, 0);
    defer is_watch_over.store(true, .release);

    // Reading keeps every core busy for a moment, and a hold mustn't look like two presses.
    _ = win32.SetThreadPriority(win32.GetCurrentThread(), win32.THREAD_PRIORITY_HIGHEST);
    const ticker: keys.Ticker = keys.Ticker.start() catch return;
    defer ticker.stop();
    while (!stops_watching.load(.acquire)) {
        for (watch.keys(), 0..) |*key, index| {
            const asked_at = watch_clock.now();
            const is_down = keys.isDown(key.shortcut.key);
            watch.check(index, .{
                .is_down = is_down,
                .asked_at = asked_at,
                .answered_at = watch_clock.now(),
            });
        }
        if (!is_handling.load(.acquire) and watch.isDone(watch_clock.now())) return;
        ticker.wait();
    }
}

/// A message only has the last 32 bits of the time.
fn timeOf(message: win32.MSG) u64 {
    const now = win32.GetTickCount64();
    return now -| (@as(u32, @truncate(now)) -% message.time);
}

/// Keeps the card drawn until its time is up.
pub fn waitUntilHidden() void {
    var message: win32.MSG = undefined;
    while (win32.IsWindowVisible(handle) != 0) {
        if (win32.GetMessageW(&message, null, 0, 0) <= 0) return;
        _ = win32.DispatchMessageW(&message);
    }
}

pub fn clipboardText(allocator: std.mem.Allocator) ![]u8 {
    try openClipboard();
    defer _ = win32.CloseClipboard();

    const text_format = @backingInt(win32.CF_UNICODETEXT);
    const data = win32.GetClipboardData(text_format) orelse return error.NoText;
    return textIn(allocator, @bitCast(@intFromPtr(data)));
}

/// Puts text on the clipboard in place of whatever was there.
pub fn setClipboardText(text: []const u8) !void {
    const memory = try clipboardMemory(text);

    // Once the clipboard has the memory, it's the clipboard's to free.
    errdefer _ = win32.GlobalFree(memory);
    try openClipboard();
    defer _ = win32.CloseClipboard();
    if (win32.EmptyClipboard() == 0) return error.ClipboardBusy;
    const memory_handle: win32.HANDLE = @ptrFromInt(@as(usize, @bitCast(memory)));
    const text_format = @backingInt(win32.CF_UNICODETEXT);
    _ = win32.SetClipboardData(text_format, memory_handle) orelse return error.NotCopied;
}

fn openClipboard() !void {
    var attempts: u32 = 0;
    while (win32.OpenClipboard(handle) == 0) : (attempts += 1) {
        if (attempts == clipboard_attempts) return error.ClipboardBusy;
        win32.Sleep(clipboard_retry_milliseconds);
    }
}

/// Text the way the clipboard keeps it: UTF-16 ending in a zero, in memory that can be handed over.
fn clipboardMemory(text: []const u8) !isize {
    const length = try std.unicode.calcUtf16LeLen(text);
    const memory = win32.GlobalAlloc(win32.GMEM_MOVEABLE, (length + 1) * @sizeOf(u16));
    if (memory == 0) return error.OutOfMemory;
    errdefer _ = win32.GlobalFree(memory);
    const locked = win32.GlobalLock(memory) orelse return error.OutOfMemory;
    const wide_text: [*]u16 = @ptrCast(@alignCast(locked));
    defer _ = win32.GlobalUnlock(memory);
    _ = try std.unicode.utf8ToUtf16Le(wide_text[0..length], text);
    wide_text[length] = 0;
    return memory;
}

fn textIn(allocator: std.mem.Allocator, memory: isize) ![]u8 {
    const locked = win32.GlobalLock(memory) orelse return error.NoText;
    const text: [*:0]const u16 = @ptrCast(@alignCast(locked));
    defer _ = win32.GlobalUnlock(memory);
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(text));
}

pub fn clear() void {
    lines = .empty;
    outlines = .empty;
    _ = card_memory.reset(.retain_capacity);
}

/// Adds the lines of a card as the app hands it over, then the lines of each row of its key with
/// their marks. The first line of a row starts it. Without the memory for all of them, the card has
/// the lines that fit.
pub fn addCardLines(card: abi.HostShow_cardArgs) void {
    for (card.lines.items()) |*line| {
        addLine(
            line.text.asSlice(),
            .{ .color = line.color, .size = line.size, .is_bold = line.bold },
        ) catch return;
    }
    for (card.rows.items()) |*row| {
        for (row.items(), 0..) |*line, index| {
            addLine(line.text.asSlice(), .{
                .color = line.color,
                .size = line.size,
                .is_bold = line.bold,
                .mark = switch (line.mark.tag) {
                    .Dot => .dot,
                    .Frame => .{ .frame = line.mark.payload_frame() },
                    .TopEdge => .{ .top_edge = line.mark.payload_top_edge() },
                },
                .starts_row = index == 0,
            }) catch return;
        }
    }
}

pub fn addLine(text: []const u8, style: LineStyle) !void {
    const memory = card_memory.allocator();
    const wide_text = try std.unicode.utf8ToUtf16LeAllocZ(memory, text);
    try lines.append(memory, .{ .text = wide_text, .style = style });
}

pub fn addOutline(outline: Outline) !void {
    try outlines.append(card_memory.allocator(), outline);
}

/// Shows that a press was noticed, where the card will be. Reading keeps this thread from drawing
/// anything else, so this waits until the sign is on the screen.
pub fn showSign() void {
    shows_sign = true;
    const work_area = moveToMonitorInFront();
    const top = work_area.top + scaled(margin);
    const right = work_area.right - scaled(margin);
    const dots_width = sign_dots * (sign_dot_size + sign_dot_gap) - sign_dot_gap;
    present(.{
        .left = right - scaled(dots_width + 2 * sign_padding),
        .top = top,
        .right = right,
        .bottom = top + scaled(sign_dot_size + 2 * sign_padding),
    });
    _ = win32.DwmFlush();
}

pub fn show(style: CardStyle) void {
    shows_sign = false;
    card_background = style.background;
    card_border = style.border;

    const work_area = moveToMonitorInFront();
    const canvas = win32.GetDC(handle);
    const height = layOut(canvas, .measure);
    _ = win32.ReleaseDC(handle, canvas);

    const top = work_area.top + scaled(margin);
    const corner: Rect = .{
        .left = work_area.right - scaled(width + margin),
        .top = top,
        .right = work_area.right - scaled(margin),
        .bottom = top + height,
    };
    present(besideOutlines(corner, work_area));
    showOutlines();
    card_milliseconds = style.seconds * std.time.ms_per_s;
    card_shown_at = win32.GetTickCount64();
    card_holder = last_shortcut;
    if (card_holder == null) {
        hideAfter(card_milliseconds);
    } else {
        _ = win32.KillTimer(handle, hide_timer);
    }
}

/// Moves the card's window to the monitor with the window in front, which is the game's right after
/// a press, and returns the part of it the taskbar leaves free. Sizes go by the scale of the
/// monitor the card is on, so this comes before measuring anything.
fn moveToMonitorInFront() Rect {
    const monitor = win32.MonitorFromWindow(
        win32.GetForegroundWindow(),
        win32.MONITOR_DEFAULTTOPRIMARY,
    );
    var info = std.mem.zeroes(win32.MONITORINFO);
    info.cbSize = @sizeOf(win32.MONITORINFO);
    _ = win32.GetMonitorInfoW(monitor, &info);
    if (win32.MonitorFromWindow(handle, win32.MONITOR_DEFAULTTOPRIMARY) != monitor) {
        _ = win32.SetWindowPos(
            handle,
            null,
            info.rcWork.left,
            info.rcWork.top,
            0,
            0,
            .{ .NOSIZE = 1, .NOZORDER = 1, .NOACTIVATE = 1 },
        );
    }
    return info.rcWork;
}

/// Moves the card left of every outline if it would cover one.
fn besideOutlines(card: Rect, work_area: Rect) Rect {
    var leftmost = card.right;
    var covers_one = false;
    for (outlines.items) |outline| {
        leftmost = @min(leftmost, outline.area.left);
        covers_one = covers_one or overlaps(card, outline.area);
    }
    if (!covers_one) return card;
    const left = @max(work_area.left, leftmost - scaled(width + margin));
    return .{ .left = left, .top = card.top, .right = left + scaled(width), .bottom = card.bottom };
}

fn overlaps(one: Rect, other: Rect) bool {
    const overlaps_across = one.left < other.right and other.left < one.right;
    const overlaps_down = one.top < other.bottom and other.top < one.bottom;
    return overlaps_across and overlaps_down;
}

/// The outlines share a window that's cut to their shape, so there's nothing between them.
fn showOutlines() void {
    if (outlines.items.len == 0) {
        _ = win32.ShowWindow(outline_handle, win32.SW_HIDE);
        return;
    }
    const bounds = outlineBounds();
    const shape = outlinesShape(bounds);

    // Windows frees the shape once it's in use.
    if (win32.SetWindowRgn(outline_handle, shape, win32.FALSE) == 0) _ = win32.DeleteObject(shape);
    place(outline_handle, bounds);
}

/// The shape of all the outlines together, for the caller to delete.
fn outlinesShape(bounds: Rect) ?win32.HRGN {
    const shape = win32.CreateRectRgn(0, 0, 0, 0);
    for (outlines.items) |outline| {
        const frame = frameShape(drawnArea(outline, bounds), .{
            .style = outline.style,
            .thickness = scaled(outline_thickness),
            .dash = scaled(dash_length),
            .corner_mark = scaled(corner_mark_length),
            .filled_corner = scaled(filled_corner_length),
        });
        defer _ = win32.DeleteObject(frame);
        _ = win32.CombineRgn(shape, shape, frame, win32.RGN_OR);
    }
    return shape;
}

/// Draws the card, or the sign, and shows it there.
fn present(area: Rect) void {
    if (!draws_solid and !presentSeeThrough(area)) {
        drawSolidFromNowOn();
    }
    if (draws_solid) presentSolid(area);
}

/// Returns whether Windows took the picture.
fn presentSeeThrough(area: Rect) bool {
    var size: win32.SIZE = .{ .cx = area.right - area.left, .cy = area.bottom - area.top };
    const canvas = win32.CreateCompatibleDC(null);
    defer _ = win32.DeleteDC(canvas);
    const pixels = drawingSurface(canvas, size) orelse return false;
    defer pixels.free(canvas);

    drawContent(canvas, .{ .left = 0, .top = 0, .right = size.cx, .bottom = size.cy });
    _ = win32.GdiFlush();
    makeSeeThrough(pixels.colors, .{
        .width = @intCast(size.cx),
        .background = backgroundColor(),
        .border = borderColor(),
        .opacity = background_opacity,
        .radius = @floatFromInt(scaled(corner_radius)),
        .border_thickness = @floatFromInt(@max(1, scaled(border_thickness))),
    });

    var position: win32.POINT = .{ .x = area.left, .y = area.top };
    var origin: win32.POINT = .{ .x = 0, .y = 0 };
    var blend: win32.BLENDFUNCTION = .{
        .BlendOp = win32.AC_SRC_OVER,
        .BlendFlags = 0,
        .SourceConstantAlpha = solid,
        .AlphaFormat = win32.AC_SRC_ALPHA,
    };
    if (win32.UpdateLayeredWindow(
        handle,
        null,
        &position,
        &size,
        canvas,
        &origin,
        .black,
        &blend,
        win32.ULW_ALPHA,
    ) == 0) return false;
    _ = win32.SetWindowPos(
        handle,
        win32.HWND_TOPMOST,
        0,
        0,
        0,
        0,
        .{ .NOMOVE = 1, .NOSIZE = 1, .NOACTIVATE = 1, .SHOWWINDOW = 1 },
    );
    return true;
}

/// Windows rounds the corners and draws the border of a window that's solid.
fn drawSolidFromNowOn() void {
    draws_solid = true;
    _ = win32.SetLayeredWindowAttributes(handle, .black, solid, win32.LWA_ALPHA);
    const corners = win32.DWMWCP_ROUND;
    _ = win32.DwmSetWindowAttribute(
        handle,
        win32.DWMWA_WINDOW_CORNER_PREFERENCE,
        &corners,
        @sizeOf(@TypeOf(corners)),
    );
}

fn presentSolid(area: Rect) void {
    const border_color = windowsColor(borderColor());
    _ = win32.DwmSetWindowAttribute(
        handle,
        win32.DWMWA_BORDER_COLOR,
        &border_color,
        @sizeOf(@TypeOf(border_color)),
    );
    place(handle, area);
}

fn borderColor() u32 {
    return if (shows_sign) sign_background else card_border;
}

/// A picture to draw on, chosen into a canvas, with its pixels stored from the top as blue, green,
/// red and how solid each one is.
const Surface = struct {
    colors: [][4]u8,
    bitmap: win32.HGDIOBJ,
    previous: win32.HGDIOBJ,

    fn free(surface: Surface, canvas: ?win32.HDC) void {
        _ = win32.SelectObject(canvas, surface.previous);
        _ = win32.DeleteObject(surface.bitmap);
    }
};

fn drawingSurface(canvas: ?win32.HDC, size: win32.SIZE) ?Surface {
    var info = std.mem.zeroes(win32.BITMAPINFO);
    info.bmiHeader.biSize = @sizeOf(win32.BITMAPINFOHEADER);
    info.bmiHeader.biWidth = size.cx;
    info.bmiHeader.biHeight = -size.cy;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    var memory: ?*anyopaque = null;
    const bitmap = win32.CreateDIBSection(
        canvas,
        &info,
        win32.DIB_RGB_COLORS,
        &memory,
        null,
        0,
    ) orelse return null;
    const colors: [*][4]u8 = @ptrCast(memory orelse {
        _ = win32.DeleteObject(bitmap);
        return null;
    });
    const previous = win32.SelectObject(canvas, bitmap) orelse {
        _ = win32.DeleteObject(bitmap);
        return null;
    };
    return .{
        .colors = colors[0..@intCast(size.cx * size.cy)],
        .bitmap = bitmap,
        .previous = previous,
    };
}

const Shape = struct {
    width: usize,
    background: u32,
    border: u32,
    opacity: u8,
    radius: f32,
    border_thickness: f32,
};

const RoundedBox = struct { half_width: f32, half_height: f32, radius: f32 };

/// How far a point is from the middle of the card.
const FromMiddle = struct { across: f32, down: f32 };

/// Turns something drawn on a solid background into what a see-through window shows. The background
/// gets the opacity, and anything drawn over it stays solid. Outside the rounded corners is
/// nothing, and the border goes round inside them. Windows wants each colour multiplied by how
/// solid it is.
fn makeSeeThrough(colors: [][4]u8, shape: Shape) void {
    const height = colors.len / shape.width;
    const background = blueGreenRed(shape.background);
    const border = blueGreenRed(shape.border);
    const half_width = @as(f32, @floatFromInt(shape.width)) / 2;
    const half_height = @as(f32, @floatFromInt(height)) / 2;
    const thickness = shape.border_thickness;
    const opacity: f32 = shape.opacity;
    const card: RoundedBox = .{
        .half_width = half_width,
        .half_height = half_height,
        .radius = shape.radius,
    };
    const inside_border: RoundedBox = .{
        .half_width = half_width - thickness,
        .half_height = half_height - thickness,
        .radius = @max(0, shape.radius - thickness),
    };
    for (colors, 0..) |*color, index| {
        const pixel: FromMiddle = .{
            .across = @as(f32, @floatFromInt(index % shape.width)) + 0.5 - half_width,
            .down = @as(f32, @floatFromInt(index / shape.width)) + 0.5 - half_height,
        };
        const within_card = coverage(outsideRoundedBox(pixel, card));
        const within_border = coverage(outsideRoundedBox(pixel, inside_border));
        const is_drawn = !std.mem.eql(u8, color[0..3], &background);
        const on_border = within_card - within_border;
        const solidity = if (is_drawn) within_card else on_border + within_border * opacity / solid;
        for (color[0..3], border) |*channel, border_channel| {
            const drawn: f32 = channel.*;
            const border_value: f32 = border_channel;
            const mixed = if (is_drawn)
                drawn * within_card
            else
                border_value * on_border + drawn * (solidity - on_border);
            channel.* = @intFromFloat(@round(@min(mixed, 255)));
        }
        color[3] = @intFromFloat(@round(solidity * solid));
    }
}

/// How far a point is outside a box with rounded corners around the middle, which is negative
/// inside.
fn outsideRoundedBox(point: FromMiddle, box: RoundedBox) f32 {
    const past_corner_across = @abs(point.across) - (box.half_width - box.radius);
    const past_corner_down = @abs(point.down) - (box.half_height - box.radius);
    const past_corner = std.math.hypot(@max(past_corner_across, 0), @max(past_corner_down, 0));
    return past_corner + @min(@max(past_corner_across, past_corner_down), 0) - box.radius;
}

/// How much of a pixel is inside an edge, from how far its middle is outside.
fn coverage(distance_outside: f32) f32 {
    return std.math.clamp(0.5 - distance_outside, 0, 1);
}

fn blueGreenRed(color: u32) [3]u8 {
    return .{ @truncate(color), @truncate(color >> 8), @truncate(color >> 16) };
}

/// Shows a window somewhere, newly drawn.
fn place(window: ?win32.HWND, area: Rect) void {
    _ = win32.SetWindowPos(
        window,
        win32.HWND_TOPMOST,
        area.left,
        area.top,
        area.right - area.left,
        area.bottom - area.top,
        .{ .NOACTIVATE = 1, .SHOWWINDOW = 1 },
    );
    _ = win32.InvalidateRect(window, null, win32.FALSE);
    _ = win32.UpdateWindow(window);
}

fn handleMessage(
    window: win32.HWND,
    message: u32,
    wparam: win32.WPARAM,
    lparam: win32.LPARAM,
) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            var info: win32.PAINTSTRUCT = undefined;
            const canvas = win32.BeginPaint(window, &info);
            defer _ = win32.EndPaint(window, &info);
            var area: Rect = undefined;
            _ = win32.GetClientRect(window, &area);
            if (window == outline_handle) drawOutlines(canvas) else drawContent(canvas, area);
            return 0;
        },
        win32.WM_ERASEBKGND => return 1,
        win32.WM_TIMER => {
            if (wparam == hold_timer) checkHolds() else hide();
            return 0;
        },
        hide_asked => {
            hide();
            return 0;
        },
        win32.WM_CLOSE => {
            // An open menu would keep waiting for a choice.
            _ = win32.EndMenu();
            win32.PostQuitMessage(0);
            return 0;
        },
        else => {
            const was_for_icon = window == handle and
                menu.handleMessage(.{ .id = message, .wparam = wparam, .lparam = lparam });
            if (was_for_icon) return 0;
            return win32.DefWindowProcW(window, message, wparam, lparam);
        },
    }
}

/// Windows doesn't say when a shortcut is let go, so this is asked until they all are.
fn checkHolds() void {
    const now = win32.GetTickCount64();
    var index = holds.items.len;
    while (index > 0) {
        index -= 1;
        const hold = &holds.items[index];
        const is_down = keys.isDown(hold.shortcut.key);
        const let_go_at = hold.letGoAt(now, is_down) orelse continue;
        if (std.meta.eql(card_holder, hold.shortcut)) letCardGo(let_go_at);
        _ = holds.swapRemove(index);
    }
    if (holds.items.len == 0) _ = win32.KillTimer(handle, hold_timer);
}

fn letCardGo(let_go_at: u64) void {
    const shown_for = let_go_at -| card_shown_at;
    if (shown_for < longest_tap_milliseconds) {
        hideAfter(card_milliseconds -| @as(u32, @intCast(shown_for)));
    } else {
        hide();
    }
}

fn hideAfter(milliseconds: u32) void {
    card_holder = null;
    _ = win32.SetTimer(handle, hide_timer, milliseconds, null);
}

/// Takes everything off the screen at once, so it can't cover what's being read.
pub fn hide() void {
    if (win32.IsWindowVisible(handle) == 0) return;

    shows_sign = false;
    card_holder = null;
    _ = win32.KillTimer(handle, hide_timer);
    _ = win32.ShowWindow(handle, win32.SW_HIDE);
    _ = win32.ShowWindow(outline_handle, win32.SW_HIDE);
    _ = win32.DwmFlush();
}

fn drawOutlines(canvas: ?win32.HDC) void {
    if (outlines.items.len == 0) return;
    const bounds = outlineBounds();
    for (outlines.items) |outline| {
        const area = drawnArea(outline, bounds);
        fill(canvas, area, .{ .color = outline.color });
        if (outline.style == .filled_corner) drawCornerEdge(canvas, area);
    }
}

/// Darkens the edge of a filled corner, but not where the frame is.
fn drawCornerEdge(canvas: ?win32.HDC, area: Rect) void {
    const length = cornerLength(area, scaled(filled_corner_length));
    const edge = cornerShape(area, length);
    defer _ = win32.DeleteObject(edge);
    const filled = cornerShape(area, length - @divTrunc(length, parts_to_an_edge));
    defer _ = win32.DeleteObject(filled);
    const frame = plainShape(area, scaled(outline_thickness));
    defer _ = win32.DeleteObject(frame);
    for ([_]?win32.HRGN{ filled, frame }) |in_color| {
        _ = win32.CombineRgn(edge, edge, in_color, win32.RGN_DIFF);
    }
    const brush = win32.CreateSolidBrush(windowsColor(corner_edge_color));
    defer _ = win32.DeleteObject(brush);
    _ = win32.FillRgn(canvas, edge, brush);
}

fn outlineBounds() Rect {
    var bounds = outlines.items[0].area;
    for (outlines.items[1..]) |outline| {
        bounds = .{
            .left = @min(bounds.left, outline.area.left),
            .top = @min(bounds.top, outline.area.top),
            .right = @max(bounds.right, outline.area.right),
            .bottom = @max(bounds.bottom, outline.area.bottom),
        };
    }
    return bounds;
}

/// Where an outline is drawn in the window the outlines share.
fn drawnArea(outline: Outline, bounds: Rect) Rect {
    const area = within(bounds, outline.area);
    const inset = scaled(outline_inset);
    return .{
        .left = area.left + inset,
        .top = area.top + inset,
        .right = area.right - inset,
        .bottom = area.bottom - inset,
    };
}

/// Measures an area from the top left corner of another.
fn within(bounds: Rect, area: Rect) Rect {
    return .{
        .left = area.left - bounds.left,
        .top = area.top - bounds.top,
        .right = area.right - bounds.left,
        .bottom = area.bottom - bounds.top,
    };
}

const Frame = struct {
    style: Style,
    thickness: i32,
    dash: i32,
    corner_mark: i32,
    filled_corner: i32,
};

/// The shape of a frame just inside an area, for the caller to delete.
fn frameShape(area: Rect, frame: Frame) ?win32.HRGN {
    const shape = plainShape(area, frame.thickness);
    switch (frame.style) {
        .plain => {},
        .dashed => cutGaps(shape, area, .{ .dash = frame.dash }),
        .corner_marks => cutBetweenCorners(shape, area, .{ .corner_mark = frame.corner_mark }),
        .filled_corner => fillCorner(shape, area, .{ .longest = frame.filled_corner }),
    }
    return shape;
}

/// Cuts out all of a frame but its corners. Short sides are left open for a third of their length.
fn cutBetweenCorners(shape: ?win32.HRGN, area: Rect, options: struct { corner_mark: i32 }) void {
    const across = @min(options.corner_mark, @divTrunc(area.right - area.left, 3));
    const down = @min(options.corner_mark, @divTrunc(area.bottom - area.top, 3));
    cutOut(shape, .{
        .left = area.left + across,
        .top = area.top,
        .right = area.right - across,
        .bottom = area.bottom,
    });
    cutOut(shape, .{
        .left = area.left,
        .top = area.top + down,
        .right = area.right,
        .bottom = area.bottom - down,
    });
}

/// Adds a filled corner to a frame.
fn fillCorner(shape: ?win32.HRGN, area: Rect, options: struct { longest: i32 }) void {
    const corner = cornerShape(area, cornerLength(area, options.longest));
    defer _ = win32.DeleteObject(corner);
    _ = win32.CombineRgn(shape, shape, corner, win32.RGN_OR);
}

/// Cuts the gaps between the dashes out of a frame. Each cut goes from one side to the other.
fn cutGaps(shape: ?win32.HRGN, area: Rect, options: struct { dash: i32 }) void {
    const across = area.right - area.left;
    const down = area.bottom - area.top;
    var columns = gapsAlong(across, options.dash);
    while (columns.next()) |gap| cutOut(shape, .{
        .left = area.left + gap.start,
        .top = area.top,
        .right = area.left + gap.end,
        .bottom = area.bottom,
    });
    var rows = gapsAlong(down, options.dash);
    while (rows.next()) |gap| cutOut(shape, .{
        .left = area.left,
        .top = area.top + gap.start,
        .right = area.right,
        .bottom = area.top + gap.end,
    });
}

/// The gaps along a side. Dashes and gaps are all about as long, and there's a dash at both ends,
/// so that the corners show.
const Gaps = struct {
    length: i32,
    parts: i32,
    index: i32 = 1,

    fn next(gaps: *Gaps) ?struct { start: i32, end: i32 } {
        if (gaps.index >= gaps.parts) return null;
        defer gaps.index += 2;
        return .{
            .start = @divTrunc(gaps.length * gaps.index, gaps.parts),
            .end = @divTrunc(gaps.length * (gaps.index + 1), gaps.parts),
        };
    }
};

fn gapsAlong(length: i32, dash: i32) Gaps {
    const fitting = @divTrunc(length, @max(1, dash));
    const odd = if (@mod(fitting, 2) == 0) fitting - 1 else fitting;
    return .{ .length = length, .parts = @max(fewest_dashes_and_gaps, odd) };
}

/// The shape of a whole frame just inside an area, for the caller to delete.
fn plainShape(area: Rect, thickness: i32) ?win32.HRGN {
    const shape = win32.CreateRectRgn(area.left, area.top, area.right, area.bottom);
    cutOut(shape, .{
        .left = area.left + thickness,
        .top = area.top + thickness,
        .right = area.right - thickness,
        .bottom = area.bottom - thickness,
    });
    return shape;
}

/// How far a filled corner goes along the sides of an area. A row of the skills window is far lower
/// than a square of the bag.
fn cornerLength(area: Rect, longest: i32) i32 {
    const shortest_side = @min(area.right - area.left, area.bottom - area.top);
    const taken = shortest_side * filled_corner_part.taken;
    return @min(longest, @divTrunc(taken, filled_corner_part.of));
}

/// A triangle in the top right corner of an area, for the caller to delete.
fn cornerShape(area: Rect, length: i32) ?win32.HRGN {
    const points = [_]win32.POINT{
        .{ .x = area.right, .y = area.top },
        .{ .x = area.right - length, .y = area.top },
        .{ .x = area.right, .y = area.top + length },
    };
    return win32.CreatePolygonRgn(&points, points.len, .WINDING);
}

fn cutOut(shape: ?win32.HRGN, area: Rect) void {
    const hole = win32.CreateRectRgn(area.left, area.top, area.right, area.bottom);
    defer _ = win32.DeleteObject(hole);
    _ = win32.CombineRgn(shape, shape, hole, win32.RGN_DIFF);
}

fn drawContent(canvas: ?win32.HDC, area: Rect) void {
    fill(canvas, area, .{ .color = backgroundColor() });
    if (shows_sign) drawDots(canvas) else _ = layOut(canvas, .draw);
}

fn backgroundColor() u32 {
    return if (shows_sign) sign_background else card_background;
}

fn drawDots(canvas: ?win32.HDC) void {
    for (0..sign_dots) |index| {
        const position: i32 = @intCast(index);
        const left = scaled(sign_padding + position * (sign_dot_size + sign_dot_gap));
        const top = scaled(sign_padding);
        const size = scaled(sign_dot_size);
        const dot: Rect = .{ .left = left, .top = top, .right = left + size, .bottom = top + size };
        fill(canvas, dot, .{ .color = sign_color });
    }
}

fn fill(canvas: ?win32.HDC, area: Rect, options: struct { color: u32 }) void {
    const brush = win32.CreateSolidBrush(windowsColor(options.color));
    defer _ = win32.DeleteObject(brush);
    _ = win32.FillRect(canvas, &area, brush);
}

/// Places the lines from top to bottom, wrapping long ones, and returns the card's height. The
/// lines of a row go side by side, and start a new row when one doesn't fit.
fn layOut(canvas: ?win32.HDC, mode: enum { measure, draw }) i32 {
    _ = win32.SetBkMode(canvas, win32.TRANSPARENT);
    var top = scaled(padding);
    var row_so_far: ?Rect = null;
    for (lines.items) |*line| {
        const weight: win32.FONT_WEIGHT = if (line.style.is_bold) .BOLD else .NORMAL;
        var font_spec = std.mem.zeroes(win32.LOGFONTW);
        font_spec.lfHeight = -scaled(@intCast(line.style.size));
        font_spec.lfWeight = @intCast(@backingInt(weight));
        font_spec.lfCharSet = win32.DEFAULT_CHARSET;
        font_spec.lfQuality = win32.CLEARTYPE_QUALITY;
        @memcpy(font_spec.lfFaceName[0..font_face.len], font_face);
        const font = win32.CreateFontIndirectW(&font_spec);
        defer _ = win32.DeleteObject(font);
        const previous_font = win32.SelectObject(canvas, font);
        defer _ = win32.SelectObject(canvas, previous_font);

        const right = scaled(width - padding);
        var area: Rect = .{ .left = scaled(padding), .top = top, .right = right, .bottom = top };
        const length: i32 = @intCast(line.text.len);
        const is_in_row = line.style.mark != null;
        const format: win32.DRAW_TEXT_FORMAT = if (is_in_row)
            .{ .SINGLELINE = 1, .NOPREFIX = 1 }
        else
            .{ .WORDBREAK = 1, .NOPREFIX = 1 };
        var measuring = format;
        measuring.CALCRECT = 1;
        _ = win32.DrawTextW(canvas, line.text.ptr, length, &area, measuring);
        const before_text = if (line.style.mark) |mark| scaled(markWidth(mark) + mark_gap) else 0;
        area.right += before_text;
        if (!is_in_row or line.style.starts_row) row_so_far = null;
        if (is_in_row) {
            if (row_so_far) |so_far| {
                const left = so_far.right + scaled(row_gap);
                const line_width = area.right - area.left;
                const line_height = area.bottom - area.top;
                if (left + line_width <= right) area = .{
                    .left = left,
                    .top = so_far.top,
                    .right = left + line_width,
                    .bottom = so_far.top + line_height,
                };
            }
            row_so_far = area;
        }
        if (mode == .draw) {
            if (line.style.mark) |mark| {
                drawMark(canvas, area, .{ .mark = mark, .color = line.style.color });
            }
            var text_area = area;
            text_area.left += before_text;
            _ = win32.SetTextColor(canvas, windowsColor(line.style.color));
            _ = win32.DrawTextW(canvas, line.text.ptr, length, &text_area, format);
        }
        line.area = area;
        top = area.bottom + scaled(line_gap);
    }
    return top - scaled(line_gap) + scaled(padding);
}

fn markWidth(mark: Mark) i32 {
    return switch (mark) {
        .dot, .frame => mark_size,
        .top_edge => edge_width,
    };
}

/// Draws a mark at the left of a line, halfway down it.
fn drawMark(canvas: ?win32.HDC, area: Rect, options: struct { mark: Mark, color: u32 }) void {
    const height = scaled(switch (options.mark) {
        .dot, .frame => mark_size,
        .top_edge => edge_height,
    });
    const top = area.top + @divTrunc(area.bottom - area.top - height, 2);
    const place_of_mark: Rect = .{
        .left = area.left,
        .top = top,
        .right = area.left + scaled(markWidth(options.mark)),
        .bottom = top + height,
    };
    const shape = switch (options.mark) {
        .dot => dotShape(place_of_mark, scaled(mark_dot_size)),
        .top_edge => |style| edgeShape(place_of_mark, .{
            .style = style,
            .thickness = scaled(edge_thickness),
            .dash = scaled(edge_dash_length),
            .corner_mark = scaled(edge_corner_mark_length),
            .filled_corner = height,
        }),
        .frame => |style| frameShape(place_of_mark, .{
            .style = style,
            .thickness = scaled(mark_thickness),
            .dash = scaled(dash_length),
            .corner_mark = scaled(corner_mark_length),
            .filled_corner = scaled(filled_corner_length),
        }),
    };
    defer _ = win32.DeleteObject(shape);
    const brush = win32.CreateSolidBrush(windowsColor(options.color));
    defer _ = win32.DeleteObject(brush);
    _ = win32.FillRgn(canvas, shape, brush);
}

/// The shape of the top edge of a square frame as wide as an area, for the caller to delete. Only
/// corner marks go down at the sides, so it never looks like a frame of its own.
fn edgeShape(area: Rect, frame: Frame) ?win32.HRGN {
    const square: Rect = .{
        .left = area.left,
        .top = area.top,
        .right = area.right,
        .bottom = area.top + area.right - area.left,
    };
    const shape = frameShape(square, frame);
    const sides = if (frame.style == .corner_marks) frame.corner_mark else frame.thickness;
    cutOut(shape, .{
        .left = square.left,
        .top = square.top + sides,
        .right = square.right,
        .bottom = square.bottom,
    });
    if (frame.style == .filled_corner) {
        fillCorner(shape, square, .{ .longest = frame.filled_corner });
    }
    return shape;
}

/// A circle in the middle of an area, for the caller to delete. Windows leaves out the last row and
/// column of the box it's given.
fn dotShape(area: Rect, size: i32) ?win32.HRGN {
    const left = area.left + @divTrunc(area.right - area.left - size, 2);
    const top = area.top + @divTrunc(area.bottom - area.top - size, 2);
    return win32.CreateEllipticRgn(left, top, left + size + 1, top + size + 1);
}

fn scaled(pixels: i32) i32 {
    const normal_dpi = 96;
    return @divTrunc(pixels * @as(i32, @intCast(win32.GetDpiForWindow(handle))), normal_dpi);
}

/// Windows stores colours as blue, green, red.
fn windowsColor(color: u32) win32.COLORREF {
    return .fromInt(@byteSwap(color) >> 8);
}

const test_background = 0x17060a;
const test_border = 0x6b2a38;
const test_text = 0xf6e9df;
const test_width = 40;

/// Where a test can show the card without anyone seeing it.
const out_of_sight: Rect = .{ .left = -30000, .top = -30000, .right = -29600, .bottom = -29800 };

/// A card with one pixel of text in the middle.
fn testCard(opacity: u8) [test_width * 30][4]u8 {
    var colors: [test_width * 30][4]u8 = undefined;
    for (&colors) |*color| color.* = blueGreenRed(test_background) ++ .{0};
    colors[15 * test_width + 20] = blueGreenRed(test_text) ++ .{0};
    makeSeeThrough(&colors, .{
        .width = test_width,
        .background = test_background,
        .border = test_border,
        .opacity = opacity,
        .radius = 8,
        .border_thickness = 1,
    });
    return colors;
}

/// Closes the windows a test opened, and puts back what tests change as the module starts it.
fn closeAfterTest() void {
    clear();
    close();
    card_background = 0;
    background_opacity = solid;
    draws_solid = false;
    shows_sign = false;
    card_holder = null;
}

const test_line: LineStyle = .{ .color = test_text, .size = 18, .is_bold = true };
const test_row_line: LineStyle = .{
    .color = test_text,
    .size = 14,
    .is_bold = true,
    .mark = .{ .frame = .plain },
};

/// Lays the card out on a canvas that's never shown, and returns its height.
fn testLayOut(mode: enum { measure, draw }) i32 {
    const canvas = win32.CreateCompatibleDC(null);
    defer _ = win32.DeleteDC(canvas);
    return switch (mode) {
        .measure => layOut(canvas, .measure),
        .draw => layOut(canvas, .draw),
    };
}

/// How many of Windows' drawing objects this program holds.
fn drawingObjects() u32 {
    return win32.GetGuiResources(win32.GetCurrentProcess(), win32.GR_GDIOBJECTS);
}

/// How many more windows `refuseWindowsPastLimit` lets this thread make.
var windows_left: u32 = 0;

/// Windows asks this before it makes a window, once a test hooks it in.
fn refuseWindowsPastLimit(
    code: i32,
    wparam: win32.WPARAM,
    lparam: win32.LPARAM,
) callconv(.winapi) win32.LRESULT {
    const refused = 1;
    if (code == win32.HCBT_CREATEWND) {
        if (windows_left == 0) return refused;
        windows_left -= 1;
    }
    return win32.CallNextHookEx(null, code, wparam, lparam);
}

test "the game shows through the background, but not through the text or the border" {
    const colors = testCard(128);
    try std.testing.expectEqual([4]u8{ 5, 3, 12, 128 }, colors[15 * test_width + 21]);
    try std.testing.expectEqual(blueGreenRed(test_text) ++ .{255}, colors[15 * test_width + 20]);
    try std.testing.expectEqual(blueGreenRed(test_border) ++ .{255}, colors[15 * test_width]);
    try std.testing.expectEqual(
        blueGreenRed(test_border) ++ .{255},
        colors[test_width + test_width / 2 - test_width],
    );
}

test "the corners are rounded" {
    const colors = testCard(solid);
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, colors[0]);
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, colors[colors.len - 1]);
}

test "a solid background looks the way it was drawn" {
    const colors = testCard(solid);
    try std.testing.expectEqual(
        blueGreenRed(test_background) ++ .{255},
        colors[15 * test_width + 21],
    );
}

test "hiding takes the card and outlines away at once, even while a held key keeps the card up" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("Wear this", .{ .color = test_text, .size = 18, .is_bold = true });
    try addOutline(.{ .area = out_of_sight, .color = test_border, .style = .plain });
    card_background = test_background;
    try std.testing.expect(presentSeeThrough(out_of_sight));
    showOutlines();
    card_holder = .{ .modifiers = 0, .key = 0x7C };
    try std.testing.expect(isCardUp() and win32.IsWindowVisible(outline_handle) != 0);

    hide();
    try std.testing.expect(win32.IsWindowVisible(handle) == 0);
    try std.testing.expect(win32.IsWindowVisible(outline_handle) == 0);
    try std.testing.expectEqual(null, card_holder);
}

test "the card and outlines are layered, so a picture of the screen leaves them out unless asked" {
    try open(std.testing.allocator, "");
    defer close();
    for ([_]?win32.HWND{ handle, outline_handle }) |window| {
        const style_bits = win32.GetWindowLongW(window, win32.GWL_EXSTYLE);
        const style: win32.WINDOW_EX_STYLE = @bitCast(style_bits);
        try std.testing.expectEqual(1, style.LAYERED);
    }
}

test "the card and the sign are drawn see-through however solid they are, after opening again too" {
    for (0..2) |_| {
        try open(std.testing.allocator, "");
        defer closeAfterTest();
        try addLine("Wear this", .{ .color = test_text, .size = 18, .is_bold = true });
        card_background = test_background;
        for ([_]u8{ 0, 75, 100 }) |percent| {
            setBackgroundOpacity(percent);
            for ([_]bool{ false, true }) |is_sign| {
                shows_sign = is_sign;
                try std.testing.expect(presentSeeThrough(out_of_sight));
            }
        }
        hide();
    }
}

test "a card that can't be see-through is drawn solid instead" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("Wear this", .{ .color = test_text, .size = 18, .is_bold = true });

    // Windows refuses a see-through picture for a window that's been given one opacity.
    _ = win32.SetLayeredWindowAttributes(handle, .black, solid, win32.LWA_ALPHA);
    try std.testing.expect(!presentSeeThrough(out_of_sight));
    drawSolidFromNowOn();
    presentSolid(out_of_sight);
    try std.testing.expect(isCardUp());
    hide();
}

test "a percentage becomes how solid the background is, and no more than solid" {
    defer background_opacity = solid;
    for ([_]u8{ 0, 75, 100, 200 }, [_]u8{ 0, 191, 255, 255 }) |percent, expected| {
        setBackgroundOpacity(percent);
        try std.testing.expectEqual(expected, background_opacity);
    }
}

test "another program's request takes the card away" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("Wear this", .{ .color = test_text, .size = 18, .is_bold = true });
    card_background = test_background;
    try std.testing.expect(presentSeeThrough(out_of_sight));
    try std.testing.expect(isCardUp());

    _ = win32.SendMessageW(handle, hide_asked, 0, 0);
    try std.testing.expect(!isCardUp());
}

/// Keys that nothing presses while the tests run.
const test_shortcuts = [_]Shortcut{
    .{ .modifiers = 0, .key = @backingInt(win32.VK_F24) },
    .{ .modifiers = 0, .key = @backingInt(win32.VK_F23) },
};

/// Tells the window what Windows tells it when a shortcut is pressed. No key is pressed.
fn postPress(shortcut: Shortcut) void {
    _ = win32.PostMessageW(handle, win32.WM_HOTKEY, @intCast(shortcutId(shortcut)), 0);
}

fn forgetPresses() void {
    stopWatching();
    history = .{};
    holds.clearRetainingCapacity();
    last_shortcut = null;
    being_handled = null;
}

test "how each press was taken is told, with what was seen of its key and when it was handled" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    defer forgetPresses();
    const shortcut = test_shortcuts[0];
    for (0..2) |_| postPress(shortcut);
    const first = nextChoice(&.{shortcut}) orelse return error.Closed;
    try std.testing.expect(!first.shortcut.is_double);

    // The key is up all along, so the watch is sure of that after a moment.
    const press = watch.taken() orelse return error.NotWatched;
    while (press.let_go_at.load(.acquire) == 0) win32.Sleep(1);
    _ = win32.PostMessageW(handle, menu.entry_picked, 0, 0);
    _ = nextChoice(&.{shortcut});
    press.has_second.store(true, .release);
    const second = nextChoice(&.{shortcut}) orelse return error.Closed;
    try std.testing.expect(second.shortcut.is_double);
    _ = win32.PostMessageW(handle, menu.entry_picked, 0, 0);
    _ = nextChoice(&.{shortcut});

    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeHistory(&output.writer);
    const told = output.written();
    for ([_][]const u8{ "taken as new", "taken as repeated", "seen up" }) |expected| {
        try std.testing.expectEqual(1, std.mem.count(u8, told, expected));
    }
    try std.testing.expectEqual(2, std.mem.count(u8, told, "handled"));
}

test "two presses of a key are noticed while the press of another is handled" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    defer forgetPresses();
    postPress(test_shortcuts[0]);
    const another = nextChoice(&test_shortcuts) orelse return error.Closed;
    try std.testing.expectEqual(test_shortcuts[0], another.shortcut.keys);

    // As if the thread that watches had seen them.
    stopWatching();
    var pressed_twice: held_shortcuts.DoublePress =
        .of(test_shortcuts[1], win32.GetTickCount64());
    pressed_twice.check(false, .{
        .asked_at = pressed_twice.pressed_at,
        .answered_at = pressed_twice.pressed_at,
    });
    pressed_twice.has_second.store(true, .release);
    watch.keys()[1].press = pressed_twice;
    startWatching();

    postPress(test_shortcuts[1]);
    for ([_]bool{ false, true }) |is_double| {
        const choice = while (true) {
            const choice = nextChoice(&test_shortcuts) orelse return error.Closed;
            if (choice != .watch_over) break choice;
        };
        try std.testing.expectEqual(test_shortcuts[1], choice.shortcut.keys);
        try std.testing.expectEqual(is_double, choice.shortcut.is_double);
    }
    try std.testing.expect(!isPressedTwice());

    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeHistory(&output.writer);
    try std.testing.expectEqual(1, std.mem.count(u8, output.written(), "0x86 seen up"));
}

test "a string that ends after its press was handled is a double press, with no other press" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    defer forgetPresses();
    const shortcut = test_shortcuts[0];
    postPress(shortcut);
    _ = nextChoice(&.{shortcut}) orelse return error.Closed;

    // As if the thread that watches had seen the first four. The key is up, so it sees the fifth
    // end.
    stopWatching();
    const press = watch.taken() orelse return error.NotWatched;
    press.* = .of(shortcut, watch_clock.now());
    press.short_presses = 4;
    startWatching();

    const choice = while (true) {
        const choice = nextChoice(&.{shortcut}) orelse return error.Closed;
        if (choice != .watch_over) break choice;
        try std.testing.expect(canBeDouble());
    };
    try std.testing.expectEqual(shortcut, choice.shortcut.keys);
    try std.testing.expect(choice.shortcut.is_double);
    try std.testing.expect(!canBeDouble());

    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeHistory(&output.writer);
    const told = "seen pressed twice, as one string of 5 short presses";
    try std.testing.expectEqual(1, std.mem.count(u8, output.written(), told));
}

test "keys are watched until a press has been handled, and no press is waiting" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    defer forgetPresses();
    postPress(test_shortcuts[0]);

    // Its own second press would mean nothing, so only the other key is watched.
    const can_double = test_shortcuts[1..];
    _ = nextChoice(can_double);
    win32.Sleep(50);
    try std.testing.expect(!is_watch_over.load(.acquire));

    _ = win32.PostMessageW(handle, menu.entry_picked, 0, 0);
    _ = nextChoice(can_double);
    win32.Sleep(50);
    try std.testing.expect(!is_watch_over.load(.acquire));

    const last = nextChoice(can_double) orelse return error.Closed;
    try std.testing.expectEqual(.watch_over, std.meta.activeTag(last));
    try std.testing.expect(is_watch_over.load(.acquire));

    // What it saw is of no use any more.
    watch.keys()[0].press = .of(can_double[0], 0);
    watch.keys()[0].press.?.has_second.store(true, .release);
    holds.clearRetainingCapacity();
    postPress(test_shortcuts[0]);
    _ = nextChoice(can_double);
    try std.testing.expectEqual(null, watch.keys()[0].press);
}

test "a few short lines of a row make the card one row taller" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("What to do next", test_line);
    const without_row = testLayOut(.measure);
    try addLine("2 to sell", test_row_line);
    const with_one = testLayOut(.measure);
    try addLine("1 to keep", test_row_line);
    try addLine("1 to stash", test_row_line);
    try std.testing.expect(with_one > without_row);
    try std.testing.expectEqual(with_one, testLayOut(.measure));
}

test "a line of a row that doesn't fit beside the others starts a new row at the left" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("2 to sell", test_row_line);
    try addLine("12 to disenchant, 12 to salvage, 30 to sell", test_row_line);
    _ = testLayOut(.measure);
    const first = lines.items[0].area;
    const second = lines.items[1].area;
    const room_beside_first = scaled(width - padding) - first.right - scaled(row_gap);
    try std.testing.expect(second.right - second.left > room_beside_first);
    try std.testing.expect(second.right <= scaled(width - padding));
    try std.testing.expectEqual(scaled(padding), second.left);
    try std.testing.expect(second.top >= first.bottom);
}

test "a line that starts a row is under the row before it, at the left" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    var starts_row = test_row_line;
    starts_row.starts_row = true;
    try addLine("2 to sell", starts_row);
    try addLine("not checked", starts_row);
    try addLine("do now", test_row_line);
    _ = testLayOut(.measure);
    const first = lines.items[0].area;
    const second = lines.items[1].area;
    const beside_second = lines.items[2].area;
    try std.testing.expectEqual(scaled(padding), second.left);
    try std.testing.expect(second.top >= first.bottom);
    try std.testing.expectEqual(second.top, beside_second.top);
    try std.testing.expect(beside_second.left > second.right);
}

test "a line that isn't in a row is never beside one, and ends the row before it" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("2 to sell", test_row_line);
    try addLine("Wear", test_line);
    try addLine("1 to keep", test_row_line);
    _ = testLayOut(.measure);
    const row = lines.items[0].area;
    const between = lines.items[1].area;
    const next_row = lines.items[2].area;
    try std.testing.expectEqual(scaled(padding), between.left);
    try std.testing.expect(between.top >= row.bottom);
    try std.testing.expectEqual(scaled(padding), next_row.left);
    try std.testing.expect(next_row.top >= between.bottom);
}

test "the card is as tall when it's drawn as when it was measured" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("What to do next", test_line);
    try addLine(
        "Point at the bag items without an outline to check them, then come back here.",
        .{ .color = test_text, .size = 16, .is_bold = false },
    );
    const row = [_][]const u8{
        "2 to sell",
        "5 to disenchant",
        "1 to stash",
        "1 to keep",
        "12 to salvage",
    };
    for (row) |text| try addLine(text, test_row_line);
    try std.testing.expectEqual(testLayOut(.measure), testLayOut(.draw));
}

test "a card that would cover an outline moves left of them all, but not off the screen" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    const work_area: Rect = .{ .left = 10, .top = 0, .right = 4000, .bottom = 1000 };
    const card: Rect = .{ .left = 3000, .top = 20, .right = 3000 + scaled(width), .bottom = 300 };
    const missed: Rect = .{ .left = 2000, .top = 400, .right = 2100, .bottom = 500 };
    try addOutline(.{ .area = missed, .color = test_border, .style = .plain });
    try std.testing.expectEqual(card, besideOutlines(card, work_area));

    const covered: Rect = .{ .left = 2900, .top = 100, .right = 3100, .bottom = 200 };
    try addOutline(.{ .area = covered, .color = test_border, .style = .plain });
    const left = missed.left - scaled(width + margin);
    const moved: Rect = .{ .left = left, .top = 20, .right = left + scaled(width), .bottom = 300 };
    try std.testing.expectEqual(moved, besideOutlines(card, work_area));

    const at_edge: Rect = .{ .left = 15, .top = 400, .right = 100, .bottom = 500 };
    try addOutline(.{ .area = at_edge, .color = test_border, .style = .plain });
    try std.testing.expectEqual(work_area.left, besideOutlines(card, work_area).left);
}

test "an outline is drawn at its place in the window the outlines share" {
    const bounds: Rect = .{ .left = 100, .top = 50, .right = 900, .bottom = 700 };
    const outline: Rect = .{ .left = 300, .top = 150, .right = 400, .bottom = 260 };
    const expected: Rect = .{ .left = 200, .top = 100, .right = 300, .bottom = 210 };
    try std.testing.expectEqual(expected, within(bounds, outline));
}

test "a dashed side starts and ends with a dash, with at least two gaps as long as the dashes" {
    const square_side = 80;
    for ([_]i32{ 28, square_side, 2 * square_side, 4 * square_side }) |length| {
        for ([_]i32{ 8, 12, 16, 20, 24 }) |dash| {
            var gaps = gapsAlong(length, dash);
            var last_end: i32 = 0;
            var count: u32 = 0;
            while (gaps.next()) |gap| : (count += 1) {
                try std.testing.expect(gap.start > last_end);
                try std.testing.expect(gap.end > gap.start);
                try std.testing.expect(@abs((gap.end - gap.start) - (gap.start - last_end)) <= 1);
                last_end = gap.end;
            }
            try std.testing.expect(count >= 2);
            try std.testing.expect(last_end < length);
        }
    }
}

test "the longer a side is, the more dashes it has" {
    var counts: [3]u32 = @splat(0);
    for (&counts, [_]i32{ 80, 160, 320 }) |*count, length| {
        var gaps = gapsAlong(length, 16);
        while (gaps.next()) |_| count.* += 1;
    }
    try std.testing.expectEqual([3]u32{ 2, 4, 9 }, counts);
}

test "each outline is drawn in its own style" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    const side = 5 * scaled(dash_length);
    const plain: Rect = .{ .left = 0, .top = 0, .right = side, .bottom = side };
    const dashed: Rect = .{ .left = 2 * side, .top = 0, .right = 3 * side, .bottom = side };
    try addOutline(.{ .area = plain, .color = test_border, .style = .plain });
    try addOutline(.{ .area = dashed, .color = test_border, .style = .dashed });
    const shape = outlinesShape(outlineBounds());
    defer _ = win32.DeleteObject(shape);

    const part = scaled(dash_length);
    const edge = @divTrunc(scaled(outline_thickness), 2);
    for ([_]i32{ 0, 1, 2, 3, 4 }) |index| {
        const along = index * part + @divTrunc(part, 2);
        const is_dash = @mod(index, 2) == 0;
        for ([_]win32.POINT{
            .{ .x = along, .y = edge },
            .{ .x = along, .y = side - 1 - edge },
            .{ .x = edge, .y = along },
            .{ .x = side - 1 - edge, .y = along },
        }) |point| {
            try std.testing.expect(win32.PtInRegion(shape, point.x, point.y) != 0);
            const in_dashed = win32.PtInRegion(shape, dashed.left + point.x, point.y) != 0;
            try std.testing.expectEqual(is_dash, in_dashed);
        }
    }
    const middle = @divTrunc(side, 2);
    try std.testing.expect(win32.PtInRegion(shape, middle, middle) == 0);
    try std.testing.expect(win32.PtInRegion(shape, dashed.left + middle, middle) == 0);
}

/// Items of one square of the bag, a long one and a wide one, as they are at 100% scaling. The
/// rest is what's in their pictures: the number on a stack, the level of a gem, and sockets.
const test_items = [_]struct { across: i32, down: i32, in_picture: []const Rect }{
    .{ .across = 40, .down = 40, .in_picture = &.{
        .{ .left = 3, .top = 4, .right = 22, .bottom = 12 },
        .{ .left = 26, .top = 26, .right = 36, .bottom = 36 },
    } },
    .{ .across = 40, .down = 160, .in_picture = &.{
        .{ .left = 6, .top = 24, .right = 34, .bottom = 151 },
    } },
    .{ .across = 80, .down = 80, .in_picture = &.{
        .{ .left = 6, .top = 24, .right = 34, .bottom = 52 },
        .{ .left = 46, .top = 24, .right = 74, .bottom = 52 },
    } },
};

const every_style = std.enums.values(Style);

/// The outline of an item at the top left, for the caller to delete.
fn testOutline(item: @TypeOf(test_items[0]), style: Style) !?win32.HRGN {
    const area: Rect = .{
        .left = 0,
        .top = 0,
        .right = scaled(item.across),
        .bottom = scaled(item.down),
    };
    outlines = .empty;
    try addOutline(.{ .area = area, .color = test_border, .style = style });
    return outlinesShape(outlineBounds());
}

test "corner marks leave the middle of every side open, and a filled corner is at one corner" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    for (test_items) |item| for (every_style) |style| {
        const shape = try testOutline(item, style);
        defer _ = win32.DeleteObject(shape);
        const right = item.across - 1;
        const bottom = item.down - 1;
        const across = @divTrunc(item.across, 2);
        const down = @divTrunc(item.down, 2);
        const Point = struct { x: i32, y: i32 };
        if (style == .corner_marks) {
            const inset = scaled(outline_inset);
            const past_mark = inset + scaled(corner_mark_length) + 1;
            const side = scaled(item.across) - 2 * inset;
            try std.testing.expect(4 * scaled(corner_mark_length) <= side);
            try std.testing.expect(win32.PtInRegion(shape, past_mark, scaled(1)) == 0);
            try std.testing.expect(win32.PtInRegion(shape, scaled(1), past_mark) == 0);
        }
        for ([_]Point{
            .{ .x = across, .y = 1 },
            .{ .x = across, .y = bottom - 1 },
            .{ .x = 1, .y = down },
            .{ .x = right - 1, .y = down },
        }) |middle| {
            const is_drawn = win32.PtInRegion(shape, scaled(middle.x), scaled(middle.y)) != 0;

            // Whether a dash or a gap is in the middle depends on how long the side is.
            if (style != .dashed) try std.testing.expectEqual(style != .corner_marks, is_drawn);
        }
        for ([_]i32{ 1, 6 }) |along| for ([_]Point{
            .{ .x = along, .y = 1 },
            .{ .x = 1, .y = along },
            .{ .x = right - along, .y = 1 },
            .{ .x = right - 1, .y = along },
            .{ .x = along, .y = bottom - 1 },
            .{ .x = 1, .y = bottom - along },
            .{ .x = right - along, .y = bottom - 1 },
            .{ .x = right - 1, .y = bottom - along },
        }) |point| {
            try std.testing.expect(win32.PtInRegion(shape, scaled(point.x), scaled(point.y)) != 0);
        };
        for ([_]Point{
            .{ .x = right - 4, .y = 4 },
            .{ .x = right - 4, .y = bottom - 4 },
            .{ .x = 4, .y = bottom - 4 },
            .{ .x = 4, .y = 4 },
        }, 0..) |inside, index| {
            const is_drawn = win32.PtInRegion(shape, scaled(inside.x), scaled(inside.y)) != 0;
            try std.testing.expectEqual(style == .filled_corner and index == 0, is_drawn);
        }
    };
}

test "no outline is over a stack's number, a gem's level or a socket" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    for (test_items) |item| for (every_style) |style| {
        const shape = try testOutline(item, style);
        defer _ = win32.DeleteObject(shape);
        for (item.in_picture) |part| {
            const kept_clear: Rect = .{
                .left = scaled(part.left),
                .top = scaled(part.top),
                .right = scaled(part.right),
                .bottom = scaled(part.bottom),
            };
            try std.testing.expect(win32.RectInRegion(shape, &kept_clear) == 0);
        }
    };
}

test "outlines of items side by side or one above the other have room between them" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    for (test_items) |item| for (every_style) |style| for (every_style) |neighbour_style| {
        const across = scaled(item.across);
        const down = scaled(item.down);
        const first: Rect = .{ .left = 0, .top = 0, .right = across, .bottom = down };
        const beside: Rect = .{ .left = across, .top = 0, .right = 2 * across, .bottom = down };
        const below: Rect = .{ .left = 0, .top = down, .right = across, .bottom = 2 * down };
        outlines = .empty;
        try addOutline(.{ .area = first, .color = test_border, .style = style });
        try addOutline(.{ .area = beside, .color = test_border, .style = neighbour_style });
        try addOutline(.{ .area = below, .color = test_border, .style = neighbour_style });
        const shape = outlinesShape(outlineBounds());
        defer _ = win32.DeleteObject(shape);

        const room = scaled(1);
        const between_beside: Rect = .{
            .left = across - room,
            .top = 0,
            .right = across + room,
            .bottom = down,
        };
        const between_below: Rect = .{
            .left = 0,
            .top = down - room,
            .right = across,
            .bottom = down + room,
        };
        try std.testing.expect(win32.RectInRegion(shape, &between_beside) == 0);
        try std.testing.expect(win32.RectInRegion(shape, &between_below) == 0);
        try std.testing.expect(win32.PtInRegion(shape, across - room - 1, room) != 0);
        try std.testing.expect(win32.PtInRegion(shape, across + room, room) != 0);
    };
}

test "a filled corner is over half of one square, larger on a large item, and inside a low row" {
    const areas = [_]struct { across: i32, down: i32, length: i32 }{
        .{ .across = 40, .down = 40, .length = 21 },
        .{ .across = 80, .down = 80, .length = 28 },
        .{ .across = 300, .down = 10, .length = 5 },
    };
    for (areas) |expected| {
        const area: Rect = .{
            .left = 0,
            .top = 0,
            .right = expected.across,
            .bottom = expected.down,
        };
        try std.testing.expectEqual(expected.length, cornerLength(area, filled_corner_length));
    }
}

test "a filled corner is in the outline's colour, with a dark edge that leaves the frame whole" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    const side = scaled(40);
    const area: Rect = .{ .left = 0, .top = 0, .right = side, .bottom = side };
    const canvas = win32.CreateCompatibleDC(null);
    defer _ = win32.DeleteDC(canvas);
    const size: win32.SIZE = .{ .cx = side, .cy = side };
    const pixels = drawingSurface(canvas, size) orelse return error.NoSurface;
    defer pixels.free(canvas);
    fill(canvas, area, .{ .color = test_text });
    try addOutline(.{ .area = area, .color = test_border, .style = .filled_corner });
    drawOutlines(canvas);
    _ = win32.GdiFlush();

    // Points on the line from the corner to the middle of the item, and all of the frame along the
    // corner, measured from where the outline is drawn.
    const inset = scaled(outline_inset);
    const thickness = scaled(outline_thickness);
    const drawn_area = drawnArea(outlines.items[0], area);
    const length = cornerLength(drawn_area, scaled(filled_corner_length));
    const in_edge = @divTrunc(length - 1, 2);
    const Point = struct { from_right: i32, down: i32, color: u32 };
    var points: std.ArrayList(Point) = .empty;
    defer points.deinit(std.testing.allocator);
    try points.appendSlice(std.testing.allocator, &.{
        .{ .from_right = scaled(6), .down = scaled(6), .color = test_border },
        .{ .from_right = in_edge, .down = in_edge, .color = corner_edge_color },
    });
    var along: i32 = 0;
    while (along < length + thickness) : (along += 1) {
        var into: i32 = 0;
        while (into < thickness) : (into += 1) {
            try points.appendSlice(std.testing.allocator, &.{
                .{ .from_right = along, .down = into, .color = test_border },
                .{ .from_right = into, .down = along, .color = test_border },
            });
        }
    }
    for (points.items) |point| {
        const row = inset + point.down;
        const index: usize = @intCast(row * side + side - 1 - inset - point.from_right);
        const drawn = pixels.colors[index][0..3];
        try std.testing.expectEqualSlices(u8, &blueGreenRed(point.color), drawn);
    }
}

test "short sides keep a gap between their corner marks" {
    const area: Rect = .{ .left = 0, .top = 0, .right = 20, .bottom = 20 };
    const shape = frameShape(area, .{
        .style = .corner_marks,
        .thickness = 2,
        .dash = 8,
        .corner_mark = 10,
        .filled_corner = 12,
    });
    defer _ = win32.DeleteObject(shape);
    try std.testing.expect(win32.PtInRegion(shape, 1, 1) != 0);
    try std.testing.expect(win32.PtInRegion(shape, 10, 1) == 0);
    try std.testing.expect(win32.PtInRegion(shape, 1, 10) == 0);
}

test "a dot is a filled circle in its line's colour, with nothing around it" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    var dot_line = test_row_line;
    dot_line.mark = .dot;
    try addLine("1", dot_line);
    const canvas = win32.CreateCompatibleDC(null);
    defer _ = win32.DeleteDC(canvas);
    const size: win32.SIZE = .{ .cx = scaled(width), .cy = layOut(canvas, .measure) };
    const pixels = drawingSurface(canvas, size) orelse return error.NoSurface;
    defer pixels.free(canvas);
    _ = layOut(canvas, .draw);
    _ = win32.GdiFlush();

    const area = lines.items[0].area;
    const side = scaled(mark_size);
    const mark_top = area.top + @divTrunc(area.bottom - area.top - side, 2);
    const radius = @as(f32, @floatFromInt(scaled(mark_dot_size))) / 2;
    const middle = @as(f32, @floatFromInt(side)) / 2;
    var down: i32 = 0;
    while (down < side) : (down += 1) {
        var across: i32 = 0;
        while (across < side) : (across += 1) {
            const from_middle = std.math.hypot(
                @as(f32, @floatFromInt(across)) + 0.5 - middle,
                @as(f32, @floatFromInt(down)) + 0.5 - middle,
            );

            // Whether a pixel that the edge goes through is drawn doesn't matter.
            if (@abs(from_middle - radius) <= 1) continue;
            const found = pixels.colors[@intCast((mark_top + down) * size.cx + area.left + across)];
            const is_in_dot = from_middle < radius;
            const expected = if (is_in_dot) blueGreenRed(test_text) else [3]u8{ 0, 0, 0 };
            try std.testing.expectEqualSlices(u8, &expected, found[0..3]);
        }
    }
}

test "a line of the row has a mark in its colour and style before its text" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    for (every_style) |style| {
        clear();
        var framed_line = test_row_line;
        framed_line.mark = .{ .frame = style };
        try addLine("1", framed_line);
        const canvas = win32.CreateCompatibleDC(null);
        defer _ = win32.DeleteDC(canvas);
        const size: win32.SIZE = .{ .cx = scaled(width), .cy = layOut(canvas, .measure) };
        const pixels = drawingSurface(canvas, size) orelse return error.NoSurface;
        defer pixels.free(canvas);
        _ = layOut(canvas, .draw);
        _ = win32.GdiFlush();

        const area = lines.items[0].area;
        const side: usize = @intCast(scaled(mark_size));
        const mark_top = area.top + @divTrunc(area.bottom - area.top - scaled(mark_size), 2);
        const first: usize = @intCast(mark_top * size.cx + area.left);
        const across: usize = @intCast(size.cx);
        const top_row = pixels.colors[first + across ..][0..side];
        const drawn = blueGreenRed(test_text);
        const expectDrawn = struct {
            fn call(expected: bool, color: [4]u8) !void {
                const text_color = blueGreenRed(test_text);
                const found = if (expected) text_color else [3]u8{ 0, 0, 0 };
                try std.testing.expectEqualSlices(u8, &found, color[0..3]);
            }
        }.call;
        try std.testing.expectEqualSlices(u8, &drawn, top_row[0][0..3]);
        try std.testing.expectEqualSlices(u8, &drawn, top_row[side - 1][0..3]);
        try expectDrawn(style == .plain or style == .filled_corner, top_row[side * 7 / 20]);
        try expectDrawn(style != .corner_marks, top_row[side / 2]);

        const after_mark = pixels.colors[first + across + side ..][0..@intCast(scaled(mark_gap))];
        for (after_mark) |color| try expectDrawn(false, color);
        try std.testing.expect(area.right > area.left + scaled(mark_size + mark_gap));

        const middle = pixels.colors[first + side / 2 * across ..][side / 4 .. side / 2];
        for (middle) |color| try expectDrawn(false, color);
        for ([_]usize{ side / 4, side - side / 4 }) |down| {
            const inside = pixels.colors[first + down * across ..][0..side];
            const is_filled = style == .filled_corner and down == side / 4;
            try expectDrawn(is_filled, inside[side - side / 4]);
            try expectDrawn(false, inside[side / 4]);
        }
    }
}

test "the top edge of an outline is a bar in its style, wider than high and open below" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    for (every_style) |style| {
        clear();
        var edge_line = test_row_line;
        edge_line.mark = .{ .top_edge = style };
        try addLine("1", edge_line);
        const canvas = win32.CreateCompatibleDC(null);
        defer _ = win32.DeleteDC(canvas);
        const size: win32.SIZE = .{ .cx = scaled(width), .cy = layOut(canvas, .measure) };
        const pixels = drawingSurface(canvas, size) orelse return error.NoSurface;
        defer pixels.free(canvas);
        _ = layOut(canvas, .draw);
        _ = win32.GdiFlush();

        const area = lines.items[0].area;
        const across = scaled(28);
        const edge_top = area.top + @divTrunc(area.bottom - area.top - scaled(10), 2);
        const right = across - 1;
        const middle = @divTrunc(across, 2);
        const gaps = [_]i32{ @divTrunc(across * 3, 10), @divTrunc(across * 7, 10) };
        const has_whole_bar = style == .plain or style == .filled_corner;
        const has_corners = style == .corner_marks;
        const is_filled = style == .filled_corner;
        const points = [_]struct { across: i32, down: i32, is_drawn: bool }{
            .{ .across = 0, .down = 0, .is_drawn = true },
            .{ .across = right, .down = scaled(3) - 1, .is_drawn = true },
            .{ .across = gaps[0], .down = 0, .is_drawn = has_whole_bar },
            .{ .across = middle, .down = scaled(3) - 1, .is_drawn = !has_corners },
            .{ .across = gaps[1], .down = 0, .is_drawn = has_whole_bar },
            .{ .across = 0, .down = scaled(3), .is_drawn = has_corners },
            .{ .across = right, .down = scaled(3), .is_drawn = has_corners or is_filled },
            .{ .across = right, .down = scaled(8) - 1, .is_drawn = has_corners or is_filled },
            .{ .across = across - scaled(5), .down = scaled(4), .is_drawn = is_filled },
            .{ .across = middle, .down = scaled(3), .is_drawn = false },
            .{ .across = 0, .down = scaled(8), .is_drawn = false },
            .{ .across = right, .down = scaled(10), .is_drawn = false },
        };
        for (points) |point| {
            const row = edge_top + point.down;
            const color = pixels.colors[@intCast(row * size.cx + area.left + point.across)];
            const expected = if (point.is_drawn) blueGreenRed(test_text) else [3]u8{ 0, 0, 0 };
            try std.testing.expectEqualSlices(u8, &expected, color[0..3]);
        }

        // The words start after the gap, and nothing is drawn before them.
        var down = area.top;
        while (down < area.bottom) : (down += 1) {
            const first = down * size.cx + area.left + across;
            const gap = pixels.colors[@intCast(first)..@intCast(first + scaled(5))];
            for (gap) |color| try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0 }, color[0..3]);
        }
        const with_edge = area.right - area.left;
        lines.items[0].style.mark = .{ .frame = style };
        _ = testLayOut(.measure);
        const with_frame = lines.items[0].area.right - lines.items[0].area.left;
        try std.testing.expectEqual(scaled(28 + 5) - scaled(14 + 5), with_edge - with_frame);
    }
}

/// Text as Roc hands it over, kept where it is.
fn testRocText(text: []const u8) abi.RocStr {
    return .{ .bytes = @constCast(text.ptr), .capacity_or_alloc_ptr = 0, .length = text.len };
}

/// A list as Roc hands it over, of elements kept where they are.
fn TestRocList(Element: type) type {
    return struct {
        fn of(elements: []Element) abi.RocList(Element) {
            return .{
                .elements_ptr = elements.ptr,
                .length = elements.len,
                .capacity_or_alloc_ptr = 0,
            };
        }
    };
}

fn testKeyLine(text: []const u8, mark: Mark) abi.HostShow_cardArg0Rows {
    return .{
        .text = testRocText(text),
        .color = test_text,
        .size = 14,
        .bold = true,
        .mark = switch (mark) {
            .dot => .{ .payload = undefined, .tag = .Dot },
            .frame => |style| .{ .payload = .{ .frame = style }, .tag = .Frame },
            .top_edge => |style| .{ .payload = .{ .top_edge = style }, .tag = .TopEdge },
        },
    };
}

test "a card's lines come first, then each row of its key, each line with its own mark" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    var card_lines = [_]abi.HostShow_cardArg0Lines{
        .{ .text = testRocText("What to do next"), .color = test_text, .size = 18, .bold = true },
        .{ .text = testRocText("Point at them"), .color = test_border, .size = 16, .bold = false },
    };
    var framed = [_]abi.HostShow_cardArg0Rows{
        testKeyLine("2 to sell", .{ .frame = .plain }),
        testKeyLine("1 to keep, may change", .{ .frame = .dashed }),
        testKeyLine("1 to stash, not checked", .{ .frame = .corner_marks }),
        testKeyLine("1 to wear now", .{ .frame = .filled_corner }),
    };
    var edges = [_]abi.HostShow_cardArg0Rows{
        testKeyLine("= settled", .{ .top_edge = .plain }),
        testKeyLine("= may change", .{ .top_edge = .dashed }),
        testKeyLine("= not checked", .{ .top_edge = .corner_marks }),
        testKeyLine("= do now", .{ .top_edge = .filled_corner }),
    };
    var dotted = [_]abi.HostShow_cardArg0Rows{testKeyLine("3 to use", .dot)};
    var rows = [_]abi.RocList(abi.HostShow_cardArg0Rows){
        TestRocList(abi.HostShow_cardArg0Rows).of(&framed),
        TestRocList(abi.HostShow_cardArg0Rows).of(&edges),
        TestRocList(abi.HostShow_cardArg0Rows).of(&dotted),
    };
    addCardLines(.{
        .lines = TestRocList(abi.HostShow_cardArg0Lines).of(&card_lines),
        .outlines = .empty(),
        .rows = TestRocList(abi.RocList(abi.HostShow_cardArg0Rows)).of(&rows),
        .background = test_background,
        .border = test_border,
        .seconds = 5,
    });

    const card_line_count = card_lines.len;
    const row_line_count = framed.len + edges.len + dotted.len;
    try std.testing.expectEqual(card_line_count + row_line_count, lines.items.len);
    for (card_lines, lines.items[0..card_line_count]) |given, added| {
        try expectTextOf(given.text, added);
        const expected: LineStyle = .{
            .color = given.color,
            .size = given.size,
            .is_bold = given.bold,
        };
        try std.testing.expectEqual(expected, added.style);
    }
    var added_lines = lines.items[card_line_count..];
    for (rows) |row| {
        for (row.items(), added_lines[0..row.len()], 0..) |given, added, index| {
            try expectTextOf(given.text, added);
            const expected: LineStyle = .{
                .color = given.color,
                .size = given.size,
                .is_bold = given.bold,
                .mark = switch (given.mark.tag) {
                    .Dot => .dot,
                    .Frame => .{ .frame = given.mark.payload.frame },
                    .TopEdge => .{ .top_edge = given.mark.payload.top_edge },
                },
                .starts_row = index == 0,
            };
            try std.testing.expectEqual(expected, added.style);
        }
        added_lines = added_lines[row.len()..];
    }
}

fn expectTextOf(given: abi.RocStr, added: Line) !void {
    const text = try std.unicode.utf16LeToUtf8Alloc(std.testing.allocator, added.text);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings(given.asSlice(), text);
}

test "a mark goes to the next row with its words, which stay on one line" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    const words = "= not checked";
    try addLine(words, test_row_line);
    _ = testLayOut(.measure);
    const alone = lines.items[0].area;

    clear();
    try addLine("12 to disenchant, 3 to sell", test_row_line);
    try addLine(words, test_row_line);
    const canvas = win32.CreateCompatibleDC(null);
    defer _ = win32.DeleteDC(canvas);
    const size: win32.SIZE = .{ .cx = scaled(width), .cy = layOut(canvas, .measure) };
    const pixels = drawingSurface(canvas, size) orelse return error.NoSurface;
    defer pixels.free(canvas);
    _ = layOut(canvas, .draw);
    _ = win32.GdiFlush();

    const above = lines.items[0].area;
    const area = lines.items[1].area;
    try std.testing.expect(area.top >= above.bottom);
    try std.testing.expectEqual(alone.left, area.left);
    try std.testing.expectEqual(alone.right, area.right);
    try std.testing.expectEqual(alone.bottom - alone.top, area.bottom - area.top);

    const side = scaled(mark_size);
    const mark_top = area.top + @divTrunc(area.bottom - area.top - side, 2);
    const mark_corner = pixels.colors[@intCast(mark_top * size.cx + area.left)];
    try std.testing.expectEqualSlices(u8, &blueGreenRed(test_text), mark_corner[0..3]);

    var has_words = false;
    var down = area.top;
    while (down < area.bottom) : (down += 1) {
        var across = area.left + side + scaled(mark_gap);
        while (across < area.right) : (across += 1) {
            const color = pixels.colors[@intCast(down * size.cx + across)];
            has_words = has_words or !std.mem.eql(u8, color[0..3], &.{ 0, 0, 0 });
        }
    }
    try std.testing.expect(has_words);
}

test "opening leaves nothing behind when the outlines' window can't be made" {
    windows_left = 1;
    const hook = win32.SetWindowsHookExW(
        win32.WH_CBT,
        &refuseWindowsPastLimit,
        null,
        win32.GetCurrentThreadId(),
    ) orelse return error.HookNotSet;
    const opened = open(std.testing.allocator, "");
    _ = win32.UnhookWindowsHookEx(hook);
    defer closeAfterTest();

    try std.testing.expectError(error.WindowNotCreated, opened);
    try std.testing.expectEqual(null, handle);
    var class = std.mem.zeroes(win32.WNDCLASSEXW);
    class.cbSize = @sizeOf(win32.WNDCLASSEXW);
    const instance = win32.GetModuleHandleW(null);
    try std.testing.expectEqual(0, win32.GetClassInfoExW(instance, class_name, &class));
}

test "closing forgets the card's window and the outlines' window" {
    try open(std.testing.allocator, "");
    close();
    try std.testing.expectEqual(null, handle);
    try std.testing.expectEqual(null, outline_handle);
}

test "a picture that can't be put on a canvas isn't kept" {
    const held_before = drawingObjects();
    try std.testing.expect(drawingSurface(null, .{ .cx = 40, .cy = 30 }) == null);
    try std.testing.expectEqual(held_before, drawingObjects());
}

test "showing the card, the sign and the outlines again and again holds no more drawing objects" {
    try open(std.testing.allocator, "");
    defer closeAfterTest();
    try addLine("Wear this", test_line);
    try addLine("2 to sell", test_row_line);
    for (every_style) |style| try addOutline(.{
        .area = .{ .left = -30000, .top = -30000, .right = -29900, .bottom = -29900 },
        .color = test_border,
        .style = style,
    });
    card_background = test_background;
    const presses = struct {
        fn showEach() void {
            for ([_]bool{ true, false }) |is_sign| {
                shows_sign = is_sign;
                present(out_of_sight);
                showOutlines();
                hide();
            }
        }
    };
    for ([_]bool{ false, true }) |is_solid| {
        if (is_solid) drawSolidFromNowOn();
        presses.showEach();
        const held_before = drawingObjects();
        for (0..20) |_| presses.showEach();
        try std.testing.expectEqual(held_before, drawingObjects());
    }
}

test "a pressed shortcut is told from the id Windows gives back" {
    const shortcut: Shortcut = .{ .modifiers = 6, .key = 0x44 };
    try std.testing.expectEqual(shortcut, shortcutOf(@intCast(shortcutId(shortcut))));
}

test "text handed to the clipboard reads back the same, accents and all" {
    const search = "\"s: (wa|sc)\" \"all spell skills|café\"";
    const memory = try clipboardMemory(search);
    defer _ = win32.GlobalFree(memory);
    const read_back = try textIn(std.testing.allocator, memory);
    defer std.testing.allocator.free(read_back);
    try std.testing.expectEqualStrings(search, read_back);
}
