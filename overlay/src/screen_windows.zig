//! Reads the text shown in a window, with the text recognition built into Windows.
const std = @import("std");
const Rect = @import("window_windows.zig").Rect;

const Allocator = std.mem.Allocator;
const Handle = ?*anyopaque;
const Object = *anyopaque;
const Point = extern struct { x: i32, y: i32 };
const Box = extern struct { left: f32, top: f32, width: f32, height: f32 };
const Guid = extern struct { first: u32, second: u16, third: u16, rest: [8]u8 };

/// Negative heights store the picture from top to bottom.
const BitmapInfo = extern struct {
    size: u32 = 40,
    width: i32,
    height: i32,
    planes: u16 = 1,
    bits: u16 = 32,
    unused: [7]u32 = @splat(0),
};

extern "user32" fn ClientToScreen(Handle, *Point) callconv(.winapi) i32;
extern "user32" fn GetClientRect(Handle, *Rect) callconv(.winapi) i32;
extern "user32" fn GetDC(Handle) callconv(.winapi) Handle;
extern "user32" fn ReleaseDC(Handle, Handle) callconv(.winapi) i32;
extern "gdi32" fn CreateCompatibleDC(Handle) callconv(.winapi) Handle;
extern "gdi32" fn CreateDIBSection(Handle, *const BitmapInfo, u32, *?[*]const [4]u8, Handle, u32) callconv(.winapi) Handle;
extern "gdi32" fn DeleteDC(Handle) callconv(.winapi) i32;
extern "gdi32" fn DeleteObject(Handle) callconv(.winapi) i32;
extern "gdi32" fn GdiFlush() callconv(.winapi) i32;
extern "gdi32" fn SelectObject(Handle, Handle) callconv(.winapi) Handle;
extern "gdi32" fn SetStretchBltMode(Handle, i32) callconv(.winapi) i32;
extern "gdi32" fn StretchBlt(Handle, i32, i32, i32, i32, Handle, i32, i32, i32, i32, u32) callconv(.winapi) i32;
extern "kernel32" fn Sleep(u32) callconv(.winapi) void;
extern "combase" fn RoInitialize(u32) callconv(.winapi) i32;
extern "combase" fn RoGetActivationFactory(Handle, *const Guid, *Handle) callconv(.winapi) i32;
extern "combase" fn WindowsCreateString([*]const u16, u32, *Handle) callconv(.winapi) i32;
extern "combase" fn WindowsDeleteString(Handle) callconv(.winapi) i32;
extern "combase" fn WindowsGetStringRawBuffer(Handle, *u32) callconv(.winapi) ?[*]const u16;

pub const Area = struct { left: u32, top: u32, right: u32, bottom: u32 };
pub const Line = struct { text: []u8, left: u32, top: u32, right: u32, bottom: u32, color: u32 };

/// Small text reads better enlarged, and a fixed height makes every screen size look alike.
const read_height = 3200;
const largest_width = 10000;

/// Text is drawn brighter than this over darker pictures.
const dimmest_text = 90;
const brightest_background = 200;

const longest_wait_milliseconds = 5000;

