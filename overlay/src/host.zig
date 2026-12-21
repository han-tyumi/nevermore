//! Runs a Roc overlay app: gives it memory, a log, the clipboard, shortcuts, a menu, and a card and
//! outlines to draw.

const std = @import("std");
const builtin = @import("builtin");

const files = @import("files.zig");
const keys = @import("keys_windows.zig");
const menu = @import("menu_windows.zig");
const programs = @import("programs_windows.zig");
const abi = @import("roc_platform_abi.zig");
const screen = @import("screen_windows.zig");
const window = @import("window_windows.zig");

pub const std_options: std.Options = .{ .allow_stack_tracing = false };

const checks_for_leaks = builtin.mode == .debug;
const leaked_exit_code = 2;

var safe_allocator: std.heap.SafeAllocator = .init(std.heap.page_allocator, .{});
const allocator = if (checks_for_leaks) safe_allocator.allocator() else std.heap.smp_allocator;

var roc_env: abi.RocEnv = undefined;
var roc_host: abi.RocHost = undefined;

/// What was last read, as it was and enlarged for reading.
var last_original: ?screen.Picture = null;
var last_picture: ?screen.Picture = null;

fn main(argument_count: c_int, arguments: [*][*:0]u8) callconv(.c) c_int {
    roc_env = .{ .allocator = allocator, .roc_io = abi.RocIo.default() };
    roc_host = abi.makeRocHost(&roc_env);

    const count: usize = @intCast(argument_count);
    const roc_arguments = abi.RocList(abi.RocStr).allocate(count, &roc_host);
    if (roc_arguments.elements_ptr) |elements| {
        for (elements[0..count], arguments[0..count]) |*element, argument| {
            element.* = abi.RocStr.fromSlice(std.mem.span(argument), &roc_host);
        }
    }

    const exit_code = abi.roc_main(roc_arguments);
    window.close();
    finishSaving();
    forgetPicture();
    screen.stopReading();
    if (checks_for_leaks and safe_allocator.deinit() > 0) return leaked_exit_code;
    return exit_code;
}

fn log(message: abi.RocStr) callconv(.c) void {
    defer message.decref(&roc_host);
    const io = currentIo();
    const output = std.Io.File.stdout();

    // Without a console there is nowhere to write, which is fine.
    output.writeStreamingAll(io, message.asSlice()) catch return;
    output.writeStreamingAll(io, "\n") catch return;
}

fn copyFrom(title: abi.RocStr) callconv(.c) abi.HostCopy_fromResult {
    defer title.decref(&roc_host);
    var result = std.mem.zeroes(abi.HostCopy_fromResult);
    if (programs.copyFrom(allocator, title.asSlice())) |text| {
        result.payload = .{ .ok = handOver(text) };
        result.tag = .Ok;
    } else |problem| {
        result.payload = .{ .err = switch (problem) {
            error.NotInFront => .not_in_front,
            else => .nothing_copied,
        } };
        result.tag = .Err;
    }
    return result;
}

fn pasteInto(window_wanted: abi.HostPaste_intoArgs) callconv(.c) abi.HostPaste_intoResult {
    defer window_wanted.decref(&roc_host);
    programs.pasteInto(allocator, programs.Keyboard{}, .{
        .title = window_wanted.title.asSlice(),
        .class = window_wanted.class.asSlice(),
    }) catch return .err;
    return .ok;
}

fn putOnClipboard(text: abi.RocStr) callconv(.c) bool {
    defer text.decref(&roc_host);
    window.setClipboardText(text.asSlice()) catch return false;
    return true;
}

fn readScreen(title: abi.RocStr) callconv(.c) abi.HostRead_screenResult {
    defer title.decref(&roc_host);
    var result = std.mem.zeroes(abi.HostRead_screenResult);
    if (linesOnScreen(title.asSlice())) |reading| {
        result.payload = .{ .ok = .{
            .lines = handOverLines(reading.lines),
            .width = @intCast(reading.width),
        } };
        result.tag = .Ok;
    } else |problem| {
        result.payload = .{ .err = switch (problem) {
            error.NotInFront => .not_in_front,
            else => .unreadable,
        } };
        result.tag = .Err;
    }
    return result;
}

