//! Presses a key that hides the card when pressed twice, as strings of short presses. Two taps of
//! three presses hide it, as does a string of five or six. Three or four don't, and a string that
//! goes on counts as a hold.
//!
//! For the last, two presses of the key bring a card instead of hiding it, as only then does a hold
//! leave something else behind than a double press or an ignored key.

const std = @import("std");

const nevermore = @import("nevermore");
const press = nevermore.press;
const win32 = @import("win32").everything;

const press_milliseconds = 48;
const release_milliseconds = 15;

/// A gap this long between two presses of a string was sent too slowly to count as meant.
const longest_gap_microseconds = 25_000;

/// A press this long was held up, and is too near the 100 ms at which it's no longer a short one.
const longest_press_microseconds = 80_000;

const tries_to_send = 5;
const card_wait_milliseconds = 3000;
const card_settle_milliseconds = 200;
const after_keys_milliseconds = 1000;
const before_retry_milliseconds = 700;

const Expected = enum { hidden, up, up_while_held };

/// The longest a key was down, and the longest it was up between two presses, in microseconds.
const Longest = struct { press: u64 = 0, gap: u64 = 0 };

const Case = struct {
    what: []const u8,
    presses: usize,
    then: ?struct { after_milliseconds: u64, presses: usize } = null,
    expected: Expected,
};

pub fn main(init: std.process.Init) !void {
    var trial = try nevermore.Trial.start(init);
    try trial.writeSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13"], "mark_card": ["F14"],
        \\  "hide": ["F14 twice"] } }
        \\
    );
    try trial.startNevermore();
    const cases = [_]Case{
        .{ .what = "a string of 3 leaves the card", .presses = 3, .expected = .up },
        .{ .what = "a string of 4 leaves the card", .presses = 4, .expected = .up },
        .{
            .what = "two strings of 3, 60 ms apart, hide it",
            .presses = 3,
            .then = .{ .after_milliseconds = 60, .presses = 3 },
            .expected = .hidden,
        },
        .{ .what = "a string of 5 hides it", .presses = 5, .expected = .hidden },
        .{ .what = "a string of 6 hides it", .presses = 6, .expected = .hidden },
        .{
            .what = "a string of 5 hides it, and a tap 100 ms later brings none back",
            .presses = 5,
            .then = .{ .after_milliseconds = 100, .presses = 1 },
            .expected = .hidden,
        },
    };
    for (cases) |case| try tryKeys(&trial, case);

    try trial.saveSettings(
        \\{ "shortcuts": { "look": ["F9"], "copy_search": ["F13", "F14 twice"],
        \\  "mark_card": ["F14"] } }
        \\
    , .{ .what = "two presses now bring a card: saving that brings one" });
    try tryKeys(&trial, .{
        .what = "a string of 12 is a hold: the card is up while it lasts, and gone after",
        .presses = 12,
        .expected = .up_while_held,
    });
    try trial.finish();
}

/// Brings up a card and sends the case's keys, again if they weren't sent as meant.
fn tryKeys(trial: *nevermore.Trial, case: Case) !void {
    for (0..tries_to_send) |_| {
        press(&.{.F13});
        if (trial.waitForCard(card_wait_milliseconds) == null) {
            return trial.check(false, "F13 shows a card to hide", .{});
        }
        win32.Sleep(card_settle_milliseconds);

        var longest: Longest = .{};
        sendString(case.presses, &longest);
        if (case.then) |then| {
            wait(then.after_milliseconds);
            sendString(then.presses, &longest);
        }
        const is_up_at_end = trial.isCardUp();
        const was_held_up = longest.press >= longest_press_microseconds or
            longest.gap >= longest_gap_microseconds;
        if (was_held_up) {
            try trial.say("      a press took {d} us and a gap {d} us, sending again", .{
                longest.press,
                longest.gap,
            });
            try trial.hideCard();
            win32.Sleep(before_retry_milliseconds);
            continue;
        }

        win32.Sleep(after_keys_milliseconds);
        const is_up_later = trial.isCardUp();
        try trial.check(
            switch (case.expected) {
                .hidden => !is_up_later,
                .up => is_up_later,
                .up_while_held => is_up_at_end and !is_up_later,
            },
            try trial.arena.print("{s} (longest press {d} us, gap {d} us)", .{
                case.what,
                longest.press,
                longest.gap,
            }),
            .{},
        );
        try trial.hideCard();
        return;
    }
    try trial.check(false, try trial.arena.print("{s}: the keys were sent as meant", .{
        case.what,
    }), .{});
}

/// Presses F14 `presses` times, and notes how long its presses and the gaps between them took.
fn sendString(presses: usize, longest: *Longest) void {
    for (0..presses) |index| {
        const pressed = now();
        nevermore.sendKey(.{ .key = .F14, .flags = .{} });
        wait(press_milliseconds);
        nevermore.sendKey(.{ .key = .F14, .flags = .{ .KEYUP = 1 } });
        longest.press = @max(longest.press, now() - pressed);
        if (index + 1 == presses) return;

        const released = now();
        wait(release_milliseconds);
        longest.gap = @max(longest.gap, now() - released);
    }
}

/// Spins rather than sleeps, as `Sleep` can overshoot by more than a gap between presses.
fn wait(milliseconds: u64) void {
    const started = now();
    while (now() - started < milliseconds * std.time.us_per_ms) std.atomic.spinLoopHint();
}

/// The time in microseconds.
fn now() u64 {
    var count: win32.LARGE_INTEGER = undefined;
    var frequency: win32.LARGE_INTEGER = undefined;
    _ = win32.QueryPerformanceCounter(&count);
    _ = win32.QueryPerformanceFrequency(&frequency);
    return @intCast(@divTrunc(count.QuadPart * std.time.us_per_s, frequency.QuadPart));
}
