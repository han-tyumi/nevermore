//! Reads the text shown in a window, with the text recognition built into Windows.

const std = @import("std");
const Allocator = std.mem.Allocator;

const win32 = @import("win32").everything;
const HRESULT = win32.HRESULT;
const zigimg = @import("zigimg");

const Rect = @import("window_windows.zig").Rect;

const Object = *anyopaque;
const Box = extern struct { left: f32, top: f32, width: f32, height: f32 };

/// Where a box's sides are, in the pixels of the part of a picture it was found in.
const Edges = struct { left: f32, top: f32, right: f32, bottom: f32 };

pub const Area = struct { left: u32, top: u32, right: u32, bottom: u32 };
pub const Line = struct {
    text: []u8,
    left: u32,
    top: u32,
    right: u32,
    bottom: u32,
    color: u32,
    word_colors: []u32,

    fn free(line: Line, allocator: Allocator) void {
        allocator.free(line.text);
        allocator.free(line.word_colors);
    }
};

/// Small text reads better enlarged, and a fixed height makes every screen size look alike.
const read_height = 3200;
const largest_width = 10000;

/// Text is drawn brighter than this over darker pictures.
const dimmest_text = 90;
const brightest_background = 200;

const longest_wait_milliseconds = 5000;
const recognition_check_milliseconds = 5;

/// A pixel at least this bright, in percent of the brightest one, is inside a letter.
const letter_brightness_percent = 80;

/// As dim as a pixel can be, so an average takes in every one.
const every_pixel = 0;

/// A black bar takes up at least one part in this many of the picture's height or width, so a dark
/// edge isn't taken for one. Around a 16:9 picture on a 16:10 screen, each takes a twentieth.
const thinnest_bar_part = 50;

/// The narrowest and widest shapes that a game's picture inside bars is taken to have.
const narrowest_shape = .{ .width = 5, .height = 4 };
const widest_shape = .{ .width = 32, .height = 9 };

