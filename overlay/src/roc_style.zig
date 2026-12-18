//! Checks the Roc files for what STYLE.md asks and neither `roc fmt` nor `roc check` holds, and
//! prints `file:line: what's wrong` for each problem. It reads lines, not Roc: the formatter puts
//! one definition on a line, with a tab for each level of depth.
//!
//! `zig build style -- [--all] <folder or file>...` checks the `.roc` files in each folder. `--all`
//! also shows the rules the code doesn't meet yet.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Rule = enum {
    import_order,
    doc_comment,
    annotation,
    line_length,
    argument_count,
    options_last,
    tests_last,
    callers_first,
    comment_spacing,
    comment_ending,
    one_letter_name,
};

/// Whether `mise run check` fails on a rule. A rule that's off is tested all the same, but the
/// code doesn't meet it yet.
fn isOn(rule: Rule) bool {
    return switch (rule) {
        .import_order,
        .doc_comment,
        .annotation,
        .argument_count,
        .options_last,
        .tests_last,
        .callers_first,
        .comment_spacing,
        .comment_ending,
        .one_letter_name,
        .line_length,
        => true,
    };
}

pub const Problem = struct { line_number: usize, rule: Rule, message: []const u8 };

pub const CheckOptions = struct {
    /// The file's name without `.roc`, which is the name of the module's type.
    module_name: []const u8,
};

const longest_line = 100;
const tab_width = 4;

/// How many strings' `${…}` a name in a line of code can be inside at once.
const deepest_nesting = 16;

/// The methods the language or the builtins call, from langref `static-dispatch.md` › Well-Known
/// Methods and `parsers.md`.
const well_known_methods = [_][]const u8{
    "to_inspect",           "is_eq",                "to_hash",
    "plus",                 "minus",                "times",
    "div_by",               "div_trunc_by",         "rem_by",
    "is_lt",                "is_lte",               "is_gt",
    "is_gte",               "range_exclusive_to",   "range_inclusive_to",
    "range_exclusive_from", "range_inclusive_from", "range_iter",
    "range_len_if_known",   "negate",               "from_numeral",
    "from_quote",           "from_interpolation",   "parser_for",
    "encoder_for",
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    var shows_every_rule = false;
    var paths: std.ArrayList([]const u8) = .empty;
    for ((try init.minimal.args.toSlice(arena))[1..]) |argument| {
        if (std.mem.eql(u8, argument, "--all")) {
            shows_every_rule = true;
        } else if (std.mem.endsWith(u8, argument, ".roc")) {
            try paths.append(arena, argument);
        } else {
            var folder = try std.Io.Dir.cwd().openDir(io, argument, .{ .iterate = true });
            defer folder.close(io);
            var names: std.ArrayList([]const u8) = .empty;
            var entries = folder.iterate();
            while (try entries.next(io)) |entry| {
                if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".roc")) continue;
                try names.append(arena, try arena.dupe(u8, entry.name));
            }
            std.mem.sort([]const u8, names.items, {}, isBefore);
            for (names.items) |name| {
                try paths.append(arena, try arena.print("{s}/{s}", .{ argument, name }));
            }
        }
    }

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buffer);
    const output = &stdout.interface;
    var problem_count: usize = 0;
    for (paths.items) |path| {
        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
        const module_name = std.Io.Dir.path.stem(path);
        for (try check(arena, source, .{ .module_name = module_name })) |problem| {
            if (!shows_every_rule and !isOn(problem.rule)) continue;
            try output.print("{s}:{d}: {s}\n", .{ path, problem.line_number, problem.message });
            problem_count += 1;
        }
    }
    try output.flush();
    if (problem_count > 0) std.process.exit(1);
}

/// Every problem in a Roc file, for every rule, in the order of its lines.
pub fn check(allocator: Allocator, source: []const u8, options: CheckOptions) ![]Problem {
    var checker: Checker = .{
        .allocator = allocator,
        .lines = try linesOf(allocator, source),
        .module_name = options.module_name,
    };
    try checker.checkImports();
    try checker.checkDefinitions();
    try checker.checkOrder();
    try checker.checkComments();
    try checker.checkLines();
    std.mem.sort(Problem, checker.problems.items, {}, isEarlier);
    return checker.problems.items;
}

const Line = struct {
    number: usize,
    text: []const u8,
    depth: usize,

    /// The line after its tabs.
    body: []const u8,
    kind: Kind,

    const Kind = enum { blank, comment, doc_comment, multiline_text, code };
};

fn linesOf(allocator: Allocator, source: []const u8) ![]Line {
    var lines: std.ArrayList(Line) = .empty;
    var pieces = std.mem.splitScalar(u8, std.mem.trimEnd(u8, source, "\n"), '\n');
    while (pieces.next()) |piece| {
        const text = std.mem.trimEnd(u8, piece, "\r");
        const body = std.mem.trimStart(u8, text, "\t");
        const kind: Line.Kind = if (std.mem.trim(u8, body, " ").len == 0)
            .blank
        else if (std.mem.startsWith(u8, body, "##"))
            .doc_comment
        else if (std.mem.startsWith(u8, body, "#"))
            .comment
        else if (std.mem.startsWith(u8, body, "\\\\"))
            .multiline_text
        else
            .code;
        try lines.append(allocator, .{
            .number = lines.items.len + 1,
            .text = text,
            .depth = text.len - body.len,
            .body = body,
            .kind = kind,
        });
    }
    return lines.items;
}

