//! Checks the Roc files for comments that have no end and that preen lets through, and prints
//! `file:line: what's wrong` for each.
//!
//! `zig build style -- <folder>...` checks the `.roc` files in each folder.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    var has_problem = false;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buffer);
    const output = &stdout.interface;
    for ((try init.minimal.args.toSlice(arena))[1..]) |path| {
        var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
        defer folder.close(io);
        var entries = folder.iterate();
        while (try entries.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".roc")) continue;
            const source = try folder.readFileAlloc(io, entry.name, arena, .unlimited);
            for (try commentsWithoutEnd(arena, source)) |line_number| {
                const place = .{ path, entry.name, line_number };
                try output.print("{s}/{s}:{d}: a comment ends with a full stop\n", place);
                has_problem = true;
            }
        }
    }
    try output.flush();
    if (has_problem) std.process.exit(1);
}

/// The last line, counted from 1, of each comment that has no end and that preen lets through.
fn commentsWithoutEnd(allocator: Allocator, source: []const u8) ![]usize {
    var found: std.ArrayList(usize) = .empty;
    var lines = std.mem.splitScalar(u8, source, '\n');
    var line_number: usize = 1;
    while (lines.next()) |line| : (line_number += 1) {
        const marker = markerOf(line);
        const is_comment = marker.len == 1 or marker.len == 2;
        if (!is_comment or markerOf(lines.peek() orelse "").len == marker.len) continue;
        const words = std.mem.trim(u8, std.mem.trimStart(u8, line, "\t")[marker.len..], " ");
        if (hasEnd(words)) continue;
        if (words.len == 0 or words[0] == '#' or isLabelled(words)) {
            try found.append(allocator, line_number);
        }
    }
    return found.items;
}

/// The `#`, `##` or longer that starts a line that's only a comment, or nothing for other lines.
fn markerOf(line: []const u8) []const u8 {
    const body = std.mem.trimStart(u8, line, "\t");
    return body[0 .. std.mem.findNone(u8, body, "#") orelse body.len];
}

fn hasEnd(words: []const u8) bool {
    const unwrapped = std.mem.trimEnd(u8, words, "\")`]*'");
    for ([_][]const u8{ ".", "?", "!", ":", "…" }) |end| {
        if (std.mem.endsWith(u8, unwrapped, end)) return true;
    }
    return false;
}

/// Whether words start with a name and a colon, as in `Note: Unused`, which preen can take for a
/// type's annotation. The formatter puts a space before a type's colon.
fn isLabelled(words: []const u8) bool {
    const label = words[0 .. std.mem.findScalar(u8, words, ':') orelse return false];
    for (std.mem.trimEnd(u8, label, "!")) |character| {
        if (!std.ascii.isAlphanumeric(character) and character != '_') return false;
    }
    return label.len > 0 and !std.ascii.isDigit(label[0]);
}

/// Checks a source written with four spaces for a tab, as Zig's strings can't hold a tab.
fn expectWithoutEnd(source: []const u8, line_numbers: []const usize) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const tabbed = try std.mem.replaceOwned(u8, arena.allocator(), source, "    ", "\t");
    const found = try commentsWithoutEnd(arena.allocator(), tabbed);
    try std.testing.expectEqualSlices(usize, line_numbers, found);
}

test "a comment has an end" {
    try expectWithoutEnd(
        \\# A first line,
        \\# and a last one.
        \\## A doc comment, such as "You have 2 to sell."
        \\helper = 8   # Not a line of its own
        \\
        \\# Is it a question?
        \\
        \\# (It's one!)
        \\
        \\## A list:
        \\
        \\### A header
        \\
        \\# total : U64
        \\
        \\# total = 8
        \\
        \\# preen finds this one
    , &.{});
    try expectWithoutEnd(
        \\# An empty line comes after the end.
        \\#
        \\
        \\Module :: [].{
        \\    ## The text is
        \\    ## # to # Damage
        \\}
        \\
        \\# Note: Unused
    , &.{ 2, 6, 9 });
}
