//! Turns the performance counter's counts into time.

const std = @import("std");

pub fn toMicroseconds(count: i64, counts_per_second: i64) u64 {
    // The counter counts from boot, so the product can outgrow an i64.
    return @intCast(@divTrunc(@as(i128, count) * std.time.us_per_s, counts_per_second));
}

test "a count from a machine that has been up for years doesn't overflow" {
    const counts_per_second = 10_000_000;
    const ten_years_of_seconds = 10 * 365 * std.time.s_per_day;
    try std.testing.expectEqual(
        ten_years_of_seconds * std.time.us_per_s,
        toMicroseconds(ten_years_of_seconds * counts_per_second, counts_per_second),
    );
}

test "the largest count doesn't overflow at a fast counter's frequency" {
    const counts_per_second = 3_000_000_000;
    try std.testing.expectEqual(
        3_074_457_345_618_258,
        toMicroseconds(std.math.maxInt(i64), counts_per_second),
    );
}