/// A copy of what a window showed.
pub const Picture = struct {
    canvas: win32.HDC,
    bitmap: win32.HGDIOBJ,
    previous: ?win32.HGDIOBJ,
    pixels: [][4]u8,
    width: usize,

    /// Where it was on the screen.
    source: Rect,

    /// The card and outlines are see-through windows, which are only copied when asked for.
    pub fn of(window: win32.HWND, options: struct { with_card: bool }) !Picture {
        var area: Rect = undefined;
        var corner: win32.POINT = .{ .x = 0, .y = 0 };
        if (win32.GetClientRect(window, &area) == 0) return error.WindowGone;
        if (win32.ClientToScreen(window, &corner) == 0) return error.WindowGone;
        const screen = win32.GetDC(null);
        defer _ = win32.ReleaseDC(null, screen);
        if (area.right <= 0 or area.bottom <= 0) return error.NothingToRead;
        var picture: Picture = try .blank(screen, .{ .cx = area.right, .cy = area.bottom });
        errdefer picture.free();
        picture.source = .{
            .left = corner.x,
            .top = corner.y,
            .right = corner.x + area.right,
            .bottom = corner.y + area.bottom,
        };
        var operation = win32.SRCCOPY;
        operation.CAPTUREBLT = @intFromBool(options.with_card);
        if (win32.BitBlt(
            picture.canvas,
            0,
            0,
            area.right,
            area.bottom,
            screen,
            corner.x,
            corner.y,
            operation,
        ) == 0) return error.CaptureFailed;
        _ = win32.GdiFlush();
        return picture;
    }

    /// Loads a screenshot, as if a window in the corner of the screen had shown it.
    pub fn fromFile(allocator: Allocator, io: std.Io, path: []const u8) !Picture {
        var buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
        var image = try zigimg.Image.fromFilePath(allocator, io, path, &buffer);
        defer image.deinit(allocator);
        try image.convert(allocator, .bgra32);

        const picture: Picture = try .blank(
            null,
            .{ .cx = @intCast(image.width), .cy = @intCast(image.height) },
        );
        @memcpy(std.mem.sliceAsBytes(picture.pixels), image.rawBytes());
        return picture;
    }

    /// Writes a PNG file in one step, so it's never left half written.
    pub fn save(picture: Picture, allocator: Allocator, io: std.Io, path: []const u8) !void {
        const colors = try allocator.alloc(zigimg.color.Rgb24, picture.pixels.len);
        defer allocator.free(colors);
        for (colors, picture.pixels) |*color, pixel| color.* = .{
            .r = pixel[2],
            .g = pixel[1],
            .b = pixel[0],
        };
        const image: zigimg.Image = .{
            .width = picture.width,
            .height = picture.pixels.len / picture.width,
            .pixels = .{ .rgb24 = colors },
        };

        var file = try std.Io.Dir.cwd().createFileAtomic(
            io,
            path,
            .{ .make_path = true, .replace = true },
        );
        defer file.deinit(io);
        var buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;

        // The Paeth filter on every row makes pictures of the game about 4% smaller than the
        // encoder's own choice of filters, and quicker to write. It's still lossless.
        try image.writeToFile(
            allocator,
            io,
            file.file,
            &buffer,
            .{ .png = .{ .filter_choice = .{ .specified = .paeth } } },
        );
        try file.replace(io);
    }

    /// Makes a copy that's the right size for reading, of what's inside any black bars.
    pub fn enlarged(original: Picture) !Picture {
        const inside = original.insideBars();
        const area = original.onScreen(inside);
        const source_width = area.right - area.left;
        const source_height = area.bottom - area.top;
        const width: i32 = @min(
            largest_width,
            @divTrunc(source_width * read_height, source_height),
        );
        const height: i32 = @divTrunc(source_height * width, source_width);

        var picture: Picture = try .blank(original.canvas, .{ .cx = width, .cy = height });
        errdefer picture.free();
        picture.source = area;
        _ = win32.SetStretchBltMode(picture.canvas, win32.HALFTONE);
        if (win32.StretchBlt(
            picture.canvas,
            0,
            0,
            width,
            height,
            original.canvas,
            @intCast(inside.left),
            @intCast(inside.top),
            source_width,
            source_height,
            win32.SRCCOPY,
        ) == 0) return error.CaptureFailed;
        _ = win32.GdiFlush();
        return picture;
    }

    /// The part inside black bars above and below the picture, or at its sides. It's all of the
    /// picture unless it's clear that there are bars.
    fn insideBars(picture: Picture) Area {
        const whole: Area = .{
            .left = 0,
            .top = 0,
            .right = @intCast(picture.width),
            .bottom = @intCast(picture.pixels.len / picture.width),
        };
        const above_and_below = picture.barsAlong(.rows);
        const at_sides = picture.barsAlong(.columns);

        // Black on all four sides is more likely a dark scene, or a loading screen.
        if (above_and_below != null and at_sides != null) return whole;
        var inside = whole;
        if (above_and_below) |bars| {
            inside.top = bars.before;
            inside.bottom -= bars.after;
        }
        if (at_sides) |bars| {
            inside.left = bars.before;
            inside.right -= bars.after;
        }
        const width = inside.right - inside.left;
        const height = inside.bottom - inside.top;
        const is_too_narrow = width * narrowest_shape.height < height * narrowest_shape.width;
        const is_too_wide = width * widest_shape.height > height * widest_shape.width;
        return if (is_too_narrow or is_too_wide) whole else inside;
    }

    /// How thick the black bars are before and after the picture, along its rows or columns. The
    /// game centres its picture, so black that's thicker on one side is something dark in it.
    fn barsAlong(picture: Picture, lines: Lines) ?struct { before: u32, after: u32 } {
        const length: u32 = @intCast(switch (lines) {
            .rows => picture.pixels.len / picture.width,
            .columns => picture.width,
        });
        var before: u32 = 0;
        while (before < length and picture.isBlack(lines, before)) before += 1;
        if (before == length or before * thinnest_bar_part < length) return null;
        var after: u32 = 0;
        while (picture.isBlack(lines, length - 1 - after)) after += 1;

        // An odd number of pixels can't be split evenly.
        if (@max(before, after) - @min(before, after) > 1) return null;
        return .{ .before = before, .after = after };
    }

    /// Whether a row or column is nothing but black, as the game's bars are. Dark parts of a scene
    /// are seldom quite black all the way across.
    fn isBlack(picture: Picture, lines: Lines, index: usize) bool {
        const first: usize, const step: usize, const count: usize = switch (lines) {
            .rows => .{ index * picture.width, 1, picture.width },
            .columns => .{ index, picture.width, picture.pixels.len / picture.width },
        };
        for (0..count) |along| {
            if (brightness(picture.pixels[first + along * step]) != 0) return false;
        }
        return true;
    }

    pub fn copy(original: Picture) !Picture {
        var picture: Picture = try .blank(original.canvas, .{
            .cx = @intCast(original.width),
            .cy = @intCast(original.pixels.len / original.width),
        });
        picture.source = original.source;
        @memcpy(picture.pixels, original.pixels);
        return picture;
    }

    fn blank(like: ?win32.HDC, size: win32.SIZE) !Picture {
        const canvas = win32.CreateCompatibleDC(like);
        errdefer _ = win32.DeleteDC(canvas);
        var info = std.mem.zeroes(win32.BITMAPINFO);
        info.bmiHeader.biSize = @sizeOf(win32.BITMAPINFOHEADER);
        info.bmiHeader.biWidth = size.cx;

        // A negative height stores the picture from top to bottom.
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
        ) orelse return error.OutOfMemory;
        errdefer _ = win32.DeleteObject(bitmap);
        const pixels: [*][4]u8 = @ptrCast(memory orelse return error.OutOfMemory);
        const previous = win32.SelectObject(canvas, bitmap);
        return .{
            .canvas = canvas,
            .bitmap = bitmap,
            .previous = previous,
            .pixels = pixels[0..@intCast(size.cx * size.cy)],
            .width = @intCast(size.cx),
            .source = .{ .left = 0, .top = 0, .right = size.cx, .bottom = size.cy },
        };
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
        _ = win32.SelectObject(picture.canvas, picture.previous);
        _ = win32.DeleteObject(picture.bitmap);
        _ = win32.DeleteDC(picture.canvas);
    }

    pub fn read(picture: Picture, allocator: Allocator) ![]Line {
        const everything: Area = .{
            .left = 0,
            .top = 0,
            .right = std.math.maxInt(u32),
            .bottom = std.math.maxInt(u32),
        };
        return picture.readShades(allocator, everything, darkOnLight);
    }

    /// Short words that are missed in a whole picture are found when their row is read by itself,
    /// as it was drawn.
    pub fn readArea(picture: Picture, allocator: Allocator, area: Area) ![]Line {
        return picture.readShades(allocator, area, brightness);
    }

    fn readShades(
        picture: Picture,
        allocator: Allocator,
        wanted: Area,
        comptime shadeOf: fn ([4]u8) u8,
    ) ![]Line {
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
            const pixels = picture.rowOf(row, .{ .left = area.left, .right = area.right });
            const row_shades = shades[index * width ..][0..width];
            for (row_shades, pixels) |*shade, pixel| shade.* = shadeOf(pixel);
        }
        return recognize(allocator, shades, .{ .picture = picture, .area = area });
    }

    /// The average colour of each cell when an area is split into a grid.
    pub fn colorsIn(
        picture: Picture,
        allocator: Allocator,
        area: Area,
        grid: struct { columns: u32, rows: u32 },
    ) ![]u32 {
        const columns = grid.columns;
        const rows = grid.rows;
        const height = picture.pixels.len / picture.width;
        if (columns == 0 or rows == 0) return error.NothingToRead;
        if (area.right > picture.width or area.bottom > height) return error.NothingToRead;
        const cells_fit = area.left + columns <= area.right and area.top + rows <= area.bottom;
        if (!cells_fit) return error.NothingToRead;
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
            }, every_pixel);
        }
        return colors;
    }

    /// The average of the brightest pixels, which are the insides of the letters.
    fn textColor(picture: Picture, area: Area) u32 {
        var brightest: u32 = 0;
        for (area.top..area.bottom) |row| {
            const pixels = picture.rowOf(row, .{ .left = area.left, .right = area.right });
            for (pixels) |pixel| brightest = @max(brightest, brightness(pixel));
        }
        return picture.averageColor(area, brightest * letter_brightness_percent / 100);
    }

    /// Counts only pixels at least as bright as the dimmest.
    fn averageColor(picture: Picture, area: Area, dimmest: u32) u32 {
        var totals: [3]u64 = @splat(0);
        var count: u64 = 0;
        for (area.top..area.bottom) |row| {
            for (picture.rowOf(row, .{ .left = area.left, .right = area.right })) |pixel| {
                if (brightness(pixel) < dimmest) continue;
                for (&totals, pixel[0..3]) |*total, value| total.* += value;
                count += 1;
            }
        }
        if (count == 0) return 0;
        return @intCast((totals[2] / count) << 16 | (totals[1] / count) << 8 | totals[0] / count);
    }

    fn rowOf(
        picture: Picture,
        row: usize,
        sides: struct { left: usize, right: usize },
    ) []const [4]u8 {
        return picture.pixels[row * picture.width ..][sides.left..sides.right];
    }
};

