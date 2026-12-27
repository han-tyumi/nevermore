//! Builds the overlay's Zig host for the Roc platform, with the Windows libraries it links and
//! its icon, checks that all of it links, and runs its tests.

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

pub fn build(builder: *std.Build) !void {
    const optimize = builder.standardOptimizeOption(.{});

    const host = builder.addLibrary(.{
        .name = "host",
        .linkage = .static,
        .root_module = builder.createModule(.{
            .root_source_file = builder.path("src/host.zig"),
            .target = builder.resolveTargetQuery(.{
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
    const win32 = builder.dependency("win32", .{}).module("win32");
    const zigimg = builder.dependency("zigimg", .{}).module("zigimg");
    host.root_module.addImport("win32", win32);
    host.root_module.addImport("zigimg", zigimg);

    const copy = builder.addUpdateSourceFiles();
    copy.addCopyFileToSource(host.getEmittedBin(), target_folder ++ "/host.lib");
    const link_inputs = builder.dependency("link_inputs", .{}).path("targets/x64win");
    for (shared_windows_libraries) |name| {
        const file_name = builder.fmt("{s}.lib", .{name});
        copy.addCopyFileToSource(
            link_inputs.path(builder, file_name),
            builder.pathJoin(&.{ target_folder, file_name }),
        );
    }
    var extra_library_files: [extra_windows_libraries.len]std.Build.LazyPath = undefined;
    for (extra_windows_libraries, &extra_library_files) |name, *file| {
        const file_name = builder.fmt("{s}.lib", .{name});
        const make_library = builder.addSystemCommand(&.{
            builder.graph.zig_exe,
            "dlltool",
            "-m",
            "i386:x86-64",
            "-d",
        });
        make_library.addFileArg(builder.path(builder.fmt("src/{s}.def", .{name})));
        make_library.addArg("-l");
        file.* = make_library.addOutputFileArg(file_name);
        copy.addCopyFileToSource(file.*, builder.pathJoin(&.{ target_folder, file_name }));
    }
    const draw_icon = builder.addRunArtifact(builder.addExecutable(.{
        .name = "icon",
        .root_module = builder.createModule(.{
            .root_source_file = builder.path("src/icon.zig"),
            .target = builder.graph.host,
        }),
    }));
    const icon = draw_icon.addOutputFileArg("app.ico");
    const compile_resources = builder.addSystemCommand(&.{ builder.graph.zig_exe, "rc" });
    compile_resources.addPrefixedDirectoryArg("/i", icon.dirname());
    compile_resources.addArg("--");
    compile_resources.addFileArg(builder.path("src/app.rc"));
    compile_resources.addFileInput(builder.path("src/app.manifest"));
    copy.addCopyFileToSource(
        compile_resources.addOutputFileArg("app.res"),
        target_folder ++ "/app.res",
    );
    const link = try linkWithoutApp(builder);
    link.step.dependOn(&copy.step);
    builder.getInstallStep().dependOn(&link.step);

    const test_step = builder.step("test", "Run the tests");
    const tested = builder.createModule(.{
        .root_source_file = builder.path("src/tests.zig"),
        .target = builder.resolveTargetQuery(.{
            .cpu_arch = .x86_64,
            .os_tag = .windows,
            .abi = .gnu,
        }),
        .optimize = optimize,
    });
    tested.addImport("win32", win32);
    tested.addImport("zigimg", zigimg);
    for (extra_library_files) |file| tested.addLibraryPath(file.dirname());
    const run_tests = builder.addRunArtifact(builder.addTest(.{ .root_module = tested }));

    // On Windows, a test program that can't start has to fail the check, not be skipped.
    run_tests.skip_foreign_checks = builder.graph.host.result.os.tag != .windows;
    test_step.dependOn(&run_tests.step);
    if (try filesLeftOut(builder)) |message| test_step.dependOn(&builder.addFail(message).step);
}

/// Links the host with what `platform/main.roc` lists, like `roc build` does, but without the Roc
/// app. That fails in a moment if a library doesn't export a function the host calls, if one isn't
/// listed, or if the host doesn't export a function the platform declares.
fn linkWithoutApp(builder: *std.Build) !*std.Build.Step.Run {
    const io = builder.graph.io;
    const allocator = builder.allocator;
    builder.dependOnFileContents(builder.path("platform/main.roc"));
    var overlay = try builder.root.openDir(io, ".", .{});
    defer overlay.close(io);
    const platform = try overlay.readFileAlloc(io, "platform/main.roc", allocator, .unlimited);

    // The app has `roc_main`, so any other function stands in for it.
    const link = builder.addSystemCommand(&.{
        builder.graph.zig_exe,
        "lld-link",
        "-nologo",
        "-machine:x64",
        "-alternatename:roc_main=main",
    });
    link.setCwd(builder.path(target_folder));
    _ = link.addPrefixedOutputFileArg("-out:", "host.exe");

    // The linked files aren't declared as inputs, so nothing else says when to link again.
    link.has_side_effects = true;
    var quoted = std.mem.splitScalar(u8, platform, '"');
    _ = quoted.next();
    while (quoted.next()) |name| : (_ = quoted.next()) {
        if (std.mem.startsWith(u8, name, "overlay_")) {
            link.addArg(builder.fmt("-include:{s}", .{name}));
        } else if (std.mem.endsWith(u8, name, ".lib") or std.mem.endsWith(u8, name, ".res")) {
            link.addArg(name);
        }
    }
    return link;
}

/// Says which Zig files in `src` the tests or ziglint leave out, if any do. Only the host's root
/// isn't tested, and only the bindings `mise run glue` writes are neither tested nor linted.
fn filesLeftOut(builder: *std.Build) !?[]const u8 {
    const io = builder.graph.io;
    const allocator = builder.allocator;
    builder.dependOnDirectoryContents(builder.path("src"));
    builder.dependOnFileContents(builder.path("src/tests.zig"));
    builder.dependOnFileContents(builder.path(".ziglint.zon"));
    var overlay = try builder.root.openDir(io, ".", .{});
    defer overlay.close(io);
    const test_root = try overlay.readFileAlloc(io, "src/tests.zig", allocator, .unlimited);
    const lint_settings = try overlay.readFileAlloc(io, ".ziglint.zon", allocator, .unlimited);
    var source = try overlay.openDir(io, "src", .{ .iterate = true });
    defer source.close(io);

    var left_out: std.ArrayList(u8) = .empty;
    var entries = source.iterate();
    while (try entries.next(io)) |entry| {
        const name = entry.name;
        if (entry.kind != .file or !std.mem.endsWith(u8, name, ".zig")) continue;
        if (std.mem.eql(u8, name, "roc_platform_abi.zig")) continue;
        const import = builder.fmt("@import(\"{s}\")", .{name});
        const lint_entry = builder.fmt("\"src/{s}\"", .{name});
        const is_tested = std.mem.eql(u8, name, "tests.zig") or std.mem.eql(u8, name, "host.zig") or
            std.mem.find(u8, test_root, import) != null;
        const is_linted = std.mem.find(u8, lint_settings, lint_entry) != null;
        if (!is_tested) {
            try left_out.print(allocator, "src/tests.zig doesn't import {s}\n", .{name});
        }
        if (!is_linted) {
            try left_out.print(allocator, ".ziglint.zon doesn't list src/{s}\n", .{name});
        }
    }
    return if (left_out.items.len == 0) null else std.mem.trimEnd(u8, left_out.items, "\n");
}