fn readPicture(path: abi.RocStr) callconv(.c) abi.HostRead_pictureResult {
    defer path.decref(&roc_host);
    var result = std.mem.zeroes(abi.HostRead_pictureResult);
    result.tag = .Err;
    if (linesInFile(path.asSlice())) |reading| {
        result.payload = .{ .ok = .{
            .lines = handOverLines(reading.lines),
            .width = @intCast(reading.width),
        } };
        result.tag = .Ok;
    } else |_| {}
    return result;
}

/// Reads part of the last picture.
fn readArea(area: abi.HostRead_areaArgs) callconv(.c) abi.RocList(abi.HostRead_screenOkLines) {
    const picture = last_picture orelse return handOverLines(&.{});
    const lines = picture.readArea(
        allocator,
        .{ .left = area.left, .top = area.top, .right = area.right, .bottom = area.bottom },
    ) catch return handOverLines(&.{});
    return handOverLines(lines);
}

/// Averages colours in the last picture.
fn colorsIn(grid: abi.HostColors_inArgs) callconv(.c) abi.RocListWith(u32, false) {
    const Colors = abi.RocListWith(u32, false);
    const picture = last_picture orelse return Colors.allocate(0, &roc_host);
    const area: screen.Area = .{
        .left = grid.left,
        .top = grid.top,
        .right = grid.right,
        .bottom = grid.bottom,
    };
    const colors = picture.colorsIn(
        allocator,
        area,
        .{ .columns = grid.columns, .rows = grid.rows },
    ) catch return Colors.allocate(0, &roc_host);
    defer allocator.free(colors);
    const roc_colors = Colors.allocate(colors.len, &roc_host);
    if (roc_colors.elements_ptr) |elements| @memcpy(elements[0..colors.len], colors);
    return roc_colors;
}

/// Gives Roc its own copy of some lines, and frees the originals.
fn handOverLines(lines: []screen.Line) abi.RocList(abi.HostRead_screenOkLines) {
    defer screen.freeLines(allocator, lines);
    const roc_lines = abi.RocList(abi.HostRead_screenOkLines).allocate(lines.len, &roc_host);
    const elements = roc_lines.elements_ptr orelse return roc_lines;
    for (elements[0..lines.len], lines) |*element, line| {
        element.* = .{
            .word_colors = .fromSlice(line.word_colors, &roc_host),
            .text = abi.RocStr.fromSlice(line.text, &roc_host),
            .left = line.left,
            .top = line.top,
            .right = line.right,
            .bottom = line.bottom,
            .color = line.color,
        };
    }
    return roc_lines;
}

/// The lines read from a picture, and how wide it was.
const Reading = struct { lines: []screen.Line, width: usize };

fn linesOnScreen(title: []const u8) !Reading {
    const front = try programs.frontWindow(allocator, .{ .title = title });
    window.hide();
    forgetPicture();
    const original: screen.Picture = try .of(front, .{ .with_card = false });
    last_original = original;

    // Any sooner and it could be in the picture.
    window.showSign();
    return readEnlarged(original);
}

fn linesInFile(path: []const u8) !Reading {
    forgetPicture();
    const original: screen.Picture = try .fromFile(allocator, currentIo(), path);
    last_original = original;
    return readEnlarged(original);
}

/// Keeps an enlarged copy of the picture as the last one, and reads that.
fn readEnlarged(original: screen.Picture) !Reading {
    const picture = try original.enlarged();
    last_picture = picture;
    return .{ .lines = try picture.read(allocator), .width = picture.width };
}

var last_save: ?std.Thread = null;

/// Only used by the thread whose turn it is to save.
var saving_io: std.Io.Threaded = .init_single_threaded;

