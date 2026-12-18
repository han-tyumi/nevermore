//! Notices a file being saved with something new in it. Windows signals a change in its folder,
//! which the message loop waits on along with its messages, so nothing has to keep checking.

const std = @import("std");

const win32 = @import("win32").everything;

const files = @import("files.zig");

/// Editors save in several steps, such as writing a file beside it and renaming that, or writing it
/// twice. The file is read once its folder has been quiet for this long.
const quiet_milliseconds = 300;

/// When the file can be read, and whether what it has then is new. Only what was read decides that,
/// so a file saved again as it was, or one that's gone, isn't new.
pub const Settling = struct {
    /// A hash of the text the file had when it was last read, unless there was none yet.
    last_text: ?u64,
    changed_at: ?u64 = null,

    pub fn of(text: ?[]const u8) Settling {
        return .{ .last_text = if (text) |found| std.hash.Wyhash.hash(0, found) else null };
    }

    pub fn noticeChange(settling: *Settling, now: u64) void {
        settling.changed_at = now;
    }

    /// How long until the folder has been quiet for long enough, or null with no change to wait
    /// for.
    pub fn timeLeft(settling: Settling, now: u64) ?u64 {
        const changed_at = settling.changed_at orelse return null;
        return quiet_milliseconds -| (now -| changed_at);
    }

    /// Whether the file can be read now. Once it can, the change has been dealt with.
    pub fn isQuiet(settling: *Settling, now: u64) bool {
        if (settling.timeLeft(now) != 0) return false;
        settling.changed_at = null;
        return true;
    }

    /// Takes in what the file has, or null if there's no file, and tells whether that's new.
    pub fn isNew(settling: *Settling, text: ?[]const u8) bool {
        const found = text orelse return false;
        const hash = std.hash.Wyhash.hash(0, found);
        if (settling.last_text == hash) return false;
        settling.last_text = hash;
        return true;
    }
};

pub const Watch = struct {
    allocator: std.mem.Allocator,
    path: []const u8,
    folder_changed: win32.FindChangeNotificationHandle,
    settling: Settling,

    /// Doesn't count what the file has now as new. Its folder is made if there's none, so a file
    /// that isn't there yet can be watched.
    pub fn start(allocator: std.mem.Allocator, path: []const u8) !Watch {
        const owned_path = try allocator.dupe(u8, path);
        errdefer allocator.free(owned_path);
        const folder = std.Io.Dir.path.dirname(path) orelse return error.NoFolder;
        try std.Io.Dir.cwd().createDirPath(currentIo(), folder);
        const wide_folder = try std.unicode.utf8ToUtf16LeAllocZ(allocator, folder);
        defer allocator.free(wide_folder);
        const changes: win32.FILE_NOTIFY_CHANGE = .{ .FILE_NAME = 1, .LAST_WRITE = 1, .SIZE = 1 };
        const folder_changed = win32.FindFirstChangeNotificationW(
            wide_folder,
            win32.FALSE,
            changes,
        );
        if (folder_changed == invalid_handle) return error.FolderNotWatched;

        var watch: Watch = .{
            .allocator = allocator,
            .path = owned_path,
            .folder_changed = folder_changed,
            .settling = undefined,
        };
        const text = watch.read();
        defer if (text) |found| allocator.free(found);
        watch.settling = .of(text);
        return watch;
    }

    pub fn stop(watch: Watch) void {
        _ = win32.FindCloseChangeNotification(watch.folder_changed);
        watch.allocator.free(watch.path);
    }

    /// Waits until there's a message, or the file may have been saved. Returns whether it was saved
    /// with something new in it, which can be the case with a message waiting too.
    pub fn waitForMessageOrSave(watch: *Watch) bool {
        const time_left = watch.settling.timeLeft(win32.GetTickCount64());
        const longest_wait: u32 = if (time_left) |left| @intCast(left) else win32.INFINITE;
        const handles = [_]?win32.HANDLE{watch.signal()};
        const woken_by = win32.MsgWaitForMultipleObjectsEx(
            handles.len,
            &handles,
            longest_wait,
            win32.QS_ALLINPUT,
            win32.MWMO_INPUTAVAILABLE,
        );
        const is_signaled = woken_by == @backingInt(win32.WAIT_OBJECT_0);
        if (is_signaled and win32.FindNextChangeNotification(watch.folder_changed) != 0) {
            watch.settling.noticeChange(win32.GetTickCount64());
            return false;
        }
        if (!watch.settling.isQuiet(win32.GetTickCount64())) return false;
        const text = watch.read();
        defer if (text) |found| watch.allocator.free(found);
        return watch.settling.isNew(text);
    }

    /// What a change in the folder signals, to wait on.
    fn signal(watch: Watch) ?win32.HANDLE {
        return @ptrFromInt(@as(usize, @bitCast(watch.folder_changed)));
    }

    fn read(watch: Watch) ?[]u8 {
        return files.read(watch.allocator, currentIo(), watch.path) catch null;
    }
};

