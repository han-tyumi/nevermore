//! Watching a key on Windows, which doesn't say when one that's part of a shortcut is let go.
const std = @import("std");
const win32 = @import("win32").everything;

const check_milliseconds = 2;
const timer_all_access = 0x1F0003;

pub fn isDown(key: u32) bool {
    return win32.GetAsyncKeyState(@intCast(key)) < 0;
}

/// Goes off often enough to see a key that's only up for a few milliseconds. Sleeping can take 16.
pub const Ticker = struct {
    timer: win32.HANDLE,

    pub fn start() !Ticker {
        const timer = win32.CreateWaitableTimerExW(null, null, win32.CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, timer_all_access) orelse return error.TimerNotCreated;
        errdefer _ = win32.CloseHandle(timer);
        const right_away = std.mem.zeroes(win32.LARGE_INTEGER);
        if (win32.SetWaitableTimer(timer, &right_away, check_milliseconds, null, null, 0) == 0) return error.TimerNotSet;
        return .{ .timer = timer };
    }

    pub fn wait(ticker: Ticker) void {
        _ = win32.WaitForSingleObject(ticker.timer, 10 * check_milliseconds);
    }

    pub fn stop(ticker: Ticker) void {
        _ = win32.CloseHandle(ticker.timer);
    }
};

/// Waits until a key is down, or until it's up.
pub fn waitFor(key: u32, is_down: bool) !void {
    const ticker: Ticker = try .start();
    defer ticker.stop();
    while (isDown(key) != is_down) ticker.wait();
}