/// A copy of what a window showed, enlarged for reading.
pub const Picture = struct {
    canvas: Handle,
    bitmap: Handle,
    previous: Handle,
    pixels: []const [4]u8,
    width: usize,

    /// Where it was on the screen.
    source: Rect,

    pub fn of(window: Handle) !Picture {
        var area: Rect = undefined;
        var corner: Point = .{ .x = 0, .y = 0 };
        if (GetClientRect(window, &area) == 0 or ClientToScreen(window, &corner) == 0) return error.WindowGone;
        const screen = GetDC(null);
        defer _ = ReleaseDC(null, screen);
        return copy(screen, .{ .left = corner.x, .top = corner.y, .right = corner.x + area.right, .bottom = corner.y + area.bottom });
    }

    fn copy(source: Handle, area: Rect) !Picture {
        const source_width = area.right - area.left;
        const source_height = area.bottom - area.top;
        if (source_width <= 0 or source_height <= 0) return error.NothingToRead;
        const width: i32 = @min(largest_width, @divTrunc(source_width * read_height, source_height));
        const height: i32 = @divTrunc(source_height * width, source_width);

        const canvas = CreateCompatibleDC(source) orelse return error.OutOfMemory;
        errdefer _ = DeleteDC(canvas);
        var pixels: ?[*]const [4]u8 = null;
        const bitmap = CreateDIBSection(canvas, &.{ .width = width, .height = -height }, 0, &pixels, null, 0) orelse return error.OutOfMemory;
        errdefer _ = DeleteObject(bitmap);
        const previous = SelectObject(canvas, bitmap);
        errdefer _ = SelectObject(canvas, previous);

        const smooth = 4;
        const copy_pixels = 0x00CC0020;
        _ = SetStretchBltMode(canvas, smooth);
        if (StretchBlt(canvas, 0, 0, width, height, source, area.left, area.top, source_width, source_height, copy_pixels) == 0) return error.CaptureFailed;
        _ = GdiFlush();
        return .{ .canvas = canvas, .bitmap = bitmap, .previous = previous, .pixels = pixels.?[0..@intCast(width * height)], .width = @intCast(width), .source = area };
    }

    /// Finds part of the picture on the screen it was taken from.
    pub fn onScreen(picture: Picture, area: Area) Rect {
        const source = picture.source;
        const source_width = source.right - source.left;
        const width: i32 = @intCast(picture.width);
        return .{
            .left = source.left + @divTrunc(@as(i32, @intCast(area.left)) * source_width, width),
            .top = source.top + @divTrunc(@as(i32, @intCast(area.top)) * source_width, width),
            .right = source.left + @divTrunc(@as(i32, @intCast(area.right)) * source_width, width),
            .bottom = source.top + @divTrunc(@as(i32, @intCast(area.bottom)) * source_width, width),
        };
    }

    pub fn free(picture: Picture) void {
        _ = SelectObject(picture.canvas, picture.previous);
        _ = DeleteObject(picture.bitmap);
        _ = DeleteDC(picture.canvas);
    }

    pub fn read(picture: Picture, allocator: Allocator) ![]Line {
        const everything: Area = .{ .left = 0, .top = 0, .right = std.math.maxInt(u32), .bottom = std.math.maxInt(u32) };
        return picture.readShades(allocator, everything, darkOnLight);
    }

    /// Short words that are missed in a whole picture are found when their row is read by itself,
    /// as it was drawn.
    pub fn readArea(picture: Picture, allocator: Allocator, area: Area) ![]Line {
        return picture.readShades(allocator, area, brightness);
    }

    fn readShades(picture: Picture, allocator: Allocator, wanted: Area, shadeOf: *const fn ([4]u8) u8) ![]Line {
        const area: Area = .{
            .left = wanted.left,
            .top = wanted.top,
            .right = @min(wanted.right, picture.width),
            .bottom = @min(wanted.bottom, picture.pixels.len / picture.width),
        };
        if (area.left >= area.right or area.top >= area.bottom) return error.NothingToRead;
        const width = area.right - area.left;
        const shades = try allocator.alloc(u8, @as(usize, width) * (area.bottom - area.top));
        defer allocator.free(shades);
        for (area.top..area.bottom, 0..) |row, index| {
            for (shades[index * width ..][0..width], picture.rowOf(row, area.left, area.right)) |*shade, pixel| shade.* = shadeOf(pixel);
        }
        return recognize(allocator, shades, picture, area);
    }

    /// The average colour of each cell when an area is split into a grid.
    pub fn colorsIn(picture: Picture, allocator: Allocator, area: Area, columns: u32, rows: u32) ![]u32 {
        const height = picture.pixels.len / picture.width;
        if (columns == 0 or rows == 0 or area.right > picture.width or area.bottom > height) return error.NothingToRead;
        if (area.left + columns > area.right or area.top + rows > area.bottom) return error.NothingToRead;
        const colors = try allocator.alloc(u32, @as(usize, columns) * rows);
        for (colors, 0..) |*color, index| {
            const column = index % columns;
            const row = index / columns;
            const width = area.right - area.left;
            const tall = area.bottom - area.top;
            color.* = picture.averageColor(.{
                .left = @intCast(area.left + width * column / columns),
                .top = @intCast(area.top + tall * row / rows),
                .right = @intCast(area.left + width * (column + 1) / columns),
                .bottom = @intCast(area.top + tall * (row + 1) / rows),
            }, 0);
        }
        return colors;
    }

    fn rowOf(picture: Picture, row: usize, left: usize, right: usize) []const [4]u8 {
        return picture.pixels[row * picture.width ..][left..right];
    }

    /// The average of the brightest pixels, which are the insides of the letters.
    fn textColor(picture: Picture, line: Line) u32 {
        var brightest: u32 = 0;
        for (line.top..line.bottom) |row| {
            for (picture.rowOf(row, line.left, line.right)) |pixel| brightest = @max(brightest, brightness(pixel));
        }
        return picture.averageColor(.{ .left = line.left, .top = line.top, .right = line.right, .bottom = line.bottom }, brightest * 4 / 5);
    }

    fn averageColor(picture: Picture, area: Area, dimmest: u32) u32 {
        var totals: [3]u64 = @splat(0);
        var count: u64 = 0;
        for (area.top..area.bottom) |row| {
            for (picture.rowOf(row, area.left, area.right)) |pixel| {
                if (brightness(pixel) < dimmest) continue;
                for (&totals, pixel[0..3]) |*total, value| total.* += value;
                count += 1;
            }
        }
        if (count == 0) return 0;
        return @intCast((totals[2] / count) << 16 | (totals[1] / count) << 8 | totals[0] / count);
    }
};