/// Which way the lines of pixels go that bars are looked for in.
const Lines = enum { rows, columns };

pub fn freeLines(allocator: Allocator, lines: []Line) void {
    for (lines) |line| line.free(allocator);
    allocator.free(lines);
}

/// Millions of pixels look their shade up here, which is much quicker than working it out for each.
const shade_for_brightness = shades: {
    var shades: [256]u8 = undefined;
    const range = brightest_background - dimmest_text;
    for (&shades, 0..) |*shade, bright| {
        const above_text: i32 = bright -| dimmest_text;
        shade.* = @max(0, 255 - above_text * 255 / range);
    }
    break :shades shades;
};

/// Hides the picture behind the text.
fn darkOnLight(pixel: [4]u8) u8 {
    return shade_for_brightness[brightness(pixel)];
}

fn brightness(pixel: [4]u8) u8 {
    return @max(pixel[0], pixel[1], pixel[2]);
}

const OneObject = *const fn (Object, *?Object) callconv(.winapi) HRESULT;
const OneString = *const fn (Object, *?win32.HSTRING) callconv(.winapi) HRESULT;
const ObjectToObject = *const fn (Object, Object, *?Object) callconv(.winapi) HRESULT;
const OneNumber = *const fn (Object, *u32) callconv(.winapi) HRESULT;
const NumberToObject = *const fn (Object, u32, *?Object) callconv(.winapi) HRESULT;
const OneBox = *const fn (Object, *Box) callconv(.winapi) HRESULT;
const BytesToObject = *const fn (Object, u32, [*]const u8, *?Object) callconv(.winapi) HRESULT;
const BufferToBitmap = *const fn (
    Object,
    Object,
    i32,
    i32,
    i32,
    *?Object,
) callconv(.winapi) HRESULT;