fn savePicture(path: abi.RocStr) callconv(.c) void {
    defer path.decref(&roc_host);

    // A second press goes by the same picture, and saves it too.
    const picture = last_original orelse return;
    saveInBackground(picture.copy() catch return, path.asSlice());
}

fn saveWithCard(picture: abi.HostSave_with_cardArgs) callconv(.c) void {
    defer picture.decref(&roc_host);
    if (!window.isCardUp()) return;
    const title = picture.title.asSlice();
    const front = programs.frontWindow(allocator, .{ .title = title }) catch return;
    saveInBackground(
        screen.Picture.of(front, .{ .with_card = true }) catch return,
        picture.path.asSlice(),
    );
}

/// A picture on its way to a file, and the save that has to be done before it.
const Save = struct { picture: screen.Picture, path: []const u8, before: ?std.Thread };

/// Hands a picture over to a thread of its own, because writing one takes about a second.
fn saveInBackground(picture: screen.Picture, path: []const u8) void {
    const owned_path = allocator.dupe(u8, path) catch return picture.free();
    const save: Save = .{ .picture = picture, .path = owned_path, .before = last_save };
    last_save = std.Thread.spawn(.{}, saveInTurn, .{save}) catch {
        allocator.free(owned_path);
        picture.free();
        return;
    };
}

fn saveInTurn(save: Save) void {
    defer allocator.free(save.path);
    defer save.picture.free();
    if (save.before) |thread| thread.join();
    programs.yieldToOthers();

    // A picture that can't be saved is only missing beside its recording, which keeps the rest.
    save.picture.save(allocator, saving_io.io(), save.path) catch return;
}

fn programFolder(title: abi.RocStr) callconv(.c) abi.HostProgram_folderResult {
    defer title.decref(&roc_host);
    var result = std.mem.zeroes(abi.HostProgram_folderResult);
    result.tag = .Err;
    if (programs.folder(allocator, title.asSlice())) |folder| {
        result.payload = .{ .ok = handOver(folder) };
        result.tag = .Ok;
    } else |_| {}
    return result;
}

fn linesWith(search: abi.HostLines_withArgs) callconv(.c) abi.RocList(abi.RocStr) {
    defer search.decref(&roc_host);
    const Lines = abi.RocList(abi.RocStr);
    const texts = search.texts.items();
    return findLines(search.path.asSlice(), texts) catch Lines.allocate(0, &roc_host);
}

fn findLines(path: []const u8, roc_texts: []const abi.RocStr) !abi.RocList(abi.RocStr) {
    const texts = try allocator.alloc([]const u8, roc_texts.len);
    defer allocator.free(texts);
    for (texts, roc_texts) |*text, *roc_text| text.* = roc_text.asSlice();

    const lines = try files.linesWith(allocator, currentIo(), path, texts);
    defer allocator.free(lines);
    const roc_lines = abi.RocList(abi.RocStr).allocate(lines.len, &roc_host);
    if (roc_lines.elements_ptr) |elements| {
        for (elements[0..lines.len], lines) |*element, line| element.* = handOver(line);
    }
    return roc_lines;
}

fn appDataFolder() callconv(.c) abi.RocStr {
    return handOver(programs.appDataFolder(allocator) catch return abi.RocStr.empty());
}

fn documentsFolder() callconv(.c) abi.RocStr {
    return handOver(programs.documentsFolder(allocator) catch return abi.RocStr.empty());
}

fn readFile(path: abi.RocStr) callconv(.c) abi.HostRead_fileResult {
    defer path.decref(&roc_host);
    var result = std.mem.zeroes(abi.HostRead_fileResult);
    result.tag = .Err;
    if (files.read(allocator, currentIo(), path.asSlice())) |text| {
        result.payload = .{ .ok = handOver(text) };
        result.tag = .Ok;
    } else |_| {}
    return result;
}

fn writeFile(file: abi.HostWrite_fileArgs) callconv(.c) bool {
    defer file.decref(&roc_host);
    files.save(currentIo(), file.path.asSlice(), file.text.asSlice()) catch return false;
    return true;
}

