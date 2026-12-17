//! Tells a new press of a shortcut from one that's still held, and the second press of a double one
//! from both.
//!
//! Some controllers send a held button as a string of presses, about 48 or 295 milliseconds down,
//! depending on their settings, and 13 to 32 up, for as long as it's held.
const std = @import("std");

pub const Shortcut = struct { modifiers: u32, key: u32 };

/// A key has to be seen up for this long to have been let go.
const longest_gap_milliseconds = 100;

/// For a double press, the key has to be up for this long in between. That's more than twice as long as
/// the gaps in a hold, and shorter than the time between two quick presses.
const shortest_break_milliseconds = 70;

/// The second press of a double one starts this soon after the first. The third part of a hold doesn't.
const longest_double_milliseconds = 600;

/// With longer between two checks, a key could have been down and up again unseen.
const longest_unseen_milliseconds = 40;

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

/// Watches the key of a press for a second one. Another thread does that, because this can't wait until
/// the first press is handled.
pub const DoublePress = struct {
    shortcut: Shortcut,
    pressed_at: u64,
    checked_at: u64,
    up_since: ?u64 = null,

    /// When it was certain that the key was let go, or 0 until then.
    let_go_at: std.atomic.Value(u64) = .init(0),
    has_second: std.atomic.Value(bool) = .init(false),

    pub fn of(shortcut: Shortcut, pressed_at: u64) DoublePress {
        return .{ .shortcut = shortcut, .pressed_at = pressed_at, .checked_at = pressed_at };
    }

    /// Takes in whether the key was down just before now.
    pub fn check(double: *DoublePress, now: u64, is_down: bool) void {
        defer double.checked_at = now;
        if (is_down) {
            double.up_since = null;
            if (double.isSecond(now)) double.has_second.store(true, .release);
            return;
        }
        if (now - double.checked_at > longest_unseen_milliseconds) double.up_since = null;
        const up_since = double.up_since orelse now;
        double.up_since = up_since;
        if (now - up_since >= shortest_break_milliseconds and double.let_go_at.load(.acquire) == 0) double.let_go_at.store(now, .release);
    }

    /// Whether a press at this time is the second one.
    fn isSecond(double: *const DoublePress, pressed_at: u64) bool {
        const let_go_at = double.let_go_at.load(.acquire);
        return let_go_at != 0 and pressed_at >= let_go_at and !double.isTooLate(pressed_at);
    }

    pub fn isTooLate(double: *const DoublePress, now: u64) bool {
        return now -| double.pressed_at > longest_double_milliseconds;
    }
};

/// Tells what a press is, going by the holds there are and the press before it if that can be doubled.
pub fn kindOf(holds: *std.ArrayList(Hold), before: ?*const DoublePress, shortcut: Shortcut, pressed_at: u64) enum { repeated, new, second } {
    const is_new = isNewPress(holds, shortcut, pressed_at);
    if (before) |double| {
        if (std.meta.eql(double.shortcut, shortcut) and double.isSecond(pressed_at)) return .second;
    }
    return if (is_new) .new else .repeated;
}

