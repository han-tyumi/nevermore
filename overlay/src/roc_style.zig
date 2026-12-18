//! Checks the Roc files for what STYLE.md asks and `roc fmt`, `roc check` and preen don't hold, and
//! prints `file:line: what's wrong` for each problem. It reads lines, not Roc: the formatter puts
//! one definition on a line, with a tab for each level of depth.
//!
//! `zig build style -- <folder or file>...` checks the `.roc` files in each folder.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Rule = enum { argument_count, callers_first, comment_ending, one_letter_name };

pub const Problem = struct { line_number: usize, rule: Rule, message: []const u8 };

pub const CheckOptions = struct {
    /// The file's name without `.roc`, which is the name of the module's type.
    module_name: []const u8,
};

/// How many strings' `${…}` a name in a line of code can be inside at once.
const deepest_nesting = 16;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    var paths: std.ArrayList([]const u8) = .empty;
    for ((try init.minimal.args.toSlice(arena))[1..]) |argument| {
        if (std.mem.endsWith(u8, argument, ".roc")) {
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
    try checker.checkArguments(checker.lines, 0);
    try checker.checkOrder();
    try checker.checkComments();
    try checker.checkNames();
    std.mem.sort(Problem, checker.problems.items, {}, isEarlier);
    return checker.problems.items;
}

const Line = struct {
    number: usize,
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

    /// A function takes at most two arguments before its options record. preen counts them too, but
    /// leaves out a last one whose type has a name that could stand for that record.
    fn checkArguments(checker: *Checker, lines: []const Line, depth: usize) !void {
        var statements: Statements = .{ .lines = lines, .depth = depth };
        while (statements.next()) |index| {
            const definition = Definition.of(lines[index].body) orelse continue;
            if (blockOf(lines, index)) |members| try checker.checkArguments(members, depth + 1);
            if (definition.kind != .annotation or std.ascii.isUpper(definition.name[0])) continue;
            const annotation = try statementText(checker.allocator, lines[index..]);
            const arguments = Arguments.of(annotation[definition.name.len + " :".len ..]) orelse
                continue;
            if (arguments.count != 3 or !checker.couldBeRecord(arguments.last)) continue;
            try checker.report(.{
                .line_number = lines[index].number,
                .rule = .argument_count,
                .message = try checker.allocator.print(
                    "`{s}` takes 3 arguments, and `{s}` isn't an options record written out",
                    .{ definition.name, arguments.last },
                ),
            });
        }
    }

    /// Whether a type comes from inside another module, or is an alias here of a record or of
    /// another name.
    fn couldBeRecord(checker: *Checker, type_text: []const u8) bool {
        if (!std.ascii.isUpper(type_text[0])) return false;
        const name = type_text[0 .. std.mem.findScalar(u8, type_text, '(') orelse type_text.len];
        if (std.mem.findScalar(u8, name, '.') != null) return true;
        for (checker.lines) |line| {
            if (line.kind != .code) continue;
            const alias = Definition.of(line.body) orelse continue;
            if (alias.kind != .annotation or !std.mem.eql(u8, alias.name, name)) continue;
            return alias.type_text.len == 0 or alias.type_text[0] == '{' or
                std.ascii.isUpper(alias.type_text[0]);
        }
        return false;
    }

    /// A definition comes after what uses it, at the top and in a block.
    fn checkOrder(checker: *Checker) !void {
        const units = try checker.unitsOf(checker.lines, 0);
        try checker.checkCallersFirst(units);
        for (units) |unit| try checker.checkCallersFirst(unit.members);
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

    /// A comment ends with a full stop. preen's rule isn't turned on, as it also takes a `?`, a `:`
    /// or what could be code for an end.
    fn checkComments(checker: *Checker) !void {
        for (checker.lines, 0..) |line, index| {
            if (line.kind != .comment and line.kind != .doc_comment) continue;
            const is_last_line = index + 1 == checker.lines.len;
            if (!is_last_line and checker.lines[index + 1].kind == line.kind) continue;
            const words = std.mem.trim(u8, std.mem.trimStart(u8, line.body, "#"), " ");
            if (std.mem.endsWith(u8, std.mem.trimEnd(u8, words, "\")`"), ".")) continue;
            try checker.report(.{
                .line_number = line.number,
                .rule = .comment_ending,
                .message = "a comment ends with a full stop",
            });
        }
    }

    /// No field or tag has a one-letter name. preen finds every other name, where it's bound.
    fn checkNames(checker: *Checker) !void {
        for (checker.lines) |line| {
            if (line.kind != .code or std.mem.startsWith(u8, line.body, "import ")) continue;
            const is_field = std.mem.endsWith(u8, line.body, ",");
            const is_definition = !is_field and Definition.of(line.body) != null;
            var names: Names = .{ .code = line.body };
            while (names.next()) |name| {
                const letters = std.mem.trim(u8, name.text, "$!");
                if (letters.len != 1 or !std.ascii.isAlphabetic(letters[0])) continue;
                if (is_definition and name.start == 0) continue;
                const is_tag = std.ascii.isUpper(letters[0]);
                if (!is_tag and isUse(.{ .code = line.body, .name = name })) continue;
                try checker.report(.{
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

/// The start of a definition: `name : Type`, `name = value`, or `Name :: Type` or `Name := Type`.
const Definition = struct {
    name: []const u8,
    kind: Kind,

    /// What comes after the `:`, `::` or `:=` on the line.
    type_text: []const u8,

    const Kind = enum { annotation, value, nominal };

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
            .{ " ::", .nominal },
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
};

/// What a function's annotation says it takes.
const Arguments = struct {
    count: usize,

    /// The last one's type.
    last: []const u8,

    /// What a type takes, if it's a function's.
    fn of(type_text: []const u8) ?Arguments {
        var depth: usize = 0;
        var count: usize = 1;
        var last_start: usize = 0;
        for (type_text, 0..) |character, index| {
            switch (character) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -|= 1,
                ',' => if (depth == 0) {
                    count += 1;
                    last_start = index + 1;
                },
                '>' => if (depth == 0) {
                    const last = type_text[last_start .. index - 1];
                    return .{ .count = count, .last = std.mem.trim(u8, last, " ") };
                },
                else => {},
            }
        }
        return null;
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

/// The code lines of the statement some lines start with, joined by spaces.
fn statementText(allocator: Allocator, lines: []const Line) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    for (lines[0..statementEnd(lines, 0)]) |line| {
        if (line.kind != .code) continue;
        if (text.items.len > 0) try text.append(allocator, ' ');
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

fn isNameCharacter(character: u8) bool {
    return std.ascii.isAlphanumeric(character) or character == '_';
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

test "a third argument is options only when its record is written out" {
    try expectProblems(
        \\import Kind
        \\
        \\Shape : { level : U64 }
        \\
        \\Choice : [Left, Right]
        \\
        \\decide : Item, Profile, { worn : List(Item), level : U64 } -> Verdict
        \\
        \\two : Item, (Item, Item, Kind.Class -> Bool) -> Verdict
        \\
        \\# preen counts these.
        \\number : Item, Profile, U64 -> Verdict
        \\
        \\tag : Item, Profile, Choice -> Verdict
        \\
        \\four : Item, Profile, U64, Shape -> Verdict
    , .{ .rule = .argument_count, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    ## From inside another module.
        \\    is_worn : Item, Profile, Kind.Class -> Bool
        \\}
        \\
        \\Shape : {
        \\    level : U64,
        \\}
        \\
        \\Sized(item) : { level : item }
        \\
        \\draw! :
        \\    Item,
        \\    Profile,
        \\    Shape
        \\        => {}
        \\
        \\size : Item, Profile, Sized(U64) -> U64
    , .{ .rule = .argument_count, .lines = &.{ 3, 12, 18 } });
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
        \\
        \\# Is it a question?
        \\
        \\# for each item
    , .{ .rule = .comment_ending, .lines = &.{ 1, 4, 6, 8 } });
}

test "no field or tag is one letter" {
    try expectProblems(
        \\total = stashes.map(|stash| stash.gold).sum()
        \\text = "a ${name} x ${"y"} b"   # z
        \\digit = 'a' + 0x1f + 1e3
        \\
        \\# preen finds these where they're bound.
        \\count = |x| x + 1
        \\y : U64
        \\T : U64
        \\import Item as I
    , .{ .rule = .one_letter_name, .lines = &.{} });
    try expectProblems(
        \\Point : { x : U64 }
        \\
        \\Size : {
        \\    y : U64,
        \\}
        \\
        \\Side : [A, Left]
        \\
        \\left = point.x
    , .{ .rule = .one_letter_name, .lines = &.{ 1, 4, 7, 9 } });
}
