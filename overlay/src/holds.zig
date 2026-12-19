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

/// What looks like one press can be up to three short ones, if the gaps between them could have
/// gone by unseen. A controller that sends long presses keeps the key down for longer than this.
const longest_short_presses_milliseconds = 200;

/// The second press of a double one starts this soon after the first. The third part of a hold
/// doesn't.
const longest_double_milliseconds = 600;

/// With longer between two checks, a key could have been down and up again unseen.
const longest_unseen_milliseconds = 40;

/// With this long between two checks, a key that's held could have been up and down again unseen.
const shortest_gap_milliseconds = 13;

const most_sightings = 64;
const most_watched = 32;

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

    /// Whether the key could have been up for a moment since `down_since`.
    could_miss_gap: bool = false,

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
        const was_up = double.up_since != null;
        const waited = times.answered_at -| double.checked_at;
        const is_late = waited >= shortest_gap_milliseconds;
        if (is_down) {
            if (was_up) {
                double.down_since = asked_at;
                double.could_miss_gap = false;
            }
            if (is_late) double.could_miss_gap = true;
            double.up_since = null;
            if (double.isSecond(asked_at)) {
                double.addSighting(.{ .at = asked_at, .what = .second });
                double.has_second.store(true, .release);
            }
            return;
        }
        if (!was_up and is_late) double.could_miss_gap = true;
        if (waited > longest_unseen_milliseconds) double.up_since = null;
        const up_since = double.up_since orelse times.answered_at;
        double.up_since = up_since;
        const longest_short: u64 = if (double.could_miss_gap)
            longest_short_presses_milliseconds
        else
            longest_short_press_milliseconds;
        const was_short = up_since -| double.down_since <= longest_short;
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

