# Nevermore

A small overlay for Path of Exile 2. Copy an item, press a shortcut, and it tells you what
to do with it: wear, keep, stash, salvage, disenchant or sell.

This is an early test. It has only seen sample items, not text copied from the game.

## How it works

There are two versions of the overlay while they're being compared. Both use the same
scoring code and look the same.

- `core/` is written in [Roc](https://www.roc-lang.org). It reads an item's text, scores it
  and picks a verdict. `overlay.roc` is the all-Roc app, and `main.roc` serves the Electrobun
  one, answering each line of JSON with another.
- `overlay/` is a small Roc platform for showing a card over other windows. The API is in
  Roc and the Windows calls are in [Zig](https://ziglang.org).
- `src/` is the other version, a TypeScript app on Bun and [Electrobun](https://electrobun.dev). It reads the
  clipboard, asks the Roc program, and draws the overlay.
- `profiles/` holds one JSON file per build: which items it can use and what each stat is
  worth.

The overlay reads the clipboard only when you press a shortcut. It never reads the game's
memory, changes its files or sends it input.

## Run it

Install [mise](https://mise.jdx.dev), then:

```sh
mise install
mise run build
```

Then open `dist/nevermore.exe`. For the Electrobun version instead:

```sh
hutch install
hutch run core
hutch run dev
```

| Shortcut | What it does |
| --- | --- |
| Ctrl+Alt+D | Judge the copied item |
| Ctrl+Alt+W | Remember the copied item as the one you're wearing |
| Ctrl+Alt+Q | Quit (all-Roc version only) |

Run the Roc tests with `mise run test`.

This product isn't affiliated with or endorsed by Grinding Gear Games in any way.
