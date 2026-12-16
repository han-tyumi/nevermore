//! The card and the outlines on Windows: on top, see-through to clicks, and never focused.
const std = @import("std");

const Handle = ?*anyopaque;
const Point = extern struct { x: i32, y: i32 };
pub const Rect = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const Message = extern struct { window: Handle, id: u32, w: usize, l: isize, time: u32, point: Point };
const PaintInfo = extern struct { canvas: Handle, erase: i32, area: Rect, restore: i32, update: i32, reserved: [32]u8 };
const WindowProcedure = *const fn (Handle, u32, usize, isize) callconv(.winapi) isize;
const WindowClass = extern struct {
    size: u32 = @sizeOf(WindowClass),
    style: u32 = 0,
    procedure: WindowProcedure,
    class_extra: i32 = 0,
    window_extra: i32 = 0,
    instance: Handle,
    icon: Handle = null,
    cursor: Handle = null,
    background: Handle = null,
    menu_name: ?[*:0]const u16 = null,
    name: [*:0]const u16,
    small_icon: Handle = null,
};

extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) Handle;
extern "kernel32" fn GlobalLock(Handle) callconv(.winapi) ?[*:0]const u16;
extern "kernel32" fn GlobalUnlock(Handle) callconv(.winapi) i32;
extern "kernel32" fn Sleep(u32) callconv(.winapi) void;
extern "user32" fn SetProcessDpiAwarenessContext(isize) callconv(.winapi) i32;
extern "user32" fn GetDpiForWindow(Handle) callconv(.winapi) u32;
extern "user32" fn RegisterClassExW(*const WindowClass) callconv(.winapi) u16;
extern "user32" fn CreateWindowExW(u32, [*:0]const u16, [*:0]const u16, u32, i32, i32, i32, i32, Handle, Handle, Handle, ?*anyopaque) callconv(.winapi) Handle;
extern "user32" fn DestroyWindow(Handle) callconv(.winapi) i32;
extern "user32" fn DefWindowProcW(Handle, u32, usize, isize) callconv(.winapi) isize;
extern "user32" fn SetLayeredWindowAttributes(Handle, u32, u8, u32) callconv(.winapi) i32;
extern "user32" fn SetWindowPos(Handle, isize, i32, i32, i32, i32, u32) callconv(.winapi) i32;
extern "user32" fn ShowWindow(Handle, i32) callconv(.winapi) i32;
extern "user32" fn InvalidateRect(Handle, ?*const Rect, i32) callconv(.winapi) i32;
extern "user32" fn UpdateWindow(Handle) callconv(.winapi) i32;
extern "user32" fn GetClientRect(Handle, *Rect) callconv(.winapi) i32;
extern "user32" fn SystemParametersInfoW(u32, u32, ?*anyopaque, u32) callconv(.winapi) i32;
extern "user32" fn GetMessageW(*Message, Handle, u32, u32) callconv(.winapi) i32;
extern "user32" fn DispatchMessageW(*const Message) callconv(.winapi) isize;
extern "user32" fn PostQuitMessage(i32) callconv(.winapi) void;
extern "user32" fn SetTimer(Handle, usize, u32, ?*anyopaque) callconv(.winapi) usize;
extern "user32" fn KillTimer(Handle, usize) callconv(.winapi) i32;
extern "user32" fn RegisterHotKey(Handle, i32, u32, u32) callconv(.winapi) i32;
extern "user32" fn OpenClipboard(Handle) callconv(.winapi) i32;
extern "user32" fn CloseClipboard() callconv(.winapi) i32;
extern "user32" fn GetClipboardData(u32) callconv(.winapi) Handle;
extern "user32" fn GetDC(Handle) callconv(.winapi) Handle;
extern "user32" fn ReleaseDC(Handle, Handle) callconv(.winapi) i32;
extern "user32" fn BeginPaint(Handle, *PaintInfo) callconv(.winapi) Handle;
extern "user32" fn EndPaint(Handle, *const PaintInfo) callconv(.winapi) i32;
extern "user32" fn FillRect(Handle, *const Rect, Handle) callconv(.winapi) i32;
extern "user32" fn DrawTextW(Handle, [*]const u16, i32, *Rect, u32) callconv(.winapi) i32;
extern "user32" fn SetWindowRgn(Handle, Handle, i32) callconv(.winapi) i32;
extern "gdi32" fn CombineRgn(Handle, Handle, Handle, i32) callconv(.winapi) i32;
extern "gdi32" fn CreateRectRgn(i32, i32, i32, i32) callconv(.winapi) Handle;
extern "gdi32" fn CreateSolidBrush(u32) callconv(.winapi) Handle;
extern "gdi32" fn CreateFontW(i32, i32, i32, i32, i32, u32, u32, u32, u32, u32, u32, u32, u32, [*:0]const u16) callconv(.winapi) Handle;
extern "gdi32" fn SelectObject(Handle, Handle) callconv(.winapi) Handle;
extern "gdi32" fn DeleteObject(Handle) callconv(.winapi) i32;
extern "gdi32" fn SetTextColor(Handle, u32) callconv(.winapi) u32;
extern "gdi32" fn SetBkMode(Handle, i32) callconv(.winapi) i32;
extern "dwmapi" fn DwmFlush() callconv(.winapi) i32;
extern "dwmapi" fn DwmSetWindowAttribute(Handle, u32, *const anyopaque, u32) callconv(.winapi) i32;

