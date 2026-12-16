//! Watches for button combinations on any connected controller, even while a game is in front.
const std = @import("std");

const Gamepad = extern struct { buttons: u16, triggers: [2]u8, sticks: [4]i16 };
const PadState = extern struct { packet: u32, gamepad: Gamepad };

extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
extern "xinput1_4" fn XInputGetState(u32, *PadState) callconv(.winapi) u32;

/// XInput reports the triggers separately, so they get numbers above its own buttons.
const trigger_buttons = [2]u32{ 0x10000, 0x20000 };
const trigger_threshold = 128;

pub const hold_milliseconds = 600;

/// Asking about an empty port is slow, so those are only checked now and then.
const empty_port_wait_milliseconds = 2000;

pub const Watch = struct {
    id: u32,
    buttons: u32,
    hold: bool,
    pressed_at: ?u64 = null,
    has_fired: bool = false,

    /// Holds fire once they've lasted long enough, and presses fire on a quick release.
    fn update(watch: *Watch, buttons: u32, now: u64) bool {
        if (buttons & watch.buttons == watch.buttons) {
            const pressed_at = watch.pressed_at orelse now;
            watch.pressed_at = pressed_at;
            if (!watch.hold or watch.has_fired or now - pressed_at < hold_milliseconds) return false;
            watch.has_fired = true;
            return true;
        }
        const pressed_at = watch.pressed_at orelse return false;
        watch.pressed_at = null;
        watch.has_fired = false;
        return !watch.hold and now - pressed_at < hold_milliseconds;
    }
};

var watches: [16]Watch = undefined;
var watch_count: usize = 0;
var next_check: [4]u64 = @splat(0);

pub fn add(new_watch: Watch) void {
    if (watch_count == watches.len) return;
    watches[watch_count] = new_watch;
    watch_count += 1;
}

/// Returns the id of a combination that just fired.
pub fn poll() ?u32 {
    const now = GetTickCount64();
    const buttons = pressedButtons(now);
    for (watches[0..watch_count]) |*watched| {
        if (watched.update(buttons, now)) return watched.id;
    }
    return null;
}

fn pressedButtons(now: u64) u32 {
    var buttons: u32 = 0;
    for (&next_check, 0..) |*check_at, port| {
        if (now < check_at.*) continue;
        var state: PadState = undefined;
        if (XInputGetState(@intCast(port), &state) == 0) {
            buttons |= state.gamepad.buttons;
            for (state.gamepad.triggers, trigger_buttons) |pull, button| {
                if (pull >= trigger_threshold) buttons |= button;
            }
        } else {
            check_at.* = now + empty_port_wait_milliseconds;
        }
    }
    return buttons;
}

test "a quick press fires once, on release" {
    var press: Watch = .{ .id = 0, .buttons = 0xC0, .hold = false };
    try std.testing.expect(!press.update(0x40, 0));
    try std.testing.expect(!press.update(0xC0, 30));
    try std.testing.expect(press.update(0x40, 200));
    try std.testing.expect(!press.update(0, 230));
}

test "a long press only fires the hold" {
    var press: Watch = .{ .id = 0, .buttons = 0xC0, .hold = false };
    var hold: Watch = .{ .id = 1, .buttons = 0xC0, .hold = true };
    for ([_]u64{ 0, 300, 600, 900 }, [_]bool{ false, false, true, false }) |now, fires| {
        try std.testing.expect(!press.update(0xC0, now));
        try std.testing.expectEqual(fires, hold.update(0xC0, now));
    }
    try std.testing.expect(!press.update(0, 930));
    try std.testing.expect(!hold.update(0, 930));
}