/// Watches every key that can be pressed twice, because one can be pressed while the press of
/// another is handled, and its press is only taken after that.
pub const Watch = struct {
    buffer: [most_watched]Watched = undefined,
    count: usize = 0,

    /// The key whose press was taken last, if that can become a double one.
    current: ?usize = null,

    const Watched = struct { shortcut: Shortcut, press: ?DoublePress = null };

    pub fn of(shortcuts: []const Shortcut) Watch {
        var watch: Watch = .{ .count = @min(shortcuts.len, most_watched) };
        for (watch.keys(), shortcuts[0..watch.count]) |*watched, shortcut| {
            watched.* = .{ .shortcut = shortcut };
        }
        return watch;
    }

    pub fn isOf(watch: *Watch, shortcuts: []const Shortcut) bool {
        if (watch.count != @min(shortcuts.len, most_watched)) return false;
        for (watch.keys(), shortcuts[0..watch.count]) |watched, shortcut| {
            if (!std.meta.eql(watched.shortcut, shortcut)) return false;
        }
        return true;
    }

    pub fn keys(watch: *Watch) []Watched {
        return watch.buffer[0..watch.count];
    }

    /// Makes this the press that can become a double one, with what was seen of its key since.
    pub fn take(watch: *Watch, shortcut: Shortcut, options: struct { pressed_at: u64 }) void {
        const pressed_at = options.pressed_at;
        watch.current = null;
        for (watch.keys(), 0..) |*watched, index| {
            if (!std.meta.eql(watched.shortcut, shortcut)) continue;
            watch.current = index;
            if (watched.press) |*press| {
                const seen_at = press.pressed_at;
                const apart = @max(seen_at, pressed_at) - @min(seen_at, pressed_at);
                if (apart <= longest_unseen_milliseconds) return;
            }
            watched.press = .of(shortcut, pressed_at);
        }
    }

    /// Leaves the last press behind, because its second one was taken.
    pub fn drop(watch: *Watch) void {
        if (watch.current) |index| watch.buffer[index].press = null;
        watch.current = null;
    }

    /// The press that was taken last, if that can become a double one.
    pub fn taken(watch: *Watch) ?*DoublePress {
        const index = watch.current orelse return null;
        return if (watch.buffer[index].press) |*press| press else null;
    }

    /// Takes in whether one of the keys was down at some moment between the two times. A key that
    /// goes down while it's not too late for a second press belongs to the press before, and the
    /// press that was taken last stays until another is.
    pub fn check(
        watch: *Watch,
        index: usize,
        options: struct { is_down: bool, asked_at: u64, answered_at: u64 },
    ) void {
        const asked_at = options.asked_at;
        const watched = &watch.buffer[index];
        if (watched.press) |*press| {
            if (press.has_second.load(.acquire)) return;
            if (!press.isTooLate(asked_at)) return press.check(
                options.is_down,
                .{ .asked_at = asked_at, .answered_at = options.answered_at },
            );
            if (watch.current == index) return;
        }
        if (options.is_down) watched.press = .of(watched.shortcut, asked_at);
    }

    /// Whether the press that was taken last has become a double one, or can't any more.
    pub fn isDone(watch: *Watch, now: u64) bool {
        const press = watch.taken() orelse return true;
        return press.has_second.load(.acquire) or press.isTooLate(now);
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
    watch: Watch = .{},

    /// When the thread that watches gets no answer.
    wait: struct { from: u64 = 0, milliseconds: u64 = 0 } = .{},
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
        if (outcome.can_double) outcome.watch = .of(&.{ look, other });
        var next: usize = 0;
        while (next < presses.len or holds.items.len > 0) : (outcome.pass(presses, checks_apart)) {
            while (next < presses.len and presses[next].down <= outcome.now) : (next += 1) {
                const press = presses[next];
                const kind = kindOf(
                    &holds,
                    press.shortcut,
                    .{ .pressed_at = press.down, .before = outcome.watch.taken() },
                );
                switch (kind) {
                    .repeated => continue,
                    .second => try outcome.answerSecond(),
                    .new => {
                        try outcome.handled.appendBounded(press.down);
                        outcome.watch.take(press.shortcut, .{ .pressed_at = press.down });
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
        outcome.watch.drop();
        try outcome.cards.appendBounded(.double);
    }

    fn hasSecond(outcome: *Outcome) bool {
        const press = outcome.watch.taken() orelse return false;
        return press.has_second.raw;
    }

    fn pass(outcome: *Outcome, presses: []const Press, milliseconds: u64) void {
        for (0..milliseconds) |_| {
            outcome.now += 1;
            const now = outcome.now;
            const wait = outcome.wait;
            const wait_end = wait.from + wait.milliseconds;
            if (wait.from <= now and now < wait_end) continue;
            for (outcome.watch.keys(), 0..) |watched, index| outcome.watch.check(index, .{
                .is_down = isDown(presses, watched.shortcut, .{ .at = now }),
                .asked_at = if (now == wait_end) wait.from else now,
                .answered_at = now,
            });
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

const two_quick_clicks = [_]Press{
    .{ .down = 0, .up = 48 },
    .{ .down = 63, .up = 111 },
    .{ .down = 161, .up = 209 },
    .{ .down = 224, .up = 272 },
};

test "a wait that hides a gap between short presses doesn't make them a long one" {
    var double: DoublePress = .of(look, 0);
    double.check(true, .{ .asked_at = 46, .answered_at = 46 });
    double.check(true, .{ .asked_at = 47, .answered_at = 64 });
    double.check(false, .{ .asked_at = 112, .answered_at = 112 });
    var now: u64 = 114;
    while (now < 162) : (now += 2) {
        double.check(false, .{ .asked_at = now, .answered_at = now });
    }
    double.check(true, .{ .asked_at = 162, .answered_at = 162 });
    try std.testing.expect(double.has_second.raw);
}

test "two quick clicks are a double one, whichever gap a wait hides" {
    for ([_]u64{ 15, 30, 65 }) |milliseconds| {
        for (0..two_quick_clicks[1].up + 2 - milliseconds) |from| {
            var outcome: Outcome = .{
                .can_double = true,
                .wait = .{ .from = from, .milliseconds = milliseconds },
            };
            try outcome.of(&two_quick_clicks, 700);
            try std.testing.expectEqualSlices(Card, &.{.double}, outcome.cards.items);
        }
    }
}

test "a wait doesn't make a long press a short one" {
    const presses = [_]Press{ .{ .down = 0, .up = 295 }, .{ .down = 327, .up = 622 } };
    for ([_]u64{ 13, 30, 60, 120, 250 }) |milliseconds| {
        for (0..340) |from| {
            var outcome: Outcome = .{
                .can_double = true,
                .wait = .{ .from = from, .milliseconds = milliseconds },
            };
            try outcome.of(&presses, 700);
            try std.testing.expectEqualSlices(Card, &.{.single}, outcome.cards.items);
        }
    }
}

/// Checks a key every millisecond, up to the last time.
fn checkEach(double: *DoublePress, is_down: bool, times: struct { from: u64, to: u64 }) void {
    for (times.from..times.to) |now| {
        double.check(is_down, .{ .asked_at = now, .answered_at = now });
    }
}

test "a wait in one press can't have hidden a gap in the next" {
    var double: DoublePress = .of(look, 0);
    checkEach(&double, true, .{ .from = 20, .to = 45 });
    checkEach(&double, false, .{ .from = 45, .to = 60 });
    checkEach(&double, true, .{ .from = 60, .to = 210 });
    checkEach(&double, false, .{ .from = 210, .to = 250 });
    checkEach(&double, true, .{ .from = 250, .to = 251 });
    try std.testing.expect(!double.has_second.raw);
}

test "a wait after a press can't have hidden a gap in it" {
    var double: DoublePress = .of(look, 0);
    checkEach(&double, true, .{ .from = 0, .to = 150 });
    checkEach(&double, false, .{ .from = 150, .to = 155 });
    checkEach(&double, false, .{ .from = 170, .to = 190 });
    checkEach(&double, true, .{ .from = 190, .to = 191 });
    try std.testing.expect(!double.has_second.raw);
}

test "a held button is never pressed twice, wherever a wait hides what its key does" {
    inline for (comptime .{ heldButton(1300), heldShortButton(1300) }) |held| {
        for ([_]u64{ 13, 20, 40, 80, 120, 250 }) |milliseconds| {
            for (0..600) |from| {
                var outcome: Outcome = .{
                    .can_double = true,
                    .wait = .{ .from = from, .milliseconds = milliseconds },
                };
                try outcome.of(held, 700);
                try std.testing.expectEqualSlices(Card, &.{.single}, outcome.cards.items);
            }
        }
    }
}

/// The same presses later, after one of another shortcut.
fn afterAnother(comptime presses: []const Press, comptime milliseconds: u64) []const Press {
    return comptime later: {
        var all: []const Press = &.{.{ .down = 0, .up = 48, .shortcut = other }};
        for (presses) |press| all = all ++ .{Press{
            .down = press.down + milliseconds,
            .up = press.up + milliseconds,
        }};
        break :later all;
    };
}

test "two clicks are a double one while another press is handled, or across the end of that" {
    inline for (.{ 20, 100, 300, 390, 450, 700, 1000 }) |later| {
        try expectCards(
            &.{ .single, .double },
            afterAnother(&two_quick_clicks, later),
            .{ .handling_milliseconds = 400 },
        );
    }
}

test "a button that's held while another press is handled is one press" {
    inline for (.{ 20, 300, 390, 700 }) |later| {
        inline for (comptime .{ heldButton(1300), heldShortButton(1300) }) |held| {
            try expectCards(
                &.{ .single, .single },
                afterAnother(held, later),
                .{ .handling_milliseconds = 400 },
            );
        }
    }
}

fn checkDown(watch: *Watch, index: usize, options: struct { at: u64 }) void {
    const now = options.at;
    watch.check(index, .{ .is_down = true, .asked_at = now, .answered_at = now });
}

test "only the press that was seen when Windows says it came is the one that's taken" {
    var watch: Watch = .of(&.{ look, other });
    checkDown(&watch, 0, .{ .at = 1010 });
    watch.take(look, .{ .pressed_at = 1000 });
    try std.testing.expectEqual(1010, watch.taken().?.pressed_at);
    watch.take(look, .{ .pressed_at = 1060 });
    try std.testing.expectEqual(1060, watch.taken().?.pressed_at);
}

test "a double press stays until it's taken, and then the key is watched anew" {
    var watch: Watch = .of(&.{ look, other });
    checkDown(&watch, 0, .{ .at = 1000 });
    watch.buffer[0].press.?.has_second.store(true, .release);
    checkDown(&watch, 0, .{ .at = 1700 });
    watch.take(look, .{ .pressed_at = 1000 });
    try std.testing.expect(watch.taken().?.has_second.raw);
    try std.testing.expect(watch.isDone(1001));

    watch.drop();
    checkDown(&watch, 0, .{ .at = 1800 });
    watch.take(look, .{ .pressed_at = 1790 });
    try std.testing.expectEqual(1800, watch.taken().?.pressed_at);
    try std.testing.expect(!watch.isDone(2400));
    try std.testing.expect(watch.isDone(2401));
}

test "a watch is only of the same shortcuts" {
    var watch: Watch = .of(&.{look});
    try std.testing.expect(watch.isOf(&.{look}));
    try std.testing.expect(!watch.isOf(&.{other}));
    try std.testing.expect(!watch.isOf(&.{ look, other }));
}