const Checker = struct {
    allocator: Allocator,
    lines: []const Line,
    module_name: []const u8,
    problems: std.ArrayList(Problem) = .empty,

    /// The platform's imports first, a blank line, then this project's, each group sorted.
    fn checkImports(checker: *Checker) !void {
        var earlier: ?Import = null;
        var is_after_blank = false;
        for (checker.lines) |line| {
            if (line.kind == .blank) {
                is_after_blank = true;
                continue;
            }
            if (line.kind != .code or line.depth != 0) continue;
            if (!std.mem.startsWith(u8, line.body, "import ")) {
                earlier = null;
                continue;
            }
            const current: Import = .of(line.body);
            if (earlier) |previous| {
                const is_separate_group = previous.group.isSeparateFrom(current.group);
                const is_same_group = previous.group == current.group;
                const message: ?[]const u8 = if (current.isBefore(previous))
                    try checker.allocator.print(
                        "`import {s}` is out of order: the platform's imports first, then this " ++
                            "project's, each group sorted",
                        .{current.key},
                    )
                else if (is_separate_group and !is_after_blank)
                    "a blank line goes between the platform's imports and this project's"
                else if (is_same_group and is_after_blank)
                    "a blank line splits a group of imports"
                else
                    null;
                if (message) |text| try checker.report(.{
                    .line_number = line.number,
                    .rule = .import_order,
                    .message = text,
                });
            }
            earlier = current;
            is_after_blank = false;
        }
    }

    /// Every definition at the top or in a type's block has an annotation, what a module's type
    /// exposes has a `##` comment, and a function takes at most two arguments, then options.
    fn checkDefinitions(checker: *Checker) !void {
        var statements: Statements = .{ .lines = checker.lines, .depth = 0 };
        var earlier: ?Definition = null;
        while (statements.next()) |index| {
            const definition = Definition.of(checker.lines[index].body) orelse {
                earlier = null;
                continue;
            };
            const place: Place = .{ .lines = checker.lines, .index = index, .earlier = earlier };
            try checker.checkDefinition(place);
            earlier = definition;
            const members = blockOf(checker.lines, index) orelse continue;
            const is_module = std.mem.eql(u8, definition.name, checker.module_name) and
                definition.kind != .annotation;
            try checker.checkMembers(members, .{
                .needs_doc_comments = is_module and !definition.isHosted(),
            });
        }
    }

    const MemberOptions = struct { needs_doc_comments: bool };

    fn checkMembers(checker: *Checker, members: []const Line, options: MemberOptions) !void {
        var statements: Statements = .{ .lines = members, .depth = 1 };
        var earlier: ?Definition = null;
        while (statements.next()) |index| {
            const member = Definition.of(members[index].body) orelse {
                earlier = null;
                continue;
            };
            try checker.checkDefinition(.{ .lines = members, .index = index, .earlier = earlier });
            const is_annotated = if (earlier) |previous| member.isDefinedBy(previous) else false;
            const is_documented = index > 0 and members[index - 1].kind == .doc_comment;
            const needs_doc_comment = !is_annotated and !member.isWellKnown();
            if (options.needs_doc_comments and needs_doc_comment and !is_documented) {
                try checker.report(.{
                    .line_number = members[index].number,
                    .rule = .doc_comment,
                    .message = try checker.allocator.print(
                        "`{s}` is in the module's block without a `##` comment above it",
                        .{member.name},
                    ),
                });
            }
            earlier = member;
        }
    }

    fn checkDefinition(checker: *Checker, place: Place) !void {
        const line = place.lines[place.index];
        const definition = Definition.of(line.body) orelse return;
        const is_annotated = if (place.earlier) |previous|
            definition.isDefinedBy(previous)
        else
            false;
        if (definition.kind == .value and !is_annotated and std.ascii.isLower(definition.name[0])) {
            try checker.report(.{
                .line_number = line.number,
                .rule = .annotation,
                .message = try checker.allocator.print(
                    "`{s}` has no type annotation",
                    .{definition.name},
                ),
            });
        }
        if (definition.kind != .annotation or !std.ascii.isLower(definition.name[0])) return;
        const annotation = try statementText(checker.allocator, place);
        const arguments = Arguments.of(annotation[definition.name.len + " :".len ..]) orelse return;
        if (arguments.before_options > 2) try checker.report(.{
            .line_number = line.number,
            .rule = .argument_count,
            .message = try checker.allocator.print(
                "`{s}` takes {d} arguments before its options record, and two at most",
                .{ definition.name, arguments.before_options },
            ),
        });
        if (arguments.has_record_before_last) try checker.report(.{
            .line_number = line.number,
            .rule = .options_last,
            .message = try checker.allocator.print(
                "`{s}` takes a record before its last argument, where options go",
                .{definition.name},
            ),
        });
    }

    /// Tests come after the code, and a definition after what uses it, at the top and in a block.
    fn checkOrder(checker: *Checker) !void {
        const units = try checker.unitsOf(checker.lines, 0);
        try checker.checkTestsLast(units);
        try checker.checkCallersFirst(units);
        for (units) |unit| try checker.checkCallersFirst(unit.members);
    }

    /// No definition that the code above the first test uses comes after it.
    fn checkTestsLast(checker: *Checker, units: []const Unit) !void {
        for (units, 0..) |unit, index| {
            if (unit.tests_above == 0) continue;
            for (units[0..index]) |earlier| {
                if (earlier.tests_above > 0 or !earlier.uses(unit)) continue;
                try checker.report(.{
                    .line_number = unit.line_number,
                    .rule = .tests_last,
                    .message = try checker.allocator.print(
                        "`{s}` comes after the tests, but the code above them uses it",
                        .{unit.name},
                    ),
                });
                break;
            }
        }
    }

    /// No definition comes before one that uses it, unless they use each other. What only tests use
    /// comes after the code, above the first test that needs it, so it can use what's above that.
    /// Types go above what uses them, so they're left out.
    fn checkCallersFirst(checker: *Checker, units: []const Unit) !void {
        for (units, 0..) |unit, index| {
            if (unit.name.len == 0 or std.ascii.isUpper(unit.name[0])) continue;
            for (units[index + 1 ..]) |later| {
                if (!later.uses(unit) or unit.uses(later)) continue;
                const is_in_same_part = unit.is_code == later.is_code and
                    unit.tests_above == later.tests_above;
                if (later.name.len == 0 or (!later.is_code and !is_in_same_part)) continue;
                try checker.report(.{
                    .line_number = unit.line_number,
                    .rule = .callers_first,
                    .message = try checker.allocator.print(
                        "`{s}` comes before `{s}`, which uses it",
                        .{ unit.name, later.name },
                    ),
                });
                break;
            }
        }
    }

    /// The values, types with a block and tests that start at one depth, in order.
    fn unitsOf(checker: *Checker, lines: []const Line, depth: usize) ![]Unit {
        var units: std.ArrayList(Unit) = .empty;
        var statements: Statements = .{ .lines = lines, .depth = depth };
        var annotation: ?Definition = null;
        var annotation_line: usize = 0;
        var tests_above: usize = 0;
        while (statements.next()) |index| {
            const line = lines[index];
            const is_test = std.mem.startsWith(u8, line.body, "expect");
            if (is_test) tests_above += 1;
            const definition: Definition = if (is_test)
                .{ .name = "", .kind = .value, .type_text = "" }
            else
                Definition.of(line.body) orelse continue;
            if (definition.kind == .annotation) {
                annotation = definition;
                annotation_line = line.number;
                continue;
            }
            const is_annotated = if (annotation) |above| definition.isDefinedBy(above) else false;
            const block = if (is_test) null else blockOf(lines, index);
            const members: []const Unit = if (block) |inside|
                try checker.unitsOf(inside, depth + 1)
            else
                &.{};
            var names: std.ArrayList([]const u8) = .empty;
            for (members) |member| try names.appendSlice(checker.allocator, member.names);
            if (block == null) {
                try checker.addNames(&names, lines[index..statementEnd(lines, index)]);
            }
            var unit: Unit = .{
                .name = definition.name,
                .line_number = if (is_annotated) annotation_line else line.number,
                .names = names.items,
                .members = members,
                .is_member = depth > 0,
                .is_code = depth > 0 or block != null or std.mem.eql(u8, definition.name, "main!"),
                .tests_above = tests_above,
            };
            for (units.items) |earlier| {
                if (earlier.is_code and earlier.uses(unit)) unit.is_code = true;
            }
            try units.append(checker.allocator, unit);
        }
        return units.items;
    }

    /// Adds the names some code refers to. A name it also binds for itself, which Roc allows, could
    /// mean either, so it's left alone.
    fn addNames(checker: *Checker, used: *std.ArrayList([]const u8), lines: []const Line) !void {
        var bound: std.StringHashMapUnmanaged(void) = .empty;
        var found: std.ArrayList([]const u8) = .empty;
        for (lines, 0..) |line, index| {
            if (line.kind != .code) continue;
            const binding_end = if (index > 0) bindingEnd(line.body) else 0;
            var names: Names = .{ .code = line.body };
            while (names.next()) |name| {
                if (name.is_argument or name.start < binding_end) {
                    try bound.put(checker.allocator, name.text, {});
                } else if (isUse(.{ .code = line.body, .name = name })) {
                    try found.append(checker.allocator, name.text);
                } else if (isMember(checker.module_name, .{ .code = line.body, .name = name })) {
                    const with_dot = line.body[name.start - 1 ..][0 .. name.text.len + 1];
                    try used.append(checker.allocator, with_dot);
                }
            }
        }
        for (found.items) |name| {
            if (!bound.contains(name)) try used.append(checker.allocator, name);
        }
    }

    /// A comment has a blank line above it, unless it's the first line of a block, and ends with a
    /// full stop.
    fn checkComments(checker: *Checker) !void {
        for (checker.lines, 0..) |line, index| {
            if (!isComment(line)) continue;
            const above: ?Line = if (index > 0) checker.lines[index - 1] else null;
            const is_last_line = index + 1 == checker.lines.len;
            const below: ?Line = if (is_last_line) null else checker.lines[index + 1];
            const is_last_of_run = if (below) |next| next.kind != line.kind else true;
            const needs_blank_above = if (above) |previous|
                !isComment(previous) and previous.kind != .blank and previous.depth >= line.depth
            else
                false;
            if (needs_blank_above) try checker.report(.{
                .line_number = line.number,
                .rule = .comment_spacing,
                .message = "a blank line goes above a comment, unless it starts a block",
            });
            const words = std.mem.trim(u8, std.mem.trimStart(u8, line.body, "#"), " ");
            const is_ended = std.mem.endsWith(u8, std.mem.trimEnd(u8, words, "\")`"), ".");
            if (is_last_of_run and !is_ended) try checker.report(.{
                .line_number = line.number,
                .rule = .comment_ending,
                .message = "a comment ends with a full stop",
            });
        }
    }

    /// Lines of at most 100 characters, but for a platform's or an app's header, which `roc fmt`
    /// lays out itself, and no one-letter names.
    fn checkLines(checker: *Checker) !void {
        const header = headerLinesOf(checker.lines);
        for (checker.lines) |line| {
            const width = widthOf(line.text);
            const is_in_header = line.number >= header.first and line.number <= header.last;
            if (width > longest_line and !is_in_header) try checker.report(.{
                .line_number = line.number,
                .rule = .line_length,
                .message = try checker.allocator.print(
                    "the line is {d} characters long, with a tab as four, and 100 at most",
                    .{width},
                ),
            });
            if (line.kind != .code) continue;
            var names: Names = .{ .code = line.body };
            while (names.next()) |name| {
                const letters = std.mem.trim(u8, name.text, "$!");
                if (letters.len == 1 and std.ascii.isAlphabetic(letters[0])) try checker.report(.{
                    .line_number = line.number,
                    .rule = .one_letter_name,
                    .message = try checker.allocator.print(
                        "`{s}` is a one-letter name",
                        .{name.text},
                    ),
                });
            }
        }
    }

    fn report(checker: *Checker, problem: Problem) !void {
        try checker.problems.append(checker.allocator, problem);
    }
};

