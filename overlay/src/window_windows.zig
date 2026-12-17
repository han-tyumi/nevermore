//! The card and the outlines on Windows: on top, see-through to clicks, and never focused.
const std = @import("std");
const win32 = @import("win32").everything;
const held_shortcuts = @import("holds.zig");
const keys = @import("keys_windows.zig");
const menu = @import("menu_windows.zig");

pub const Rect = win32.RECT;

const class_name = std.unicode.utf8ToUtf16LeStringLiteral("RocOverlay");
const hide_timer = 1;
const hold_timer = 2;
const hold_check_milliseconds = 15;

/// A key let go this soon after the card shows was held until it came, not to keep it up.
const longest_tap_milliseconds = 500;

const longest_close_milliseconds = 10000;
const opacity = 238;
const width = 340;
const margin = 24;
const padding = 16;
const line_gap = 5;
const outline_thickness = 3;

/// The sign that a press was noticed is a row of dots.
const sign_dots = 3;
const sign_dot_size = 4;
const sign_dot_gap = 6;
const sign_padding = 10;
const sign_background = 0x101010;
const sign_color = 0xa0a0a0;

const LineStyle = struct { color: u32, size: u32, bold: bool };
const Line = struct { text: [:0]const u16, style: LineStyle };
const Outline = struct { area: Rect, color: u32 };
const CardStyle = struct { background: u32, border: u32, seconds: u32 };
pub const Shortcut = held_shortcuts.Shortcut;
const Choice = union(enum) { shortcut: struct { keys: Shortcut, is_double: bool }, menu_entry: u32, no_second_press };

/// Posted when it's too late for the second press of a double one.
const double_press_over = win32.WM_APP + 2;

var handle: ?win32.HWND = null;
var outline_handle: ?win32.HWND = null;
var card_memory: std.heap.ArenaAllocator = undefined;
var lines: std.ArrayList(Line) = .empty;
var outlines: std.ArrayList(Outline) = .empty;
var card_background: u32 = 0;
var card_milliseconds: u32 = 0;
var card_shown_at: u64 = 0;

/// Whether the card's window has the sign in it instead.
var shows_sign = false;

var hold_buffer: [8]held_shortcuts.Hold = undefined;
var holds: std.ArrayList(held_shortcuts.Hold) = .initBuffer(&hold_buffer);

/// The last press, for as long as it can become a double one, and the thread that watches for that.
var double: held_shortcuts.DoublePress = undefined;
var double_watcher: ?std.Thread = null;
var stops_watching: std.atomic.Value(bool) = .init(false);

/// The last shortcut, unless something from the menu came after it, and the one that keeps the card
/// up while it's held.
var last_shortcut: ?Shortcut = null;
var card_holder: ?Shortcut = null;

