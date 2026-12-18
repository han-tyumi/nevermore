//! The icon in the notification area on Windows, and the menu that a click on it opens.

const std = @import("std");
const wide = std.unicode.utf8ToUtf16LeStringLiteral;

const win32 = @import("win32").everything;

/// Posted to the icon's window when a menu entry is picked, with the entry's place in the menu.
pub const entry_picked = win32.WM_APP;

/// What Windows sends to a window.
const Message = struct { id: u32, wparam: win32.WPARAM, lparam: win32.LPARAM };

const icon_used = win32.WM_APP + 1;
const program_icon: [*:0]align(1) const u16 = @ptrFromInt(1);

var icon: ?win32.NOTIFYICONDATAW = null;
var menu: ?win32.HMENU = null;
var menu_window: ?win32.HWND = null;
var taskbar_created: u32 = 0;

pub fn addEntry(allocator: std.mem.Allocator, label: []const u8) !void {
    const wide_label = try std.unicode.utf8ToUtf16LeAllocZ(allocator, label);
    defer allocator.free(wide_label);
    if (menu == null) menu = win32.CreatePopupMenu() orelse return error.MenuNotCreated;

    // Windows uses 0 for picking nothing.
    const id: usize = @intCast(win32.GetMenuItemCount(menu) + 1);
    if (win32.AppendMenuW(menu, win32.MF_STRING, id, wide_label) == 0) return error.EntryNotAdded;
}

/// Shows the program's own icon, which tells the window when it's used.
pub fn showIcon(allocator: std.mem.Allocator, window: ?win32.HWND, tooltip: []const u8) !void {
    const wide_tooltip = try std.unicode.utf8ToUtf16LeAllocZ(allocator, tooltip);
    defer allocator.free(wide_tooltip);
    var shown = std.mem.zeroes(win32.NOTIFYICONDATAW);
    shown.cbSize = @sizeOf(win32.NOTIFYICONDATAW);
    shown.hWnd = window;
    shown.uFlags = .{ .MESSAGE = 1, .ICON = 1, .TIP = 1, .SHOWTIP = 1 };
    shown.uCallbackMessage = icon_used;
    shown.Anonymous = .{ .uVersion = win32.NOTIFYICON_VERSION_4 };
    const length = @min(wide_tooltip.len, shown.szTip.len - 1);
    @memcpy(shown.szTip[0..length], wide_tooltip[0..length]);
    icon = shown;

    taskbar_created = win32.RegisterWindowMessageW(wide("TaskbarCreated"));
    _ = win32.SetConsoleCtrlHandler(&takeDownBeforeExit, win32.TRUE);
    putUp();
}

/// Closing the terminal it was started from ends the program without another chance to do this.
fn takeDownBeforeExit(_: u32) callconv(.winapi) win32.BOOL {
    if (icon) |shown| {
        var copy = shown;
        _ = win32.Shell_NotifyIconW(win32.NIM_DELETE, &copy);
    }
    return win32.FALSE;
}

pub fn close() void {
    leaveFront();
    takeDown();
    icon = null;
    _ = win32.DestroyMenu(menu);
    menu = null;
}

/// Handles what's sent to the icon's window, and says whether it was for the icon.
pub fn handleMessage(message: Message) bool {
    const shown = icon orelse return false;
    if (message.id == taskbar_created) {
        putUp();
    } else if (message.id == icon_used) {
        switch (win32.zig.loword(message.lparam)) {
            win32.NIN_SELECT, win32.NIN_SELECT | win32.NINF_KEY, win32.WM_CONTEXTMENU => {
                open(shown.hWnd, win32.zig.pointFromLparam(@bitCast(message.wparam)));
            },
            else => {},
        }
    } else return false;
    return true;
}

/// Explorer asks for this again when it restarts, and when the size of icons changes.
fn putUp() void {
    const shown = if (icon) |*known| known else return;
    takeDown();
    const size = win32.GetSystemMetricsForDpi(win32.SM_CXSMICON, win32.GetDpiForWindow(shown.hWnd));
    shown.hIcon = @ptrCast(win32.LoadImageW(
        win32.GetModuleHandleW(null),
        program_icon,
        win32.IMAGE_ICON,
        size,
        size,
        .{},
    ));
    _ = win32.Shell_NotifyIconW(win32.NIM_ADD, shown);
    _ = win32.Shell_NotifyIconW(win32.NIM_SETVERSION, shown);
}

fn takeDown() void {
    const shown = if (icon) |*known| known else return;
    _ = win32.Shell_NotifyIconW(win32.NIM_DELETE, shown);
    if (shown.hIcon) |image| _ = win32.DestroyIcon(image);
    shown.hIcon = null;
}

/// A menu only closes on a click elsewhere if its window is in front. The overlay's own window
/// never is, so the menu gets one that nobody sees.
fn open(window: ?win32.HWND, corner: win32.POINT) void {
    if (menu_window != null) return;
    menu_window = win32.CreateWindowExW(
        .{ .TOOLWINDOW = 1 },
        wide("Static"),
        null,
        win32.WS_POPUP,
        0,
        0,
        0,
        0,
        null,
        null,
        win32.GetModuleHandleW(null),
        null,
    ) orelse return;
    _ = win32.SetForegroundWindow(menu_window);
    const options: win32.TRACK_POPUP_MENU_FLAGS = .{
        .RETURNCMD = 1,
        .NONOTIFY = 1,
        .RIGHTBUTTON = 1,
    };
    const picked = win32.TrackPopupMenuEx(
        menu,
        @bitCast(options),
        corner.x,
        corner.y,
        menu_window,
        null,
    );
    if (picked == 0) return leaveFront();
    _ = win32.PostMessageW(window, entry_picked, @intCast(picked - 1), 0);
}

/// Windows brings what was in front before the menu back. Once an entry is picked, this waits until
/// it's handled, because only the program in front may open another one in front.
pub fn leaveFront() void {
    const window = menu_window orelse return;
    menu_window = null;
    _ = win32.DestroyWindow(window);
}
