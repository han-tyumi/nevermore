# Nevermore

A small overlay for Path of Exile 2, written in [Roc](https://www.roc-lang.org). Point
at an item, press a shortcut, and it tells you what to do with it: wear, keep,
identify, stash, salvage, disenchant or sell.

It's an early test, and it only runs on Windows.

| Keyboard | Controller | What it does |
| --- | --- | --- |
| Ctrl+Alt+D | Click both sticks | Judge the item, or count a stack of orbs |
| Ctrl+Alt+W | Hold both sticks | Remember the item as one you're wearing |
| Ctrl+Alt+Q | | Quit |

Each press sends the game one Ctrl+C to copy the item, and reads your level from the game's
log. It does nothing to the game on its own, and never reads its memory.

## Build

With [mise](https://mise.jdx.dev), run `mise install` and `mise run build`, then open
`nevermore.exe`. `mise run test` runs the tests.

- `src/` reads an item, scores it and picks the verdict.
- `profiles/` says which items a build can use and what each stat is worth.
- `overlay/` shows the card. It's a Roc platform with a [Zig](https://ziglang.org) host,
  based on [roc-platform-template-zig](https://github.com/lukewilliamboswell/roc-platform-template-zig).

This product isn't affiliated with or endorsed by Grinding Gear Games in any way.