/// A value, a type with a block or a test, with what's needed to tell whether it's in its place.
const Unit = struct {
    /// Empty for a test.
    name: []const u8,
    line_number: usize,

    /// The names its code refers to, with a dot first if the module's name is before it, as in
    /// `Level.last_of`. A method called on a value isn't one, as its type isn't known here.
    names: []const []const u8,

    /// What's in a type's block.
    members: []const Unit,
    is_member: bool,

    /// Whether the app uses it: the module's type, `main!`, and what either of them uses.
    is_code: bool,

    /// How many tests there are up to here.
    tests_above: usize,

    fn uses(unit: Unit, definition: Unit) bool {
        for (unit.names) |name| {
            const is_after_module = definition.is_member and std.mem.startsWith(u8, name, ".");
            const own_name = if (is_after_module) name[1..] else name;
            if (std.mem.eql(u8, own_name, definition.name)) return true;
        }
        return false;
    }
};

const Import = struct {
    group: Group,

    /// What's imported: a module's name, with its package's shorthand, or a file's path.
    key: []const u8,

    /// In the order the groups come in. A file is one of this project's, like a module.
    const Group = enum {
        platform,
        package,
        module,
        file,

        fn isSeparateFrom(group: Group, other: Group) bool {
            return group != other and !(group == .module and other == .file);
        }
    };

    fn of(body: []const u8) Import {
        const imported = body["import ".len..];
        const key = imported[0 .. std.mem.findScalar(u8, imported, ' ') orelse imported.len];
        const group: Group = if (std.mem.startsWith(u8, key, "\""))
            .file
        else if (std.mem.startsWith(u8, key, "pf."))
            .platform
        else if (std.ascii.isLower(key[0]))
            .package
        else
            .module;
        return .{ .group = group, .key = key };
    }

    fn isBefore(import: Import, other: Import) bool {
        if (import.group != other.group) {
            return @backingInt(import.group) < @backingInt(other.group);
        }
        return std.mem.lessThan(u8, import.key, other.key);
    }
};