/// Whether a press is a new one, which starts another hold. The rest belong to a hold from before,
/// along with any that come before its key was seen up, such as while its first press is handled.
/// A press that there's no room to keep track of can't count, because the next one would too.
fn isNewPress(holds: *std.ArrayList(Hold), shortcut: Shortcut, pressed_at: u64) bool {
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

const Card = enum { single, double };

/// What came of some presses, when handling each new one takes a while and nothing is seen meanwhile,
/// except by the thread that watches for a second press if there can be one.
const Outcome = struct {
    can_double: bool = false,
    now: u64 = 0,
    double: ?DoublePress = null,
    buffers: struct { holds: [4]Hold = undefined, handled: [8]u64 = undefined, let_go: [8]u64 = undefined, cards: [8]Card = undefined } = .{},
    handled: std.ArrayList(u64) = .empty,
    let_go: std.ArrayList(u64) = .empty,
    cards: std.ArrayList(Card) = .empty,

    fn of(outcome: *Outcome, presses: []const Press, handling_milliseconds: u64) !void {
        const check_milliseconds = 16;
        var holds: std.ArrayList(Hold) = .initBuffer(&outcome.buffers.holds);
        outcome.handled = .initBuffer(&outcome.buffers.handled);
        outcome.let_go = .initBuffer(&outcome.buffers.let_go);
        outcome.cards = .initBuffer(&outcome.buffers.cards);
        var next: usize = 0;
        while (next < presses.len or holds.items.len > 0) : (outcome.pass(presses, check_milliseconds)) {
            while (next < presses.len and presses[next].down <= outcome.now) : (next += 1) {
                const press = presses[next];
                switch (kindOf(&holds, if (outcome.double) |*double| double else null, press.shortcut, press.down)) {
                    .repeated => continue,
                    .second => try outcome.answerSecond(),
                    .new => {
                        try outcome.handled.appendBounded(press.down);
                        outcome.double = if (outcome.can_double) .of(press.shortcut, press.down) else null;
                        outcome.pass(presses, handling_milliseconds);
                        if (outcome.hasSecond()) try outcome.answerSecond() else try outcome.cards.appendBounded(.single);
                    },
                }
            }
            const now = outcome.now;
            var index = holds.items.len;
            while (index > 0) {
                index -= 1;
                const let_go_at = holds.items[index].letGoAt(now, isDown(presses, holds.items[index].shortcut, now)) orelse continue;
                try outcome.let_go.appendBounded(let_go_at);
                _ = holds.swapRemove(index);
            }
        }
    }

    fn answerSecond(outcome: *Outcome) !void {
        outcome.double = null;
        try outcome.cards.appendBounded(.double);
    }

    fn hasSecond(outcome: *Outcome) bool {
        const double = outcome.double orelse return false;
        return double.has_second.raw;
    }

    fn pass(outcome: *Outcome, presses: []const Press, milliseconds: u64) void {
        for (0..milliseconds) |_| {
            outcome.now += 1;
            if (outcome.double) |*double| double.check(outcome.now, isDown(presses, double.shortcut, outcome.now));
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
    return sentAs(295, milliseconds);
}

/// The same from one that's set to send short presses.
fn heldShortButton(comptime milliseconds: u64) []const Press {
    return sentAs(48, milliseconds);
}

fn sentAs(comptime press_milliseconds: u64, comptime milliseconds: u64) []const Press {
    return comptime sent: {
        var presses: []const Press = &.{};
        var down: u64 = 0;
        while (down < milliseconds) : (down += press_milliseconds + 15 + presses.len * 5 % 18) {
            presses = presses ++ .{Press{ .down = down, .up = down + press_milliseconds }};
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

fn expectCards(expected: []const Card, presses: []const Press, handling_milliseconds: u64) !void {
    var outcome: Outcome = .{ .can_double = true };
    try outcome.of(presses, handling_milliseconds);
    try std.testing.expectEqualSlices(Card, expected, outcome.cards.items);
}

test "pressing twice gives one card while the first press is handled, and another after that" {
    for ([_]u64{ 150, 200, 310, 327, 450, 595 }) |again| {
        const presses = [_]Press{ .{ .down = 0, .up = 70 }, .{ .down = again, .up = again + 70 } };
        try expectCards(&.{.double}, &presses, 700);
        try expectCards(&.{ .single, .double }, &presses, 100);
    }
}

test "holding the second press is still one press, until it's let go" {
    const held = comptime heldButton(5000);
    var presses: [held.len + 1]Press = undefined;
    presses[0] = .{ .down = 0, .up = 80 };
    for (presses[1..], held) |*press, part| press.* = .{ .down = part.down + 200, .up = part.up + 200 };
    var outcome: Outcome = .{ .can_double = true };
    try outcome.of(&presses, 700);
    try std.testing.expectEqualSlices(Card, &.{.double}, outcome.cards.items);
    try std.testing.expectEqual(1, outcome.let_go.items.len);
    try std.testing.expect(outcome.let_go.items[0] >= presses[presses.len - 1].up);
}

test "a held button is never pressed twice, however long it's held" {
    inline for (.{ 1, 311, 650, 900, 1300, 5000 }) |held_for| {
        for (0..12) |step| try expectCards(&.{.single}, heldButton(held_for), 100 + step * 100);
    }
}

test "a held button that sends short presses is never pressed twice" {
    inline for (.{ 1, 130, 311, 650, 1300, 3000 }) |held_for| {
        for (0..12) |step| try expectCards(&.{.single}, heldShortButton(held_for), 100 + step * 100);
    }
}

test "two clicks that a controller sends as short presses are a double one" {
    const first = [_]Press{ .{ .down = 0, .up = 48 }, .{ .down = 63, .up = 111 }, .{ .down = 132, .up = 181 } };
    const second = [_]Press{ .{ .down = 357, .up = 405 }, .{ .down = 420, .up = 468 }, .{ .down = 490, .up = 535 } };
    try expectCards(&.{.double}, &(first ++ second), 700);
    try expectCards(&.{ .single, .double }, &(first ++ second), 100);
}

test "two clicks that a controller stretches are a hold, unless there's a clear break between them" {
    const first: Press = .{ .down = 0, .up = 295 };
    try expectCards(&.{.single}, &.{ first, .{ .down = 327, .up = 622 } }, 700);
    try expectCards(&.{.single}, &.{ first, .{ .down = 360, .up = 655 } }, 700);
    try expectCards(&.{.double}, &.{ first, .{ .down = 370, .up = 665 } }, 700);
    try expectCards(&.{.double}, &.{ first, .{ .down = 600, .up = 895 } }, 700);
}

test "two looks about a second apart aren't a double press" {
    for ([_]u64{ 620, 800, 1000, 1300 }) |again| {
        try expectCards(&.{ .single, .single }, &.{ .{ .down = 0, .up = 295 }, .{ .down = again, .up = again + 295 } }, 500);
    }
}

test "another shortcut isn't the second press" {
    try expectCards(&.{ .single, .single }, &.{ .{ .down = 0, .up = 70 }, .{ .down = 200, .up = 270, .shortcut = other } }, 700);
}

test "a key that wasn't watched for a while may have been held" {
    var double: DoublePress = .of(look, 0);
    double.check(300, false);
    double.check(615, false);
    double.check(625, true);
    try std.testing.expect(!double.has_second.raw);

    double = .of(look, 0);
    double.check(40, false);
    double.check(300, false);
    double.check(312, true);
    try std.testing.expect(!double.has_second.raw);

    // A short press fits between these checks.
    double = .of(look, 0);
    double.check(60, false);
    double.check(72, false);
    double.check(121, false);
    double.check(133, false);
    double.check(141, true);
    try std.testing.expect(!double.has_second.raw);
}
