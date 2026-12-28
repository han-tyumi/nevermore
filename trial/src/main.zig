//! Tries Nevermore under Wine, closed in. `trial <folder> <profile>` works in that folder, under
//! that sandbox profile, and exits with how many checks failed, or 255 when it refuses or can't
//! run. The folder holds `nevermore.exe` already, and these programs in `tools/`.
//!
//! Every start of Wine goes through `sandbox-exec`, which runs this program again as
//! `trial closed <folder> <home> [<program> <argument>...]`. That checks the sandbox from inside,
//! and then becomes the program.

const std = @import("std");
const Sha256 = std.crypto.hash.sha2.Sha256;
const Io = std.Io;
const Allocator = std.mem.Allocator;

const trials = @import("trials");

const last_line = @import("tally.zig").last_line;
const Tally = @import("tally.zig").Tally;

const Download = struct {
    name: []const u8,
    url: []const u8,
    sha256: *const [Sha256.digest_length * 2]u8,

    /// Where it's unpacked, named by its hash so that a new pin is fetched again.
    fn folder(comptime download: Download) []const u8 {
        return "downloads/" ++ download.name ++ "-" ++ download.sha256[0..12];
    }
};

const wine: Download = .{
    .name = "wine",
    .url = "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/" ++
        "wine-devel-11.23-macos-x64.tar.xz",
    .sha256 = "65b8b5c9a3efce2c9048e3f1210d2e16800266fd641b4ed608a74332fad23a40",
};

/// The programs a trial can run, each copied to `run/editors/<name>`.
const editors = [_]Download{
    .{
        .name = "vim",
        .url = "https://github.com/vim/vim-win32-installer/releases/download/v9.2.1600/" ++
            "gvim_9.2.1600_x64.zip",
        .sha256 = "0e478f35349cf40d55eda9f5e44722aab89af6dc65b99ec796ed343ab8337bd9",
    },
    .{
        .name = "npp",
        .url = "https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/" ++
            "v8.9.9.1/npp.8.9.9.1.portable.x64.zip",
        .sha256 = "cbcefa34677e10fe6dd19802f7d6b3b9860cd6de62afeaae7680e09c51b47779",
    },
};

/// Every download, which are all that `downloads/` keeps.
const downloads = [_]Download{wine} ++ editors;

const wine_programs = wine.folder() ++ "/Wine Devel.app/Contents/Resources/wine/bin";

const run_folders = [_][]const u8{
    "run/home",
    "run/tmp",
    "run/server",
    "run/prefix",
    "run/editors",
};

const refused_exit_code = 255;

/// How long a trial can print nothing before it's taken to be stuck.
const longest_silence: Io.Duration = .fromSeconds(60);

/// How long one of Wine's own steps can take. Setting up its folder takes about 20 seconds.
const longest_step: Io.Duration = .fromSeconds(180);

/// What `bootstrap_look_up` gives when the sandbox denies the service.
const bootstrap_not_privileged = 1100;

const limits =
    \\What this can't show:
    \\- It's Wine and not Windows, and Wine has its own code for folder notices and shortcuts.
    \\- Nothing is drawn on a screen, so a card is told by being visible and by its size, not its
    \\  text.
    \\- Shortcuts that need the game in front can't be tried: look, status, judge_copy, wear_copy
    \\  and paste_search.
    \\
;

extern "c" var bootstrap_port: std.c.mach_port_t;
extern "c" fn bootstrap_look_up(
    port: std.c.mach_port_t,
    name: [*:0]const u8,
    service: *std.c.mach_port_t,
) c_int;

pub fn main(init: std.process.Init) u8 {
    return start(init) catch |err| {
        std.debug.print("mise run trial refuses to run: {t}\n", .{err});
        return refused_exit_code;
    };
}

fn start(init: std.process.Init) !u8 {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    if (arguments.len >= 4 and std.mem.eql(u8, arguments[1], "closed")) {
        return enterClosed(init, .{
            .folder = arguments[2],
            .home = arguments[3],
            .command = arguments[4..],
        });
    }
    if (arguments.len != 3) return error.ExpectedFolderAndProfile;
    return tryAll(init, .{ .folder = arguments[1], .profile = arguments[2] });
}