/// Where a method sits in its interface's table, and what it takes. Many only give an object back.
const Slot = struct { index: usize, Function: type = OneObject };

/// The methods used here, as Windows' metadata lists them. zigwin32 has types for none of these
/// interfaces but `IUnknown`, which every one of them starts with.
const slot = struct {
    const buffer_from_bytes: Slot = .{ .index = 9, .Function = BytesToObject };
    const bitmap_from_buffer: Slot = .{ .index = 9, .Function = BufferToBitmap };
    const engine_for_user: Slot = .{ .index = 10 };
    const recognize: Slot = .{ .index = 6, .Function = ObjectToObject };
    const operation_status: Slot = .{ .index = 7, .Function = OneNumber };
    const operation_result: Slot = .{ .index = 8 };
    const list_item: Slot = .{ .index = 6, .Function = NumberToObject };
    const list_length: Slot = .{ .index = 7, .Function = OneNumber };
    const result_lines: Slot = .{ .index = 6 };
    const line_words: Slot = .{ .index = 6 };
    const line_text: Slot = .{ .index = 7, .Function = OneString };
    const word_box: Slot = .{ .index = 6, .Function = OneBox };
};

/// Whether this thread has started Windows Runtime, which recognizes the text.
threadlocal var runtime_started = false;

/// Stops Windows Runtime on this thread, once nothing more will be read on it.
pub fn stopReading() void {
    if (!runtime_started) return;
    win32.RoUninitialize();
    runtime_started = false;
}

/// The part of a picture that's being read.
const Part = struct { picture: Picture, area: Area };