/// Replaces the one this program has open. Without a title, it isn't counted as open by others.
pub fn open(allocator: std.mem.Allocator, title: []const u8) !void {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    if (title.len > 0 and win32.FindWindowW(class_name, wide_title) != null) return error.AlreadyOpen;

    close();
    card_memory = .init(allocator);

    // Before Windows 11 24H2, opening it outside a terminal gives it a console of its own.
    var console_users: [2]u32 = undefined;
    if (win32.GetConsoleProcessList(&console_users, console_users.len) == 1) _ = win32.FreeConsole();

    _ = win32.SetProcessDpiAwarenessContext(win32.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

    const instance = win32.GetModuleHandleW(null);
    var class = std.mem.zeroes(win32.WNDCLASSEXW);
    class.cbSize = @sizeOf(win32.WNDCLASSEXW);
    class.lpfnWndProc = &handleMessage;
    class.hInstance = instance;
    class.lpszClassName = class_name;
    if (win32.RegisterClassExW(&class) == 0) return error.ClassNotRegistered;

    for ([_]*?win32.HWND{ &handle, &outline_handle }) |created| {
        const see_through_to_clicks: win32.WINDOW_EX_STYLE = .{ .LAYERED = 1, .TRANSPARENT = 1, .TOPMOST = 1, .TOOLWINDOW = 1, .NOACTIVATE = 1 };
        created.* = win32.CreateWindowExW(see_through_to_clicks, class_name, wide_title, win32.WS_POPUP, 0, 0, width, width, null, null, instance, null) orelse return error.WindowNotCreated;
        _ = win32.SetLayeredWindowAttributes(created.*, .black, opacity, win32.LWA_ALPHA);
    }

    const corners = win32.DWMWCP_ROUND;
    _ = win32.DwmSetWindowAttribute(handle, win32.DWMWA_WINDOW_CORNER_PREFERENCE, &corners, @sizeOf(@TypeOf(corners)));
}

pub fn close() void {
    if (handle == null) return;
    forgetDouble();
    menu.close();
    _ = win32.DestroyWindow(handle);
    _ = win32.DestroyWindow(outline_handle);
    _ = win32.UnregisterClassW(class_name, win32.GetModuleHandleW(null));
    handle = null;
    card_memory.deinit();
}

/// Asks the overlay with this title in another program to close, and waits until it's gone.
pub fn closeOther(allocator: std.mem.Allocator, title: []const u8) !void {
    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    const other = win32.FindWindowW(class_name, wide_title) orelse return error.NotRunning;
    var process_id: u32 = 0;
    _ = win32.GetWindowThreadProcessId(other, &process_id);
    const process = win32.OpenProcess(.{ .SYNCHRONIZE = 1 }, 0, process_id) orelse return error.StillRunning;
    defer _ = win32.CloseHandle(process);
    if (win32.PostMessageW(other, win32.WM_CLOSE, 0, 0) == 0) return error.StillRunning;
    if (win32.WaitForSingleObject(process, longest_close_milliseconds) != win32.WAIT_OBJECT_0) return error.StillRunning;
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

/// The modifiers and the key each fit in a byte.
fn shortcutId(shortcut: Shortcut) i32 {
    return @intCast(shortcut.modifiers << 8 | shortcut.key);
}

pub fn showIcon(allocator: std.mem.Allocator, tooltip: []const u8) !void {
    try menu.showIcon(allocator, handle, tooltip);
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

pub fn isCardUp() bool {
    return win32.IsWindowVisible(handle) != 0 and !shows_sign;
}

/// Waits for a new press of a shortcut or a menu entry, keeping the card drawn and hiding it once its
/// time is up or its shortcut is let go. Only the given shortcuts can be pressed twice. Null means the
/// window closed.
pub fn nextChoice(can_double: []const Shortcut) ?Choice {
    menu.leaveFront();
    if (isPressedTwice()) return secondPress();
    if (shows_sign) hide();
    var message: win32.MSG = undefined;
    while (win32.GetMessageW(&message, null, 0, 0) > 0) {
        if (message.message == win32.WM_HOTKEY) {
            const shortcut: Shortcut = .{ .modifiers = @intCast(message.wParam >> 8), .key = @intCast(message.wParam & 0xFF) };
            const pressed_at = timeOf(message);
            switch (held_shortcuts.kindOf(&holds, if (double_watcher != null) &double else null, shortcut, pressed_at)) {
                .repeated => continue,
                .second => return secondPress(),
                .new => {},
            }
            _ = win32.SetTimer(handle, hold_timer, hold_check_milliseconds, null);
            last_shortcut = shortcut;
            forgetDouble();
            for (can_double) |other| {
                if (std.meta.eql(other, shortcut)) watchForDouble(shortcut, pressed_at);
            }
            return .{ .shortcut = .{ .keys = shortcut, .is_double = false } };
        }
        if (message.message == double_press_over) return .no_second_press;
        if (message.message == menu.entry_picked) {
            last_shortcut = null;
            return .{ .menu_entry = @intCast(message.wParam) };
        }
        _ = win32.DispatchMessageW(&message);
    }
    return null;
}

/// Whether the last shortcut has been pressed again since, which makes it a double press.
pub fn isPressedTwice() bool {
    return double_watcher != null and double.has_second.load(.acquire);
}

/// Whether the last press is or can still become a double one.
pub fn canBeDouble() bool {
    return isPressedTwice() or (double_watcher != null and !double.isTooLate(win32.GetTickCount64()));
}

fn secondPress() Choice {
    const shortcut = double.shortcut;
    forgetDouble();
    _ = win32.SetTimer(handle, hold_timer, hold_check_milliseconds, null);
    last_shortcut = shortcut;
    return .{ .shortcut = .{ .keys = shortcut, .is_double = true } };
}

/// Without a thread for it, the press just can't become a double one.
fn watchForDouble(shortcut: Shortcut, pressed_at: u64) void {
    double = .of(shortcut, pressed_at);
    stops_watching.store(false, .release);
    double_watcher = std.Thread.spawn(.{}, watchDouble, .{}) catch null;
}

fn forgetDouble() void {
    const watcher = double_watcher orelse return;
    stops_watching.store(true, .release);
    watcher.join();
    double_watcher = null;
}

fn watchDouble() void {
    defer _ = win32.PostMessageW(handle, double_press_over, 0, 0);

    // Reading keeps every core busy for a moment, and a hold mustn't look like two presses.
    _ = win32.SetThreadPriority(win32.GetCurrentThread(), win32.THREAD_PRIORITY_HIGHEST);
    const ticker: keys.Ticker = keys.Ticker.start() catch return;
    defer ticker.stop();
    while (!stops_watching.load(.acquire) and !double.has_second.load(.acquire)) {
        const is_down = keys.isDown(double.shortcut.key);

        // Asking for the time afterwards can only make the key seem to be up for less long.
        const now = win32.GetTickCount64();
        if (double.isTooLate(now)) return;
        double.check(now, is_down);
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
    while (win32.IsWindowVisible(handle) != 0 and win32.GetMessageW(&message, null, 0, 0) > 0) _ = win32.DispatchMessageW(&message);
}

pub fn clipboardText(allocator: std.mem.Allocator) ![]u8 {
    // Another program may be holding the clipboard for a moment.
    var attempts: u32 = 0;
    while (win32.OpenClipboard(handle) == 0) : (attempts += 1) {
        if (attempts == 10) return error.ClipboardBusy;
        win32.Sleep(10);
    }
    defer _ = win32.CloseClipboard();

    const data = win32.GetClipboardData(@backingInt(win32.CF_UNICODETEXT)) orelse return error.NoText;
    const memory: isize = @bitCast(@intFromPtr(data));
    const text: [*:0]const u16 = @ptrCast(@alignCast(win32.GlobalLock(memory) orelse return error.NoText));
    defer _ = win32.GlobalUnlock(memory);
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(text));
}

pub fn clear() void {
    lines = .empty;
    outlines = .empty;
    _ = card_memory.reset(.retain_capacity);
}

pub fn addLine(text: []const u8, style: LineStyle) !void {
    const memory = card_memory.allocator();
    try lines.append(memory, .{ .text = try std.unicode.utf8ToUtf16LeAllocZ(memory, text), .style = style });
}

pub fn addOutline(outline: Outline) !void {
    try outlines.append(card_memory.allocator(), outline);
}

/// Shows that a press was noticed, where the card will be. Reading keeps this thread from drawing
/// anything else, so this waits until the sign is on the screen.
pub fn showSign() void {
    shows_sign = true;
    setBorder(sign_background);
    const work_area = moveToMonitorInFront();
    const top = work_area.top + scaled(margin);
    const right = work_area.right - scaled(margin);
    const dots_width = sign_dots * (sign_dot_size + sign_dot_gap) - sign_dot_gap;
    place(handle, .{ .left = right - scaled(dots_width + 2 * sign_padding), .top = top, .right = right, .bottom = top + scaled(sign_dot_size + 2 * sign_padding) });
    _ = win32.DwmFlush();
}

pub fn show(style: CardStyle) void {
    shows_sign = false;
    card_background = style.background;
    setBorder(style.border);

    const work_area = moveToMonitorInFront();
    const canvas = win32.GetDC(handle);
    const height = layOut(canvas, .measure);
    _ = win32.ReleaseDC(handle, canvas);

    const top = work_area.top + scaled(margin);
    const corner: Rect = .{ .left = work_area.right - scaled(width + margin), .top = top, .right = work_area.right - scaled(margin), .bottom = top + height };
    place(handle, besideOutlines(corner, work_area));
    showOutlines();
    card_milliseconds = style.seconds * 1000;
    card_shown_at = win32.GetTickCount64();
    card_holder = last_shortcut;
    if (card_holder == null) hideAfter(card_milliseconds) else _ = win32.KillTimer(handle, hide_timer);
}

/// Moves the card's window to the monitor with the window in front, which is the game's right after a
/// press, and returns the part of it the taskbar leaves free. Sizes go by the scale of the monitor the
/// card is on, so this comes before measuring anything.
fn moveToMonitorInFront() Rect {
    const monitor = win32.MonitorFromWindow(win32.GetForegroundWindow(), win32.MONITOR_DEFAULTTOPRIMARY);
    var info = std.mem.zeroes(win32.MONITORINFO);
    info.cbSize = @sizeOf(win32.MONITORINFO);
    _ = win32.GetMonitorInfoW(monitor, &info);
    if (win32.MonitorFromWindow(handle, win32.MONITOR_DEFAULTTOPRIMARY) != monitor) {
        _ = win32.SetWindowPos(handle, null, info.rcWork.left, info.rcWork.top, 0, 0, .{ .NOSIZE = 1, .NOZORDER = 1, .NOACTIVATE = 1 });
    }
    return info.rcWork;
}

fn setBorder(color: u32) void {
    const border = windowsColor(color);
    _ = win32.DwmSetWindowAttribute(handle, win32.DWMWA_BORDER_COLOR, &border, @sizeOf(@TypeOf(border)));
}

fn hideAfter(milliseconds: u32) void {
    card_holder = null;
    _ = win32.SetTimer(handle, hide_timer, milliseconds, null);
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
    if (shown_for < longest_tap_milliseconds) hideAfter(card_milliseconds -| @as(u32, @intCast(shown_for))) else hide();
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
    return one.left < other.right and other.left < one.right and one.top < other.bottom and other.top < one.bottom;
}

/// The outlines share a window that's cut to their shape, so there's nothing between them.
fn showOutlines() void {
    if (outlines.items.len == 0) {
        _ = win32.ShowWindow(outline_handle, win32.SW_HIDE);
        return;
    }
    const bounds = outlineBounds();
    const shape = win32.CreateRectRgn(0, 0, 0, 0);
    for (outlines.items) |outline| {
        const area = within(bounds, outline.area);
        const thickness = scaled(outline_thickness);
        const ring = win32.CreateRectRgn(area.left, area.top, area.right, area.bottom);
        defer _ = win32.DeleteObject(ring);
        const hole = win32.CreateRectRgn(area.left + thickness, area.top + thickness, area.right - thickness, area.bottom - thickness);
        defer _ = win32.DeleteObject(hole);
        _ = win32.CombineRgn(ring, ring, hole, win32.RGN_DIFF);
        _ = win32.CombineRgn(shape, shape, ring, win32.RGN_OR);
    }

    // Windows frees the shape once it's in use.
    if (win32.SetWindowRgn(outline_handle, shape, 0) == 0) _ = win32.DeleteObject(shape);
    place(outline_handle, bounds);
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

/// Measures an area from the top left corner of another.
fn within(bounds: Rect, area: Rect) Rect {
    return .{ .left = area.left - bounds.left, .top = area.top - bounds.top, .right = area.right - bounds.left, .bottom = area.bottom - bounds.top };
}

/// Shows a window somewhere, newly drawn.
fn place(window: ?win32.HWND, area: Rect) void {
    _ = win32.SetWindowPos(window, win32.HWND_TOPMOST, area.left, area.top, area.right - area.left, area.bottom - area.top, .{ .NOACTIVATE = 1, .SHOWWINDOW = 1 });
    _ = win32.InvalidateRect(window, null, 0);
    _ = win32.UpdateWindow(window);
}

fn handleMessage(window: win32.HWND, message: u32, w: win32.WPARAM, l: win32.LPARAM) callconv(.winapi) win32.LRESULT {
    switch (message) {
        win32.WM_PAINT => {
            var info: win32.PAINTSTRUCT = undefined;
            const canvas = win32.BeginPaint(window, &info);
            defer _ = win32.EndPaint(window, &info);
            if (window == outline_handle) drawOutlines(canvas) else if (shows_sign) drawSign(canvas) else drawCard(canvas);
            return 0;
        },
        win32.WM_ERASEBKGND => return 1,
        win32.WM_TIMER => {
            if (w == hold_timer) checkHolds() else hide();
            return 0;
        },
        win32.WM_CLOSE => {
            // An open menu would keep waiting for a choice.
            _ = win32.EndMenu();
            win32.PostQuitMessage(0);
            return 0;
        },
        else => {
            if (window == handle and menu.handleMessage(message, w, l)) return 0;
            return win32.DefWindowProcW(window, message, w, l);
        },
    }
}

fn drawOutlines(canvas: ?win32.HDC) void {
    if (outlines.items.len == 0) return;
    const bounds = outlineBounds();
    for (outlines.items) |outline| fill(canvas, within(bounds, outline.area), outline.color);
}

fn drawSign(canvas: ?win32.HDC) void {
    var area: Rect = undefined;
    _ = win32.GetClientRect(handle, &area);
    fill(canvas, area, sign_background);
    for (0..sign_dots) |index| {
        const left = scaled(sign_padding + @as(i32, @intCast(index)) * (sign_dot_size + sign_dot_gap));
        const top = scaled(sign_padding);
        fill(canvas, .{ .left = left, .top = top, .right = left + scaled(sign_dot_size), .bottom = top + scaled(sign_dot_size) }, sign_color);
    }
}

fn drawCard(canvas: ?win32.HDC) void {
    var area: Rect = undefined;
    _ = win32.GetClientRect(handle, &area);
    fill(canvas, area, card_background);
    _ = layOut(canvas, .draw);
}

fn fill(canvas: ?win32.HDC, area: Rect, color: u32) void {
    const brush = win32.CreateSolidBrush(windowsColor(color));
    defer _ = win32.DeleteObject(brush);
    _ = win32.FillRect(canvas, &area, brush);
}

/// Places the lines from top to bottom, wrapping long ones, and returns the card's height.
fn layOut(canvas: ?win32.HDC, mode: enum { measure, draw }) i32 {
    _ = win32.SetBkMode(canvas, win32.TRANSPARENT);
    var top = scaled(padding);
    for (lines.items) |line| {
        const weight: win32.FONT_WEIGHT = if (line.style.bold) .BOLD else .NORMAL;
        const font = win32.CreateFontW(-scaled(@intCast(line.style.size)), 0, 0, 0, @intCast(@backingInt(weight)), 0, 0, 0, @backingInt(win32.DEFAULT_CHARSET), 0, 0, @backingInt(win32.CLEARTYPE_QUALITY), 0, std.unicode.utf8ToUtf16LeStringLiteral("Segoe UI"));
        defer _ = win32.DeleteObject(font);
        const previous_font = win32.SelectObject(canvas, font);
        defer _ = win32.SelectObject(canvas, previous_font);

        var area: Rect = .{ .left = scaled(padding), .top = top, .right = scaled(width - padding), .bottom = top };
        const length: i32 = @intCast(line.text.len);
        _ = win32.DrawTextW(canvas, line.text.ptr, length, &area, .{ .WORDBREAK = 1, .NOPREFIX = 1, .CALCRECT = 1 });
        if (mode == .draw) {
            _ = win32.SetTextColor(canvas, windowsColor(line.style.color));
            _ = win32.DrawTextW(canvas, line.text.ptr, length, &area, .{ .WORDBREAK = 1, .NOPREFIX = 1 });
        }
        top = area.bottom + scaled(line_gap);
    }
    return top - scaled(line_gap) + scaled(padding);
}

fn scaled(pixels: i32) i32 {
    const normal_dpi = 96;
    return @divTrunc(pixels * @as(i32, @intCast(win32.GetDpiForWindow(handle))), normal_dpi);
}

/// Windows stores colours as blue, green, red.
fn windowsColor(color: u32) win32.COLORREF {
    return .fromInt(@byteSwap(color) >> 8);
}
