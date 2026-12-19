//! Checks the Roc files for what STYLE.md asks and preen leaves out, and prints
//! `file:line: what's wrong` for each problem. It reads lines, not Roc: the formatter puts one
//! definition on a line, with a tab for each level of depth.
//!
//! `zig build style -- <folder>...` checks the `.roc` files in each folder.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Rule = enum { argument_count, comment_ending, one_letter_name };

pub const Problem = struct { line_number: usize, rule: Rule, message: []const u8 };

/// How many strings' `${…}` a name in a line of code can be inside at once.
const deepest_nesting = 16;

/// How many aliases of aliases a type's name is followed through.
const most_aliases = 16;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    var problem_count: usize = 0;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buffer);
    const output = &stdout.interface;
    for ((try init.minimal.args.toSlice(arena))[1..]) |path| {
        var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
        defer folder.close(io);
        var modules: std.ArrayList(Module) = .empty;
        var entries = folder.iterate();
        while (try entries.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".roc")) continue;
            const source = try folder.readFileAlloc(io, entry.name, arena, .unlimited);
            const name = entry.name[0 .. entry.name.len - ".roc".len];
            try modules.append(arena, try .of(arena, .{ .name = name, .source = source }));
        }
        std.mem.sort(Module, modules.items, {}, Module.isBefore);
        for (modules.items) |module| {
            for (try check(arena, module, modules.items)) |problem| {
                try output.print(
                    "{s}/{s}.roc:{d}: {s}\n",
                    .{ path, module.name, problem.line_number, problem.message },
                );
                problem_count += 1;
            }
        }
    }
    try output.flush();
    if (problem_count > 0) std.process.exit(1);
}

/// Every problem in a module, for every rule, in the order of its lines. A type can come from any
/// module in its folder.
pub fn check(allocator: Allocator, module: Module, folder: []const Module) ![]Problem {
    var checker: Checker = .{ .allocator = allocator, .module = module, .folder = folder };
    try checker.checkArguments(module.lines, 0);
    try checker.checkComments();
    try checker.checkNames();
    std.mem.sort(Problem, checker.problems.items, {}, isEarlier);
    return checker.problems.items;
}

/// One Roc file.
pub const Module = struct {
    name: []const u8,
    lines: []const Line,

    fn of(allocator: Allocator, file: struct { name: []const u8, source: []const u8 }) !Module {
        return .{
            .name = try allocator.dupe(u8, file.name),
            .lines = try linesOf(allocator, file.source),
        };
    }

    fn isBefore(_: void, module: Module, other: Module) bool {
        return std.mem.lessThan(u8, module.name, other.name);
    }
};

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
    module: Module,
    folder: []const Module,
    problems: std.ArrayList(Problem) = .empty,

    /// A function takes at most two arguments before its options record. preen counts them too, but
    /// leaves out a last one whose type it doesn't follow to a record or to something else.
    fn checkArguments(checker: *Checker, lines: []const Line, depth: usize) !void {
        var statements: Statements = .{ .lines = lines, .depth = depth };
        while (statements.next()) |index| {
            const definition = Definition.of(lines[index].body) orelse continue;
            if (blockOf(lines, index)) |members| try checker.checkArguments(members, depth + 1);
            if (definition.kind != .annotation or std.ascii.isUpper(definition.name[0])) continue;
            const annotation = try statementText(checker.allocator, lines[index..]);
            const arguments = Arguments.of(annotation[definition.name.len + " :".len ..]) orelse
                continue;
            if (arguments.count != 3 or !try checker.isLeftOut(arguments.last)) continue;
            try checker.report(.{
                .line_number = lines[index].number,
                .rule = .argument_count,
                .message = try checker.allocator.print(
                    "`{s}` takes 3 arguments, and `{s}` isn't a record of options",
                    .{ definition.name, arguments.last },
                ),
            });
        }
    }

    /// Whether a type isn't a record of options, where preen can't tell: it's named after its own
    /// module, as `Item.Kind` is in `Item`, or is an alias of another name. A type from outside the
    /// folder could be one.
    fn isLeftOut(checker: *Checker, argument: []const u8) !bool {
        var module = checker.module;
        var type_text = argument;
        var is_left_out = false;
        for (0..most_aliases) |_| {
            if (isClosedRecord(type_text)) return false;
            if (!startsUpper(type_text)) return is_left_out;
            var name = type_text[0 .. std.mem.findScalar(u8, type_text, '(') orelse type_text.len];
            if (std.mem.cutScalar(u8, name, '.')) |parts| {
                const owner, name = parts;
                if (std.mem.eql(u8, owner, module.name)) is_left_out = true;
                module = checker.moduleNamed(owner) orelse return false;
            }
            const alias = try checker.aliasNamed(name, module) orelse return is_left_out;
            if (startsUpper(alias)) is_left_out = true;
            type_text = alias;
        }
        return is_left_out;
    }

    fn moduleNamed(checker: *Checker, name: []const u8) ?Module {
        for (checker.folder) |module| {
            if (std.mem.eql(u8, module.name, name)) return module;
        }
        return null;
    }

    /// What a module's alias stands for, if the name is one's.
    fn aliasNamed(checker: *Checker, name: []const u8, module: Module) !?[]const u8 {
        for (module.lines, 0..) |line, index| {
            if (line.kind != .code) continue;
            const alias = Definition.of(line.body) orelse continue;
            if (alias.kind != .annotation or !std.mem.eql(u8, alias.name, name)) continue;
            const text = try statementText(checker.allocator, module.lines[index..]);
            return (Definition.of(text) orelse return null).type_text;
        }
        return null;
    }

    /// A comment ends with a full stop, or with what STYLE.md lets it end with instead. preen finds
    /// most that don't.
    fn checkComments(checker: *Checker) !void {
        const lines = checker.module.lines;
        for (lines, 0..) |line, index| {
            if (line.kind != .comment and line.kind != .doc_comment) continue;
            if (std.mem.startsWith(u8, line.body, "###")) continue;
            const is_last_line = index + 1 == lines.len;
            if (!is_last_line and lines[index + 1].kind == line.kind) continue;
            const marker: []const u8 = if (line.kind == .doc_comment) "##" else "#";
            const words = std.mem.trim(u8, line.body[marker.len..], " ");
            if (!isEndLeftOut(words)) continue;
            try checker.report(.{
                .line_number = line.number,
                .rule = .comment_ending,
                .message = "a comment ends with a full stop",
            });
        }
    }

    /// No field or tag has a one-letter name. preen finds it in a type, and this in a value or a
    /// pattern, as its type may not be written anywhere.
    fn checkNames(checker: *Checker) !void {
        var type_depth: ?usize = null;
        for (checker.module.lines) |line| {
            if (line.kind != .code) continue;
            if (type_depth) |depth| {
                if (line.depth < depth or startsStatement(line, depth)) type_depth = null;
            }
            if (Definition.of(line.body)) |definition| {
                if (type_depth == null and definition.kind != .value) type_depth = line.depth;
            }
            const is_in_type = type_depth != null;
            if (std.mem.endsWith(u8, line.body, ".{")) type_depth = null;
            const is_header = std.mem.startsWith(u8, line.body, "import ") or
                std.mem.startsWith(u8, line.body, "app ");
            if (is_in_type or is_header) continue;
            var names: Names = .{ .code = line.body };
            while (names.next()) |name| {
                const letters = std.mem.trim(u8, name.text, "$!");
                if (letters.len != 1 or !isFieldOrTag(.{ .code = line.body, .name = name })) {
                    continue;
                }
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
        const depth = lines[statement].depth;
        if (line.kind == .code and line.depth < depth) return index;
        if (startsStatement(line, depth)) return index;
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
                    return .{ .text = code[start..names.index], .start = start };
                },
            }
        }
        return null;
    }
};