fn createFile(file: abi.HostCreate_fileArgs) callconv(.c) bool {
    defer file.decref(&roc_host);
    files.create(currentIo(), file.path.asSlice(), file.text.asSlice()) catch return false;
    return true;
}

fn openFile(path: abi.RocStr) callconv(.c) bool {
    defer path.decref(&roc_host);
    programs.openFile(allocator, path.asSlice()) catch return false;
    return true;
}

fn renameFile(names: abi.HostRename_fileArgs) callconv(.c) bool {
    defer names.decref(&roc_host);
    finishSaving();
    files.rename(currentIo(), names.from.asSlice(), names.to.asSlice()) catch return false;
    return true;
}

fn finishSaving() void {
    if (last_save) |thread| thread.join();
    last_save = null;
}

fn deleteFile(path: abi.RocStr) callconv(.c) void {
    defer path.decref(&roc_host);

    // The app deletes files that may be gone already, such as the picture of a card that wasn't up.
    files.delete(currentIo(), path.asSlice()) catch return;
}

fn filesIn(folder: abi.RocStr) callconv(.c) abi.RocList(abi.HostFiles_in) {
    defer folder.decref(&roc_host);
    const Files = abi.RocList(abi.HostFiles_in);
    const found = files.list(allocator, folder.asSlice()) catch return Files.allocate(0, &roc_host);
    defer allocator.free(found);
    const roc_files = Files.allocate(found.len, &roc_host);
    if (roc_files.elements_ptr) |elements| {
        for (elements[0..found.len], found) |*element, file| {
            element.* = .{ .name = handOver(file.name), .bytes = file.bytes };
        }
    }
    return roc_files;
}

/// Gives Roc its own copy of some text, and frees the original.
fn handOver(text: []u8) abi.RocStr {
    defer allocator.free(text);
    return abi.RocStr.fromSlice(text, &roc_host);
}

fn localTime() callconv(.c) abi.RocStr {
    var buffer: [32]u8 = undefined;
    return abi.RocStr.fromSlice(programs.localTime(&buffer), &roc_host);
}

fn milliseconds() callconv(.c) u64 {
    return @intCast(std.Io.Timestamp.now(currentIo(), .awake).toMilliseconds());
}

fn open(title: abi.RocStr) callconv(.c) bool {
    defer title.decref(&roc_host);
    window.open(allocator, title.asSlice()) catch |problem| switch (problem) {
        error.AlreadyOpen => return false,
        else => std.debug.panic("The overlay window couldn't open: {t}", .{problem}),
    };
    return true;
}

fn close() callconv(.c) void {
    window.requestClose();
}

fn closeOther(title: abi.RocStr) callconv(.c) abi.HostClose_otherResult {
    defer title.decref(&roc_host);
    var result = std.mem.zeroes(abi.HostClose_otherResult);
    if (window.closeOther(allocator, title.asSlice())) {
        result.tag = .Ok;
    } else |problem| {
        result.payload = .{ .err = switch (problem) {
            error.NotRunning => .not_running,
            else => .still_running,
        } };
        result.tag = .Err;
    }
    return result;
}

fn hideOther(title: abi.RocStr) callconv(.c) abi.HostHide_otherResult {
    defer title.decref(&roc_host);
    window.hideOther(allocator, title.asSlice()) catch return .err;
    return .ok;
}

fn registerShortcut(shortcut: abi.HostRegister_shortcutArgs) callconv(.c) bool {
    return window.registerShortcut(.{ .modifiers = shortcut.modifiers, .key = shortcut.key });
}

fn unregisterShortcut(shortcut: abi.HostUnregister_shortcutArgs) callconv(.c) void {
    window.unregisterShortcut(.{ .modifiers = shortcut.modifiers, .key = shortcut.key });
}

/// Without an icon, everything but its menu still works.
fn showIcon(icon: abi.HostShow_iconArgs) callconv(.c) void {
    defer icon.decref(&roc_host);
    for (icon.menu.items()) |label| menu.addEntry(allocator, label.asSlice()) catch return;
    window.showIcon(allocator, icon.tooltip.asSlice()) catch return;
}

