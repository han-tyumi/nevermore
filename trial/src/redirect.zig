//! Sends Wine's server folder, which it always puts in `/tmp`, to the folder in `TRIAL_SERVER`.
//! It's loaded into each of Wine's programs, and takes the place of the calls that reach it.

const std = @import("std");

const server_prefix = "/tmp/.wine-";

const Buffer = [1024]u8;

/// What dyld reads from the `__interpose` section: calls to `original` go to `replacement`.
const Interposed = extern struct { replacement: *const anyopaque, original: *const anyopaque };

export const interposed_calls linksection("__DATA,__interpose") = [_]Interposed{
    .{ .replacement = &movedMkdir, .original = &mkdir },
    .{ .replacement = &movedChdir, .original = &chdir },
    .{ .replacement = &movedStat, .original = &@"stat$INODE64" },
    .{ .replacement = &movedLstat, .original = &@"lstat$INODE64" },
    .{ .replacement = &movedOpen, .original = &open },
};

extern "c" fn mkdir(path: [*:0]const u8, mode: std.c.mode_t) c_int;
extern "c" fn chdir(path: [*:0]const u8) c_int;
extern "c" fn @"stat$INODE64"(path: [*:0]const u8, info: *anyopaque) c_int;
extern "c" fn @"lstat$INODE64"(path: [*:0]const u8, info: *anyopaque) c_int;
extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;

fn movedMkdir(path: [*:0]const u8, mode: std.c.mode_t) callconv(.c) c_int {
    var buffer: Buffer = undefined;
    return mkdir(moved(path, &buffer), mode);
}

fn movedChdir(path: [*:0]const u8) callconv(.c) c_int {
    var buffer: Buffer = undefined;
    return chdir(moved(path, &buffer));
}

fn movedStat(path: [*:0]const u8, info: *anyopaque) callconv(.c) c_int {
    var buffer: Buffer = undefined;
    return @"stat$INODE64"(moved(path, &buffer), info);
}

fn movedLstat(path: [*:0]const u8, info: *anyopaque) callconv(.c) c_int {
    var buffer: Buffer = undefined;
    return @"lstat$INODE64"(moved(path, &buffer), info);
}

/// The mode is a plain argument, not a variadic one, which is the same on x86-64.
fn movedOpen(path: [*:0]const u8, flags: c_int, mode: c_uint) callconv(.c) c_int {
    var buffer: Buffer = undefined;
    return open(moved(path, &buffer), flags, mode);
}

/// The path to use in place of `path`, which is `path` itself unless it's in Wine's server folder.
fn moved(path: [*:0]const u8, buffer: *Buffer) [*:0]const u8 {
    const folder = std.c.getenv("TRIAL_SERVER") orelse return path;
    const text = std.mem.span(path);
    if (!std.mem.startsWith(u8, text, server_prefix)) return path;

    // A path too long to move stays in `/tmp`, where the sandbox refuses the write.
    return std.mem.printSentinel(
        buffer,
        "{s}/{s}",
        .{ std.mem.span(folder), text["/tmp/".len..] },
        0,
    ) catch path;
}