/// Runs inside the sandbox: checks that it closes in, then becomes `command`, if there is one.
fn enterClosed(
    init: std.process.Init,
    options: struct { folder: []const u8, home: []const u8, command: []const []const u8 },
) !u8 {
    const arena = init.arena.allocator();
    try checkClosedIn(init.io, arena, .{ .folder = options.folder, .home = options.home });
    if (options.command.len == 0) return 0;

    // macOS drops `DYLD_` variables at `sandbox-exec`, so this is set inside the sandbox.
    try init.environ_map.put(
        "DYLD_INSERT_LIBRARIES",
        try Io.Dir.path.join(arena, &.{ options.folder, "tools/lib/libredirect.dylib" }),
    );
    return std.process.replace(init.io, .{
        .argv = options.command,
        .environ_map = init.environ_map,
    });
}

/// Fails unless everything the sandbox has to stop is stopped.
fn checkClosedIn(
    io: Io,
    arena: Allocator,
    options: struct { folder: []const u8, home: []const u8 },
) !void {
    const probe = try Io.Dir.path.join(arena, &.{ options.folder, "probe" });
    if (Io.Dir.cwd().createFile(io, probe, .{})) |file| {
        file.close(io);
        try Io.Dir.cwd().deleteFile(io, probe);
        return error.CanWriteOutsideRunFolder;
    } else |err| try expectDenied(err);

    if (listOne(io, options.home)) |_| {
        return error.CanListHomeFolder;
    } else |err| try expectDenied(err);

    try checkNoNetwork();

    if (!isDenied("com.apple.windowserver.active")) return error.CanReachTheDesktop;
    if (!isDenied("com.apple.pasteboard.1")) return error.CanReachTheClipboard;

    try checkNoOtherPrograms();
}

/// Whether the sandbox keeps this program from the service.
fn isDenied(service_name: [*:0]const u8) bool {
    var service: std.c.mach_port_t = 0;
    return bootstrap_look_up(bootstrap_port, service_name, &service) == bootstrap_not_privileged;
}

fn expectDenied(err: anyerror) !void {
    switch (err) {
        error.AccessDenied, error.PermissionDenied => {},
        else => return err,
    }
}

fn listOne(io: Io, path: []const u8) !void {
    var folder = try Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer folder.close(io);
    var entries = folder.iterate();
    _ = try entries.next(io);
}

/// Uses libc's `connect`, as Zig's own panics on the sandbox's refusal.
fn checkNoNetwork() !void {
    const socket = std.c.socket(std.c.AF.INET, std.c.SOCK.STREAM, 0);
    if (socket < 0) return error.NoSocket;
    defer _ = std.c.close(socket);

    // The discard port of this computer, so nothing would be sent anywhere if it did connect.
    const address: std.c.sockaddr.in = .{
        .port = std.mem.nativeToBig(u16, 9),
        .addr = std.mem.nativeToBig(u32, 0x7f000001),
    };
    const result = std.c.connect(socket, @ptrCast(&address), @sizeOf(std.c.sockaddr.in));
    if (std.c.errno(result) != .PERM) return error.CanReachTheNetwork;
}

/// Uses libc's `posix_spawn`, as Zig's `spawn` has no error for the sandbox's refusal.
fn checkNoOtherPrograms() !void {
    const program = "/usr/bin/true";
    var process: std.c.pid_t = 0;
    const failure = std.c.posix_spawn(&process, program, null, null, &.{program}, &.{null});
    if (failure == 0) {
        _ = std.c.waitpid(process, null, 0);
        return error.CanRunOtherPrograms;
    }
    if (failure != @backingInt(std.c.E.PERM)) return error.CouldNotTryAnotherProgram;
}