const Name = struct { text: []const u8, start: usize };

/// Whether a name in a value or a pattern is a field's, as in `item.level` or `{ level: 8 }`, or a
/// tag. A method or a module is bound somewhere, where preen finds it.
fn isFieldOrTag(found: struct { code: []const u8, name: Name }) bool {
    const before = found.code[0..found.name.start];
    const after = found.code[found.name.start + found.name.text.len ..];
    if (startsUpper(found.name.text)) return !std.mem.startsWith(u8, after, ".");
    const is_read = std.mem.endsWith(u8, before, ".") and !std.mem.endsWith(u8, before, "..");
    return (is_read and !std.mem.startsWith(u8, after, "(")) or std.mem.startsWith(u8, after, ":");
}

/// Whether a type is a record with no `..` of its own. One inside it can have that.
fn isClosedRecord(type_text: []const u8) bool {
    if (!std.mem.startsWith(u8, type_text, "{")) return false;
    const parts = std.mem.cutLast(u8, type_text, "..") orelse return true;
    return std.mem.countScalar(u8, parts[1], '}') > 1;
}

/// Whether preen takes the last line of a comment for one that ends, where STYLE.md doesn't: it's
/// empty, starts with another `#`, or reads as a type's annotation.
fn isEndLeftOut(words: []const u8) bool {
    if (words.len == 0) return true;
    const unwrapped = std.mem.trimEnd(u8, words, "\")`]*'");
    for ([_][]const u8{ ".", "?", "!", ":", "…" }) |end| {
        if (std.mem.endsWith(u8, unwrapped, end)) return false;
    }
    return words[0] == '#' or isLabelled(words);
}

/// Whether words start with a name and a colon, as in `Note: unused`. The formatter puts a space
/// before a type's colon.
fn isLabelled(words: []const u8) bool {
    const label = words[0 .. std.mem.findScalar(u8, words, ':') orelse return false];
    for (std.mem.trimEnd(u8, label, "!")) |character| {
        if (!isNameCharacter(character)) return false;
    }
    return label.len > 0 and !std.ascii.isDigit(label[0]);
}

fn startsUpper(text: []const u8) bool {
    return text.len > 0 and std.ascii.isUpper(text[0]);
}