/// Finds the lines in the shades of a part, which has one for each pixel.
fn recognize(allocator: Allocator, shades: []const u8, part: Part) ![]Line {
    startRuntime();

    const buffers = try factory(
        "Windows.Security.Cryptography.CryptographicBuffer",
        .initString("320b7e22-3cb0-4cdf-8663-1d28910065eb"),
    );
    defer release(buffers);
    const bitmaps = try factory(
        "Windows.Graphics.Imaging.SoftwareBitmap",
        .initString("df0385db-672f-4a9d-806e-c2442f343e86"),
    );
    defer release(bitmaps);
    const engines = try factory(
        "Windows.Media.Ocr.OcrEngine",
        .initString("5bffa85a-3384-3540-9940-699120d428a8"),
    );
    defer release(engines);

    var made: ?Object = null;
    const from_bytes = method(buffers, slot.buffer_from_bytes);
    const buffer = try given(from_bytes(buffers, @intCast(shades.len), shades.ptr, &made), made);
    defer release(buffer);

    made = null;
    const gray = 62;
    const width: i32 = @intCast(part.area.right - part.area.left);
    const height: i32 = @intCast(part.area.bottom - part.area.top);
    const from_buffer = method(bitmaps, slot.bitmap_from_buffer);
    const bitmap = try given(from_buffer(bitmaps, buffer, gray, width, height, &made), made);
    defer release(bitmap);

    const engine = try child(engines, slot.engine_for_user);
    defer release(engine);
    made = null;
    const recognize_bitmap = method(engine, slot.recognize);
    const operation = try given(recognize_bitmap(engine, bitmap, &made), made);
    defer release(operation);
    try waitFor(operation);

    const result = try child(operation, slot.operation_result);
    defer release(result);
    const found = try child(result, slot.result_lines);
    defer release(found);

    var lines: std.ArrayList(Line) = .empty;
    errdefer {
        for (lines.items) |line| line.free(allocator);
        lines.deinit(allocator);
    }
    for (0..try lengthOf(found)) |index| {
        const found_line = try itemOf(found, index);
        defer release(found_line);
        var line = try outline(allocator, found_line, part);
        errdefer line.free(allocator);
        line.text = try textOf(allocator, found_line);
        try lines.append(allocator, line);
    }
    return lines.toOwnedSlice(allocator);
}

fn startRuntime() void {
    if (runtime_started) return;
    runtime_started = !win32.RoInitialize(win32.RO_INIT_MULTITHREADED).failed;
}

/// The smallest box around all of a line's words, and their colours.
fn outline(allocator: Allocator, found_line: Object, part: Part) !Line {
    const area = part.area;
    const words = try child(found_line, slot.line_words);
    defer release(words);
    const word_colors = try allocator.alloc(u32, try lengthOf(words));
    errdefer allocator.free(word_colors);
    var line_edges: Edges = .{
        .left = @floatFromInt(area.right - area.left),
        .top = @floatFromInt(area.bottom - area.top),
        .right = 0,
        .bottom = 0,
    };
    for (word_colors, 0..) |*word_color, index| {
        const word = try itemOf(words, index);
        defer release(word);
        var box: Box = undefined;
        try check(method(word, slot.word_box)(word, &box));
        const word_edges: Edges = .{
            .left = box.left,
            .top = box.top,
            .right = box.left + box.width,
            .bottom = box.top + box.height,
        };
        line_edges = .{
            .left = @min(line_edges.left, word_edges.left),
            .top = @min(line_edges.top, word_edges.top),
            .right = @max(line_edges.right, word_edges.right),
            .bottom = @max(line_edges.bottom, word_edges.bottom),
        };
        word_color.* = part.picture.textColor(placed(word_edges, area));
    }
    const whole = placed(line_edges, area);
    return .{
        .text = &.{},
        .left = whole.left,
        .top = whole.top,
        .right = whole.right,
        .bottom = whole.bottom,
        .color = part.picture.textColor(whole),
        .word_colors = word_colors,
    };
}

