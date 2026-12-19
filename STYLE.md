# Writing Roc and Zig here

How the code in this repository is written, so that it reads the way each language's own authors
write it. Each rule gives what to write, what not to, and where the rule comes from. Rules marked
**Checked** are held by `mise run check`. The rest are for writing and review. Code that doesn't
meet a rule yet is no reason to copy it.

## Sources

A rule follows what the language's own documents recommend, for the versions `mise.toml` pins.
Where they don't, it follows what most of the language's authors' code does. Only where both are
silent or split is a rule the owner's choice, marked **Ours** with the reason.

- **Roc 0.1.0.** Paths are in the compiler's source, `mise where roc-source`, which is
  [roc-lang/roc at 0.1.0](https://github.com/roc-lang/roc/tree/0.1.0). `langref` is `docs/langref/`,
  and `Builtin` is `src/build/roc/Builtin.roc`, the standard library in Roc. Roc changed a lot
  before 0.1.0, so older examples and guides are often wrong.
- **Zig 0.17.1.** `langref` is `doc/langref.html` in `mise where zig`, which is
  [the language reference](https://ziglang.org/documentation/0.17.1/). Its Style Guide section is
  the one the Zig project points to. `std` is `lib/std/`, also
  [online](https://codeberg.org/ziglang/zig/src/tag/0.17.1/lib/std).

## Both languages

### Names explain the code

Name a value for what it is, so it needs no comment. No one-letter names, not even for an index or
a lambda's argument. A `Bool`, or a function that gives one, reads as a statement that's true or
false.

```roc
total_gold = stashes.map(|stash| stash.gold).sum()   # This
total = stashes.map(|s| s.gold).sum()   # Not this

is_ring = |slot| …   # This, for a Bool
ring = |slot| …   # Not this
```

Source: langref `naming.md` › Type Variables, and Bools as `Builtin` and `std` name them. No
one-letter names at all is **Ours**, to keep the rule simple.
**Checked** in Roc for one-letter names.

### Two arguments, then an options record

A function takes at most two arguments, then a record of options, last, so that three or more
values are each named where the function is called.

In Roc, a last argument is options when its type is a closed record or an alias of one. Anything
else counts as an argument, and a record with `..` is always a value.

In Zig, a struct that isn't options, such as a `Point`, counts as an argument. The value a method is
called on, an `Allocator` and an `Io` come first and aren't counted: the call already says what they
are.

```roc
decide = |item, { profile, worn, level }|   # This
decide = |item, profile, worn, level|   # Not this
```

```zig
files.read(allocator, io, path)   // This: one counted argument
picture.rowOf(row, left, right)   // Not this: three counted
picture.rowOf(row, .{ .left = left, .right = right })   // This
```

Source: options last as `Builtin` and `std` take them, and an `Allocator` and `Io` first as `std`
takes them. The limit is **Ours**, after Deno's style guide.
**Checked** in Roc for how many arguments come before the record, and that no closed record comes
before the last argument, in each annotation. A last argument whose type is from a package or the
platform is let through, as it could be options.

### Comments say what the code can't

A comment explains why, or what the names can't say, about the code as it is now. It never tells
the history of the code or names a process. It starts with a capital and ends with a full stop, or
with `?`, `!`, `:` or `…`. Code in a comment and a `###` header need no end. A blank line goes above
it, unless it's the first line of a block.

```roc
# Chat lines have the same words after a player's name, so the header has to be the log's own.
```

Not `# Was 0.17 apart before, which was too close.`

Source: Zig's langref › Style Guide › Doc Comment Guidance, and Roc's
`docs/langref-style-guide.md` › Be Definitive. How it ends is **Ours**.
**Checked** in Roc for the blank line and the end, on a comment with a line of its own.

### Lines of at most 100 characters

A tab counts as four. Neither formatter wraps a long line, but both keep the breaks you write: break
a call after `(` and end its last argument with a comma.

```zig
const font = win32.CreateFontW(
    height,
    0,
    ...
);
```

Text with line breaks, such as an item's copied text or JSON, is a multiline string, each line
starting with `\\`. A long line of text is cut between sentences, with `.concat(…)` on the next line
and the space at the start of the piece after the cut. `roc fmt` lays out a platform's or an app's
header by itself, so its lines can be longer.

Source: Zig's langref › Style Guide › Whitespace. The same limit in Roc is **Ours**: `Builtin`
keeps to none. **Checked** in Roc.

### A file reads from the top down

A Roc file is its `##` doc comment, its imports, the module's type with what other modules use in
its block, then the helpers and constants only it uses, then its tests. A Zig file is its `//!` doc
comment, its imports, its fields, its other declarations, then its tests. A function comes before
the functions it calls, and one that several call comes after the last of them. Naming a function,
as for a thread or a callback Windows calls, counts as calling it.

In Roc, a module's block starts with what the module is for. What a definition uses follows it, in
the order it uses them, each with its own helpers and constants. A type comes right above the first
definition that names it. What only tests use goes above the first test that needs it, in the same
order.

In Zig, a type, constant or variable comes before the functions that use it, and a test's helpers
stay with the tests.

```roc
Level :: [].{
	last_of = |lines, character| … Level.level_up_in(line) …   # This: the caller first
	level_up_in = |line| …
}

is_digits = |text| …   # No other module uses it, so it's after the block.

expect Level.level_up_in(line) == Ok(…)
```

Not a helper above the function that calls it, and not a definition in the block that no other
module uses.

Source: langref `modules.md` › Hiding implementation details, and fields and tests as `std` orders
them. Callers first is **Ours**: the authors' code goes both ways, and it's the order the type and
its helpers already have.
**Checked** in Roc for tests last, and for callers first apart from where a type goes. Neither counts
a method called on a value as a use, as nothing says which type it's from.

### Imports in groups

Imports come first, in groups with a blank line between: the standard library or the platform,
other packages, then this project's files. Each group is sorted by what it imports, as
`ziglint --fix` sorts Zig's.

```zig
const std = @import("std");
const Allocator = std.mem.Allocator;

const win32 = @import("win32").everything;

const files = @import("files.zig");
const keys = @import("keys_windows.zig");
```

In Roc, the platform's `import pf.Overlay` is the first group.

Source: `std` first, as `std` writes it. The rest is **Ours**, as ziglint's Z039 has it.
**Checked** in Roc.

### Named numbers and text

A number or text whose meaning isn't plain where it's used is a named constant. Use zigwin32's
names for Win32's constants and flags, and an `extern struct` with named fields for a file header.

```zig
if (shown_for < longest_tap_milliseconds) hideAfter(…)   // This
if (shown_for < 311) hideAfter(…)   // Not this

win32.TIMER_ALL_ACCESS   // This
0x1F0003   // Not this
```

Source: zigwin32, and `std`'s `writeStruct`. **Ours** in Roc, where a top-level constant costs
nothing (langref `naming.md` › Constants).

## Roc

[preen](https://github.com/han-tyumi/preen) runs in `mise run check` with every rule it has, which
`check:preen` turns on in `mise.toml`. `preen explain import-order` says what a rule wants.
`overlay/src/roc_style.zig` holds what preen leaves out of them:

- a third argument whose type is an alias of something other than a record, or is named after the
  module it's in, as `Item.Rarity` is in `Item`
- a comment without an end that preen reads as code, as it does `# Note: unused`, or that has an
  empty last line
- a field or tag of one letter in a value or a pattern

### Formatted, and no warnings

Run `mise run format`. `roc check` fails on any warning, including an unused name, a shadowed name,
or a `var` without `$`.

Source: langref `naming.md`. **Checked**.

### Names follow the language

`snake_case` for values and functions, `PascalCase` for types and tags, `!` at the end of an effect,
`$` at the start of a `var`, and `_` at the start only of what isn't used.

```roc
read_log! = |path| …   # This
readLog = |path| …   # Not this
```

Source: langref `naming.md` › Rules.

### Call a method on its value

A function that belongs to the type of its first argument is called on that value, for the
project's own types as for builtins. Only a function whose first argument is some other type is
called by its module's name.

```roc
item.has_room()   # This
Item.has_room(item)   # Not this

items.len()   # This
List.len(items)   # Not this

Verdict.decide(item, profile)   # This: `decide` belongs to Verdict, and `item` is an Item
```

Source: langref `static-dispatch.md` › Calling Methods allows both. Its examples and `Builtin`'s
doc comments mostly call on the value, and `Builtin`'s own code mostly doesn't. One form is
**Ours**, as one reads more easily than a mix.
**Checked** for the number types, `Str` and `List`.

### A module of functions is `Name :: [].{`

A module that only holds functions is a void module: opaque, with `[]` behind it, so it has no
values. A platform's hosted module keeps `:=`, as the langref writes it.

```roc
Gear :: [].{   # This
Gear := [].{   # Not this
```

Source: langref `modules.md` › "Void" modules.
**Checked**.

### Pass an error on with `?`

`?` returns the error to the caller. To say which input was wrong, give it a handler after a space.

```roc
level = U64.from_str(text) ? |_| NotLevelUp   # This
level = U64.from_str(text).map_err(|_| NotLevelUp)?   # Not this
```

Source: langref `operators.md` › `?` with a Handler.
**Checked** for any `.map_err(…)?` with a lambda or a function's name in it.

### A default with `??`

`??` gives the `Ok` value or the default, and only works out the default on `Err`. `ok_or` always
works it out. Both hide that an error happened, so use `?` or `match` where the error matters.
Mind the precedence: write `(count ?? 0) + 1`.

```roc
first = items.first() ?? 0   # This
first = items.first().ok_or(0)   # Not this
```

Source: langref `operators.md` › `??`, and `Builtin`'s doc comment on `ok_or`, which says to use
it sparingly. `??` over `ok_or` is **Ours**.
**Checked** for any `.ok_or(`.

### Something missing is a `Try` or a tag

When there may be no value, say so in the type. A `""`, a `0` or a made-up number that means
"none" is checked by no one.

```roc
granted_skill : Try(Str, [NoSkill])   # This
granted_skill : Str   # Not this, with "" for none
```

Source: langref `errors.md` › `Try`.

### A closed set is a tag union, matched in full

Gear slots, rarities and other fixed sets are tags, not strings, so a typo doesn't compile. A
`match` on them names every tag. `_ =>` would give a new tag a quiet default.

```roc
Slot : [Helmet, Gloves, LeftRing, RightRing]

is_ring = |slot|
	match slot {
		LeftRing | RightRing => True
		Helmet | Gloves => False
	}
```

Not `slot == "left ring"`, and not `_ => False`.

Source: langref `tag-unions.md`, and `pattern-matching.md` › Exhaustiveness.

### Take text apart with string patterns

A string pattern with captures says what the text looks like. A capture stops at the first match of
the text after it.

```roc
match message {
	"${name} (${_}) is now level ${level}" => …
	_ => Err(NotLevelUp)
}
```

Not `message.split_first(" (")?` followed by `.after.split_first(" is now level ")?`.

Source: langref `pattern-matching.md` › String Patterns with Captures.

### Use the builtin that already does it

```roc
lines.keep_oks(Item.parse)   # Not lines.map(Item.parse).keep_oks(|parsed| parsed)
groups.join()   # Not groups.join_map(|group| group)
levels.max() ?? 0   # Not levels.fold(0, U64.max)
items.find_last(is_ring)   # Not items.keep_if(is_ring).last()
items.sort_by_reversed(score)   # Not items.sort_by(|item| 20 - score(item))
```

Source: `Builtin`.
**Checked** for each of these, and for `keep_errs` and `first` in the same places.

### No arguments is `||` and `()`

```roc
new : () -> Counter   # This
new = || { value: 0 }

new : {} -> Counter   # Not this
new = |{}| { value: 0 }
```

`{} -> T` stays for an argument that the function passes on instead of calling, and for a method
that a `where` asks for.

Source: langref `static-dispatch.md` › Methods.
**Checked**, apart from a `|{}|` that's given to another function, which can have to take one.

### `!` without parentheses

`!` applies to the whole call or method chain after it. Parentheses are only for an expression with
an operator in it.

```roc
!items.is_empty()   # This
!(items.is_empty())   # Not this
!(level > 0 and is_known)   # These are needed
```

Source: langref `operators.md` › Precedence, as `Builtin` writes it.
**Checked** for a name, a field, a call or a method chain.

### A short `if` on one line, a longer one in blocks

`if (…) … else …` is for an `if` that fits in its line. Otherwise give each branch a block.

```roc
noun = if (count == 1) "item" else "items"
```

Source: langref `if-else.md` allows both. **Ours**, to keep lines short.

### Annotate what a module exposes, and document it

Every top-level definition has a type annotation. One the module exposes also has a `##` doc
comment, in Markdown, directly above the annotation. Name other definitions in brackets, like
`[Item.parse]`, so `roc docs` links them. A shape used in more than one place gets one alias.

```roc
## Who reached which level in a log line, when it's the game saying so.
level_up_in : Str -> Try({ name : Str, level : U64 }, [NotLevelUp])
```

`##` above anything else, such as a record field, is an ordinary comment, and `roc docs` doesn't
show it.

A method the language calls itself, such as `is_eq` or `parser_for`, needs no `##`: the langref
says what it does. Nor does a hosted module's function, as the platform doesn't expose that module.

Source: langref `comments-and-docs.md` › Doc Comments, `types.md` › Type Annotations, and
`static-dispatch.md` › Well-Known Methods.
**Checked** for an annotation on each definition at the top or in a type's block, and a `##` above
each member of the module's type.

### `crash` only for the impossible

What can go wrong when the program works is a `Try`. `crash` is for a bug, or for a test fixture
that can't be read.

Source: langref `errors.md` › When to Crash.

### Tests sit beside the code and fail loudly

A module's tests are top-level `expect`s at its end, with what only they use. Use `?` inside an
`expect`, which fails it on an `Err`. One check per `expect`, because a failure shows only the
whole expression. Put what several modules' tests share in `Fixture`.

```roc
expect {
	item = Item.parse(copied)?
	item.level == 8
}
```

Not `[copied].keep_oks(Item.parse).all(|item| item.level == 8)`, which passes when the parse fails,
and not `a == 1 and b == 2` in one `expect`.

Source: langref `statements.md` › Top-level `expect`. At the end, and `Fixture`, are **Ours**: the
code reads without the tests.
**Checked** for what the module exposes and what that uses, which go above the first `expect`, and for
what only the tests use, which goes below the code.

## Zig

[ziglint](https://github.com/baskingspot/ziglint) runs in `mise run check` with the rules
`overlay/.ziglint.zon` turns on: the ones below, and its other defaults, which the code meets.
`ziglint --explain Z013` says what a rule wants.

### Formatted, and laid out as `zig fmt` does

Run `mise run format`. A trailing comma makes `zig fmt` put each item on its own line, which is how
to break a long call or a list longer than two.

Source: langref › Style Guide › Whitespace. **Checked** by `zig fmt --check --ast-check`.

### Names follow the language

`camelCase` for functions, `TitleCase` for types and for functions that return a type, `snake_case`
for everything else, including a file with no top-level fields. Acronyms are words: `XmlParser`.
Names from Win32 stay as Win32 spells them, like `HRESULT`. An error set's name ends in `Error`.

```zig
fn readShades(picture: Picture) []Line   // This
fn read_shades(picture: Picture) []Line   // Not this
```

Source: langref › Style Guide › Names, and error sets as `std` names them. **Checked** by ziglint,
apart from error sets.

### No redundant names, no underscore prefixes

Leave out words that fit every type, like `Data`, `Manager`, `State` or `utils`, and the name of
the namespace a declaration is already in. Don't start a name with `_` to mean private.

```zig
programs.folder   // This
programs.programFolder   // Not this
```

Source: langref › Style Guide › Avoid Redundancy in Names, and Refrain from Underscore Prefixes.
**Checked** by ziglint, apart from namespaces.

### Handle errors where they can be told apart

Pass errors on with `try`. To handle some, `switch` on them, so a name that isn't in the error set
fails to compile. Free partial work with `errdefer`. A `catch {}` that drops an error needs a reason
in a comment.

```zig
const file = dir.openFile(io, path, .{}) catch |err| switch (err) {   // This
    error.FileNotFound => return null,
    else => |other| return other,
};

if (err == error.FileNotFound) return null;   // Not this
```

Source: langref › `errdefer`, `catch`, `switch`.

### `orelse` where null can happen

`.?` says null is a bug. Where a call can return null, handle it with `orelse` or `if (value)
|unwrapped|`.

```zig
const memory = bits orelse return error.NoBitmap;   // This
const memory = bits.?;   // Not this
```

Source: langref › Optionals, `orelse`.

### Convert without a cast where nothing is lost

When every value fits the new type, let it coerce, or use `@as`. `@intCast` is for a value that
might not fit, and checks that it does.

```zig
const total: u64 = count;   // This, for a u32 count
const total: u64 = @intCast(count);   // Not this
```

Source: langref › `@as`: "the preferred way to convert between types, whenever possible".

### Use the standard library as it is now

A `std` declaration marked "Deprecated" in its doc comment will go. Use what the comment names
instead.

```zig
std.mem.findScalar(u8, text, ':')   // This
std.mem.indexOfScalar(u8, text, ':')   // Not this
```

Source: the doc comments in `std`.

### Allocators and `Io` are passed in

A function that allocates takes an `Allocator`, and one that does I/O takes an `Io`. Start lists
with `.empty`. Tests use `std.testing.allocator`, which fails a test that leaks.

Source: langref › Choosing an Allocator, and `std` `array_list.zig`.

### One test root that reaches every file

The test step builds one root whose `test` block references every file, so a new file's tests run
once and none are missed. A test leaves global state as it found it.

```zig
test {
    std.testing.refAllDecls(@This());
}
```

Source: as `std.zig` does it.

### Doc comments

`///` documents a declaration and `//!` a file. Leave out what the name already says. Write
"assume" for what isn't checked, and "assert" for what is.

Source: langref › Doc Comments, and Style Guide › Doc Comment Guidance.