pub fn freeLines(allocator: Allocator, lines: []Line) void {
    for (lines) |line| allocator.free(line.text);
    allocator.free(lines);
}

fn brightness(pixel: [4]u8) u8 {
    return @max(pixel[0], pixel[1], pixel[2]);
}

/// Hides the picture behind the text.
fn darkOnLight(pixel: [4]u8) u8 {
    const range = brightest_background - dimmest_text;
    return @intCast(255 - @min(255, @as(u32, brightness(pixel) -| dimmest_text) * 255 / range));
}

const OneObject = *const fn (Object, *Handle) callconv(.winapi) i32;
const ObjectToObject = *const fn (Object, Object, *Handle) callconv(.winapi) i32;
const OneNumber = *const fn (Object, *u32) callconv(.winapi) i32;
const NumberToObject = *const fn (Object, u32, *Handle) callconv(.winapi) i32;
const OneBox = *const fn (Object, *Box) callconv(.winapi) i32;
const BytesToObject = *const fn (Object, u32, [*]const u8, *Handle) callconv(.winapi) i32;
const BufferToBitmap = *const fn (Object, Object, i32, i32, i32, *Handle) callconv(.winapi) i32;
const QueryObject = *const fn (Object, *const Guid, *Handle) callconv(.winapi) i32;
const Release = *const fn (Object) callconv(.winapi) u32;

/// Where each method sits in its interface's table, as Windows' metadata lists them.
const slot = struct {
    const query = 0;
    const release = 2;
    const buffer_from_bytes = 9;
    const bitmap_from_buffer = 9;
    const engine_for_user = 10;
    const recognize = 6;
    const operation_status = 7;
    const operation_result = 8;
    const list_item = 6;
    const list_length = 7;
    const result_lines = 6;
    const line_words = 6;
    const line_text = 7;
    const word_box = 6;
};

fn recognize(allocator: Allocator, shades: []const u8, picture: Picture, area: Area) ![]Line {
    const many_threads = 1;
    _ = RoInitialize(many_threads);

    const buffers = try factory("Windows.Security.Cryptography.CryptographicBuffer", guid("320b7e22-3cb0-4cdf-8663-1d28910065eb"));
    defer release(buffers);
    const bitmaps = try factory("Windows.Graphics.Imaging.SoftwareBitmap", guid("df0385db-672f-4a9d-806e-c2442f343e86"));
    defer release(bitmaps);
    const engines = try factory("Windows.Media.Ocr.OcrEngine", guid("5bffa85a-3384-3540-9940-699120d428a8"));
    defer release(engines);

    var made: Handle = null;
    const buffer = try given(method(buffers, slot.buffer_from_bytes, BytesToObject)(buffers, @intCast(shades.len), shades.ptr, &made), made);
    defer release(buffer);

    made = null;
    const gray = 62;
    const width: i32 = @intCast(area.right - area.left);
    const height: i32 = @intCast(area.bottom - area.top);
    const bitmap = try given(method(bitmaps, slot.bitmap_from_buffer, BufferToBitmap)(bitmaps, buffer, gray, width, height, &made), made);
    defer release(bitmap);

    const engine = try child(engines, slot.engine_for_user);
    defer release(engine);
    made = null;
    const operation = try given(method(engine, slot.recognize, ObjectToObject)(engine, bitmap, &made), made);
    defer release(operation);
    try waitFor(operation);

    const result = try child(operation, slot.operation_result);
    defer release(result);
    const found = try child(result, slot.result_lines);
    defer release(found);

    var lines: std.ArrayList(Line) = .empty;
    errdefer {
        for (lines.items) |line| allocator.free(line.text);
        lines.deinit(allocator);
    }
    for (0..try lengthOf(found)) |index| {
        const found_line = try itemOf(found, index);
        defer release(found_line);
        var line = try outline(found_line, area);
        line.color = picture.textColor(line);
        line.text = try textOf(allocator, found_line);
        errdefer allocator.free(line.text);
        try lines.append(allocator, line);
    }
    return lines.toOwnedSlice(allocator);
}

/// The smallest box around all of a line's words, which are placed within the area that was read.
fn outline(found_line: Object, area: Area) !Line {
    const words = try child(found_line, slot.line_words);
    defer release(words);
    const width: f32 = @floatFromInt(area.right - area.left);
    const height: f32 = @floatFromInt(area.bottom - area.top);
    var left = width;
    var top = height;
    var right: f32 = 0;
    var bottom: f32 = 0;
    for (0..try lengthOf(words)) |index| {
        const word = try itemOf(words, index);
        defer release(word);
        var box: Box = undefined;
        try check(method(word, slot.word_box, OneBox)(word, &box));
        left = @min(left, box.left);
        top = @min(top, box.top);
        right = @max(right, box.left + box.width);
        bottom = @max(bottom, box.top + box.height);
    }
    right = @max(left, @min(right, width));
    bottom = @max(top, @min(bottom, height));
    return .{
        .text = &.{},
        .left = area.left + @as(u32, @trunc(@max(0, left))),
        .top = area.top + @as(u32, @trunc(@max(0, top))),
        .right = area.left + @as(u32, @trunc(right)),
        .bottom = area.top + @as(u32, @trunc(bottom)),
        .color = 0,
    };
}