const Runner = struct {
    io: Io,
    arena: Allocator,
    output: *Io.Writer,

    /// The trial's folder, as a real path, which the sandbox needs.
    path: []const u8,
    dir: Io.Dir,
    home: []const u8,
    profile: []const u8,
    program: []const u8,

    /// All that Wine and what runs in it are given.
    environ: std.process.Environ.Map,

    fn fetch(runner: *Runner, comptime download: Download) !void {
        if (runner.dir.access(runner.io, download.folder(), .{})) |_| {
            return;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => |other| return other,
        }
        try runner.output.print("Fetching {s}\n", .{download.url});
        try runner.output.flush();

        const archive = "downloads/" ++ download.name ++ ".archive";
        const partial = "downloads/" ++ download.name ++ ".partial";
        try runner.dir.createDirPath(runner.io, "downloads");
        try runner.runTool(&.{
            "/usr/bin/curl",
            "-fsSL",
            "-o",
            try runner.join(archive),
            download.url,
        });
        if (!std.mem.eql(u8, &try runner.hash(archive), download.sha256)) {
            return error.WrongSha256;
        }
        try runner.dir.deleteTree(runner.io, partial);
        try runner.dir.createDirPath(runner.io, partial);
        try runner.runTool(&.{
            "/usr/bin/tar",
            "-xf",
            try runner.join(archive),
            "-C",
            try runner.join(partial),
        });
        try runner.dir.rename(partial, runner.dir, download.folder(), runner.io);
        try runner.dir.deleteFile(runner.io, archive);
    }

    fn hash(runner: *Runner, sub_path: []const u8) ![Sha256.digest_length * 2]u8 {
        const file = try runner.dir.openFile(runner.io, sub_path, .{});
        defer file.close(runner.io);
        var buffer: [4096]u8 = undefined;
        var reader = file.reader(runner.io, &buffer);
        var hasher: Sha256 = .init(.{});
        var chunk: [64 * 1024]u8 = undefined;
        while (true) {
            const length = try reader.interface.readSliceShort(&chunk);
            hasher.update(chunk[0..length]);
            if (length < chunk.len) break;
        }
        return std.fmt.bytesToHex(hasher.finalResult(), .lower);
    }

    /// Deletes what isn't a current download, such as the folder of an old pin, which for Wine is
    /// over a gigabyte. Refuses a `downloads` that's a link, so nothing elsewhere is deleted.
    fn removeUnpinned(runner: *Runner) !void {
        var folder = try runner.dir.openDir(runner.io, "downloads", .{
            .iterate = true,
            .follow_symlinks = false,
        });
        defer folder.close(runner.io);

        var unpinned: std.ArrayList([]const u8) = .empty;
        var entries = folder.iterate();
        next_entry: while (try entries.next(runner.io)) |entry| {
            inline for (downloads) |download| {
                const pinned = Io.Dir.path.basename(download.folder());
                if (std.mem.eql(u8, entry.name, pinned)) continue :next_entry;
            }
            try unpinned.append(runner.arena, try runner.arena.dupe(u8, entry.name));
        }
        for (unpinned.items) |name| try folder.deleteTree(runner.io, name);
    }

    /// Sets up a new Wine folder with no display, and copies into it what the trials run.
    fn prepare(runner: *Runner) !void {
        try runner.dir.deleteTree(runner.io, "run");
        try runner.makeRunFolders();
        _ = try runner.step("wine", &.{ "wineboot", "-i" });
        _ = try runner.step("wine", &.{
            "reg",
            "add",
            "HKCU\\Software\\Wine\\Drivers",
            "/v",
            "Graphics",
            "/d",
            "null",
            "/f",
        });

        // Wine reads which display to use as it starts, so the next start has to be a new one.
        try runner.stopWine();
        try runner.checkNoDisplay();

        try runner.copy("nevermore.exe", "run/nevermore.exe");
        inline for (editors) |editor| {
            try runner.copy(editor.folder(), "run/editors/" ++ editor.name);
        }
        for (trials.names) |name| {
            const exe = try runner.arena.print("{s}.exe", .{name});
            try runner.copy(
                try Io.Dir.path.join(runner.arena, &.{ "tools/bin", exe }),
                try Io.Dir.path.join(runner.arena, &.{ "run", exe }),
            );
        }
    }

    fn makeRunFolders(runner: *Runner) !void {
        for (run_folders) |sub_path| try runner.dir.createDirPath(runner.io, sub_path);
    }

    /// Kept apart from the step that turns the display off, so that a lost setting is caught.
    fn checkNoDisplay(runner: *Runner) !void {
        const query = runner.step("wine", &.{
            "reg",
            "query",
            "HKCU\\Software\\Wine\\Drivers",
            "/v",
            "Graphics",
        }) catch |err| switch (err) {
            // The query fails when nothing is set.
            error.WineStepFailed => return error.WineHasADisplay,
            else => |other| return other,
        };
        var lines = std.mem.tokenizeScalar(u8, query, '\n');
        while (lines.next()) |line| {
            var words = std.mem.tokenizeAny(u8, line, " \t\r");
            if (!std.mem.eql(u8, words.next() orelse continue, "Graphics")) continue;
            if (!std.mem.eql(u8, words.next() orelse continue, "REG_SZ")) continue;
            if (std.mem.eql(u8, words.next() orelse continue, "null")) return;
        }
        return error.WineHasADisplay;
    }

    /// Runs one of Wine's programs to its end, closed in, and gives what it printed.
    fn step(runner: *Runner, program: []const u8, arguments: []const []const u8) ![]const u8 {
        var command: std.ArrayList([]const u8) = .empty;
        try command.append(runner.arena, try runner.wineProgram(program));
        try command.appendSlice(runner.arena, arguments);
        const result = try runner.runClosed(command.items);
        if (result.term.success()) return result.stdout;
        std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
        return error.WineStepFailed;
    }

    fn checkSandbox(runner: *Runner) !void {
        const result = try runner.runClosed(&.{});
        if (result.term.success()) return;
        std.debug.print("{s}", .{result.stderr});
        return error.SandboxDoesNotCloseIn;
    }

    /// Runs one trial, passes on its lines, and counts what failed.
    fn runTrial(runner: *Runner, name: []const u8, tally: *Tally) !void {
        try runner.output.print("{s}:\n", .{name});
        try runner.output.flush();
        var child = try std.process.spawn(runner.io, .{
            .argv = try runner.closedIn(&.{
                try runner.wineProgram("wine"),
                try runner.arena.print("{s}.exe", .{name}),
            }),
            .environ_map = &runner.environ,
            .cwd = .{ .path = try runner.join("run") },
            .stdin = .ignore,
            .stdout = .pipe,
        });
        defer child.kill(runner.io);

        var buffer: Io.File.MultiReader.Buffer(1) = undefined;
        var streams: Io.File.MultiReader = undefined;
        const stdout = child.stdout orelse return error.NoPipe;
        streams.init(runner.arena, runner.io, buffer.toStreams(), &.{stdout});
        defer streams.deinit();

        const reader = streams.reader(0);
        var is_stuck = false;
        while (!tally.is_trial_done) {
            if (std.mem.findScalar(u8, reader.buffered(), '\n')) |end| {
                try runner.passOn((try reader.take(end + 1))[0..end], tally);
                continue;
            }
            streams.fill(1, .{ .duration = .{
                .raw = longest_silence,
                .clock = .awake,
            } }) catch |err| switch (err) {
                error.EndOfStream => break,
                error.Timeout => {
                    is_stuck = true;
                    break;
                },
                else => |other| return other,
            };
        }
        if (reader.bufferedLen() > 0) try runner.passOn(reader.buffered(), tally);

        // What's left of a stuck trial would keep the next one from starting clean.
        if (is_stuck) try runner.stopWine();
        if (!tally.endTrial()) {
            const why = if (is_stuck)
                try runner.arena.print("printed nothing for {d} s", .{longest_silence.toSeconds()})
            else
                "ended before it was done";
            try runner.output.print("FAIL  {s} {s}\n", .{ name, why });
        }
        try runner.output.flush();
    }

    fn passOn(runner: *Runner, line: []const u8, tally: *Tally) !void {
        const text = std.mem.trimEnd(u8, line, "\r");
        tally.read(text);
        if (std.mem.eql(u8, text, last_line)) return;
        try runner.output.print("{s}\n", .{text});
        try runner.output.flush();
    }

    /// Ends every program in the Wine folder, and waits until they're gone.
    fn stopWine(runner: *Runner) !void {
        const wineserver = try runner.wineProgram("wineserver");

        // Its exit code says whether there was a server to stop, which is no failure either way.
        _ = try runner.runClosed(&.{ wineserver, "-k" });
        _ = try runner.runClosed(&.{ wineserver, "-w" });
    }

    fn runClosed(runner: *Runner, command: []const []const u8) !std.process.RunResult {
        return std.process.run(runner.arena, runner.io, .{
            .argv = try runner.closedIn(command),
            .environ_map = &runner.environ,
            .cwd = .{ .path = try runner.join("run") },
            .timeout = .{ .duration = .{ .raw = longest_step, .clock = .awake } },
        });
    }

    /// The command that runs `command` inside the sandbox.
    fn closedIn(runner: *Runner, command: []const []const u8) ![]const []const u8 {
        var full: std.ArrayList([]const u8) = .empty;
        try full.appendSlice(runner.arena, &.{
            "/usr/bin/sandbox-exec",
            "-D",
            try runner.arena.print("TRIAL={s}", .{runner.path}),
            "-D",
            try runner.arena.print("RUN={s}", .{try runner.join("run")}),
            "-D",
            try runner.arena.print("HOME_FOLDER={s}", .{runner.home}),
            "-f",
            runner.profile,
            runner.program,
            "closed",
            runner.path,
            runner.home,
        });
        try full.appendSlice(runner.arena, command);
        return full.items;
    }

    fn wineProgram(runner: *Runner, name: []const u8) ![]const u8 {
        return Io.Dir.path.join(runner.arena, &.{ runner.path, wine_programs, name });
    }

    /// Copies a file or folder, sharing its blocks where the disk can, as APFS does.
    fn copy(runner: *Runner, from: []const u8, to: []const u8) !void {
        try runner.runTool(&.{ "/bin/cp", "-cR", try runner.join(from), try runner.join(to) });
    }

    /// Runs one of macOS's own programs, outside the sandbox.
    fn runTool(runner: *Runner, command: []const []const u8) !void {
        var child = try std.process.spawn(runner.io, .{ .argv = command });
        const term = try child.wait(runner.io);
        if (!term.success()) return error.ToolFailed;
    }

    fn join(runner: *Runner, sub_path: []const u8) ![]const u8 {
        return Io.Dir.path.join(runner.arena, &.{ runner.path, sub_path });
    }
};

