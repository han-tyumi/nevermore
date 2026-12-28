# For AI agents

Read [CONTRIBUTING.md](CONTRIBUTING.md) first. It covers the commands, the layout and the rules, and
all of it applies to you.

- Run `mise run check` before saying something works. It takes seconds.
- Someone may be playing while you work. Never send keys or clicks, take screenshots of the game, or
  put windows over it.
- `mise run trial` tries Nevermore under Wine on an Apple silicon Mac, such as saving its settings
  with a real editor. It's the one exception to the rule on keys: it sends them only inside a Wine
  that has no display and can't reach the desktop, and it refuses to run if it can't close Wine in.
  It can't show how Windows itself behaves, what a card says, or a shortcut that needs the game in
  front.
- A running `nevermore.exe` can't be overwritten. Ask before stopping one you didn't start.
- Path of Exile 2 has a story. Leave spoilers out of code, tests and messages.
- Write code as [STYLE.md](STYLE.md) says, not as the code next to it does: some of that is older
  than the guide.
- Roc changed a lot before 0.1.0, so older examples are often wrong. Trust `roc check`, STYLE.md,
  and the `Builtin.roc` in the pinned compiler's source (`mise where roc-source`).
