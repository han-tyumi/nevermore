//! Marks a Windows program as a window app, so opening it doesn't also open a console.
//! Roc always builds console programs.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    if (arguments.len != 2) return error.ExpectedOneProgram;
    const program = try std.Io.Dir.cwd().openFile(init.io, arguments[1], .{ .mode = .read_write });
    defer program.close(init.io);

    const header_offset = try readNumber(u32, program, init.io, 0x3C);
    if (try readNumber(u32, program, init.io, header_offset) != std.mem.readInt(u32, "PE\x00\x00", .little)) return error.NotAWindowsProgram;

    const subsystem_offset = header_offset + 0x5C;
    const window_app = 2;
    const console_app = 3;
    const current = try readNumber(u16, program, init.io, subsystem_offset);
    if (current != window_app and current != console_app) return error.UnexpectedSubsystem;
    var bytes: [2]u8 = undefined;
    std.mem.writeInt(u16, &bytes, window_app, .little);
    try program.writePositionalAll(init.io, &bytes, subsystem_offset);
}

fn readNumber(comptime Number: type, file: std.Io.File, io: std.Io, offset: u64) !Number {
    var bytes: [@sizeOf(Number)]u8 = undefined;
    if (try file.readPositionalAll(io, &bytes, offset) != bytes.len) return error.TooShort;
    return std.mem.readInt(Number, &bytes, .little);
}