fn nextChoice(shortcuts: abi.HostNext_choiceArgs) callconv(.c) abi.HostNext_choiceResult {
    defer shortcuts.decref(&roc_host);
    var buffer: [32]window.Shortcut = undefined;
    var can_double: std.ArrayList(window.Shortcut) = .initBuffer(&buffer);
    for (shortcuts.can_double.items()) |shortcut| {
        const doubled: window.Shortcut = .{ .modifiers = shortcut.modifiers, .key = shortcut.key };
        can_double.appendBounded(doubled) catch break;
    }

    var result = std.mem.zeroes(abi.HostNext_choiceResult);
    result.tag = .Err;
    while (true) {
        // The picture is large, and only needed while handling the shortcut that took it, or
        // pressing it again.
        if (!window.canBeDouble()) forgetPicture();
        const choice = window.nextChoice(can_double.items) orelse return result;
        result.payload = .{ .ok = switch (choice) {
            .watch_over => continue,
            .shortcut => |pressed| .{
                .payload = .{ .shortcut = .{
                    .modifiers = pressed.keys.modifiers,
                    .key = pressed.keys.key,
                    .is_double = pressed.is_double,
                } },
                .tag = .Shortcut,
            },
            .menu_entry => |index| .{ .payload = .{ .menu_entry = index }, .tag = .MenuEntry },
            .file_saved => .{ .payload = .{ .file_saved = .{} }, .tag = .FileSaved },
        } };
        result.tag = .Ok;
        return result;
    }
}

fn forgetPicture() void {
    for ([_]*?screen.Picture{ &last_original, &last_picture }) |last| {
        if (last.*) |picture| picture.free();
        last.* = null;
    }
}

fn watchFile(path: abi.RocStr) callconv(.c) void {
    defer path.decref(&roc_host);
    window.watchFile(allocator, currentIo(), path.asSlice());
}

fn currentIo() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

fn isPressedTwice() callconv(.c) bool {
    return window.isPressedTwice();
}

fn keyHistory() callconv(.c) abi.RocStr {
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    window.writeHistory(&output.writer) catch return abi.RocStr.empty();
    return abi.RocStr.fromSlice(output.written(), &roc_host);
}

fn waitForKey(wanted: abi.HostWait_for_keyArgs) callconv(.c) bool {
    keys.waitFor(wanted.key, wanted.is_down) catch return false;
    return true;
}

fn showCard(card: abi.HostShow_cardArgs) callconv(.c) void {
    defer card.decref(&roc_host);
    window.clear();
    for (card.lines.items()) |*line| {
        window.addLine(
            line.text.asSlice(),
            .{ .color = line.color, .size = line.size, .is_bold = line.bold },
        ) catch break;
    }
    rows: for (card.rows.items()) |*row| {
        for (row.items(), 0..) |*line, index| {
            window.addLine(line.text.asSlice(), .{
                .color = line.color,
                .size = line.size,
                .is_bold = line.bold,
                .mark = switch (line.mark.tag) {
                    .Dot => .dot,
                    .Frame => .{ .frame = line.mark.payload_frame() },
                    .TopEdge => .{ .top_edge = line.mark.payload_top_edge() },
                },
                .starts_row = index == 0,
            }) catch break :rows;
        }
    }
    if (last_picture) |picture| {
        for (card.outlines.items()) |outline| {
            const area: screen.Area = .{
                .left = outline.area.left,
                .top = outline.area.top,
                .right = outline.area.right,
                .bottom = outline.area.bottom,
            };
            window.addOutline(.{
                .area = picture.onScreen(area),
                .color = outline.color,
                .style = outline.style,
            }) catch break;
        }
    }
    window.show(.{ .background = card.background, .border = card.border, .seconds = card.seconds });
}

fn hideCard() callconv(.c) void {
    window.hide();
}

fn setCardOpacity(percent: u8) callconv(.c) void {
    window.setBackgroundOpacity(percent);
}