/// Where a box is in the picture, when it was found in this part of it.
fn placed(edges: Edges, area: Area) Area {
    const width: f32 = @floatFromInt(area.right - area.left);
    const height: f32 = @floatFromInt(area.bottom - area.top);
    const right = @max(edges.left, edges.right);
    const bottom = @max(edges.top, edges.bottom);
    return .{
        .left = area.left + @as(u32, @trunc(std.math.clamp(edges.left, 0, width))),
        .top = area.top + @as(u32, @trunc(std.math.clamp(edges.top, 0, height))),
        .right = area.left + @as(u32, @trunc(std.math.clamp(right, 0, width))),
        .bottom = area.top + @as(u32, @trunc(std.math.clamp(bottom, 0, height))),
    };
}

fn textOf(allocator: Allocator, found_line: Object) ![]u8 {
    var text: ?win32.HSTRING = null;
    try check(method(found_line, slot.line_text)(found_line, &text));
    defer _ = win32.WindowsDeleteString(text);
    var length: u32 = 0;
    const characters = win32.WindowsGetStringRawBuffer(
        text,
        &length,
    ) orelse return allocator.alloc(u8, 0);
    return std.unicode.utf16LeToUtf8Alloc(allocator, characters[0..length]);
}

fn waitFor(operation: Object) !void {
    const async_info: win32.Guid = .initString("00000036-0000-0000-c000-000000000046");
    var progress: Object = undefined;
    try check(unknown(operation).QueryInterface(&async_info, &progress));
    defer release(progress);
    const started = 0;
    const completed = 1;
    var waited: u32 = 0;
    while (waited < longest_wait_milliseconds) : (waited += recognition_check_milliseconds) {
        var status: u32 = started;
        try check(method(progress, slot.operation_status)(progress, &status));
        if (status == completed) return;
        if (status != started) return error.RecognitionFailed;
        win32.Sleep(recognition_check_milliseconds);
    }
    return error.RecognitionFailed;
}

fn factory(comptime name: []const u8, id: win32.Guid) !Object {
    const wide_name = std.unicode.utf8ToUtf16LeStringLiteral(name);
    var class_name: ?win32.HSTRING = null;
    try check(win32.WindowsCreateString(wide_name, wide_name.len, &class_name));
    defer _ = win32.WindowsDeleteString(class_name);
    var made: Object = undefined;
    try check(win32.RoGetActivationFactory(class_name, &id, &made));
    return made;
}

fn child(parent: Object, comptime wanted: Slot) !Object {
    var found: ?Object = null;
    return given(method(parent, wanted)(parent, &found), found);
}

fn lengthOf(list: Object) !u32 {
    var length: u32 = 0;
    try check(method(list, slot.list_length)(list, &length));
    return length;
}

fn itemOf(list: Object, index: usize) !Object {
    var found: ?Object = null;
    const item_at = method(list, slot.list_item);
    return given(item_at(list, @intCast(index), &found), found);
}

fn release(object: Object) void {
    _ = unknown(object).Release();
}

fn unknown(object: Object) *win32.IUnknown {
    return @ptrCast(@alignCast(object));
}

fn method(object: Object, comptime wanted: Slot) wanted.Function {
    const table: *const [*]const *const anyopaque = @ptrCast(@alignCast(object));
    return @ptrCast(@alignCast(table.*[wanted.index]));
}

fn given(result: HRESULT, object: ?Object) !Object {
    try check(result);
    return object orelse error.WindowsRefused;
}

fn check(result: HRESULT) !void {
    if (result.failed) return error.WindowsRefused;
}

test "reads nothing from an empty picture" {
    defer stopReading();
    const original: Picture = try .blank(null, .{ .cx = 160, .cy = 100 });
    defer original.free();
    const picture = try original.enlarged();
    defer picture.free();
    const lines = try picture.read(std.testing.allocator);
    defer freeLines(std.testing.allocator, lines);
    try std.testing.expectEqual(0, lines.len);
}

test "Windows Runtime is started once however much is read, and stopped after" {
    const picture: Picture = try .blank(null, .{ .cx = 160, .cy = 100 });
    defer picture.free();
    for (0..2) |_| freeLines(std.testing.allocator, try picture.read(std.testing.allocator));
    stopReading();

    // Windows says it was started already unless every start before was stopped.
    const started = win32.RoInitialize(win32.RO_INIT_MULTITHREADED);
    defer win32.RoUninitialize();
    try std.testing.expectEqual(win32.S_OK, started);
}