/// The start of a definition: `name : Type`, `name = value`, or `Name :: Type` or `Name := Type`.
const Definition = struct {
    name: []const u8,
    kind: Kind,

    /// What comes after the `:`, `::` or `:=` on the line.
    type_text: []const u8,

    const Kind = enum { annotation, value, nominal, opaque_type };

    fn of(body: []const u8) ?Definition {
        var end: usize = 0;
        while (end < body.len and isNameCharacter(body[end])) end += 1;
        if (end == 0 or std.ascii.isDigit(body[0])) return null;
        if (end < body.len and body[end] == '!') end += 1;
        const name = body[0..end];
        var rest = body[end..];
        const has_type_variables = std.ascii.isUpper(name[0]) and std.mem.startsWith(u8, rest, "(");
        if (has_type_variables) {
            rest = rest[(std.mem.findScalar(u8, rest, ')') orelse return null) + 1 ..];
        }
        const operators = [_]struct { []const u8, Kind }{
            .{ " ::", .opaque_type },
            .{ " :=", .nominal },
            .{ " :", .annotation },
            .{ " =", .value },
        };
        for (operators) |operator| {
            const text, const kind = operator;
            if (!std.mem.startsWith(u8, rest, text)) continue;
            const after = rest[text.len..];
            if (after.len > 0 and after[0] != ' ') continue;
            return .{ .name = name, .kind = kind, .type_text = std.mem.trimStart(u8, after, " ") };
        }
        return null;
    }

    /// Whether this is the value an annotation just above it gives the type of.
    fn isDefinedBy(definition: Definition, annotation: Definition) bool {
        return definition.kind == .value and annotation.kind == .annotation and
            std.mem.eql(u8, definition.name, annotation.name);
    }

    /// One of the methods the language or the builtins call, such as `is_eq` for `==`, which the
    /// language documents.
    fn isWellKnown(definition: Definition) bool {
        for (well_known_methods) |method| {
            if (std.mem.eql(u8, definition.name, method)) return true;
        }
        return false;
    }

    /// A platform's hosted module, whose functions the host provides, and whose platform documents
    /// them where it exposes them.
    fn isHosted(definition: Definition) bool {
        return definition.kind == .nominal and std.mem.startsWith(u8, definition.type_text, "[].{");
    }
};

