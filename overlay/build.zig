const std = @import("std");

const platform_targets = "platform/targets/x64win";

/// Windows libraries the overlay draws with, which the shared linker inputs don't include.
const extra_windows_libraries = [_][]const u8{ "gdi32", "dwmapi" };

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .msvc });

    const link_inputs = b.addExecutable(.{
        .name = "link_inputs",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/link_inputs.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    const fetch = runLinkInputs(b, link_inputs, "fetch");
    const stage = runLinkInputs(b, link_inputs, "stage");
    stage.step.dependOn(&fetch.step);

    const host = b.addLibrary(.{
        .name = "host",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/host.zig"),
            .target = target,
            .optimize = optimize,
            .strip = optimize != .debug,
            .pic = true,
        }),
    });
    host.bundle_compiler_rt = true;

    const copy = b.addUpdateSourceFiles();
    copy.step.dependOn(&stage.step);
    copy.addCopyFileToSource(host.getEmittedBin(), platform_targets ++ "/host.lib");
    for (extra_windows_libraries) |name| {
        const make_library = b.addSystemCommand(&.{ b.graph.zig_exe, "dlltool", "-m", "i386:x86-64", "-d" });
        make_library.addFileArg(b.path(b.fmt("src/{s}.def", .{name})));
        make_library.addArg("-l");
        const library = make_library.addOutputFileArg(b.fmt("{s}.lib", .{name}));
        copy.addCopyFileToSource(library, b.fmt("{s}/{s}.lib", .{ platform_targets, name }));
    }
    b.getInstallStep().dependOn(&copy.step);
}

fn runLinkInputs(b: *std.Build, tool: *std.Build.Step.Compile, command: []const u8) *std.Build.Step.Run {
    const run = b.addRunArtifact(tool);
    run.setCwd(b.path("."));
    run.addArg(command);
    run.has_side_effects = true;
    return run;
}
