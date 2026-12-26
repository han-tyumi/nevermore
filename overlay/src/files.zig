//! Reading and replacing files, the app's own and other programs'.

const std = @import("std");
const Dir = std.Io.Dir;
const Allocator = std.mem.Allocator;

const win32 = @import("win32").everything;

/// Leaves room for large item filters, the largest files read whole.
const largest_file = 16 * 1024 * 1024;

/// Bounds how much of a huge log is read each time.
const largest_search = 16 * 1024 * 1024;

const invalid_search: win32.FindFileHandle = @bitCast(@intFromPtr(win32.INVALID_HANDLE_VALUE));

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

pub fn rename(io: std.Io, from: []const u8, to: []const u8) !void {
    try Dir.cwd().rename(from, .cwd(), to, io);
}

pub fn delete(io: std.Io, path: []const u8) !void {
    try Dir.cwd().deleteFile(io, path);
}

const Listed = struct { name: []u8, bytes: u64 };

/// The files in a folder. Windows lists their sizes along with them, so none have to be opened.
pub fn list(allocator: Allocator, folder: []const u8) ![]Listed {
    const pattern = try allocator.print("{s}/*", .{folder});
    defer allocator.free(pattern);
    const wide_pattern = try std.unicode.utf8ToUtf16LeAllocZ(allocator, pattern);
    defer allocator.free(wide_pattern);

    var found: std.ArrayList(Listed) = .empty;
    errdefer {
        for (found.items) |file| allocator.free(file.name);
        found.deinit(allocator);
    }
    var entry: win32.WIN32_FIND_DATAW = undefined;
    const search = win32.FindFirstFileW(wide_pattern, &entry);
    if (search == invalid_search) return error.FolderNotFound;
    defer _ = win32.FindClose(search);
    while (true) {
        const attributes: win32.FILE_FLAGS_AND_ATTRIBUTES = @bitCast(entry.dwFileAttributes);
        if (attributes.FILE_ATTRIBUTE_DIRECTORY == 0) {
            const name = try std.unicode.utf16LeToUtf8Alloc(
                allocator,
                std.mem.sliceTo(&entry.cFileName, 0),
            );
            errdefer allocator.free(name);
            const bytes = @as(u64, entry.nFileSizeHigh) << 32 | entry.nFileSizeLow;
            try found.append(allocator, .{ .name = name, .bytes = bytes });
        }
        if (win32.FindNextFileW(search, &entry) == 0) break;
    }
    return found.toOwnedSlice(allocator);
}

/// The lines with any of these texts in them, in order.
pub fn linesWith(
    allocator: Allocator,
    io: std.Io,
    path: []const u8,
    texts: []const []const u8,
) ![][]u8 {
    const file = try Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    const length = try file.length(io);

    // In a longer file, the byte before the search tells whether its first line is whole.
    const is_cut = length > largest_search;
    const start = if (is_cut) length - largest_search - 1 else 0;
    const buffer = try allocator.alloc(u8, length - start);
    defer allocator.free(buffer);
    var searched = buffer[0..try file.readPositionalAll(io, buffer, start)];
    if (is_cut) {
        const first_line_end = std.mem.findScalar(u8, searched, '\n');
        searched = searched[if (first_line_end) |end| end + 1 else searched.len..];
    }

    var found: std.ArrayList([]u8) = .empty;
    errdefer {
        for (found.items) |line| allocator.free(line);
        found.deinit(allocator);
    }
    var lines = std.mem.splitScalar(u8, searched, '\n');
    while (lines.next()) |line| {
        for (texts) |text| {
            if (std.mem.find(u8, line, text) == null) continue;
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
    const settings = try Dir.path.join(
        std.testing.allocator,
        &.{ path, "missing folder", "settings.json" },
    );
    defer std.testing.allocator.free(settings);

    try create(io, settings, "first");
    try std.testing.expectError(error.PathAlreadyExists, create(io, settings, "second"));
    const text = try read(std.testing.allocator, io, settings);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("first", text);
}

test "reads a file of a few megabytes, such as a large item filter" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    const path = try folder.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(path);
    const filter = try Dir.path.join(allocator, &.{ path, "large.filter" });
    defer allocator.free(filter);

    const written = try allocator.alloc(u8, 3 * 1024 * 1024);
    defer allocator.free(written);
    @memset(written, '#');
    try save(io, filter, written);
    const text = try read(allocator, io, filter);
    defer allocator.free(text);
    try std.testing.expectEqual(written.len, text.len);
}

test "a line that starts before the part of a log that's searched isn't found" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    const path = try folder.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(path);
    const log = try Dir.path.join(allocator, &.{ path, "Client.txt" });
    defer allocator.free(log);

    const searched = try allocator.alloc(u8, largest_search);
    defer allocator.free(searched);
    @memset(searched, '-');
    @memcpy(searched[0.."level 8\n".len], "level 8\n");
    searched[searched.len - 1] = '\n';

    const before_searched = [_][]const u8{ "level 4\n", "level 4 " };
    const expected_lines = [_][]const []const u8{ &.{"level 8"}, &.{} };
    for (before_searched, expected_lines) |before, expected| {
        const text = try std.mem.concat(allocator, u8, &.{ before, searched });
        defer allocator.free(text);
        try save(io, log, text);
        const found = try linesWith(allocator, io, log, &.{"level"});
        defer {
            for (found) |line| allocator.free(line);
            allocator.free(found);
        }
        try std.testing.expectEqual(expected.len, found.len);
        for (expected, found) |line, found_line| {
            try std.testing.expectEqualStrings(line, found_line);
        }
    }
}

test "lists a folder's files with their sizes, and not what's deleted or the folders in it" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    const path = try folder.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(path);
    var names: [4][]u8 = undefined;
    for (&names, [_][]const u8{ "old", "new", "gone", "folder/inside" }) |*name, file| {
        name.* = try Dir.path.join(allocator, &.{ path, file });
        try save(io, name.*, "12345");
    }
    defer for (names) |name| allocator.free(name);

    try delete(io, names[1]);
    try rename(io, names[0], names[1]);
    try delete(io, names[2]);
    const found = try list(allocator, path);
    defer {
        for (found) |file| allocator.free(file.name);
        allocator.free(found);
    }
    try std.testing.expectEqual(1, found.len);
    try std.testing.expectEqualStrings("new", found[0].name);
    try std.testing.expectEqual(5, found[0].bytes);
    try std.testing.expectError(error.FolderNotFound, list(allocator, names[2]));
}

test "a changed overlay file is tested in CI" {
    if (try std.testing.environ.contains(std.testing.allocator, "GITHUB_ACTIONS")) {
        return error.FailedOnPurpose;
    }
}