/// What a function's annotation says it takes.
const Arguments = struct {
    /// Every argument but a closed record at the end, which holds the options.
    before_options: usize,
    has_record_before_last: bool,

    /// What a type takes, if it's a function's.
    fn of(type_text: []const u8) ?Arguments {
        var depth: usize = 0;
        var arguments: Arguments = .{ .before_options = 0, .has_record_before_last = false };
        var argument_start: usize = 0;
        for (type_text, 0..) |character, index| {
            switch (character) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -|= 1,
                ',' => if (depth == 0) {
                    const argument = std.mem.trim(u8, type_text[argument_start..index], " ");
                    if (isOptions(argument)) arguments.has_record_before_last = true;
                    arguments.before_options += 1;
                    argument_start = index + 1;
                },
                '-', '=' => if (depth == 0 and index + 1 < type_text.len and
                    type_text[index + 1] == '>')
                {
                    const last = std.mem.trim(u8, type_text[argument_start..index], " ");
                    const is_counted = !isOptions(last) and !std.mem.eql(u8, last, "()");
                    if (is_counted) arguments.before_options += 1;
                    return arguments;
                },
                else => {},
            }
        }
        return null;
    }

    /// Whether an argument's type is a record of options, which is a closed one. An open record,
    /// with `..`, is a value that has at least its fields.
    fn isOptions(argument: []const u8) bool {
        if (!std.mem.startsWith(u8, argument, "{")) return false;
        var depth: usize = 0;
        for (argument, 0..) |character, index| {
            switch (character) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -|= 1,
                else => {},
            }
            const starts_field = depth == 1 and (character == '{' or character == ',');
            const rest = std.mem.trimStart(u8, argument[index + 1 ..], " ");
            if (starts_field and std.mem.startsWith(u8, rest, "..")) return false;
        }
        return true;
    }
};

/// The statements in some lines at one depth, each by the index of its first line.
const Statements = struct {
    lines: []const Line,
    depth: usize,
    index: usize = 0,

    fn next(statements: *Statements) ?usize {
        while (statements.index < statements.lines.len) {
            const index = statements.index;
            statements.index += 1;
            if (startsStatement(statements.lines[index], statements.depth)) return index;
        }
        return null;
    }
};

/// A statement among the others at its depth, and the definition before it, if there was one.
const Place = struct {
    lines: []const Line,
    index: usize,
    earlier: ?Definition,
};

fn startsStatement(line: Line, depth: usize) bool {
    if (line.kind != .code or line.depth != depth) return false;
    return std.mem.findScalar(u8, ")]}", line.body[0]) == null;
}

/// The lines in the `.{ … }` block of a top-level statement, if it has one.
fn blockOf(lines: []const Line, statement: usize) ?[]const Line {
    var opening = statement;
    while (opening < lines.len) : (opening += 1) {
        const line = lines[opening];
        if (opening > statement and startsStatement(line, 0)) return null;
        if (line.kind == .code and line.depth == 0 and std.mem.endsWith(u8, line.body, ".{")) break;
    } else return null;
    var closing = opening + 1;
    while (closing < lines.len) : (closing += 1) {
        if (lines[closing].kind == .code and lines[closing].depth == 0) break;
    }
    return lines[opening + 1 .. closing];
}

/// The index after a statement's last line.
fn statementEnd(lines: []const Line, statement: usize) usize {
    for (lines[statement + 1 ..], statement + 1..) |line, index| {
        if (startsStatement(line, lines[statement].depth)) return index;
    }
    return lines.len;
}

/// A statement's code lines, joined by spaces.
fn statementText(allocator: Allocator, place: Place) ![]const u8 {
    const first = place.lines[place.index];
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(allocator, first.body);
    for (place.lines[place.index + 1 ..]) |line| {
        if (startsStatement(line, first.depth)) break;
        if (line.kind != .code) continue;
        if (line.depth < first.depth) break;
        try text.append(allocator, ' ');
        try text.appendSlice(allocator, line.body);
    }
    return text.items;
}

/// The names in a line of code, leaving out text, characters and comments, but not the code in a
/// string's `${…}`.
const Names = struct {
    code: []const u8,
    index: usize = 0,
    is_in_text: bool = false,

    /// Between the bars of a lambda's `|arguments|`. A bar with a space after it, as in
    /// `Helmet | Gloves`, is between patterns instead, and `|>` passes a value along.
    is_in_arguments: bool = false,

    /// For each `${` the name is in, how many of its own `{` are open.
    open_braces: [deepest_nesting]usize = undefined,
    interpolations: usize = 0,

    fn next(names: *Names) ?Name {
        const code = names.code;
        while (names.index < code.len) {
            const character = code[names.index];
            if (names.is_in_text) {
                names.index += 1;
                switch (character) {
                    '\\' => names.index += 1,
                    '"' => names.is_in_text = false,
                    '$' => if (names.index < code.len and code[names.index] == '{' and
                        names.interpolations < deepest_nesting)
                    {
                        names.index += 1;
                        names.open_braces[names.interpolations] = 0;
                        names.interpolations += 1;
                        names.is_in_text = false;
                    },
                    else => {},
                }
                continue;
            }
            switch (character) {
                '#' => names.index = code.len,
                '|' => {
                    names.index += 1;
                    if (names.index < code.len and code[names.index] == '>') continue;
                    const is_followed = names.index < code.len and code[names.index] != ' ';
                    names.is_in_arguments = !names.is_in_arguments and is_followed;
                },
                '"' => {
                    names.is_in_text = true;
                    names.index += 1;
                },
                '\'' => {
                    names.index += 1;
                    while (names.index < code.len and code[names.index] != '\'') {
                        names.index += if (code[names.index] == '\\') 2 else 1;
                    }
                    names.index += 1;
                },
                '{', '}' => {
                    names.index += 1;
                    if (names.interpolations == 0) continue;
                    const open = &names.open_braces[names.interpolations - 1];
                    if (character == '{') {
                        open.* += 1;
                    } else if (open.* > 0) {
                        open.* -= 1;
                    } else {
                        names.interpolations -= 1;
                        names.is_in_text = true;
                    }
                },
                else => {
                    const start = names.index;
                    names.index += 1;
                    const starts_name = std.ascii.isAlphanumeric(character) or
                        character == '_' or character == '$';
                    if (!starts_name) continue;
                    while (names.index < code.len and isNameCharacter(code[names.index])) {
                        names.index += 1;
                    }
                    const is_effect = std.mem.startsWith(u8, code[names.index..], "!") and
                        !std.mem.startsWith(u8, code[names.index..], "!=");
                    if (is_effect) names.index += 1;
                    if (std.ascii.isDigit(character)) continue;
                    return .{
                        .text = code[start..names.index],
                        .start = start,
                        .is_argument = names.is_in_arguments,
                    };
                },
            }
        }
        return null;
    }
};

