//! Draws the program's icon: a dark N on an amber tile, so it stands out on light and dark taskbars.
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
    var file = try std.Io.Dir.cwd().createFile(init.io, arguments[1], .{});
    defer file.close(init.io);
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(init.io, &buffer);
    try write(&writer.interface);
    try writer.interface.flush();
}

/// An .ico file lists its pictures first. Each one is a bitmap, from the bottom row up, followed by
/// an unused mask.
fn write(output: *std.Io.Writer) !void {
    const header_length = 6;
    const entry_length = 16;
    try output.writeInt(u16, 0, .little);
    try output.writeInt(u16, 1, .little);
    try output.writeInt(u16, sizes.len, .little);
    var offset: u32 = header_length + entry_length * sizes.len;
    for (sizes) |size| {
        const length = bitmap_header_length + size * size * 4 + maskLength(size);
        const shown_size: u8 = @truncate(size);
        try output.writeAll(&.{ shown_size, shown_size, 0, 0 });
        try output.writeInt(u16, 1, .little);
        try output.writeInt(u16, 32, .little);
        try output.writeInt(u32, length, .little);
        try output.writeInt(u32, offset, .little);
        offset += length;
    }
    for (sizes) |size| try writeBitmap(output, size);
}

const bitmap_header_length = 40;

/// The mask has a bit for each pixel, and its rows fill whole groups of 32.
fn maskLength(size: u32) u32 {
    return (size + 31) / 32 * 4 * size;
}

fn writeBitmap(output: *std.Io.Writer, size: u32) !void {
    try output.writeInt(u32, bitmap_header_length, .little);
    try output.writeInt(u32, size, .little);
    try output.writeInt(u32, size * 2, .little);
    try output.writeInt(u16, 1, .little);
    try output.writeInt(u16, 32, .little);
    try output.splatByteAll(0, bitmap_header_length - 16);
    for (0..size) |row| {
        for (0..size) |column| try output.writeAll(&pixel(column, size - 1 - row, size));
    }
    try output.splatByteAll(0, maskLength(size));
}

/// The pixel's blue, green, red and opacity.
fn pixel(column: usize, row: usize, size: u32) [4]u8 {
    var in_tile: f32 = 0;
    var in_letter: f32 = 0;
    for (0..samples) |down| {
        for (0..samples) |across| {
            const x = place(column, across, size);
            const y = place(row, down, size);
            if (isInTile(x, y)) in_tile += 1;
            if (isInLetter(x, y)) in_letter += 1;
        }
    }
    if (in_tile == 0) return @splat(0);
    const letter_share = in_letter / in_tile;
    var color: [4]u8 = undefined;
    for (0..3) |channel| color[2 - channel] = @intFromFloat(@round(std.math.lerp(tile_color[channel], letter_color[channel], letter_share)));
    color[3] = @intFromFloat(@round(255 * in_tile / (samples * samples)));
    return color;
}

fn place(pixel_index: usize, sample: usize, size: u32) f32 {
    const pixels = @as(f32, @floatFromInt(pixel_index)) + (@as(f32, @floatFromInt(sample)) + 0.5) / samples;
    return pixels * grid / @as(f32, @floatFromInt(size));
}

fn isInTile(x: f32, y: f32) bool {
    const from_center = grid / 2 - corner_radius;
    const beyond_x = @max(0, @abs(x - grid / 2) - from_center);
    const beyond_y = @max(0, @abs(y - grid / 2) - from_center);
    return beyond_x * beyond_x + beyond_y * beyond_y <= corner_radius * corner_radius;
}

fn isInLetter(x: f32, y: f32) bool {
    if (x < letter.left or x > letter.right or y < letter.top or y > letter.bottom) return false;
    if (x < letter.left + letter.stem or x > letter.right - letter.stem) return true;
    const along = (y - letter.top) / (letter.bottom - letter.top);
    const diagonal_left = letter.left + along * (letter.right - letter.left - letter.diagonal);
    return x >= diagonal_left and x <= diagonal_left + letter.diagonal;
}
