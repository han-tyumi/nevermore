# Nevermore

A small overlay for Path of Exile 2, written in [Roc](https://www.roc-lang.org). Copy an
item, press a shortcut, and it tells you what to do with it: wear, keep, identify, stash,
salvage, disenchant or sell.

It's an early test that has only seen made-up items, and it only runs on Windows.

| Shortcut | What it does |
| --- | --- |
| Ctrl+Alt+D | Judge the copied item |
| Ctrl+Alt+W | Remember the copied item as the one you're wearing |
| Ctrl+Alt+Q | Quit |

It reads the clipboard only when you press a shortcut, and never touches the game.

## Build

With [mise](https://mise.jdx.dev), run `mise install` and `mise run build`, then open
`nevermore.exe`. `mise run test` runs the tests.

- `src/` reads an item, scores it and picks the verdict.
- `profiles/` says which items a build can use and what each stat is worth.
- `overlay/` shows the card. It's a Roc platform with a [Zig](https://ziglang.org) host,
  based on [roc-platform-template-zig](https://github.com/lukewilliamboswell/roc-platform-template-zig).

This product isn't affiliated with or endorsed by Grinding Gear Games in any way.