test "a picture reads back the same after it's saved" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    const folder_path = try folder.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(folder_path);
    const path = try std.Io.Dir.path.join(
        allocator,
        &.{ folder_path, "missing folder", "saved.png" },
    );
    defer allocator.free(path);

    const picture: Picture = try .blank(null, .{ .cx = 33, .cy = 20 });
    defer picture.free();
    for (picture.pixels, 0..) |*pixel, index| pixel.* = .{
        @truncate(index),
        @truncate(index * 7),
        @truncate(index / 3),
        0,
    };
    try picture.save(allocator, io, path);
    const read_back: Picture = try .fromFile(allocator, io, path);
    defer read_back.free();
    try std.testing.expectEqual(picture.width, read_back.width);
    for (picture.pixels, read_back.pixels) |pixel, found| {
        try std.testing.expectEqualSlices(u8, pixel[0..3], found[0..3]);
    }
}

test "a copy of a picture keeps its shape, and so does the larger one that's read" {
    const original: Picture = try .blank(null, .{ .cx = 160, .cy = 100 });
    defer original.free();
    const copied = try original.copy();
    defer copied.free();
    try std.testing.expectEqual(160, copied.width);
    try std.testing.expectEqual(original.pixels.len, copied.pixels.len);

    const enlarged = try original.enlarged();
    defer enlarged.free();
    try std.testing.expectEqual(read_height, enlarged.pixels.len / enlarged.width);
    try std.testing.expectEqual(read_height * 160 / 100, enlarged.width);
}

test "each cell of a grid has the average colour of its own pixels, row by row" {
    const picture: Picture = try .blank(null, .{ .cx = 8, .cy = 6 });
    defer picture.free();
    const area: Area = .{ .left = 2, .top = 2, .right = 8, .bottom = 6 };
    for (picture.pixels, 0..) |*pixel, index| {
        const column = index % picture.width;
        const row = index / picture.width;
        pixel.* = .{ 0, @intCast(row / 2), @intCast(column / 2), 0 };
    }
    const colors = try picture.colorsIn(
        std.testing.allocator,
        area,
        .{ .columns = 3, .rows = 2 },
    );
    defer std.testing.allocator.free(colors);
    const expected = [_]u32{ 0x010100, 0x020100, 0x030100, 0x010200, 0x020200, 0x030200 };
    try std.testing.expectEqualSlices(u32, &expected, colors);
}

test "a box found in part of a picture is placed in the whole, and kept inside that part" {
    const part: Area = .{ .left = 100, .top = 50, .right = 300, .bottom = 150 };
    const expected: Area = .{ .left = 100, .top = 60, .right = 300, .bottom = 90 };
    const found: Edges = .{ .left = -5, .top = 10.7, .right = 250, .bottom = 40.2 };
    try std.testing.expectEqual(expected, placed(found, part));
}

test "finds part of a picture on the screen it came from" {
    const picture: Picture = .{
        .canvas = undefined,
        .bitmap = undefined,
        .previous = null,
        .pixels = &.{},
        .width = 5120,
        .source = .{ .left = 100, .top = 50, .right = 2660, .bottom = 1650 },
    };
    const expected: Rect = .{ .left = 2028, .top = 711, .right = 2190, .bottom = 803 };
    try std.testing.expectEqual(
        expected,
        picture.onScreen(.{ .left = 3856, .top = 1323, .right = 4180, .bottom = 1507 }),
    );
}

/// A black picture with part of it painted, for the tests of bars.
fn painted(size: win32.SIZE, part: Area) !Picture {
    const picture: Picture = try .blank(null, size);
    @memset(picture.pixels, .{ 0, 0, 0, 0 });
    for (part.top..part.bottom) |row| {
        const pixels = picture.pixels[row * picture.width ..][part.left..part.right];
        @memset(pixels, .{ 40, 40, 40, 0 });
    }
    return picture;
}

fn expectInside(expected: Area, size: win32.SIZE, lit: Area) !void {
    const picture = try painted(size, lit);
    defer picture.free();
    try std.testing.expectEqual(expected, picture.insideBars());
}

