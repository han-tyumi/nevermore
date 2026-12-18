# Writing Roc and Zig here

How the code in this repository is written, so that it reads the way each language's own authors
write it. Each rule gives what to write, what not to, and where the rule comes from, so you can
check it. Rules marked **Checked** are held by `mise run check`. The rest are for writing and
review. Code that doesn't meet a rule yet is no reason to copy it.

## Sources

A rule follows what the language's own documents recommend, for the versions `mise.toml` pins.
Where they don't, it follows what most of the language's authors' code does. Only where both are
silent or split is a rule the owner's choice, marked **Ours** with the reason. A document that only
allows something, such as one-letter names, is no reason to drop a rule that makes code easier to
read. Counts of the authors' code are over `Builtin` and the compiler's other Roc programs, and over
`std`.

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
a lambda's argument. There are no exceptions: a build script's `*std.Build` is `builder`, and a
comptime type is named for what it holds.

```roc
total_gold = stashes.map(|stash| stash.gold).sum()   # This
total = stashes.map(|s| s.gold).sum()   # Not this
```

Source: Roc's langref `naming.md` › Type Variables: descriptive names "often make annotations
easier to read than single letters do". Most names in the authors' code are words: 85% of lambda
arguments in `Builtin` and 80% of parameters in `std`. Both languages allow one letter, so never
using one is **Ours**, with no exceptions so the rule stays simple, even though `std` mostly writes
`b: *std.Build` and `comptime T: type`.

### Two arguments, then an options record

A function takes at most two arguments, then a record of options, last. A record that isn't
options, such as a `Point`, counts as an argument.

```roc
decide = |item, { profile, worn, level }|   # This
decide = |item, profile, worn, level|   # Not this
```

Source: options last is how both standard libraries take them: `List.sublist(list, { start,
len })` and `Dec.round_to` in `Builtin`, and 200 of the 212 public functions in `std` that take
`options`. Neither language limits the count: 10% of `Builtin`'s functions and 23% of `std`'s
public ones take more than two. The limit is **Ours**, because a record names each value where the
function is called.

### Comments say what the code can't

A comment explains why, or what the names can't say, about the code as it is now. It never tells
the history of the code or names a process. It starts with a capital and ends with a full stop. A
blank line goes above it, unless it's the first line of a block.

```roc
# Chat lines have the same words after a player's name, so the header has to be the log's own.
```

Not `# Was 0.17 apart before, which was too close.`

Source: Zig's langref › Style Guide › Doc Comment Guidance: "Omit any information that is redundant
based on the name". Roc's guide to its own reference, `docs/langref-style-guide.md`: "Describe the
language as it is. Don't describe how it used to work." Most comments in both standard libraries
start with a capital (69% to 87%), and most line comments have a blank line or the start of a block
above them (about 72%). `roc fmt` takes out a blank line at the start of a block. A full stop on
each is **Ours**: `Builtin`'s comments and `std`'s doc comments mostly end with one (71% and 72%),
but `std`'s `//` comments mostly don't (38%).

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

Source: Zig's langref › Style Guide › Whitespace: "aim for 100", with four spaces to an indent.
Roc sets no limit, but 96% of `Builtin`'s lines of code fit in 100 with a tab as four, and the Roc
langref's examples indent by four spaces.

## Roc

### Formatted, and no warnings

Run `mise run format`. `roc check` fails on any warning, including an unused name, a shadowed name,
or a `var` without `$`.

Source: langref `naming.md` › Unused Names, Shadowing, `$` prefix. **Checked**.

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

Source: langref `static-dispatch.md` › Calling Methods, which allows both forms and says "the
builtin types work the same way". The authors' code is split: `Builtin` mostly calls by the module's
name, and the langref's examples mostly on the value. Using the method form for both is **Ours**:
the langref treats them alike, and one form reads more easily than a mix.

### A module of functions is `Name :: [].{`

A module that only holds functions is a void module: opaque, with `[]` behind it, so it has no
values. A platform's hosted module keeps `:=`, as the langref writes it.

```roc
Gear :: [].{   # This
Gear := [].{   # Not this
```

Source: langref `modules.md` › "Void" modules and Hosted type modules, and `records.md` › The Empty
Record: for "just a namespace", use `[]` and not `{}`. `Builtin` is `Builtin :: [].{`.

### Pass an error on with `?`

`?` returns the error to the caller. To say which input was wrong, give it a handler after a space.

```roc
level = U64.from_str(text) ? |_| NotLevelUp   # This
level = U64.from_str(text).map_err(|_| NotLevelUp)?   # Not this
```

Source: langref `errors.md` › Returning Errors Early, and `operators.md` › `?` with a Handler.

### A default with `??`

`??` gives the `Ok` value or the default, and only works out the default on `Err`. `ok_or` always
works it out, and hides that an error happened. Mind the precedence: write `(count ?? 0) + 1`.

```roc
first = items.first() ?? 0   # This
first = items.first().ok_or(0)   # Not this
```

Source: langref `operators.md` › `??`. `Builtin` line 5870, on `ok_or`: "This function should be
used sparingly, because it hides that an error happened".

### Something missing is a `Try` or a tag

When there may be no value, say so in the type. A `""`, a `0` or a made-up number that means
"none" is checked by no one.

```roc
granted_skill : Try(Str, [NoSkill])   # This
granted_skill : Str   # Not this, with "" for none
```

