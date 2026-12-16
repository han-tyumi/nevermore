const std = @import("std");

const target_folder = "platform/targets/x64win";

const shared_windows_libraries = [_][]const u8{
    "msvc_runtime",
    "advapi32",
    "api-ms-win-crt-conio-l1-1-0",
    "api-ms-win-crt-convert-l1-1-0",
    "api-ms-win-crt-environment-l1-1-0",
    "api-ms-win-crt-filesystem-l1-1-0",
    "api-ms-win-crt-heap-l1-1-0",
    "api-ms-win-crt-locale-l1-1-0",
    "api-ms-win-crt-math-l1-1-0",
    "api-ms-win-crt-multibyte-l1-1-0",
    "api-ms-win-crt-private-l1-1-0",
    "api-ms-win-crt-process-l1-1-0",
    "api-ms-win-crt-runtime-l1-1-0",
    "api-ms-win-crt-stdio-l1-1-0",
    "api-ms-win-crt-string-l1-1-0",
    "api-ms-win-crt-time-l1-1-0",
    "api-ms-win-crt-utility-l1-1-0",
    "kernel32",
    "ntdll",
    "shell32",
    "user32",
};

/// Windows libraries the overlay uses to draw and to read text, which the shared link inputs don't include.
const extra_windows_libraries = [_][]const u8{ "gdi32", "dwmapi", "combase" };

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});

    const host = b.addLibrary(.{
        .name = "host",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/host.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .msvc }),
            .optimize = optimize,
            .strip = optimize != .debug,
            .pic = true,
        }),
    });
    host.bundle_compiler_rt = true;

    const copy = b.addUpdateSourceFiles();
    copy.addCopyFileToSource(host.getEmittedBin(), target_folder ++ "/host.lib");
    const link_inputs = b.dependency("link_inputs", .{}).path("targets/x64win");
    for (shared_windows_libraries) |name| {
        const file_name = b.fmt("{s}.lib", .{name});
        copy.addCopyFileToSource(link_inputs.path(b, file_name), b.pathJoin(&.{ target_folder, file_name }));
    }
    var extra_library_files: [extra_windows_libraries.len]std.Build.LazyPath = undefined;
    for (extra_windows_libraries, &extra_library_files) |name, *file| {
        const file_name = b.fmt("{s}.lib", .{name});
        const make_library = b.addSystemCommand(&.{ b.graph.zig_exe, "dlltool", "-m", "i386:x86-64", "-d" });
        make_library.addFileArg(b.path(b.fmt("src/{s}.def", .{name})));
        make_library.addArg("-l");
        file.* = make_library.addOutputFileArg(file_name);
        copy.addCopyFileToSource(file.*, b.pathJoin(&.{ target_folder, file_name }));
    }
    b.getInstallStep().dependOn(&copy.step);

    const test_step = b.step("test", "Run the tests");
    for ([_][]const u8{ "programs_windows", "screen_windows" }) |name| {
        const module = b.createModule(.{
            .root_source_file = b.path(b.fmt("src/{s}.zig", .{name})),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .gnu }),
            .optimize = optimize,
        });
        for (extra_library_files) |file| module.addLibraryPath(file.dirname());
        for ([_][]const u8{ "shell32", "user32" }) |library| module.linkSystemLibrary(library, .{});
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = name, .root_module = module })).step);
    }
}
