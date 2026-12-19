//! Tells a new press of a shortcut from one that's still held, and the second press of a double one
//! from both.
//!
//! Some controllers send a held button as a string of presses for as long as it's held. Depending
//! on their settings, each is down for about 48 milliseconds with 13 to 23 in between, or for about
//! 295 with 15 to 32.

const std = @import("std");

pub const Shortcut = struct { modifiers: u32, key: u32 };

/// A key has to be seen up for this long to have been let go.
const longest_gap_milliseconds = 100;

/// For a double press, the key has to be up for this long in between. After a short press, that
/// only has to be longer than the gaps in a hold, because two quick clicks can be just 31
/// milliseconds apart.
const shortest_break_milliseconds = struct {
    const after_short_press = 27;
    const after_long_press = 70;
};

const longest_short_press_milliseconds = 100;

/// The second press of a double one starts this soon after the first. The third part of a hold
/// doesn't.
const longest_double_milliseconds = 600;

/// With longer between two checks, a key could have been down and up again unseen.
const longest_unseen_milliseconds = 40;

/// With this long between two checks, a key that's held could have been up and down again unseen.
const shortest_gap_milliseconds = 13;

const most_sightings = 64;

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

/// Something that was seen of a key while it was watched for a second press.
pub const Sighting = struct {
    at: u64,
    what: What,

    pub const What = union(enum) { down, up, second, unwatched_since: u64 };
};