test "black bars above and below the picture are left out" {
    const inside: Area = .{ .left = 0, .top = 80, .right = 2560, .bottom = 1520 };
    try expectInside(inside, .{ .cx = 2560, .cy = 1600 }, inside);
}

test "black bars at the sides of the picture are left out" {
    const inside: Area = .{ .left = 840, .top = 0, .right = 4280, .bottom = 1440 };
    try expectInside(inside, .{ .cx = 5120, .cy = 1440 }, inside);
}

test "bars can differ by a pixel, when the rest can't be split evenly" {
    const inside: Area = .{ .left = 0, .top = 50, .right = 1600, .bottom = 950 };
    try expectInside(inside, .{ .cx = 1600, .cy = 1001 }, inside);
}

test "a picture without bars is read whole" {
    const whole: Area = .{ .left = 0, .top = 0, .right = 2560, .bottom = 1600 };
    try expectInside(whole, .{ .cx = 2560, .cy = 1600 }, whole);
}

test "a dark scene is read whole" {
    const screen: win32.SIZE = .{ .cx = 2560, .cy = 1600 };
    const whole: Area = .{ .left = 0, .top = 0, .right = 2560, .bottom = 1600 };

    // Nearly black all over.
    const dim = try painted(screen, whole);
    defer dim.free();
    @memset(dim.pixels, .{ 1, 1, 1, 0 });
    try std.testing.expectEqual(whole, dim.insideBars());

    // Quite black all over.
    try expectInside(whole, screen, .{ .left = 0, .top = 0, .right = 0, .bottom = 0 });

    // Black at one edge only, and more at one than at the other.
    try expectInside(whole, screen, .{ .left = 0, .top = 80, .right = 2560, .bottom = 1600 });
    try expectInside(whole, screen, .{ .left = 0, .top = 80, .right = 2560, .bottom = 1400 });

    // A light in the middle of the dark, with black on every side.
    try expectInside(whole, screen, .{ .left = 400, .top = 300, .right = 2160, .bottom = 1300 });

    // Black edges too thin to be bars.
    try expectInside(whole, screen, .{ .left = 0, .top = 8, .right = 2560, .bottom = 1592 });

    // What's left between them is no shape a game's picture has.
    try expectInside(whole, screen, .{ .left = 800, .top = 0, .right = 1760, .bottom = 1600 });
    try expectInside(whole, screen, .{ .left = 0, .top = 500, .right = 2560, .bottom = 1100 });
}

/// Reads a picture that has bars around `inside`, and expects the pixels that the part inside gives
/// on its own, with the top left quarter of them placed at `on_screen`.
fn expectReadAsInside(screen: win32.SIZE, inside: Area, on_screen: Rect) !void {
    var original = try painted(screen, inside);
    defer original.free();
    original.source = .{
        .left = 100,
        .top = 50,
        .right = 100 + screen.cx,
        .bottom = 50 + screen.cy,
    };
    const enlarged = try original.enlarged();
    defer enlarged.free();

    const width = inside.right - inside.left;
    const height = inside.bottom - inside.top;
    const without_bars = try painted(
        .{ .cx = @intCast(width), .cy = @intCast(height) },
        .{ .left = 0, .top = 0, .right = width, .bottom = height },
    );
    defer without_bars.free();
    const expected = try without_bars.enlarged();
    defer expected.free();
    try std.testing.expectEqual(expected.width, enlarged.width);
    try std.testing.expectEqualSlices([4]u8, expected.pixels, enlarged.pixels);

    const quarter: Area = .{ .left = 0, .top = 0, .right = 2844, .bottom = 1422 };
    try std.testing.expectEqual(on_screen, enlarged.onScreen(quarter));
}

test "a picture inside bars is read at its own shape, and placed on the whole screen" {
    try expectReadAsInside(
        .{ .cx = 2560, .cy = 1600 },
        .{ .left = 0, .top = 80, .right = 2560, .bottom = 1520 },
        .{ .left = 100, .top = 130, .right = 1380, .bottom = 770 },
    );
    try expectReadAsInside(
        .{ .cx = 5120, .cy = 1440 },
        .{ .left = 1280, .top = 0, .right = 3840, .bottom = 1440 },
        .{ .left = 1380, .top = 50, .right = 2660, .bottom = 690 },
    );
}
