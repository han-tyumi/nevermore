//! Builds what `mise run trial` needs: the runner, the library that keeps Wine's server folder out
//! of `/tmp`, and every trial in `trials/`, one Windows program per file.

const std = @import("std");

pub fn build(builder: *std.Build) !void {
    const install = builder.getInstallStep();
    const trials = builder.addOptions();
    const names = try trialNames(builder);
    trials.addOption([]const []const u8, "names", names);

    const win32 = builder.dependency("win32", .{}).module("win32");
    const windows = builder.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .windows,
        .abi = .gnu,
    });
    const nevermore = builder.createModule(.{
        .root_source_file = builder.path("src/nevermore.zig"),
        .target = windows,
        .optimize = .safe,
        .imports = &.{.{ .name = "win32", .module = win32 }},
    });
    for (names) |name| {
        builder.installArtifact(builder.addExecutable(.{
            .name = name,
            .root_module = builder.createModule(.{
                .root_source_file = builder.path(builder.fmt("trials/{s}.zig", .{name})),
                .target = windows,
                .optimize = .safe,
                .imports = &.{
                    .{ .name = "nevermore", .module = nevermore },
                    .{ .name = "win32", .module = win32 },
                },
            }),
        }));
    }

    // Wine is an x86-64 program that runs through Rosetta, so what's loaded into it is too.
    builder.installArtifact(builder.addLibrary(.{
        .name = "redirect",
        .linkage = .dynamic,
        .root_module = builder.createModule(.{
            .root_source_file = builder.path("src/redirect.zig"),
            .target = builder.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .macos }),
            .optimize = .safe,
            .link_libc = true,
        }),
    }));

    const runner = builder.createModule(.{
        .root_source_file = builder.path("src/main.zig"),
        .target = builder.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .macos }),
        .optimize = .safe,
        .link_libc = true,
    });
    runner.addOptions("trials", trials);
    builder.installArtifact(builder.addExecutable(.{ .name = "trial", .root_module = runner }));

    const tools = builder.step("tools", "Build what `mise run trial` runs");
    const host = builder.graph.host.result;
    if (host.os.tag == .macos and host.cpu.arch == .aarch64) {
        tools.dependOn(install);
    } else {
        tools.dependOn(&builder.addFail("mise run trial needs macOS on Apple silicon").step);
    }

    const test_step = builder.step("test", "Build everything and run the tests, trying nothing");
    test_step.dependOn(install);
    for ([_][]const u8{ "src/clock.zig", "src/tally.zig" }) |path| {
        const tested = builder.createModule(.{
            .root_source_file = builder.path(path),
            .target = builder.graph.host,
        });
        const run = builder.addRunArtifact(builder.addTest(.{ .root_module = tested }));
        test_step.dependOn(&run.step);
    }
}

/// The name of each trial, in order: every Zig file in `trials/`.
fn trialNames(builder: *std.Build) ![]const []const u8 {
    const io = builder.graph.io;
    const allocator = builder.allocator;
    builder.dependOnDirectoryContents(builder.path("trials"));
    var folder = try builder.root.openDir(io, "trials", .{ .iterate = true });
    defer folder.close(io);

    var names: std.ArrayList([]const u8) = .empty;
    var entries = folder.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".zig")) continue;
        try names.append(allocator, builder.graph.dupeString(std.Io.Dir.path.stem(entry.name)));
    }
    std.mem.sort([]const u8, names.items, {}, isBefore);
    return names.items;
}

fn isBefore(_: void, first: []const u8, second: []const u8) bool {
    return std.mem.order(u8, first, second) == .lt;
}
