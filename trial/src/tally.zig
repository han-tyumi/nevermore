//! Counts what failed in what the trials print. A line starting `FAIL` is a failure, and a trial
//! whose lines don't end with `done` is one more, so that a crash can't pass.

const std = @import("std");

/// The last line a trial prints.
pub const last_line = "done";

/// The most failures an exit code can say, as the one after it means nothing was tried.
pub const most_failures = 254;

pub const Tally = struct {
    failures: usize = 0,
    is_trial_done: bool = false,

    pub fn read(tally: *Tally, line: []const u8) void {
        if (std.mem.startsWith(u8, line, "FAIL")) tally.failures += 1;
        tally.is_trial_done = std.mem.eql(u8, line, last_line);
    }

    /// Ends one trial's lines, and says whether the last of them was `done`.
    pub fn endTrial(tally: *Tally) bool {
        const is_done = tally.is_trial_done;
        if (!is_done) tally.failures += 1;
        tally.is_trial_done = false;
        return is_done;
    }

    pub fn exitCode(tally: Tally) u8 {
        return @min(tally.failures, most_failures);
    }
};

test "a line starting FAIL is a failure" {
    var tally: Tally = .{};
    tally.read("ok    Nevermore is running");
    tally.read("FAIL  F13 shows a card");
    tally.read("      settings.json: FAIL");
    try std.testing.expectEqual(1, tally.failures);
}

test "a trial that ends without done is one more failure" {
    var tally: Tally = .{};
    tally.read("ok    Nevermore is running");
    try std.testing.expect(!tally.endTrial());
    try std.testing.expectEqual(1, tally.failures);
}

test "a trial that ends with done adds nothing, and doesn't end the next one" {
    var tally: Tally = .{};
    tally.read("done");
    try std.testing.expect(tally.endTrial());
    try std.testing.expectEqual(0, tally.failures);
    try std.testing.expect(!tally.endTrial());
    try std.testing.expectEqual(1, tally.failures);
}

test "a done that isn't the last line doesn't count" {
    var tally: Tally = .{};
    tally.read("done");
    tally.read("ok    something after it");
    try std.testing.expect(!tally.endTrial());
}

test "the exit code is the count, short of the one that means nothing was tried" {
    try std.testing.expectEqual(3, (Tally{ .failures = 3 }).exitCode());
    try std.testing.expectEqual(254, (Tally{ .failures = 256 }).exitCode());
}