fn textOf(allocator: Allocator, found_line: Object) ![]u8 {
    var text: Handle = null;
    try check(method(found_line, slot.line_text, OneObject)(found_line, &text));
    defer _ = WindowsDeleteString(text);
    var length: u32 = 0;
    const characters = WindowsGetStringRawBuffer(text, &length) orelse return allocator.alloc(u8, 0);
    return std.unicode.utf16LeToUtf8Alloc(allocator, characters[0..length]);
}

fn waitFor(operation: Object) !void {
    var made: Handle = null;
    const async_info = guid("00000036-0000-0000-c000-000000000046");
    const progress = try given(method(operation, slot.query, QueryObject)(operation, &async_info, &made), made);
    defer release(progress);
    const started = 0;
    const completed = 1;
    var waited: u32 = 0;
    while (waited < longest_wait_milliseconds) : (waited += 5) {
        var status: u32 = started;
        try check(method(progress, slot.operation_status, OneNumber)(progress, &status));
        if (status == completed) return;
        if (status != started) return error.RecognitionFailed;
        Sleep(5);
    }
    return error.RecognitionFailed;
}

fn factory(comptime name: []const u8, id: Guid) !Object {
    const wide_name = std.unicode.utf8ToUtf16LeStringLiteral(name);
    var class_name: Handle = null;
    try check(WindowsCreateString(wide_name, wide_name.len, &class_name));
    defer _ = WindowsDeleteString(class_name);
    var made: Handle = null;
    return given(RoGetActivationFactory(class_name, &id, &made), made);
}

fn child(parent: Object, comptime index: usize) !Object {
    var found: Handle = null;
    return given(method(parent, index, OneObject)(parent, &found), found);
}

fn lengthOf(list: Object) !u32 {
    var length: u32 = 0;
    try check(method(list, slot.list_length, OneNumber)(list, &length));
    return length;
}

fn itemOf(list: Object, index: usize) !Object {
    var found: Handle = null;
    return given(method(list, slot.list_item, NumberToObject)(list, @intCast(index), &found), found);
}

fn release(object: Object) void {
    _ = method(object, slot.release, Release)(object);
}

fn method(object: Object, comptime index: usize, comptime Function: type) Function {
    const table: *const [*]const *const anyopaque = @ptrCast(@alignCast(object));
    return @ptrCast(@alignCast(table.*[index]));
}

fn given(result: i32, object: Handle) !Object {
    try check(result);
    return object orelse error.WindowsRefused;
}

fn check(result: i32) !void {
    if (result < 0) return error.WindowsRefused;
}

fn guid(comptime text: *const [36]u8) Guid {
    const parts = comptime parsed: {
        var rest: [8]u8 = undefined;
        _ = std.fmt.hexToBytes(&rest, text[19..23] ++ text[24..36]) catch unreachable;
        break :parsed Guid{
            .first = std.fmt.parseInt(u32, text[0..8], 16) catch unreachable,
            .second = std.fmt.parseInt(u16, text[9..13], 16) catch unreachable,
            .third = std.fmt.parseInt(u16, text[14..18], 16) catch unreachable,
            .rest = rest,
        };
    };
    return parts;
}

test "reads nothing from an empty picture" {
    const screen = GetDC(null);
    defer _ = ReleaseDC(null, screen);
    const canvas = CreateCompatibleDC(screen);
    defer _ = DeleteDC(canvas);
    const picture: Picture = try .copy(canvas, .{ .left = 0, .top = 0, .right = 160, .bottom = 100 });
    defer picture.free();
    const lines = try picture.read(std.testing.allocator);
    defer freeLines(std.testing.allocator, lines);
    try std.testing.expectEqual(0, lines.len);
}

test "finds part of a picture on the screen it came from" {
    const picture: Picture = .{ .canvas = null, .bitmap = null, .previous = null, .pixels = &.{}, .width = 5120, .source = .{ .left = 100, .top = 50, .right = 2660, .bottom = 1650 } };
    const expected: Rect = .{ .left = 2028, .top = 711, .right = 2190, .bottom = 803 };
    try std.testing.expectEqual(expected, picture.onScreen(.{ .left = 3856, .top = 1323, .right = 4180, .bottom = 1507 }));
}
