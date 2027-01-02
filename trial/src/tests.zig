//! The root of the tests that run on the host, which reaches every file that has them.

const std = @import("std");

pub const clock = @import("clock.zig");
pub const tally = @import("tally.zig");

test {
    std.testing.refAllDecls(@This());
}