const layered = 0x80000;
const click_through = 0x20;
const topmost = 0x8;
const tool_window = 0x80;
const no_activate = 0x08000000;
const popup = 0x80000000;

const wm_close = 0x10;
const wm_paint = 0xF;
const wm_erase_background = 0x14;
const wm_timer = 0x113;
const wm_hotkey = 0x312;

const draw_wrapped = 0x10 | 0x800;
const draw_measure_only = 0x400;

const hide_timer = 1;
const opacity = 238;
const width = 340;
const margin = 24;
const padding = 16;
const line_gap = 5;
const outline_thickness = 3;

const LineStyle = struct { color: u32, size: u32, bold: bool };
const Line = struct { text: []const u16, style: LineStyle };
const Outline = struct { area: Rect, color: u32 };
const CardStyle = struct { background: u32, border: u32, seconds: u32 };

var handle: Handle = null;
var outline_handle: Handle = null;
var card_memory: std.heap.ArenaAllocator = undefined;
var lines: std.ArrayList(Line) = .empty;
var outlines: std.ArrayList(Outline) = .empty;
var card_background: u32 = 0;

pub fn open(allocator: std.mem.Allocator, title: []const u8) !void {
    card_memory = .init(allocator);

    const per_monitor_aware = -4;
    _ = SetProcessDpiAwarenessContext(per_monitor_aware);

    const instance = GetModuleHandleW(null);
    const class_name = std.unicode.utf8ToUtf16LeStringLiteral("RocOverlay");
    if (RegisterClassExW(&.{ .procedure = &handleMessage, .instance = instance, .name = class_name }) == 0) return error.ClassNotRegistered;

    const wide_title = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(wide_title);
    for ([_]*Handle{ &handle, &outline_handle }) |created| {
        const extended_style = layered | click_through | topmost | tool_window | no_activate;
        created.* = CreateWindowExW(extended_style, class_name, wide_title, popup, 0, 0, width, width, null, null, instance, null) orelse return error.WindowNotCreated;
        _ = SetLayeredWindowAttributes(created.*, 0, opacity, 0x2);
    }

    const corner_attribute = 33;
    const rounded: u32 = 2;
    _ = DwmSetWindowAttribute(handle, corner_attribute, &rounded, @sizeOf(u32));
}

pub fn close() void {
    if (handle == null) return;
    _ = DestroyWindow(handle);
    _ = DestroyWindow(outline_handle);
    handle = null;
    card_memory.deinit();
}

pub fn requestClose() void {
    PostQuitMessage(0);
}

pub fn registerShortcut(id: u32, modifiers: u32, key: u32) bool {
    const no_repeat = 0x4000;
    return RegisterHotKey(handle, @intCast(id), modifiers | no_repeat, key) != 0;
}

/// Takes everything off the screen at once, so it can't cover what's being read.
pub fn hide() void {
    _ = KillTimer(handle, hide_timer);
    _ = ShowWindow(handle, 0);
    _ = ShowWindow(outline_handle, 0);
    _ = DwmFlush();
}

/// Waits for a shortcut, keeping the card drawn and hiding it on time. Null means the window closed.
pub fn nextShortcut() ?u32 {
    var message: Message = undefined;
    while (GetMessageW(&message, null, 0, 0) > 0) {
        if (message.id == wm_hotkey) return @intCast(message.w);
        _ = DispatchMessageW(&message);
    }
    return null;
}

pub fn clipboardText(allocator: std.mem.Allocator) ![]u8 {
    // Another program may be holding the clipboard for a moment.
    var attempts: u32 = 0;
    while (OpenClipboard(handle) == 0) : (attempts += 1) {
        if (attempts == 10) return error.ClipboardBusy;
        Sleep(10);
    }
    defer _ = CloseClipboard();

    const unicode_text = 13;
    const data = GetClipboardData(unicode_text) orelse return error.NoText;
    const text = GlobalLock(data) orelse return error.NoText;
    defer _ = GlobalUnlock(data);
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(text));
}

pub fn clear() void {
    lines = .empty;
    outlines = .empty;
    _ = card_memory.reset(.retain_capacity);
}

pub fn addLine(text: []const u8, style: LineStyle) !void {
    const memory = card_memory.allocator();
    try lines.append(memory, .{ .text = try std.unicode.utf8ToUtf16LeAlloc(memory, text), .style = style });
}

pub fn addOutline(outline: Outline) !void {
    try outlines.append(card_memory.allocator(), outline);
}