Source: langref `errors.md` › `Try`: "A function's type always tells you how it can fail".
`Builtin` returns a `Try` wherever a value can be missing, such as `List.first`.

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

Source: `Builtin` lines 5722 (`max`), 5500 (`find_last`), 4850 (`keep_oks`), 4215
(`sort_by_reversed`), 4019 (`join`), and 6038 (`on_err`), which tries something else after an error.

### No arguments is `||` and `()`

```roc
new : () -> Counter   # This
new = || { value: 0 }

new : {} -> Counter   # Not this
new = |{}| { value: 0 }
```

Source: langref `static-dispatch.md` › Methods, and `expressions.md` › Types of Expressions.

### `!` without parentheses

`!` applies to the whole call or method chain after it. Parentheses are only for an expression with
an operator in it.

```roc
!items.is_empty()   # This
!(items.is_empty())   # Not this
!(level > 0 and is_known)   # These are needed
```

Source: langref `operators.md` › Precedence. `Builtin` writes `!` without parentheses 253 times and
with them 3 times, each around an `and`. The compiler's tests write 142 without and 23 with.

### A short `if` on one line, a longer one in blocks

`if (…) … else …` is for an `if` that fits in its line. Otherwise give each branch a block.

```roc
noun = if (count == 1) "item" else "items"
```

Source: langref `if-else.md` › Branches Without Curly Braces, which allows both. `Builtin` writes 88
on one line and 98 as blocks that would fit on one, so the choice is **Ours**, to keep lines short.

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

Source: langref `comments-and-docs.md` › Doc Comments, Autolinks; `types.md` › Type Annotations,
Type Aliases. `types.md` says "it's common to write them on top-level functions, as
documentation", and `Builtin` annotates 99% of its top-level and associated definitions.

### `crash` only for the impossible

What can go wrong when the program works is a `Try`. `crash` is for a bug, or for a test fixture
that can't be read.

Source: langref `errors.md` › When to Crash.

### Tests sit beside the code and fail loudly

A module's tests are top-level `expect`s at its end, after its type's block, with what only they
use. Use `?` inside an `expect`, which fails it on an `Err`. One check per `expect`, because a
failure shows only the whole expression. Put what several modules' tests share in `Fixture`.

```roc
expect {
	item = Item.parse(copied)?
	item.level == 8
}
```

Not `[copied].keep_oks(Item.parse).all(|item| item.level == 8)`, which passes when the parse fails,
and not `a == 1 and b == 2` in one `expect`.

Source: langref `statements.md` › Top-level `expect`. Where tests go is **Ours**: the langref puts
its one example under the function, and the compiler's larger test programs are split, 64 with
their `expect`s at the end and 42 between definitions. At the end, the code reads without them, and
tests share their setup. `Fixture` is **Ours** too, as Roc has no modules only for tests.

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
Names from Win32 stay as Win32 spells them, like `HRESULT`.

```zig
fn readShades(picture: Picture) []Line   // This
fn read_shades(picture: Picture) []Line   // Not this
```

Source: langref › Style Guide › Names, which keeps established names "such as ENOENT".
**Checked** by ziglint.

### No redundant names, no underscore prefixes

Leave out words that fit every type, like `Data`, `Manager`, `State` or `utils`, and the name of
the namespace a declaration is already in. Don't start a name with `_` to mean private.

```zig
programs.folder   // This
programs.programFolder   // Not this
```

Source: langref › Style Guide › Avoid Redundancy in Names, Avoid Redundant Names in
Fully-Qualified Namespaces, Refrain from Underscore Prefixes.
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

Source: langref › `errdefer`, `catch`, `switch`; `std` `Io/Dir.zig` line 701.

### `orelse` where null can happen

`.?` says null is a bug. Where a call can return null, handle it with `orelse` or `if (value)
|unwrapped|`.

```zig
const memory = bits orelse return error.NoBitmap;   // This
const memory = bits.?;   // Not this
```

Source: langref › Optionals, `orelse`.

### Use the standard library as it is now

A `std` declaration marked "Deprecated" in its doc comment will go. Use what the comment names
instead.

```zig
std.mem.findScalar(u8, text, ':')   // This
std.mem.indexOfScalar(u8, text, ':')   // Not this
```

Source: `std` `mem.zig` line 1283, `heap.zig` line 23, `fs.zig` line 5.

### Named constants, not numbers

Use zigwin32's names for Win32 constants and flags, and an `extern struct` with named fields for a
file header.

```zig
win32.TIMER_ALL_ACCESS   // This
0x1F0003   // Not this
```

Source: zigwin32, which the host calls Win32 through; `std` `Io/Writer.zig` line 963
(`writeStruct`).

### Allocators and `Io` are passed in

A function that allocates takes an `Allocator`, and one that does I/O takes an `Io`. Start lists
with `.empty`. Tests use `std.testing.allocator`, which fails a test that leaks.

Source: langref › Choosing an Allocator; `std` `array_list.zig` line 656 (`empty`).

### One test root that reaches every file

The test step builds one root whose `test` block references every file, so a new file's tests run
once and none are missed. A test leaves global state as it found it.

```zig
test {
    std.testing.refAllDecls(@This());
}
```

Source: `std` `std.zig` line 243.

### Doc comments

`///` documents a declaration and `//!` a file. Leave out what the name already says. Write
"assume" for what isn't checked, and "assert" for what is.

Source: langref › Doc Comments, and Style Guide › Doc Comment Guidance.