/// Watches the key of a press for a second one. Another thread does that, because this can't wait
/// until the first press is handled.
pub const DoublePress = struct {
    shortcut: Shortcut,
    pressed_at: u64,
    checked_at: u64,
    down_since: u64,
    up_since: ?u64 = null,

    /// When it was certain that the key was let go, or 0 until then.
    let_go_at: std.atomic.Value(u64) = .init(0),
    has_second: std.atomic.Value(bool) = .init(false),

    was_down: bool = true,
    sighting_buffer: [most_sightings]Sighting = undefined,
    sighting_count: usize = 0,

    pub fn of(shortcut: Shortcut, pressed_at: u64) DoublePress {
        return .{
            .shortcut = shortcut,
            .pressed_at = pressed_at,
            .checked_at = pressed_at,
            .down_since = pressed_at,
        };
    }

    /// Takes in whether the key was down at some moment between the two times. The key counts as up
    /// for no longer than it must have been, so a wait between asking and the answer can't make a
    /// break.
    pub fn check(
        double: *DoublePress,
        is_down: bool,
        times: struct { asked_at: u64, answered_at: u64 },
    ) void {
        const asked_at = times.asked_at;
        defer double.checked_at = times.answered_at;
        double.noticeChanges(is_down, .{ .asked_at = asked_at, .answered_at = times.answered_at });
        if (is_down) {
            if (double.up_since != null) double.down_since = asked_at;
            double.up_since = null;
            if (double.isSecond(asked_at)) {
                double.addSighting(.{ .at = asked_at, .what = .second });
                double.has_second.store(true, .release);
            }
            return;
        }
        if (asked_at -| double.checked_at > longest_unseen_milliseconds) double.up_since = null;
        const up_since = double.up_since orelse times.answered_at;
        double.up_since = up_since;
        const was_short = up_since -| double.down_since <= longest_short_press_milliseconds;
        const shortest_break: u64 = if (was_short)
            shortest_break_milliseconds.after_short_press
        else
            shortest_break_milliseconds.after_long_press;
        const has_break = asked_at -| up_since >= shortest_break;
        if (has_break and double.let_go_at.load(.acquire) == 0) {
            double.let_go_at.store(asked_at, .release);
        }
    }

    /// What the checks saw so far. Only for once the thread that does them is done.
    pub fn sightings(double: *const DoublePress) []const Sighting {
        return double.sighting_buffer[0..double.sighting_count];
    }

    fn noticeChanges(
        double: *DoublePress,
        is_down: bool,
        times: struct { asked_at: u64, answered_at: u64 },
    ) void {
        defer double.was_down = is_down;
        if (is_down != double.was_down) {
            double.addSighting(.{ .at = times.asked_at, .what = if (is_down) .down else .up });
        }
        if (times.answered_at -| double.checked_at >= shortest_gap_milliseconds) {
            double.addSighting(.{
                .at = times.answered_at,
                .what = .{ .unwatched_since = double.checked_at },
            });
        }
    }

    /// Without room, the first ones are the ones to keep, as they're the closest to the press.
    fn addSighting(double: *DoublePress, sighting: Sighting) void {
        if (double.sighting_count == most_sightings) return;
        double.sighting_buffer[double.sighting_count] = sighting;
        double.sighting_count += 1;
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

pub const Kind = enum { repeated, new, second };

/// Tells what a press is, going by the holds there are and the press before it if that can be
/// doubled.
pub fn kindOf(
    holds: *std.ArrayList(Hold),
    shortcut: Shortcut,
    options: struct { pressed_at: u64, before: ?*const DoublePress },
) Kind {
    const pressed_at = options.pressed_at;
    const is_new = isNewPress(holds, shortcut, .{ .pressed_at = pressed_at });
    if (options.before) |double| {
        if (std.meta.eql(double.shortcut, shortcut) and double.isSecond(pressed_at)) return .second;
    }
    return if (is_new) .new else .repeated;
}

/// Whether a press is a new one, which starts another hold. The rest belong to a hold from before,
/// along with any that come before its key was seen up, such as while its first press is handled.
/// A press that there's no room to keep track of can't count, because the next one would too.
fn isNewPress(
    holds: *std.ArrayList(Hold),
    shortcut: Shortcut,
    options: struct { pressed_at: u64 },
) bool {
    for (holds.items) |*hold| {
        if (!std.meta.eql(hold.shortcut, shortcut)) continue;
        defer hold.up_since = null;
        const up_since = hold.up_since orelse return false;
        return options.pressed_at -| up_since >= longest_gap_milliseconds;
    }
    holds.appendBounded(.{ .shortcut = shortcut }) catch return false;
    return true;
}

const look: Shortcut = .{ .modifiers = 0, .key = 0x78 };
const other: Shortcut = .{ .modifiers = 3, .key = 0x44 };

const Press = struct { down: u64, up: u64, shortcut: Shortcut = look };

const Card = enum { single, double };

/// What came of some presses, when handling each new one takes a while and nothing is seen
/// meanwhile, except by the thread that watches for a second press if there can be one.
const Outcome = struct {
    can_double: bool = false,
    now: u64 = 0,
    double: ?DoublePress = null,
    buffers: struct {
        holds: [4]Hold = undefined,
        handled: [8]u64 = undefined,
        let_go: [8]u64 = undefined,
        cards: [8]Card = undefined,
    } = .{},
    handled: std.ArrayList(u64) = .empty,
    let_go: std.ArrayList(u64) = .empty,
    cards: std.ArrayList(Card) = .empty,

    fn of(outcome: *Outcome, presses: []const Press, handling_milliseconds: u64) !void {
        const checks_apart = 16;
        var holds: std.ArrayList(Hold) = .initBuffer(&outcome.buffers.holds);
        outcome.handled = .initBuffer(&outcome.buffers.handled);
        outcome.let_go = .initBuffer(&outcome.buffers.let_go);
        outcome.cards = .initBuffer(&outcome.buffers.cards);
        var next: usize = 0;
        while (next < presses.len or holds.items.len > 0) : (outcome.pass(presses, checks_apart)) {
            while (next < presses.len and presses[next].down <= outcome.now) : (next += 1) {
                const press = presses[next];
                const before = if (outcome.double) |*double| double else null;
                const kind = kindOf(
                    &holds,
                    press.shortcut,
                    .{ .pressed_at = press.down, .before = before },
                );
                switch (kind) {
                    .repeated => continue,
                    .second => try outcome.answerSecond(),
                    .new => {
                        try outcome.handled.appendBounded(press.down);
                        outcome.double = null;
                        if (outcome.can_double) outcome.double = .of(press.shortcut, press.down);
                        outcome.pass(presses, handling_milliseconds);
                        if (outcome.hasSecond()) {
                            try outcome.answerSecond();
                        } else {
                            try outcome.cards.appendBounded(.single);
                        }
                    },
                }
            }
            const now = outcome.now;
            var index = holds.items.len;
            while (index > 0) {
                index -= 1;
                const hold = &holds.items[index];
                const is_down = isDown(presses, hold.shortcut, .{ .at = now });
                const let_go_at = hold.letGoAt(now, is_down) orelse continue;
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
            if (outcome.double) |*double| {
                const is_down = isDown(presses, double.shortcut, .{ .at = outcome.now });
                double.check(is_down, .{ .asked_at = outcome.now, .answered_at = outcome.now });
            }
        }
    }

    fn isDown(presses: []const Press, shortcut: Shortcut, options: struct { at: u64 }) bool {
        for (presses) |press| {
            if (!std.meta.eql(press.shortcut, shortcut)) continue;
            if (press.down <= options.at and options.at < press.up) return true;
        }
        return false;
    }
};

/// What a controller sends for a button held this long.
fn heldButton(comptime milliseconds: u64) []const Press {
    return sentAs(.{ .press = 295, .shortest_gap = 15, .longest_gap = 32 }, milliseconds);
}

/// The same from one that's set to send short presses.
fn heldShortButton(comptime milliseconds: u64) []const Press {
    return sentAs(.{ .press = 48, .shortest_gap = 13, .longest_gap = 23 }, milliseconds);
}

const Timing = struct { press: u64, shortest_gap: u64, longest_gap: u64 };

fn sentAs(comptime timing: Timing, comptime milliseconds: u64) []const Press {
    return comptime sent: {
        var presses: []const Press = &.{};
        var down: u64 = 0;
        const shortest_step = timing.press + timing.shortest_gap;
        const gap_spread = timing.longest_gap + 1 - timing.shortest_gap;
        while (down < milliseconds) : (down += shortest_step + presses.len * 5 % gap_spread) {
            presses = presses ++ .{Press{ .down = down, .up = down + timing.press }};
        }
        break :sent presses;
    };
}

fn expectCards(
    expected: []const Card,
    presses: []const Press,
    options: struct { handling_milliseconds: u64 },
) !void {
    var outcome: Outcome = .{ .can_double = true };
    try outcome.of(presses, options.handling_milliseconds);
    try std.testing.expectEqualSlices(Card, expected, outcome.cards.items);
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

test "pressing twice gives one card while the first press is handled, and another after that" {
    for ([_]u64{ 150, 200, 310, 327, 450, 595 }) |again| {
        const presses = [_]Press{ .{ .down = 0, .up = 70 }, .{ .down = again, .up = again + 70 } };
        try expectCards(&.{.double}, &presses, .{ .handling_milliseconds = 700 });
        try expectCards(&.{ .single, .double }, &presses, .{ .handling_milliseconds = 100 });
    }
}

test "holding the second press is still one press, until it's let go" {
    const held = comptime heldButton(5000);
    var presses: [held.len + 1]Press = undefined;
    presses[0] = .{ .down = 0, .up = 80 };
    for (presses[1..], held) |*press, part| press.* = .{
        .down = part.down + 200,
        .up = part.up + 200,
    };
    var outcome: Outcome = .{ .can_double = true };
    try outcome.of(&presses, 700);
    try std.testing.expectEqualSlices(Card, &.{.double}, outcome.cards.items);
    try std.testing.expectEqual(1, outcome.let_go.items.len);
    try std.testing.expect(outcome.let_go.items[0] >= presses[presses.len - 1].up);
}

test "a held button is never pressed twice, however long it's held" {
    inline for (.{ 1, 311, 650, 900, 1300, 5000 }) |held_for| {
        for (1..13) |step| {
            const held = heldButton(held_for);
            try expectCards(&.{.single}, held, .{ .handling_milliseconds = step * 100 });
        }
    }
}

test "a held button that sends short presses is never pressed twice" {
    inline for (.{ 1, 130, 311, 650, 1300, 3000 }) |held_for| {
        for (1..13) |step| {
            const held = heldShortButton(held_for);
            try expectCards(&.{.single}, held, .{ .handling_milliseconds = step * 100 });
        }
    }
}

test "two clicks that a controller sends as short presses are a double one" {
    const first = [_]Press{
        .{ .down = 0, .up = 48 },
        .{ .down = 63, .up = 111 },
        .{ .down = 132, .up = 181 },
    };
    const second = [_]Press{
        .{ .down = 357, .up = 405 },
        .{ .down = 420, .up = 468 },
        .{ .down = 490, .up = 535 },
    };
    try expectCards(&.{.double}, &(first ++ second), .{ .handling_milliseconds = 700 });
    try expectCards(&.{ .single, .double }, &(first ++ second), .{ .handling_milliseconds = 100 });
}

test "two quick clicks are a double one, however short the break a controller leaves between them" {
    const click = [_]Press{ .{ .down = 0, .up = 48 }, .{ .down = 65, .up = 113 } };
    for ([_]u64{ 31, 40, 43, 49, 58, 64, 80, 100 }) |pause| {
        const again = click[1].up + pause;
        var presses = click ++ click;
        for (presses[2..], click) |*press, part| press.* = .{
            .down = part.down + again,
            .up = part.up + again,
        };
        try expectCards(&.{.double}, &presses, .{ .handling_milliseconds = 700 });
    }
}

test "a wait between asking for the key and the answer isn't a break" {
    var double: DoublePress = .of(look, 0);
    double.check(false, .{ .asked_at = 48, .answered_at = 49 });
    double.check(false, .{ .asked_at = 67, .answered_at = 80 });
    double.check(true, .{ .asked_at = 82, .answered_at = 83 });
    try std.testing.expect(!double.has_second.raw);

    double = .of(look, 0);
    double.check(false, .{ .asked_at = 48, .answered_at = 64 });
    double.check(false, .{ .asked_at = 76, .answered_at = 77 });
    double.check(true, .{ .asked_at = 79, .answered_at = 80 });
    try std.testing.expect(!double.has_second.raw);
}

test "two clicks a controller stretches are a hold, unless there's a clear break between them" {
    const first: Press = .{ .down = 0, .up = 295 };
    const cards = [_]Card{ .single, .single, .double, .double };
    for ([_]u64{ 327, 360, 370, 600 }, cards) |again, card| {
        const second: Press = .{ .down = again, .up = again + 295 };
        try expectCards(&.{card}, &.{ first, second }, .{ .handling_milliseconds = 700 });
    }
}

test "two looks about a second apart aren't a double press" {
    for ([_]u64{ 620, 800, 1000, 1300 }) |again| {
        try expectCards(
            &.{ .single, .single },
            &.{ .{ .down = 0, .up = 295 }, .{ .down = again, .up = again + 295 } },
            .{ .handling_milliseconds = 500 },
        );
    }
}

test "another shortcut isn't the second press" {
    try expectCards(
        &.{ .single, .single },
        &.{ .{ .down = 0, .up = 70 }, .{ .down = 200, .up = 270, .shortcut = other } },
        .{ .handling_milliseconds = 700 },
    );
}

test "a key that wasn't watched for a while may have been held" {
    var double: DoublePress = .of(look, 0);
    double.check(false, .{ .asked_at = 300, .answered_at = 300 });
    double.check(false, .{ .asked_at = 615, .answered_at = 615 });
    double.check(true, .{ .asked_at = 625, .answered_at = 625 });
    try std.testing.expect(!double.has_second.raw);

    double = .of(look, 0);
    double.check(false, .{ .asked_at = 40, .answered_at = 40 });
    double.check(false, .{ .asked_at = 300, .answered_at = 300 });
    double.check(true, .{ .asked_at = 312, .answered_at = 312 });
    try std.testing.expect(!double.has_second.raw);

    // A short press fits between these checks.
    double = .of(look, 0);
    double.check(false, .{ .asked_at = 60, .answered_at = 60 });
    double.check(false, .{ .asked_at = 72, .answered_at = 72 });
    double.check(false, .{ .asked_at = 121, .answered_at = 121 });
    double.check(false, .{ .asked_at = 133, .answered_at = 133 });
    double.check(true, .{ .asked_at = 141, .answered_at = 141 });
    try std.testing.expect(!double.has_second.raw);
}

test "a wait between two checks is told once it's long enough to hide a gap in a hold" {
    var double: DoublePress = .of(look, 0);
    double.check(true, .{ .asked_at = 10, .answered_at = 12 });
    double.check(true, .{ .asked_at = 14, .answered_at = 25 });
    const expected: Sighting = .{ .at = 25, .what = .{ .unwatched_since = 12 } };
    try std.testing.expectEqualSlices(Sighting, &.{expected}, double.sightings());
}

test "only the first sightings are kept once there's no room" {
    var double: DoublePress = .of(look, 0);
    for (1..most_sightings + 2) |at| {
        double.check(at % 2 == 0, .{ .asked_at = at, .answered_at = at });
    }
    try std.testing.expectEqual(most_sightings, double.sightings().len);
    try std.testing.expectEqual(1, double.sightings()[0].at);
}