fn waitUntilHidden() callconv(.c) void {
    window.waitUntilHidden();
}

fn rocAlloc(length: usize, alignment: usize) callconv(.c) ?*anyopaque {
    return abi.DefaultAllocators.rocAlloc(&roc_host, length, alignment);
}

fn rocDealloc(pointer: *anyopaque, alignment: usize) callconv(.c) void {
    abi.DefaultAllocators.rocDealloc(&roc_host, pointer, alignment);
}

fn rocRealloc(pointer: *anyopaque, length: usize, alignment: usize) callconv(.c) ?*anyopaque {
    return abi.DefaultAllocators.rocRealloc(&roc_host, pointer, length, alignment);
}

fn rocDbg(bytes: [*]const u8, length: usize) callconv(.c) void {
    abi.DefaultHandlers.rocDbg(&roc_host, bytes, length);
}

fn rocExpectFailed(bytes: [*]const u8, length: usize) callconv(.c) void {
    abi.DefaultHandlers.rocExpectFailed(&roc_host, bytes, length);
}

fn rocCrashed(bytes: [*]const u8, length: usize) callconv(.c) void {
    abi.DefaultHandlers.rocCrashed(&roc_host, bytes, length);
}

comptime {
    @export(&main, .{ .name = "main" });
    for (.{
        .{ &close, "overlay_close" },
        .{ &closeOther, "overlay_close_other" },
        .{ &log, "overlay_log" },
        .{ &appDataFolder, "overlay_app_data_folder" },
        .{ &colorsIn, "overlay_colors_in" },
        .{ &copyFrom, "overlay_copy_from" },
        .{ &createFile, "overlay_create_file" },
        .{ &pasteInto, "overlay_paste_into" },
        .{ &programFolder, "overlay_program_folder" },
        .{ &putOnClipboard, "overlay_put_on_clipboard" },
        .{ &deleteFile, "overlay_delete_file" },
        .{ &documentsFolder, "overlay_documents_folder" },
        .{ &filesIn, "overlay_files_in" },
        .{ &hideCard, "overlay_hide_card" },
        .{ &hideOther, "overlay_hide_other" },
        .{ &keyHistory, "overlay_key_history" },
        .{ &linesWith, "overlay_lines_with" },
        .{ &localTime, "overlay_local_time" },
        .{ &milliseconds, "overlay_milliseconds" },
        .{ &open, "overlay_open" },
        .{ &openFile, "overlay_open_file" },
        .{ &readArea, "overlay_read_area" },
        .{ &readFile, "overlay_read_file" },
        .{ &readPicture, "overlay_read_picture" },
        .{ &readScreen, "overlay_read_screen" },
        .{ &renameFile, "overlay_rename_file" },
        .{ &savePicture, "overlay_save_picture" },
        .{ &saveWithCard, "overlay_save_with_card" },
        .{ &setCardOpacity, "overlay_set_card_opacity" },
        .{ &registerShortcut, "overlay_register_shortcut" },
        .{ &isPressedTwice, "overlay_is_pressed_twice" },
        .{ &nextChoice, "overlay_next_choice" },
        .{ &showCard, "overlay_show_card" },
        .{ &showIcon, "overlay_show_icon" },
        .{ &unregisterShortcut, "overlay_unregister_shortcut" },
        .{ &waitForKey, "overlay_wait_for_key" },
        .{ &waitUntilHidden, "overlay_wait_until_hidden" },
        .{ &watchFile, "overlay_watch_file" },
        .{ &writeFile, "overlay_write_file" },
        .{ &rocAlloc, "roc_alloc" },
        .{ &rocDealloc, "roc_dealloc" },
        .{ &rocRealloc, "roc_realloc" },
        .{ &rocDbg, "roc_dbg" },
        .{ &rocExpectFailed, "roc_expect_failed" },
        .{ &rocCrashed, "roc_crashed" },
    }) |entry| @export(entry[0], .{ .name = entry[1], .visibility = .hidden });
}
