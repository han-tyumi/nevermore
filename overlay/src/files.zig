//! Reading and replacing files, the app's own and other programs'.
const std = @import("std");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

const largest_file = 1024 * 1024;

/// Bounds how much of a huge log is read each time.
const largest_search = 16 * 1024 * 1024;

pub fn read(allocator: Allocator, io: std.Io, path: []const u8) ![]u8 {
    return Dir.cwd().readFileAlloc(io, path, allocator, .limited(largest_file));
}

/// Replaces the file in one step, so a crash can't leave half of it.
pub fn save(io: std.Io, path: []const u8, text: []const u8) !void {
    var file = try Dir.cwd().createFileAtomic(io, path, .{ .make_path = true, .replace = true });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, text);
    try file.replace(io);
}

/// Writes a file only if there's none, also in one step.
pub fn create(io: std.Io, path: []const u8, text: []const u8) !void {
    var file = try Dir.cwd().createFileAtomic(io, path, .{ .make_path = true, .replace = false });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, text);
    try file.link(io);
}

/// The lines with any of these texts in them, in order.
pub fn linesWith(allocator: Allocator, io: std.Io, path: []const u8, texts: []const []const u8) ![][]u8 {
    const file = try Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    const length = try file.length(io);
    const start = length -| largest_search;
    const buffer = try allocator.alloc(u8, @intCast(length - start));
    defer allocator.free(buffer);

    var found: std.ArrayList([]u8) = .empty;
    errdefer {
        for (found.items) |line| allocator.free(line);
        found.deinit(allocator);
    }
    var lines = std.mem.splitScalar(u8, buffer[0..try file.readPositionalAll(io, buffer, start)], '\n');
    while (lines.next()) |line| {
        for (texts) |text| {
            if (std.mem.indexOf(u8, line, text) == null) continue;
            try found.append(allocator, try allocator.dupe(u8, std.mem.trimEnd(u8, line, "\r")));
            break;
        }
    }
    return found.toOwnedSlice(allocator);
}

test "a file that exists is never replaced by a new one" {
    const io = std.testing.io;
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    const path = try folder.dir.realPathFileAlloc(io, ".", std.testing.allocator);
    defer std.testing.allocator.free(path);
    const settings = try std.fs.path.join(std.testing.allocator, &.{ path, "missing folder", "settings.json" });
    defer std.testing.allocator.free(settings);

    try create(io, settings, "first");
    try std.testing.expectError(error.PathAlreadyExists, create(io, settings, "second"));
    const text = try read(std.testing.allocator, io, settings);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("first", text);
}
