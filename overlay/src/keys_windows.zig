//! Watching a key on Windows, which doesn't say when one that's part of a shortcut is let go.

const std = @import("std");

const win32 = @import("win32").everything;

const check_milliseconds = 2;

/// A tick that Windows misses doesn't stop a wait for long.
const longest_tick_milliseconds = 10 * check_milliseconds;

/// Goes off often enough to see a key that's only up for a few milliseconds. Sleeping can take 16.
pub const Ticker = struct {
    timer: win32.HANDLE,

    pub fn start() !Ticker {
        const timer = win32.CreateWaitableTimerExW(
            null,
            null,
            win32.CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
            @backingInt(win32.TIMER_ALL_ACCESS),
        ) orelse return error.TimerNotCreated;
        errdefer _ = win32.CloseHandle(timer);
        const right_away = std.mem.zeroes(win32.LARGE_INTEGER);
        if (win32.SetWaitableTimer(
            timer,
            &right_away,
            check_milliseconds,
            null,
            null,
            win32.FALSE,
        ) == 0) return error.TimerNotSet;
        return .{ .timer = timer };
    }

    pub fn wait(ticker: Ticker) void {
        _ = win32.WaitForSingleObject(ticker.timer, longest_tick_milliseconds);
    }

    pub fn stop(ticker: Ticker) void {
        _ = win32.CloseHandle(ticker.timer);
    }
};

/// Goes on from the time Windows gives messages, which is in steps of up to 16 milliseconds, with
/// steps of one.
pub const Clock = struct {
    started_at: u64,
    count_at_start: i64,
    counts_per_second: i64,

    pub fn start() Clock {
        var counts_per_second: win32.LARGE_INTEGER = undefined;
        _ = win32.QueryPerformanceFrequency(&counts_per_second);
        return .{
            .started_at = win32.GetTickCount64(),
            .count_at_start = count(),
            .counts_per_second = counts_per_second.QuadPart,
        };
    }

    pub fn now(clock: Clock) u64 {
        const passed: u64 = @intCast(@divTrunc(
            (count() - clock.count_at_start) * std.time.ms_per_s,
            clock.counts_per_second,
        ));
        return clock.started_at + passed;
    }

    fn count() i64 {
        var counted: win32.LARGE_INTEGER = undefined;
        _ = win32.QueryPerformanceCounter(&counted);
        return counted.QuadPart;
    }
};

/// Waits until a key is down, or until it's up.
pub fn waitFor(key: u32, is_down: bool) !void {
    const ticker: Ticker = try .start();
    defer ticker.stop();
    while (isDown(key) != is_down) ticker.wait();
}

pub fn isDown(key: u32) bool {
    return win32.GetAsyncKeyState(@intCast(key)) < 0;
}