const Name = struct { text: []const u8, start: usize, is_argument: bool };

/// Where the names a line of a function binds for itself end: those of a local definition, a
/// pattern before `=>`, or what `for` takes apart.
fn bindingEnd(body: []const u8) usize {
    var end: usize = 0;
    if (std.mem.find(u8, body, " =>")) |arrow| end = arrow;
    if (std.mem.startsWith(u8, body, "for ")) {
        end = @max(end, std.mem.find(u8, body, " in ") orelse 0);
    }
    if (Definition.of(body)) |definition| end = @max(end, definition.name.len);
    const is_taken_apart = std.mem.startsWith(u8, body, "{") or std.mem.startsWith(u8, body, "(");
    if (is_taken_apart) end = @max(end, std.mem.find(u8, body, " = ") orelse 0);
    return end;
}

/// Whether a name is a member of a module, as in `Level.last_of`.
fn isMember(module_name: []const u8, found: struct { code: []const u8, name: Name }) bool {
    const before = std.mem.cutSuffix(u8, found.code[0..found.name.start], ".") orelse return false;
    const start = std.mem.cutSuffix(u8, before, module_name) orelse return false;
    if (start.len == 0) return true;
    const last = start[start.len - 1];
    return !isNameCharacter(last) and last != '.';
}

/// Whether a name refers to a definition, and isn't a record's field, as in `item.level` or
/// `{ level: 8 }`.
fn isUse(found: struct { code: []const u8, name: Name }) bool {
    const start = found.name.start;
    const is_field = start > 0 and found.code[start - 1] == '.' and
        !(start > 1 and found.code[start - 2] == '.');
    const after = std.mem.trimStart(u8, found.code[start + found.name.text.len ..], " ");
    const is_label = after.len > 0 and after[0] == ':' and
        !(after.len > 1 and (after[1] == ':' or after[1] == '='));
    return !is_field and !is_label;
}

fn isComment(line: Line) bool {
    return line.kind == .comment or line.kind == .doc_comment;
}

fn isNameCharacter(character: u8) bool {
    return std.ascii.isAlphanumeric(character) or character == '_';
}

/// The numbers of a run of lines, both ends included.
const LineRange = struct { first: usize, last: usize };

/// The first and last line of a platform's or an app's header, or none.
fn headerLinesOf(lines: []const Line) LineRange {
    const none: LineRange = .{ .first = 0, .last = 0 };
    for (lines, 0..) |line, index| {
        if (line.kind != .code) continue;
        const is_header = std.mem.startsWith(u8, line.text, "platform ") or
            std.mem.startsWith(u8, line.text, "app ");
        if (!is_header) return none;
        for (lines[index + 1 ..]) |after| {
            if (after.kind != .blank and after.depth == 0) {
                return .{ .first = line.number, .last = after.number - 1 };
            }
        }
        return .{ .first = line.number, .last = lines.len };
    }
    return none;
}

/// How many characters wide a line is, with a tab as four.
fn widthOf(text: []const u8) usize {
    var width: usize = 0;
    for (text) |byte| {
        if (byte == '\t') {
            width += tab_width;
        } else if (byte & 0b1100_0000 != 0b1000_0000) {
            width += 1;
        }
    }
    return width;
}

fn isBefore(_: void, name: []const u8, other: []const u8) bool {
    return std.mem.lessThan(u8, name, other);
}

fn isEarlier(_: void, problem: Problem, other: Problem) bool {
    return problem.line_number < other.line_number;
}

const Expected = struct {
    rule: Rule,

    /// The lines, from 1, where the rule finds a problem.
    lines: []const usize,
    module_name: []const u8 = "Module",
};

/// Checks a Roc file written with four spaces for a tab, as Zig's strings can't hold a tab.
fn expectProblems(source: []const u8, expected: Expected) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const tabbed = try std.mem.replaceOwned(u8, allocator, source, "    ", "\t");
    const problems = try check(allocator, tabbed, .{ .module_name = expected.module_name });
    var found: std.ArrayList(usize) = .empty;
    for (problems) |problem| {
        if (problem.rule == expected.rule) try found.append(allocator, problem.line_number);
    }
    try std.testing.expectEqualSlices(usize, expected.lines, found.items);
}

test "imports come in groups, the platform's first, each sorted" {
    try expectProblems(
        \\import pf.Overlay
        \\
        \\import Color
        \\import Item
        \\import "screens/bag.json" as bag_text : Str
        \\import "screens/belt.json" as belt_text : Str
    , .{ .rule = .import_order, .lines = &.{} });
    try expectProblems(
        \\import pf.Overlay
        \\import Item
        \\import Color
        \\
        \\import Kind
        \\import pf.Host
    , .{ .rule = .import_order, .lines = &.{ 2, 3, 5, 6 } });
}

