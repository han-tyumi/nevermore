//! Tells a new press of a shortcut from one that's still held.
//!
//! Some controllers send a held button as a string of presses, about 295 milliseconds down and 15 to
//! 32 up, for as long as it's held.
const std = @import("std");

pub const Shortcut = struct { modifiers: u32, key: u32 };

/// A key has to be seen up for this long to have been let go.
const longest_gap_milliseconds = 100;

pub const Hold = struct {
    shortcut: Shortcut,

    /// When the key was first seen up, unless it has been down since.
    up_since: ?u64 = null,

    /// Takes in whether the key is down now, and returns when it was let go once that's certain.
    pub fn letGoAt(hold: *Hold, now: u64, is_down: bool) ?u64 {
        if (is_down) hold.up_since = null else if (hold.up_since == null) hold.up_since = now;
        const up_since = hold.up_since orelse return null;
        return if (now - up_since >= longest_gap_milliseconds) up_since else null;
    }
};

/// Whether a press is a new one, which starts another hold. The rest belong to a hold from before,
/// along with any that come before its key was seen up, such as while its first press is handled.
/// A press that there's no room to keep track of can't count, because the next one would too.
pub fn isNewPress(holds: *std.ArrayList(Hold), shortcut: Shortcut, pressed_at: u64) bool {
    for (holds.items) |*hold| {
        if (!std.meta.eql(hold.shortcut, shortcut)) continue;
        defer hold.up_since = null;
        const up_since = hold.up_since orelse return false;
        return pressed_at -| up_since >= longest_gap_milliseconds;
    }
    holds.appendBounded(.{ .shortcut = shortcut }) catch return false;
    return true;
}

const look: Shortcut = .{ .modifiers = 0, .key = 0x78 };
const other: Shortcut = .{ .modifiers = 3, .key = 0x44 };

const Press = struct { down: u64, up: u64, shortcut: Shortcut = look };

/// What came of some presses, when handling each new one takes a while and nothing is seen meanwhile.
const Outcome = struct {
    buffers: struct { holds: [4]Hold = undefined, handled: [8]u64 = undefined, let_go: [8]u64 = undefined } = .{},
    handled: std.ArrayList(u64) = .empty,
    let_go: std.ArrayList(u64) = .empty,

    fn of(outcome: *Outcome, presses: []const Press, handling_milliseconds: u64) !void {
        const check_milliseconds = 16;
        var holds: std.ArrayList(Hold) = .initBuffer(&outcome.buffers.holds);
        outcome.handled = .initBuffer(&outcome.buffers.handled);
        outcome.let_go = .initBuffer(&outcome.buffers.let_go);
        var now: u64 = 0;
        var next: usize = 0;
        while (next < presses.len or holds.items.len > 0) : (now += check_milliseconds) {
            while (next < presses.len and presses[next].down <= now) : (next += 1) {
                if (!isNewPress(&holds, presses[next].shortcut, presses[next].down)) continue;
                try outcome.handled.appendBounded(presses[next].down);
                now += handling_milliseconds;
            }
            var index = holds.items.len;
            while (index > 0) {
                index -= 1;
                const let_go_at = holds.items[index].letGoAt(now, isDown(presses, holds.items[index].shortcut, now)) orelse continue;
                try outcome.let_go.appendBounded(let_go_at);
                _ = holds.swapRemove(index);
            }
        }
    }

    fn isDown(presses: []const Press, shortcut: Shortcut, now: u64) bool {
        for (presses) |press| {
            if (std.meta.eql(press.shortcut, shortcut) and press.down <= now and now < press.up) return true;
        }
        return false;
    }
};

/// What a controller sends for a button held this long, with the gaps going from 15 to 32.
fn heldButton(comptime milliseconds: u64) []const Press {
    return comptime sent: {
        var presses: []const Press = &.{};
        var down: u64 = 0;
        while (down < milliseconds) : (down += 295 + 15 + presses.len * 5 % 18) {
            presses = presses ++ .{Press{ .down = down, .up = down + 295 }};
        }
        break :sent presses;
    };
}

test "a tap is handled once, and let go of by the time it has been" {
    var outcome: Outcome = .{};
    try outcome.of(heldButton(1), 900);
    try std.testing.expectEqualSlices(u64, &.{0}, outcome.handled.items);
    try std.testing.expectEqualSlices(u64, &.{900}, outcome.let_go.items);
}

test "a button held for 10 seconds is one press, wherever the gaps fall when it has been handled" {
    const held = heldButton(10000);
    for (0..40) |step| {
        var outcome: Outcome = .{};
        try outcome.of(held, 600 + step * 10);
        try std.testing.expectEqualSlices(u64, &.{0}, outcome.handled.items);
        try std.testing.expectEqual(1, outcome.let_go.items.len);
        const late = outcome.let_go.items[0] - held[held.len - 1].up;
        try std.testing.expect(late <= 16);
    }
}

test "a hold let go while it's being handled is one press" {
    var outcome: Outcome = .{};
    try outcome.of(heldButton(700), 1200);
    try std.testing.expectEqualSlices(u64, &.{0}, outcome.handled.items);
    try std.testing.expectEqualSlices(u64, &.{1200}, outcome.let_go.items);
}

test "pressing again while the first press is handled does nothing" {
    var outcome: Outcome = .{};
    try outcome.of(&.{ .{ .down = 0, .up = 295 }, .{ .down = 500, .up = 795 } }, 900);
    try std.testing.expectEqualSlices(u64, &.{0}, outcome.handled.items);
}

test "a press soon after letting go is a new one" {
    const held = comptime heldButton(3000);
    const let_go_at = held[held.len - 1].up;
    const again: Press = .{ .down = let_go_at + 130, .up = let_go_at + 420 };
    var outcome: Outcome = .{};
    try outcome.of(held ++ .{again}, 900);
    try std.testing.expectEqualSlices(u64, &.{ 0, again.down }, outcome.handled.items);
}

test "another shortcut waits its turn, without making the held one count again" {
    const held = comptime heldButton(3000);
    const meanwhile: Press = .{ .down = 400, .up = 695, .shortcut = other };
    var outcome: Outcome = .{};
    try outcome.of(held[0..2] ++ .{meanwhile} ++ held[2..], 900);
    try std.testing.expectEqualSlices(u64, &.{ 0, meanwhile.down }, outcome.handled.items);
}