fn tryAll(init: std.process.Init, options: struct {
    folder: []const u8,
    profile: []const u8,
}) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    var output_buffer: [1024]u8 = undefined;
    var output = Io.File.stdout().writerStreaming(io, &output_buffer);

    try Io.Dir.cwd().createDirPath(io, options.folder);
    const path = try Io.Dir.cwd().realPathFileAlloc(io, options.folder, arena);
    var dir = try Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);

    var runner: Runner = .{
        .io = io,
        .arena = arena,
        .output = &output.interface,
        .path = path,
        .dir = dir,
        .home = try Io.Dir.cwd().realPathFileAlloc(
            io,
            init.environ_map.get("HOME") orelse return error.NoHomeFolder,
            arena,
        ),
        .profile = try Io.Dir.cwd().realPathFileAlloc(io, options.profile, arena),
        .program = try std.process.executablePathAlloc(io, arena),
        .environ = .init(arena),
    };
    try setEnviron(&runner);

    // The lock goes with this process, however it ends.
    const lock = try dir.createFile(io, "lock", .{ .truncate = false });
    defer lock.close(io);
    if (!try lock.tryLock(io, .exclusive)) return error.AnotherRunIsUsingTheFolder;

    runner.runTool(&.{ "/usr/bin/arch", "-x86_64", "/usr/bin/true" }) catch |err| switch (err) {
        error.ToolFailed => return error.RosettaIsNotInstalled,
        else => |other| return other,
    };
    inline for (downloads) |download| try runner.fetch(download);
    try runner.removeUnpinned();

    try runner.makeRunFolders();
    try runner.checkSandbox();

    // An earlier run that was killed can have left programs running.
    try runner.stopWine();
    defer runner.stopWine() catch |err| std.debug.print("couldn't stop Wine: {t}\n", .{err});

    try runner.prepare();
    var tally: Tally = .{};
    for (trials.names) |name| try runner.runTrial(name, &tally);

    try runner.output.print("{d} failed\n\n{s}", .{ tally.failures, limits });
    try runner.output.flush();
    return tally.exitCode();
}

fn setEnviron(runner: *Runner) !void {
    const arena = runner.arena;
    const environ = &runner.environ;
    try environ.put("PATH", "/usr/bin:/bin");
    try environ.put("HOME", try runner.join("run/home"));
    try environ.put("TMPDIR", try arena.print("{s}/", .{try runner.join("run/tmp")}));
    try environ.put("USER", "trial");
    try environ.put("LOGNAME", "trial");
    try environ.put("LANG", "en_US.UTF-8");
    try environ.put("WINEPREFIX", try runner.join("run/prefix"));
    try environ.put("WINEDEBUG", "-all");
    try environ.put("WINEDLLOVERRIDES", "winemac.drv=d;winedbg.exe=d;mscoree=d;mshtml=d");
    try environ.put("TRIAL_SERVER", try runner.join("run/server"));

    // Silences the graphics library, which otherwise prints many lines though nothing is drawn.
    try environ.put("MVK_CONFIG_LOG_LEVEL", "0");
}