test "what a module's type exposes has a doc comment" {
    try expectProblems(
        \\## A module.
        \\Module :: [].{
        \\
        \\    ## Says so.
        \\    is_level : Str -> Bool
        \\    is_level = |text| text == "level"
        \\
        \\    ## A shape.
        \\    Shape : { level : U64 }
        \\    is_eq : _
        \\    parser_for : encoding -> Str
        \\    parser_for = |encoding| "parsed"
        \\}
        \\
        \\helper : Str
        \\helper = "helper"
        \\
        \\Saved := { level : U64 }.{
        \\    parser_for : Str
        \\}
    , .{ .rule = .doc_comment, .lines = &.{} });
    try expectProblems(
        \\Module :: {
        \\    ## A field.
        \\    level : U64,
        \\}.{
        \\    is_level : Str -> Bool
        \\    is_level = |text| text == "level"
        \\
        \\    # Not a doc comment.
        \\    Shape : { level : U64 }
        \\    unannotated = 8
        \\}
    , .{ .rule = .doc_comment, .lines = &.{ 5, 9, 10 } });
    try expectProblems(
        \\Lenient(a) := [Fine(a), Broken(Str)].{
        \\    is_fine : Lenient(a) -> Bool
        \\}
    , .{ .rule = .doc_comment, .lines = &.{2}, .module_name = "Lenient" });
}

test "a platform's hosted functions are documented where the platform exposes them" {
    try expectProblems(
        \\## The host's calls.
        \\Host := [].{
        \\    log! : Str => {}
        \\}
    , .{ .rule = .doc_comment, .lines = &.{}, .module_name = "Host" });
}

test "every definition at the top or in a block has an annotation" {
    try expectProblems(
        \\Module :: [].{
        \\    ## Says so.
        \\    is_level : Str -> Bool
        \\    is_level = |text|
        \\        inner = text
        \\        inner == "level"
        \\}
        \\
        \\Shape : {
        \\    level : U64,
        \\}
        \\
        \\multiline : { level : U64 }
        \\    -> Bool
        \\multiline = |shape| shape.level > 0
        \\
        \\expect is_level("level")
    , .{ .rule = .annotation, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    ## Says so.
        \\    is_level = |text| text == "level"
        \\}
        \\
        \\helper : Str
        \\other = "other"
        \\main! = |_| {}
    , .{ .rule = .annotation, .lines = &.{ 3, 7, 8 } });
}

test "a line is 100 characters at most, with a tab as four" {
    const allocator = std.testing.allocator;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(allocator);
    try source.appendSlice(allocator, "    ");
    try source.appendNTimes(allocator, 'x', 96);
    try source.appendSlice(allocator, "\n    ");
    for (0..97) |_| try source.appendSlice(allocator, "é");
    try expectProblems(source.items, .{ .rule = .line_length, .lines = &.{2} });
}

test "a platform's header can be longer, because roc fmt joins its lists" {
    const allocator = std.testing.allocator;
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(allocator);
    try source.appendSlice(allocator, "platform \"\"\n    targets: { x64win: { inputs: [");
    try source.appendNTimes(allocator, 'x', 100);
    try source.appendSlice(allocator, "] } }\n\nimport Host\n\nlong = \"");
    try source.appendNTimes(allocator, 'x', 100);
    try source.appendSlice(allocator, "\"\n");
    try expectProblems(source.items, .{ .rule = .line_length, .lines = &.{6} });
}

const well_taken =
    \\decide : Item, Profile, { worn : List(Item), level : U64 } -> Verdict
    \\decide = |item, profile, { worn, level }| verdict
    \\
    \\apply : List(item), (item -> Bool), { from : U64 } -> List(item)
    \\apply = |items, keep, { from }| items
    \\
    \\none : () -> U64
    \\none = || 0
    \\
    \\is_gold : { text : Str, left : U32, .. }, U32 -> Bool
    \\is_gold = |line, side| line.left > side
    \\
    \\Module :: [].{
    \\    ## A record that's the value.
    \\    show! : { lines : List(Str), seconds : U32 } => {}
    \\}
;

test "a function takes at most two arguments before its options record" {
    try expectProblems(well_taken, .{ .rule = .argument_count, .lines = &.{} });
    try expectProblems(
        \\decide : Item, Profile, List(Item), U64 -> Verdict
        \\decide = |item, profile, worn, level| verdict
        \\
        \\bought : Item, { price : U64 }, Profile, Player -> Verdict
        \\
        \\is_far : Item, Profile, { left : U32, .. } -> Bool
    , .{ .rule = .argument_count, .lines = &.{ 1, 4, 6 } });
}

test "a function's options record is its last argument" {
    try expectProblems(well_taken, .{ .rule = .options_last, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    ## Options first.
        \\    placed! : { left : U32 }, Str => {}
        \\}
    , .{ .rule = .options_last, .lines = &.{3} });
}