fn isNameCharacter(character: u8) bool {
    return std.ascii.isAlphanumeric(character) or character == '_';
}

fn isEarlier(_: void, problem: Problem, other: Problem) bool {
    return problem.line_number < other.line_number;
}

const Expected = struct {
    rule: Rule,

    /// The lines, from 1, where the rule finds a problem.
    lines: []const usize,
};

/// Checks a module called `Module`, in a folder with `Other`. It's written with four spaces for a
/// tab, as Zig's strings can't hold a tab.
fn expectProblems(source: []const u8, expected: Expected) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var folder: [2]Module = undefined;
    const sources = [_][]const u8{ source, other_source };
    for (&folder, sources, [_][]const u8{ "Module", "Other" }) |*module, spaced, name| {
        const tabbed = try std.mem.replaceOwned(u8, allocator, spaced, "    ", "\t");
        module.* = try .of(allocator, .{ .name = name, .source = tabbed });
    }
    const problems = try check(allocator, folder[0], &folder);
    var found: std.ArrayList(usize) = .empty;
    for (problems) |problem| {
        if (problem.rule == expected.rule) try found.append(allocator, problem.line_number);
    }
    try std.testing.expectEqualSlices(usize, expected.lines, found.items);
}

const other_source =
    \\Other :: [].{
    \\    Class : [Left, Right]
    \\
    \\    Options : { level : U64 }
    \\
    \\    Known : Try(U64, [Unknown])
    \\
    \\    Same : Options
    \\}
;

test "a third argument is options when its type is a closed record's alias" {
    try expectProblems(
        \\Module :: [].{
        \\    Options : {
        \\        level : U64,
        \\        inner : { gold : U64, .. },
        \\    }
        \\
        \\    is_worn : Item, Profile, Options -> Bool
        \\
        \\    is_held : Item, Profile, Module.Options -> Bool
        \\}
        \\
        \\decide : Item, Profile, Other.Same -> Verdict
        \\
        \\two : Item, (Item, Item, Module.Side -> Bool) -> Verdict
        \\
        \\# These can be records, as far as anyone can tell from the folder.
        \\draw : Item, Profile, Overlay.Card -> Verdict
        \\
        \\# preen finds these.
        \\number : Item, Profile, U64 -> Verdict
        \\
        \\tag : Item, Profile, Other.Class -> Verdict
        \\
        \\four : Item, Profile, U64, Options -> Verdict
    , .{ .rule = .argument_count, .lines = &.{} });
}

test "a third argument isn't options when preen can't tell that its type isn't a record" {
    try expectProblems(
        \\Module :: [].{
        \\    Side : [Left, Right]
        \\
        \\    ## In its own module.
        \\    is_worn : Item, Profile, Module.Side -> Bool
        \\}
        \\
        \\Sides : List(Module.Side)
        \\
        \\Open(rest) : { level : U64, ..rest }
        \\
        \\AlsoOpen : Open({})
        \\
        \\draw! :
        \\    Item,
        \\    Profile,
        \\    Sides
        \\        => {}
        \\
        \\size : Item, Profile, AlsoOpen -> U64
        \\
        \\level : Item, Profile, Other.Known -> U64
    , .{ .rule = .argument_count, .lines = &.{ 5, 14, 20, 22 } });
}

test "a comment has an end" {
    try expectProblems(
        \\# A first line,
        \\# and a last one.
        \\## A doc comment, such as "You have 2 to sell."
        \\helper = 8   # Not a line of its own
        \\
        \\# Is it a question?
        \\
        \\# (It's one!)
        \\
        \\## A list:
        \\
        \\### A header
        \\
        \\# total : U64
        \\
        \\# total = 8
        \\
        \\# preen finds this one
    , .{ .rule = .comment_ending, .lines = &.{} });
    try expectProblems(
        \\# The sentence before this has no end
        \\#
        \\
        \\## The text is
        \\## # to # Damage
        \\
        \\# Note: unused
        \\
        \\# Note: unused while this is so
    , .{ .rule = .comment_ending, .lines = &.{ 2, 5, 7, 9 } });
}

test "no field or tag in a value is one letter" {
    try expectProblems(
        \\total = stashes.map(|stash| stash.gold).sum()
        \\text = "a ${name} x ${"y"} b"   # z
        \\digit = 'a' + 0x1f + 1e3
        \\
        \\# preen finds these, in a type or where they're bound.
        \\count = |x| x + I.level(x).y()
        \\y : U64
        \\T : { z : [A, Left] }
        \\Side : [
        \\    A,
        \\    Left,
        \\]
        \\import Item as I
    , .{ .rule = .one_letter_name, .lines = &.{} });
    try expectProblems(
        \\Module :: [].{
        \\    made = { x: 8, gold: 2 }
        \\
        \\    left = "${made.x}"
        \\
        \\    side : Side
        \\    side = [
        \\        A,
        \\        Left,
        \\    ]
        \\}
    , .{ .rule = .one_letter_name, .lines = &.{ 2, 4, 8 } });
}
