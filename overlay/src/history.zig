//! Remembers what was seen of the shortcuts' keys lately and what each press was taken for, to tell
//! why a press wasn't taken the way it was meant.

const std = @import("std");

const holds = @import("holds.zig");

/// Enough for a shortcut that's held for 15 seconds by a controller that sends short presses.
const most_events = 256;

pub const Event = struct {
    at: u64,
    key: u32,
    what: union(enum) {
        /// Windows says when a press came. While another one is handled, it's only taken later.
        pressed: struct { at: u64, taken_as: holds.Kind },
        seen: holds.Sighting.What,
        handled,
    },
};

/// The latest events, in the order of their times.
pub const History = struct {
    buffer: [most_events]Event = undefined,
    count: usize = 0,

    /// Without room, the oldest event goes.
    pub fn add(history: *History, event: Event) void {
        var events: std.ArrayList(Event) = .initBuffer(&history.buffer);
        events.items.len = history.count;
        if (events.items.len == most_events) _ = events.orderedRemove(0);
        var index = events.items.len;
        while (index > 0 and events.items[index - 1].at > event.at) index -= 1;
        events.insertAssumeCapacity(index, event);
        history.count = events.items.len;
    }

    /// Adds what the thread that watched for a second press saw, once that's done.
    pub fn addWatch(history: *History, double: *const holds.DoublePress) void {
        for (double.sightings()) |sighting| history.add(.{
            .at = sighting.at,
            .key = double.shortcut.key,
            .what = .{ .seen = sighting.what },
        });
    }

    pub fn write(history: *const History, writer: *std.Io.Writer, now: u64) !void {
        try writer.print("Written at {d}. Times are in milliseconds.\n", .{now});
        for (history.buffer[0..history.count]) |event| {
            try writer.print("{d} 0x{X} ", .{ event.at, event.key });
            switch (event.what) {
                .pressed => |press| try writer.print(
                    "pressed at {d}, taken as {t}\n",
                    .{ press.at, press.taken_as },
                ),
                .seen => |what| switch (what) {
                    .down => try writer.writeAll("seen down\n"),
                    .up => try writer.writeAll("seen up\n"),
                    .second => try writer.writeAll("seen pressed twice\n"),
                    .double_string => |presses| try writer.print(
                        "seen pressed twice, as one string of {d} short presses\n",
                        .{presses},
                    ),
                    .unwatched_since => |since| try writer.print("not seen since {d}\n", .{since}),
                },
                .handled => try writer.writeAll("handled\n"),
            }
        }
    }
};

const f14 = 0x7D;

fn expectWritten(history: *const History, expected: []const u8) !void {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try history.write(&output.writer, 2000);
    try std.testing.expectEqualStrings(expected, output.written());
}

test "what a double press that was missed looked like is told in order" {
    var double: holds.DoublePress = .of(.{ .modifiers = 0, .key = f14 }, 1000);
    double.check(true, .{ .asked_at = 1002, .answered_at = 1002 });
    double.check(false, .{ .asked_at = 1004, .answered_at = 1030 });
    double.check(true, .{ .asked_at = 1032, .answered_at = 1032 });

    var history: History = .{};
    const taken = [_]holds.Kind{ .new, .repeated };
    for ([_]u64{ 1000, 1031 }, taken) |pressed_at, taken_as| history.add(.{
        .at = pressed_at + 1,
        .key = f14,
        .what = .{ .pressed = .{ .at = pressed_at, .taken_as = taken_as } },
    });
    history.add(.{ .at = 1060, .key = f14, .what = .handled });
    history.addWatch(&double);
    try expectWritten(&history,
        \\Written at 2000. Times are in milliseconds.
        \\1001 0x7D pressed at 1000, taken as new
        \\1004 0x7D seen up
        \\1030 0x7D not seen since 1002
        \\1032 0x7D pressed at 1031, taken as repeated
        \\1032 0x7D seen down
        \\1060 0x7D handled
        \\
    );
}

test "a second press that was seen is told" {
    var double: holds.DoublePress = .of(.{ .modifiers = 0, .key = f14 }, 1000);
    double.check(false, .{ .asked_at = 1010, .answered_at = 1010 });
    double.check(false, .{ .asked_at = 1040, .answered_at = 1040 });
    double.check(true, .{ .asked_at = 1045, .answered_at = 1045 });

    var history: History = .{};
    history.addWatch(&double);
    try expectWritten(&history,
        \\Written at 2000. Times are in milliseconds.
        \\1010 0x7D seen up
        \\1040 0x7D not seen since 1010
        \\1045 0x7D seen down
        \\1045 0x7D seen pressed twice
        \\
    );
}

test "a string that was taken as pressed twice is told" {
    var double: holds.DoublePress = .of(.{ .modifiers = 0, .key = f14 }, 1000);
    for (1000..1400) |now| {
        const is_down = now < 1330 and (now - 1000) % 70 < 50;
        double.check(is_down, .{ .asked_at = now, .answered_at = now });
    }

    var history: History = .{};
    for (double.sightings()) |sighting| {
        if (sighting.what != .double_string) continue;
        history.add(.{ .at = sighting.at, .key = f14, .what = .{ .seen = sighting.what } });
    }
    try expectWritten(&history,
        \\Written at 2000. Times are in milliseconds.
        \\1357 0x7D seen pressed twice, as one string of 5 short presses
        \\
    );
}

test "the oldest events go once there's no room" {
    var history: History = .{};
    for (0..most_events + 2) |at| history.add(.{ .at = at, .key = f14, .what = .handled });
    try std.testing.expectEqual(most_events, history.count);
    try std.testing.expectEqual(2, history.buffer[0].at);
    try std.testing.expectEqual(most_events + 1, history.buffer[most_events - 1].at);
}