test "tests come after the code they test" {
    try expectProblems(
        \\Module :: [].{
        \\    ## Says so.
        \\    is_level : Str -> Bool
        \\    is_level = |text| text == item.header or { header: text }.header == ""
        \\}
        \\
        \\expect Module.is_level(header)
        \\
        \\header : Str
        \\header = "level"
    , .{ .rule = .tests_last, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    ## Each binds the names for itself.
        \\    count : List(U64), Try(U64, [No]) -> U64
        \\    count = |items, first| {
        \\        helper = items.len()
        \\        other = items.map(|argument| argument + helper).sum()
        \\        for pattern in items {}
        \\        match first {
        \\            Ok(taken) => taken + other + pattern
        \\            Err(No) => 0
        \\        }
        \\    }
        \\}
        \\
        \\expect Module.count([], Err(No)) == 0
        \\
        \\helper : U64
        \\helper = 3
        \\
        \\argument : U64
        \\argument = 3
        \\
        \\taken : U64
        \\taken = 3
        \\
        \\pattern : U64
        \\pattern = 3
    , .{ .rule = .tests_last, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    ## Says so.
        \\    is_level : Str -> Bool
        \\    is_level = |text| text == "${helper}" or { ..defaults }.level
        \\}
        \\
        \\expect Module.is_level("level")
        \\
        \\helper : Str
        \\helper = "level"
        \\
        \\defaults : { level : Str }
        \\defaults = { level: "level" }
    , .{ .rule = .tests_last, .lines = &.{ 9, 12 } });
    try expectProblems(
        \\Module :: [].{
        \\    ## Says so.
        \\    is_level : Str -> Bool
        \\    is_level = |text| (text |> Str.trim()) == level
        \\}
        \\
        \\expect Module.is_level("level")
        \\
        \\level : Str
        \\level = "level"
    , .{ .rule = .tests_last, .lines = &.{9} });
}

test "a function with an effect comes before the tests too" {
    try expectProblems(
        \\main! = |_| {
        \\    log!("text")
        \\}
        \\
        \\expect is_level("level")
        \\
        \\log! : Str => {}
        \\log! = |_| {}
    , .{ .rule = .tests_last, .lines = &.{7} });
}

test "a definition comes after what uses it" {
    try expectProblems(
        \\Level :: [].{
        \\    ## The caller first.
        \\    last_of : List(Str) -> U64
        \\    last_of = |lines| lines.map(Level.level_in).max() ?? lowest
        \\
        \\    ## Read by the one above.
        \\    level_in : Str -> U64
        \\    level_in = |line| match line {
        \\        "level ${digits}" => parsed(digits)
        \\        _ => other.twice(line)
        \\    }
        \\
        \\    ## Not the one above, but a method of something else.
        \\    twice : Str -> U64
        \\    twice = |line| 2 * line.level_in()
        \\}
        \\
        \\parsed : Str -> U64
        \\parsed = |digits| if (digits == "") lowest else again(digits)
        \\
        \\## These two use each other.
        \\again : Str -> U64
        \\again = |digits| parsed(digits.drop_first(1)) + Level.last_of([])
        \\
        \\lowest : U64
        \\lowest = 1
        \\
        \\own_name : Str -> U64
        \\own_name = |lowest| lowest
        \\
        \\## Only tests use this, so it's below what it uses.
        \\read : Str -> U64
        \\read = |digits| parsed(digits) + extra
        \\
        \\extra : U64
        \\extra = 0
        \\
        \\expect read("8") == 8
        \\
        \\read_twice : Str -> U64
        \\read_twice = |digits| 2 * read(digits)
        \\
        \\expect read_twice("8") == 16
    , .{ .rule = .callers_first, .lines = &.{}, .module_name = "Level" });
    try expectProblems(
        \\Level :: [].{
        \\    ## Above the one that uses it.
        \\    level_in : Str -> U64
        \\    level_in = |line| line.len()
        \\
        \\    ## Uses it by its full name.
        \\    last_of! : List(Str) => U64
        \\    last_of! = |lines| lines.map(Level.level_in).max() ?? second!()
        \\}
        \\
        \\lowest : U64
        \\lowest = 1
        \\
        \\first! : () => U64
        \\first! = || lowest
        \\
        \\second! : () => U64
        \\second! = || first!() + lowest
        \\
        \\extra : U64
        \\extra = 0
        \\
        \\read : Str -> U64
        \\read = |digits| digits.len() + extra
        \\
        \\expect read("8") == 1
    , .{ .rule = .callers_first, .lines = &.{ 3, 11, 14, 20 }, .module_name = "Level" });
}

test "a comment has a blank line above it, unless it starts a block" {
    try expectProblems(
        \\# The first line.
        \\Module :: [].{
        \\    # The block's first line.
        \\    ## Says so.
        \\    is_level : Str -> Bool
        \\    is_level = |text|
        \\        # The body's first line.
        \\        text == "level"
        \\}
        \\
        \\# After a blank line,
        \\# and the next line of it.
        \\expect Module.is_level("level")
    , .{ .rule = .comment_spacing, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    is_level = |text|
        \\        text == "level"
        \\    # Right under the code.
        \\}
        \\expect Module.is_level("level")
        \\## Right under a test.
        \\helper = 8
    , .{ .rule = .comment_spacing, .lines = &.{ 4, 7 } });
}

test "a comment ends with a full stop" {
    try expectProblems(
        \\# A first line,
        \\# and a last one.
        \\## A doc comment, such as "You have 2 to sell."
        \\helper = 8   # Not a line of its own
    , .{ .rule = .comment_ending, .lines = &.{} });
    try expectProblems(
        \\# A first line
        \\
        \\## A doc comment, then a list:
        \\## - which ends without one
    , .{ .rule = .comment_ending, .lines = &.{ 1, 4 } });
}

test "no name is one letter" {
    try expectProblems(
        \\total = stashes.map(|stash| stash.gold).sum()
        \\text = "a ${name} x ${"y"} b"   # z
        \\digit = 'a' + 0x1f + 1e3
        \\\\ a
    , .{ .rule = .one_letter_name, .lines = &.{} });
    try expectProblems(
        \\total = stashes.map(|s| s.gold).sum()
        \\text = "${x}"
        \\first : List(a) -> a
        \\$i = 0
    , .{ .rule = .one_letter_name, .lines = &.{ 1, 1, 2, 3, 3, 4 } });
}
