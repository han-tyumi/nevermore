# Contributing

## Set up

[mise](https://mise.jdx.dev) installs every tool at the version this repository pins. You need
Windows to run the app, `mise run replay` and the Zig tests: an Apple silicon Mac can build and check
the overlay, but not run it or its tests. It can try the app under Wine, as [Trials](#trials) says.

```
mise install
mise run setup
```

| Command           | What it does                                                             |
| ----------------- | ------------------------------------------------------------------------ |
| `mise run check`  | Runs every check CI does: formatting, spelling, lints, types and tests   |
| `mise run format` | Formats everything                                                       |
| `mise run build`  | Builds `nevermore.exe`. Quit the running one first                       |
| `mise run replay` | Prints the card each screenshot or recording you name gives              |
| `mise run glue`   | Regenerates the Zig bindings, after changing `overlay/platform/Host.roc` |
| `mise run trial`  | Tries Nevermore under Wine, on an Apple silicon Mac                      |

`mise run setup` adds Git hooks that format what you commit, check its message, and run the checks
before a push.

`mise run replay --save <folder> <screenshot>...` also saves what it read from each one, so a test can
use a real screen without the picture, like the ones in `src/screens/`. Take out chat, character
names and area names before you commit any of it.

A recording, which the README explains, is the surest way to repeat a mistake, because it's judged by
the state, settings and build saved in it. Replaying one reads its picture again, and says when that or
the card has changed. A screenshot is judged by what your own Nevermore remembers, as if `look` was
pressed. `mise run replay --status <screenshot>...` gives the card of the `status` shortcut.

## How it fits together

- `src/` is the app, in Roc. Only `main.roc` talks to the outside world. Every other module is pure,
  so its tests sit beside it as `expect`s.
  - `Tooltip` finds the item in the text on screen, and `Item` reads that or copied text.
  - `Sight` makes sense of one look at the screen, without knowing what came before it.
  - `Memory` holds everything that's remembered. It knows what a press changes and how it's saved.
  - `Judge` decides what a press is about, and which card and outlines to show for it. `Cards` words
    it.
  - `Advice` decides what to do with each item, next to what you're wearing and the rest of the bag.
  - `Verdict` scores an item and decides what to do with it.
  - `Reach` tells whether the build can get to the attributes an item needs.
  - `Upgrade` decides which gear to use orbs on.
  - `Gamble` decides whether to buy a random item from a seller.
  - `Forgemark` decides which item and modifier to reforge.
  - `Next` decides what to do next, and in which order to say it.
  - `Worn` and `Gear` remember what you're wearing.
  - `Squares` says where the squares of the bag are on screen, and what can be seen in them.
  - `Bag` remembers which items in your bag you've checked.
  - `Likeness` remembers what each kind of item looks like in the bag.
  - `Window` tells which of the game's windows is open.
  - `Crafting` reads the crafting menu: the item it's working on, the orb that's picked, and the
    modifiers that can be picked.
  - `Panel` says where the gear and bag are on each shape of screen.
  - `Stash` finds orbs and runes in the stash, and `Digits` reads how many there are.
  - `Resistances` reads the resistances on the character screen, and `Percent` the numbers under their
    icons.
  - `Resisted` says how much more of a resistance is worth, by how much of it there is.
  - `Color` splits a colour on screen into red, green and blue, and tells how bright it is.
  - `Runes` picks the rune for a socket by the lowest resistance.
  - `Owned` adds up the orbs in the stash and bag, and remembers the runes.
  - `GemTab` reads the stash's gem tab, and remembers the gems that were pointed at in it.
  - `Level` and `Trip` read the game's log for your level, the level of the area you're in and when you
    last left a town.
  - `Age` tells how long ago something was read, and whether it's likely out of date.
  - `Options` keeps the game's own options that change what's on screen, and nothing else from its
    settings file.
  - `Ready` tells whether your level is too low for the last area.
  - `Kind` lists every kind of item and where it goes.
  - `Skill` tells which skill an id in the build file is, and which uncut gem makes it.
  - `Support` picks which support gem to make, and which skill one goes in.
  - `Play` says how to play now: which skills to use against each case the build names.
  - `Start` tells whether a change in the build has started, such as a stage of play or gear it
    wears later, by the level, the skills and the gear.
  - `Build` reads the game's build file, and `Filter` writes item filter rules from it.
  - `Search` makes a search from the build, to paste where a seller or the stash can be searched.
  - `Affixes` says what the game's modifiers typically roll, and which ones flasks and charms can
    have.
  - `Recording` keeps what a press read, knew and showed, and judges it again.
  - `Fixture` holds what the tests of several modules share: the screens in `src/screens/`, test
    builds, and a reader for lines of text on screen. A screen that doesn't parse stops the tests.
  - `Settings` reads the settings file, and `Look` holds the colours, sizes and sounds it can choose
    for the filter and cards. `Lenient` finds what's wrong in that or the build file.
- `overlay/platform/` is the Roc platform: what any overlay app can ask for.
- `overlay/src/` is its Zig host, the only code that calls Windows. `roc_platform_abi.zig` is
  generated. `icon.zig` draws the icon during the build. `tests.zig` runs the tests of every file but
  `host.zig`.
- `trial/` is what `mise run trial` runs, in Zig: a Windows program for each trial in `trials/`, and
  in `src/` the runner and what trials share.

## Trials

`mise run trial` tries Nevermore under Wine on an Apple silicon Mac, such as saving its settings with
a real editor while it runs, which no test does. It builds `nevermore.exe`, runs every trial, prints
a line per check and exits with how many failed, or 255 if it refuses or can't run. It needs Rosetta.
The first run downloads Wine and the editors, about 260 MB, and keeps them in `.trial/`.

It's the one exception to the rule in [AGENTS.md](AGENTS.md) against sending keys: a trial sends them
only inside a Wine that has no display, and that can't reach the desktop or the network, read the
rest of your home folder, or write outside `.trial/run/`. The run refuses to start if it can't close
Wine in like that.

A trial is one Zig file in `trial/trials/`. It starts with no settings, no build picked and nothing
remembered, uses `trial/src/nevermore.zig` to start Nevermore, pick a build, press keys, read the
clipboard and watch for cards, and ends with `finish`, without which it counts as failed. A program it
needs, such as another editor, is pinned in `editors` in `trial/src/main.zig`. `mise run check` builds
every trial and never runs one.

What a trial can't show:

- It's Wine and not Windows, and Wine has its own code for folder notices and shortcuts.
- Nothing is drawn on a screen, so a card is told by being visible and by its size, not its text.
- `look`, `status`, `judge_copy`, `wear_copy` and `paste_search` need the game in front, so they
  can't be tried.

## The game's rules

These come from Grinding Gear Games' [developer docs](https://www.pathofexile.com/developer/docs),
and breaking them could cost someone their account.

- Read the screen or clipboard only when someone presses a shortcut, and once per press.
- Never read the game's memory, change how it runs, or play for anyone. The only input it may get is
  the Ctrl+C of the copy shortcuts and the Ctrl+V of `paste_search`.
- A press of `paste_search` sends exactly one Ctrl+V, only while the game's window is in front. Nothing
  else may send it: no timer, log, screen or other shortcut.
- Change a file the game reads only when asked to, and only between Nevermore's own markers.

## Conventions

- If a rule can be a check, make it one instead of writing it here.
- Roc is for the app, and Zig for the host and any script that needs logic. Simple commands are
  mise tasks. Please don't add another language.
- Use a good library or tool before writing your own. Check its license, upkeep, size and whether it
  works with our pinned versions, then pin it.
- A test should catch a mistake someone could really make. Prefer text the game really showed.
- Write Roc and Zig as [STYLE.md](STYLE.md) says, even where the code around it doesn't yet.
- Keep screenshots, recordings, character names and anything else personal out of the repository.

## Commits and versions

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org), and versions
follow [Semantic Versioning](https://semver.org). Nothing is released yet. The first release will be
0.1.0, and until 1.0.0 a breaking change raises the middle number and anything else the last.

Work is tracked in [GitHub issues](https://github.com/han-tyumi/nevermore/issues).