pub fn show(style: CardStyle) void {
    card_background = style.background;
    const border_attribute = 34;
    const border = windowsColor(style.border);
    _ = DwmSetWindowAttribute(handle, border_attribute, &border, @sizeOf(u32));

    const canvas = GetDC(handle);
    const height = layOut(canvas, .measure);
    _ = ReleaseDC(handle, canvas);

    var work_area: Rect = undefined;
    const get_work_area = 0x30;
    _ = SystemParametersInfoW(get_work_area, 0, &work_area, 0);
    const top = work_area.top + scaled(margin);
    const corner: Rect = .{ .left = work_area.right - scaled(width + margin), .top = top, .right = work_area.right - scaled(margin), .bottom = top + height };
    place(handle, besideOutlines(corner, work_area));
    showOutlines();
    _ = SetTimer(handle, hide_timer, style.seconds * 1000, null);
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
        _ = ShowWindow(outline_handle, 0);
        return;
    }
    const bounds = outlineBounds();
    const shape = CreateRectRgn(0, 0, 0, 0);
    for (outlines.items) |outline| {
        const area = within(bounds, outline.area);
        const thickness = scaled(outline_thickness);
        const ring = CreateRectRgn(area.left, area.top, area.right, area.bottom);
        defer _ = DeleteObject(ring);
        const hole = CreateRectRgn(area.left + thickness, area.top + thickness, area.right - thickness, area.bottom - thickness);
        defer _ = DeleteObject(hole);
        const join = 2;
        const cut_out = 4;
        _ = CombineRgn(ring, ring, hole, cut_out);
        _ = CombineRgn(shape, shape, ring, join);
    }

    // Windows frees the shape once it's in use.
    if (SetWindowRgn(outline_handle, shape, 0) == 0) _ = DeleteObject(shape);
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
fn place(window: Handle, area: Rect) void {
    const always_on_top = -1;
    const no_activate_and_show = 0x10 | 0x40;
    _ = SetWindowPos(window, always_on_top, area.left, area.top, area.right - area.left, area.bottom - area.top, no_activate_and_show);
    _ = InvalidateRect(window, null, 0);
    _ = UpdateWindow(window);
}

fn handleMessage(window: Handle, message: u32, w: usize, l: isize) callconv(.winapi) isize {
    switch (message) {
        wm_paint => {
            var info: PaintInfo = undefined;
            const canvas = BeginPaint(window, &info);
            defer _ = EndPaint(window, &info);
            if (window == outline_handle) drawOutlines(canvas) else drawCard(canvas);
            return 0;
        },
        wm_erase_background => return 1,
        wm_timer => {
            hide();
            return 0;
        },
        wm_close => {
            PostQuitMessage(0);
            return 0;
        },
        else => return DefWindowProcW(window, message, w, l),
    }
}

fn drawOutlines(canvas: Handle) void {
    if (outlines.items.len == 0) return;
    const bounds = outlineBounds();
    for (outlines.items) |outline| fill(canvas, within(bounds, outline.area), outline.color);
}

fn drawCard(canvas: Handle) void {
    var area: Rect = undefined;
    _ = GetClientRect(handle, &area);
    fill(canvas, area, card_background);
    _ = layOut(canvas, .draw);
}

fn fill(canvas: Handle, area: Rect, color: u32) void {
    const brush = CreateSolidBrush(windowsColor(color));
    defer _ = DeleteObject(brush);
    _ = FillRect(canvas, &area, brush);
}

/// Places the lines from top to bottom, wrapping long ones, and returns the card's height.
fn layOut(canvas: Handle, mode: enum { measure, draw }) i32 {
    const transparent = 1;
    _ = SetBkMode(canvas, transparent);
    var top = scaled(padding);
    for (lines.items) |line| {
        const regular_weight = 400;
        const bold_weight = 700;
        const clear_type = 5;
        const weight: i32 = if (line.style.bold) bold_weight else regular_weight;
        const font = CreateFontW(-scaled(@intCast(line.style.size)), 0, 0, 0, weight, 0, 0, 0, 1, 0, 0, clear_type, 0, std.unicode.utf8ToUtf16LeStringLiteral("Segoe UI"));
        defer _ = DeleteObject(font);
        const previous_font = SelectObject(canvas, font);
        defer _ = SelectObject(canvas, previous_font);

        var area: Rect = .{ .left = scaled(padding), .top = top, .right = scaled(width - padding), .bottom = top };
        const length: i32 = @intCast(line.text.len);
        _ = DrawTextW(canvas, line.text.ptr, length, &area, draw_wrapped | draw_measure_only);
        if (mode == .draw) {
            _ = SetTextColor(canvas, windowsColor(line.style.color));
            _ = DrawTextW(canvas, line.text.ptr, length, &area, draw_wrapped);
        }
        top = area.bottom + scaled(line_gap);
    }
    return top - scaled(line_gap) + scaled(padding);
}

fn scaled(pixels: i32) i32 {
    const normal_dpi = 96;
    return @divTrunc(pixels * @as(i32, @intCast(GetDpiForWindow(handle))), normal_dpi);
}

/// Windows stores colours as blue, green, red.
fn windowsColor(color: u32) u32 {
    return @byteSwap(color) >> 8;
}