fn currentIo() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

const invalid_handle: win32.FindChangeNotificationHandle =
    @bitCast(@intFromPtr(win32.INVALID_HANDLE_VALUE));

/// Waits for the change that has already happened, so a test can't wait forever, and then until the
/// folder is quiet. Messages that other tests left are taken first, as the message loop does before
/// it waits, because one of them can wake the wait before the change does.
fn savesUntilQuiet(watch: *Watch) !u32 {
    const changed = win32.WaitForSingleObject(watch.signal(), 1000);
    try std.testing.expectEqual(win32.WAIT_OBJECT_0, changed);
    var saves: u32 = 0;
    var is_noticed = false;
    while (true) {
        var message: win32.MSG = undefined;
        while (win32.PeekMessageW(&message, null, 0, 0, win32.PM_REMOVE) != 0) {}
        if (watch.waitForMessageOrSave()) saves += 1;
        const is_waiting = watch.settling.timeLeft(win32.GetTickCount64()) != null;
        if (is_noticed and !is_waiting) return saves;
        is_noticed = is_noticed or is_waiting;
    }
}

test "a file is read once its folder has been quiet for long enough" {
    var settling: Settling = .of("before");
    try std.testing.expectEqual(null, settling.timeLeft(1000));
    settling.noticeChange(1000);
    try std.testing.expectEqual(300, settling.timeLeft(1000));
    try std.testing.expect(!settling.isQuiet(1200));

    // Another step of the same save starts the wait again.
    settling.noticeChange(1250);
    try std.testing.expect(!settling.isQuiet(1500));
    try std.testing.expectEqual(50, settling.timeLeft(1500));
    try std.testing.expect(settling.isQuiet(1550));
    try std.testing.expectEqual(null, settling.timeLeft(1600));
    try std.testing.expect(!settling.isQuiet(1600));
}

test "only new text counts as saved, so the same save is never reported twice" {
    var settling: Settling = .of("before");
    try std.testing.expect(!settling.isNew("before"));
    try std.testing.expect(settling.isNew("after"));
    try std.testing.expect(!settling.isNew("after"));
    try std.testing.expect(settling.isNew("before"));
}

test "a file that's gone, or back as it was, isn't new" {
    var settling: Settling = .of("before");
    try std.testing.expect(!settling.isNew(null));
    try std.testing.expect(!settling.isNew("before"));

    // Without a file at first, any text is new.
    var without_file: Settling = .of(null);
    try std.testing.expect(!without_file.isNew(null));
    try std.testing.expect(without_file.isNew(""));
}

test "a file saved in several steps is reported once, in a new folder too, and not once it's gone" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var folder = std.testing.tmpDir(.{});
    defer folder.cleanup();
    const path = try folder.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(path);
    const settings = try std.Io.Dir.path.join(
        allocator,
        &.{ path, "missing folder", "settings.json" },
    );
    defer allocator.free(settings);

    var watch: Watch = try .start(allocator, settings);
    defer watch.stop();
    try files.save(io, settings, "after");
    try files.save(io, settings, "after");
    try std.testing.expectEqual(1, try savesUntilQuiet(&watch));

    try files.save(io, settings, "after");
    try std.testing.expectEqual(0, try savesUntilQuiet(&watch));

    try files.delete(io, settings);
    try std.testing.expectEqual(0, try savesUntilQuiet(&watch));
}
