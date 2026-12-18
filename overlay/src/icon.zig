//! Draws the program's icon: a dark N on an amber tile, so it stands out on light and dark
//! taskbars.

const std = @import("std");

const sizes = [_]u32{ 16, 20, 24, 32, 40, 48, 64, 256 };
const Color = [3]f32;
const tile_color: Color = .{ 240, 165, 30 };
const letter_color: Color = .{ 23, 6, 10 };

/// Everything is placed on a grid of 16, so the letter's stems stay sharp at the smallest size.
const grid = 16;
const corner_radius = 3.5;
const letter = .{ .left = 4, .right = 12, .top = 3, .bottom = 13, .stem = 2, .diagonal = 3 };

/// How many points along each side of a pixel decide how much of it is covered.
const samples = 8;

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const path = arguments[1];
    var file = try std.Io.Dir.cwd().createFile(init.io, path, .{});
    defer file.close(init.io);
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(init.io, &buffer);
    try write(&writer.interface);
    try writer.interface.flush();
}

const Header = extern struct { reserved: u16 = 0, is_icon: u16 = 1, count: u16 };

const Entry = extern struct {
    /// 0 stands for 256.
    width: u8,
    height: u8,
    palette_colors: u8 = 0,
    reserved: u8 = 0,
    planes: u16 = 1,
    bits_per_pixel: u16 = 32,
    length: u32,
    offset: u32,
};

/// Windows' `BITMAPINFOHEADER`. An icon's bitmap is twice as tall as its picture, with room for the
/// mask.
const BitmapHeader = extern struct {
    header_length: u32 = 40,
    width: i32,
    height: i32,
    planes: u16 = 1,
    bits_per_pixel: u16 = 32,
    compression: u32 = 0,
    image_length: u32 = 0,
    pixels_per_meter_across: i32 = 0,
    pixels_per_meter_down: i32 = 0,
    palette_colors: u32 = 0,
    important_colors: u32 = 0,
};

/// An .ico file lists its pictures first. Each one is a bitmap, from the bottom row up, followed by
/// an unused mask.
fn write(output: *std.Io.Writer) !void {
    try output.writeStruct(Header{ .count = sizes.len }, .little);
    var offset: u32 = @sizeOf(Header) + @sizeOf(Entry) * sizes.len;
    for (sizes) |size| {
        const length = @sizeOf(BitmapHeader) + size * size * 4 + maskLength(size);
        const shown_size: u8 = @truncate(size);
        const entry: Entry = .{
            .width = shown_size,
            .height = shown_size,
            .length = length,
            .offset = offset,
        };
        try output.writeStruct(entry, .little);
        offset += length;
    }
    for (sizes) |size| try writeBitmap(output, size);
}

fn writeBitmap(output: *std.Io.Writer, size: u32) !void {
    const width: i32 = @intCast(size);
    try output.writeStruct(BitmapHeader{ .width = width, .height = width * 2 }, .little);
    for (0..size) |row| {
        for (0..size) |column| {
            try output.writeAll(&pixel(size, .{ .column = column, .row = size - 1 - row }));
        }
    }
    try output.splatByteAll(0, maskLength(size));
}

/// The mask has a bit for each pixel, and its rows fill whole groups of 32.
fn maskLength(size: u32) u32 {
    return (size + 31) / 32 * 4 * size;
}

/// A pixel's blue, green, red and opacity, in a picture of this size.
fn pixel(size: u32, position: struct { column: usize, row: usize }) [4]u8 {
    var in_tile: f32 = 0;
    var in_letter: f32 = 0;
    for (0..samples) |sample_row| {
        for (0..samples) |sample_column| {
            const from_left = place(size, .{ .pixel = position.column, .sample = sample_column });
            const from_top = place(size, .{ .pixel = position.row, .sample = sample_row });
            if (isInTile(from_left, from_top)) in_tile += 1;
            if (isInLetter(from_left, from_top)) in_letter += 1;
        }
    }
    if (in_tile == 0) return @splat(0);
    const letter_share = in_letter / in_tile;
    var color: [4]u8 = undefined;
    for (0..3) |channel| {
        const mixed = std.math.lerp(tile_color[channel], letter_color[channel], letter_share);
        color[2 - channel] = @intFromFloat(@round(mixed));
    }
    color[3] = @intFromFloat(@round(255 * in_tile / (samples * samples)));
    return color;
}

/// Where a sample of a pixel is on the grid, along one side of a picture of this size.
fn place(size: u32, indexes: struct { pixel: usize, sample: usize }) f32 {
    const within_pixel = (@as(f32, @floatFromInt(indexes.sample)) + 0.5) / samples;
    const pixels = @as(f32, @floatFromInt(indexes.pixel)) + within_pixel;
    return pixels * grid / @as(f32, @floatFromInt(size));
}

fn isInTile(from_left: f32, from_top: f32) bool {
    const from_center = grid / 2 - corner_radius;
    const beyond_across = @max(0, @abs(from_left - grid / 2) - from_center);
    const beyond_down = @max(0, @abs(from_top - grid / 2) - from_center);
    const beyond_squared = beyond_across * beyond_across + beyond_down * beyond_down;
    return beyond_squared <= corner_radius * corner_radius;
}

fn isInLetter(from_left: f32, from_top: f32) bool {
    if (from_left < letter.left or from_left > letter.right) return false;
    if (from_top < letter.top or from_top > letter.bottom) return false;
    const on_stem = from_left < letter.left + letter.stem or from_left > letter.right - letter.stem;
    if (on_stem) return true;
    const along = (from_top - letter.top) / (letter.bottom - letter.top);
    const diagonal_left = letter.left + along * (letter.right - letter.left - letter.diagonal);
    return from_left >= diagonal_left and from_left <= diagonal_left + letter.diagonal;
}

test "each picture's entry says where its bitmap is and how long it is" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try write(&output.writer);
    const icon = output.written();
    try std.testing.expectEqual(sizes.len, std.mem.readInt(u16, icon[4..6], .little));
    const entries = icon[6..][0 .. 16 * sizes.len];
    var end: usize = 6 + entries.len;
    for (sizes, 0..) |size, index| {
        const entry = entries[16 * index ..][0..16];
        const offset = std.mem.readInt(u32, entry[12..16], .little);
        try std.testing.expectEqual(end, offset);
        try std.testing.expectEqual(40, std.mem.readInt(u32, icon[offset..][0..4], .little));
        try std.testing.expectEqual(size, std.mem.readInt(u32, icon[offset + 4 ..][0..4], .little));
        end = offset + std.mem.readInt(u32, entry[8..12], .little);
    }
    try std.testing.expectEqual(icon.len, end);
}

test "the letter's diagonal goes from the top left to the bottom right" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    const size = grid;
    try writeBitmap(&output.writer, size);
    const pixels = output.written()[@sizeOf(BitmapHeader)..];
    const letter_pixel: [4]u8 = .{ 10, 6, 23, 255 };
    const tile_pixel: [4]u8 = .{ 30, 165, 240, 255 };
    const left = 6;
    const right = 9;
    for ([_]usize{ 3, 12 }, [_]usize{ left, right }) |row_from_top, on_letter| {
        const row = size - 1 - row_from_top;
        for ([_]usize{ left, right }) |column| {
            const expected = if (column == on_letter) letter_pixel else tile_pixel;
            try std.testing.expectEqual(expected, pixels[(row * size + column) * 4 ..][0..4].*);
        }
    }
}
