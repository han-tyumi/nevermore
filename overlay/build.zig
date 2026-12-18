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

/// Windows libraries the overlay uses to draw and to read text, which the shared link inputs don't
/// include.
const extra_windows_libraries = [_][]const u8{
    "gdi32",
    "dwmapi",
    "ole32",
    "api-ms-win-core-winrt-l1-1-0",
    "api-ms-win-core-winrt-string-l1-1-0",
};

pub fn build(b: *std.Build) !void {
    const optimize = b.standardOptimizeOption(.{});

    const host = b.addLibrary(.{
        .name = "host",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/host.zig"),
            .target = b.resolveTargetQuery(.{
                .cpu_arch = .x86_64,
                .os_tag = .windows,
                .abi = .msvc,
            }),
            .optimize = optimize,
            .strip = optimize != .debug,
            .pic = true,
        }),
    });
    host.bundle_compiler_rt = true;
    const win32 = b.dependency("win32", .{}).module("win32");
    const zigimg = b.dependency("zigimg", .{}).module("zigimg");
    host.root_module.addImport("win32", win32);
    host.root_module.addImport("zigimg", zigimg);

    const copy = b.addUpdateSourceFiles();
    copy.addCopyFileToSource(host.getEmittedBin(), target_folder ++ "/host.lib");
    const link_inputs = b.dependency("link_inputs", .{}).path("targets/x64win");
    for (shared_windows_libraries) |name| {
        const file_name = b.fmt("{s}.lib", .{name});
        copy.addCopyFileToSource(
            link_inputs.path(b, file_name),
            b.pathJoin(&.{ target_folder, file_name }),
        );
    }
    var extra_library_files: [extra_windows_libraries.len]std.Build.LazyPath = undefined;
    for (extra_windows_libraries, &extra_library_files) |name, *file| {
        const file_name = b.fmt("{s}.lib", .{name});
        const make_library = b.addSystemCommand(&.{
            b.graph.zig_exe,
            "dlltool",
            "-m",
            "i386:x86-64",
            "-d",
        });
        make_library.addFileArg(b.path(b.fmt("src/{s}.def", .{name})));
        make_library.addArg("-l");
        file.* = make_library.addOutputFileArg(file_name);
        copy.addCopyFileToSource(file.*, b.pathJoin(&.{ target_folder, file_name }));
    }
    const draw_icon = b.addRunArtifact(b.addExecutable(.{
        .name = "icon",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/icon.zig"),
            .target = b.graph.host,
        }),
    }));
    const icon = draw_icon.addOutputFileArg("app.ico");
    const compile_resources = b.addSystemCommand(&.{ b.graph.zig_exe, "rc" });
    compile_resources.addPrefixedDirectoryArg("/i", icon.dirname());
    compile_resources.addArg("--");
    compile_resources.addFileArg(b.path("src/app.rc"));
    compile_resources.addFileInput(b.path("src/app.manifest"));
    copy.addCopyFileToSource(
        compile_resources.addOutputFileArg("app.res"),
        target_folder ++ "/app.res",
    );
    b.getInstallStep().dependOn(&copy.step);

    const test_step = b.step("test", "Run the tests");
    const tested = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .gnu }),
        .optimize = optimize,
    });
    tested.addImport("win32", win32);
    tested.addImport("zigimg", zigimg);
    for (extra_library_files) |file| tested.addLibraryPath(file.dirname());
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = tested })).step);
    if (try filesLeftOut(b)) |message| test_step.dependOn(&b.addFail(message).step);
}

/// Says which Zig files in `src` the tests or ziglint leave out, if any do. Only the host's root
/// isn't tested, and only the bindings `mise run glue` writes are neither tested nor linted.
fn filesLeftOut(b: *std.Build) !?[]const u8 {
    const io = b.graph.io;
    b.dependOnDirectoryContents(b.path("src"));
    b.dependOnFileContents(b.path("src/tests.zig"));
    b.dependOnFileContents(b.path(".ziglint.zon"));
    var overlay = try b.root.openDir(io, "", .{});
    defer overlay.close(io);
    const test_root = try overlay.readFileAlloc(io, "src/tests.zig", b.allocator, .unlimited);
    const lint_settings = try overlay.readFileAlloc(io, ".ziglint.zon", b.allocator, .unlimited);
    var source = try overlay.openDir(io, "src", .{ .iterate = true });
    defer source.close(io);

    var left_out: std.ArrayList(u8) = .empty;
    var entries = source.iterate();
    while (try entries.next(io)) |entry| {
        const name = entry.name;
        if (entry.kind != .file or !std.mem.endsWith(u8, name, ".zig")) continue;
        if (std.mem.eql(u8, name, "roc_platform_abi.zig")) continue;
        const is_tested = std.mem.eql(u8, name, "tests.zig") or std.mem.eql(u8, name, "host.zig") or
            std.mem.find(u8, test_root, b.fmt("@import(\"{s}\")", .{name})) != null;
        const is_linted = std.mem.find(u8, lint_settings, b.fmt("\"src/{s}\"", .{name})) != null;
        if (!is_tested) {
            try left_out.print(b.allocator, "src/tests.zig doesn't import {s}\n", .{name});
        }
        if (!is_linted) {
            try left_out.print(b.allocator, ".ziglint.zon doesn't list src/{s}\n", .{name});
        }
    }
    return if (left_out.items.len == 0) null else std.mem.trimEnd(u8, left_out.items, "\n");
}
