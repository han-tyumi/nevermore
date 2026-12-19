//! The root of the host's tests, which reaches every file but `host.zig`. That one starts the Roc
//! app, which a test can't link. `build.zig` fails the tests if a file is missing here.

const std = @import("std");

pub const files = @import("files.zig");
pub const history = @import("history.zig");
pub const holds = @import("holds.zig");
pub const icon = @import("icon.zig");
pub const keys = @import("keys_windows.zig");
pub const menu = @import("menu_windows.zig");
pub const programs = @import("programs_windows.zig");
pub const roc_style = @import("roc_style.zig");
pub const saves = @import("saves_windows.zig");
pub const screen = @import("screen_windows.zig");
pub const window = @import("window_windows.zig");

test {
    std.testing.refAllDecls(@This());
}
