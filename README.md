# Nevermore

A small overlay for Path of Exile 2, written in [Roc](https://www.roc-lang.org). Point
at an item, press a shortcut, and it tells you what to do with it: wear, keep,
identify, stash, salvage, disenchant or sell. It also knows common orbs, runes and gems,
and says whether to use or save the orb you pick in the crafting menu.

It's an early test, and it only runs on Windows.

| Shortcut   | What it does                                                                           |
| ---------- | -------------------------------------------------------------------------------------- |
| F13 or F14 | Look at the screen: judge the item, count a stack of orbs, and catch up with your gear |
| Ctrl+Alt+D | Judge the item by copying it                                                           |
| Ctrl+Alt+W | Copy the item and remember it as one you're wearing                                    |
| Ctrl+Alt+F | Update your item filter from your build                                                |
| Ctrl+Alt+Q | Quit                                                                                   |

F13 and F14 are for a controller's back buttons, which can usually be set to act as those keys.
Open your inventory, point at something you're wearing, and press one to have it remembered.
When your gear looks different from last time, the slots to point at are outlined. With nothing
pointed at, it shows your level, free bag squares and orbs.

Items you've checked in your bag are outlined in the colour of what to do with them. If one moves,
might be another that looks the same, or your gold changes, it has to be checked again.

F13 and F14 only read the screen, once per press. The copy shortcuts send the game one Ctrl+C,
which doesn't work in the stash on a controller. Your level comes from the game's log. It does
nothing to the game on its own, and never reads its memory.

## Your build

Nevermore follows the build you picked in the game's build planner. It takes the skills from the
`.build` file, along with this extra section, which the game ignores. It never changes the file, and
picks up your changes on the next press.

```json
"nevermore": {
  "slots": [
    { "class": "Sceptres", "needs_energy_shield": false },
    { "class": "Helmets", "needs_energy_shield": true }
  ],
  "granted_skills": [{ "class": "Sceptres", "skill": "Skeletal Warrior", "bases": ["Rattling Sceptre"] }],
  "energy_shield_weight": 0.3,
  "weights": [{ "stat": "#% increased Spell Damage", "weight": 0.5 }]
}
```

`slots` lists the kinds of item the build wears, and `granted_skills` the skill one of them has to
come with, plus the items that do. The weights are what a point of each stat is worth.

Every field is needed. A `class` is one of Amulets, Belts, Body Armours, Boots, Bows, Bucklers,
Charms, Claws, Crossbows, Daggers, Flails, Foci, Gloves, Helmets, Jewels, Life Flasks, Mana Flasks,
One Hand Axes, One Hand Maces, One Hand Swords, Quarterstaves, Quivers, Rings, Sceptres, Shields,
Spears, Staves, Talismans, Two Hand Axes, Two Hand Maces, Two Hand Swords or Wands. When something
in the section is wrong, the card on your next press names it, such as a missing field, a value of
the wrong kind, or a class that's misspelled.

An item filter can't read a build, so Ctrl+Alt+F writes rules for the build's weapons into the
filter you picked in the game. They go between these two lines, which you add where you want them.
The rest of the filter is left alone.

```
# NEVERMORE START
# NEVERMORE END
```

## Build

With [mise](https://mise.jdx.dev), run `mise install` and `mise run build`, then open
`nevermore.exe`. [CONTRIBUTING.md](CONTRIBUTING.md) explains how the code fits together.

## License

[MIT](LICENSE). The overlay's host started from
[roc-platform-template-zig](https://github.com/lukewilliamboswell/roc-platform-template-zig), which
has [its own license](overlay/LICENSE-roc-platform-template-zig).

This product isn't affiliated with or endorsed by Grinding Gear Games in any way.
