# Nevermore

A small overlay for Path of Exile 2, written in [Roc](https://www.roc-lang.org). Point
at an item, press a shortcut, and it tells you what to do with it: wear, upgrade,
keep, identify, stash, salvage, disenchant or sell. It also knows common orbs, runes and gems,
and says whether to use or save the orb you pick in the crafting menu.

It's an early test. It only runs on Windows, and it only reads English. Keeping track of your gear and
bag takes a controller and a 16:10 or 16:9 screen, and finding orbs in the stash a 16:10 one. On other
screens, it compares items with the gear it last knew you had on. When the game puts black bars around
its picture, it's the picture's shape inside them that counts. Turn HDR off in the game, because it
changes the colours that tell items apart.

Press F9 to look at the screen. That judges the item, counts a stack of orbs, and catches up with your
gear. Three small dots show that the press was noticed, until the card takes their place about a second
later. Hold it to keep the card and outlines up until you let go, or tap it to see them for a few
seconds. Pressing it again before the card is there does nothing. [Settings](#settings) can change the
key and add more shortcuts, such as `hide` to take the card and outlines away at once.

While Nevermore runs, its icon is in the notification area, near the clock: a dark N on an amber tile.
Windows may tuck it behind the arrow there, and you can drag it out to keep it in sight. Click it to
update your item filter, copy a search for sellers, open or use your [settings](#settings), or quit.

Paste the search where a seller or the stash says "Enter keywords here". It lights up the kinds of
gear your build wears that have a stat it looks for, or the skill it needs from that kind. Your
[build](#your-build) can say which stats. It takes the place of what you had copied.

The `paste_search` shortcut in the [settings](#settings) copies it and pastes it into the game in one
press. Open a seller or your stash first, with the cursor in its search box.

There are commands for a terminal opened in Nevermore's folder too, such as `.\nevermore quit`:

| Command              | What it does                            |
| -------------------- | --------------------------------------- |
| `nevermore filter`   | Update your item filter from your build |
| `nevermore hide`     | Take the card and outlines away at once |
| `nevermore quit`     | Close the Nevermore that's running      |
| `nevermore keys F13` | Print when a key goes down and up       |

Open your inventory, point at something you're wearing, and look at it to have it remembered. When
your gear looks different from last time, the slots to point at are outlined, and a card where that
matters names them.

Look with nothing pointed at and no window open, and it says what to do next, with the most useful
first: gear to point at, checked items that are better than yours, bag items to check, and an orb,
rune or quality material to use. If you're too far below the level of the area you're in, or were last in, for full
experience, it says which level to reach first. Then it counts the checked items to identify, use,
sell, disenchant, salvage and stash. When nothing is left, it shows your level, free bag squares and orbs,
and the skills your build says to use.

With a controller, the cursor is nearly always on something. The `status` shortcut in the
[settings](#settings) shows that card whatever is on screen. It can be a key of its own, or two quick
presses of the one for `look`, such as `"F9 twice"`. The item under the cursor still counts as
checked. Nothing is said about what a tooltip hides, unless it was checked before. With the inventory
closed, as on a map, the card goes by what's remembered from this trip, and says so.

Items in your bag are outlined, and the bottom of the card counts them, such as "2 to sell" in grey. The
colour says what an item is for:

- purple: wear, equip, keep or identify it
- blue: use it, or use an orb on it
- red: stash it
- green: salvage it
- amber: disenchant it
- grey: sell it
- white: nothing is known about it, so point at it

How the outline is drawn says where the item stands:

- plain: you've checked it, and that's what to do with it
- a filled corner at the top right: the card says to do it now, such as the belt to wear, or an orb and
  what to use it on, even if you checked it on an earlier trip
- dashes: you've checked it, but that may change, because it goes by gear, skills or orbs that you have to
  look at again, or because you checked it on an earlier trip or before you bought something
- only the corners: you haven't checked it, so it only goes by the item's picture

The card says that too, with a small mark before each count. If everything in one colour is drawn the
same way, so is its mark. If not, the mark is a filled dot, which only stands for the colour. The words
are beside the count, such as "2 to sell, not checked". If they aren't true of everything in that colour,
or are true of other colours too, a line in plain text below says what the outline's top edge stands for, such
as "= not checked" after two corners.

Purple and green are the colours that `nevermore filter` gives gear worth trying and gear to salvage.
In the [settings](#settings), `try_color` and `salvage_color` change both, and `color_key` leaves out
the count of outlines.

An item stays checked for as long as it's in the same place and looks the same. After some things it
could be another that looks the same, so its outline turns to dashes until you point at it again:

- you leave a town or hideout for your next trip
- you buy something, or anything else leaves you with less gold
- you log back in, or leave an area where Nevermore can't tell if there's a stash

It has to be checked again when it moves. If a tooltip is over it when Nevermore first sees your bag
after one of those, it has no outline until it can be seen.

Look at a quest item once, and it's known for as long as it stays in its place, on later trips too. A
stack, such as orbs, has a number on it and never has to be checked, but Nevermore only knows what's in
it once you have.

Gear of a kind your build never uses, such as a sword for a caster, has grey corners if Nevermore
has read one that looks the same, on any trip. It can't be an upgrade, so it doesn't have to be checked for
that. Point at it before you sell it though, because only its text says whether it's unique, or better to
disenchant or salvage. After you change the game's brightness or resolution, it has to be read once more.

Check an item again yourself after changing it, or when another that looks the same took its place on
the same trip. That can happen when you move, drop, use or sell one, or buy something with gold you only
just got.

While you're buying, selling, disenchanting or salvaging, the cards are about that. Point at an item
for sale to see whether to buy it. With nothing pointed at, only the checked items to sell, disenchant
or salvage there are outlined.

"Upgrade" means an item is no better than yours, but an orb you own could change that. Which stat an orb
adds is up to chance, so look at the item again afterwards, in the crafting menu or out of it. In the
menu, when the orb you're on can't be used again, the card is about the item as it is now, and names the
next orb if one is worth it.

- One more good stat has to be enough to beat yours. Two will do when you own the orbs for both and have
  at least three of the first, if a third of the stats you're wearing are good.
- An Orb of Augmentation takes a good stat, a Regal Orb two and an Exalted Orb three, or one fewer when
  you have at least three of the orb. What every item of that kind comes with doesn't count. Your last
  Exalted Orb is kept.
- Orbs go to what you're wearing first, starting with the item whose stats are worth the most, because
  you'll wear that the longest. Flasks come last, and get none before level 26. Then they go to the
  closest item for each slot. Only as many items say "Upgrade" as your orbs can serve.
- Gear gets no orbs or runes when something better is in your bag, to wear now or within two levels.

The cards, the next step and the crafting menu all go by that. An Artificer's Orb adds a socket for a
rune, so it goes to your weapon first, then to your armour in the same order.

An Orb of Alchemy is rare, so it's only for a white weapon that isn't more than ten levels behind you,
or else a white amulet. Armourer's Scraps, Blacksmith's Whetstones and Arcanist's Etchers add quality.
That's wasted on gear you soon replace, so they're to be saved until level 30. From then on, the cards
name what to use them on: what you'll wear the longest, with two good stats and less than 20% quality.
Scraps are for armour with energy shield, if your build wants that. An etcher only improves the skill
a wand, staff or sceptre grants, so it has to be one your build uses.

A good stat is taken to be worth what one usually is on the gear you're wearing, so this works better
once you've pointed at all of it, and with a build that gives many stats a weight.

An item for sale says "Buy to upgrade" if one more good stat is enough, you own the orb, and it costs a
quarter of your gold at most.

Some sellers have random items, which only show their stats once you've bought them. Point at one to see
whether it's worth the gold, or look with nothing pointed at to see what's worth a try there.

- What you're wearing there has one good stat at most, and nothing better is in your bag.
- It costs a quarter of your gold at most, because it can turn out to be no use.
- It's only one kind at a time. Weapons and armour come before jewellery, which costs far more, and then
  the slot with the fewest good stats.
- With a build that wants energy shield, armour has to have only that. The others need Strength or
  Dexterity.
- It's never a kind that has to come with a certain skill, because a random one can have any.

When an item's card says to use an orb, only the orb's stack is outlined, so it stands out. The card
about what to do next outlines the gear to use it on too. That works for checked stacks in your bag,
and in the stash's currency tab for transmutation, augmentation, regal, exalted and alchemy orbs and for
those three quality materials.

Look with the currency tab open, and it counts those orbs without you pointing at them, as long as
no tooltip is in the way. The total is what the tab last showed and the checked stacks in your bag.
The numbers can only be read on a screen 1600 pixels tall. On another one, point at your orbs.

A rune can't be taken back out, and putting another in its place destroys it. So one is only suggested
for gear with two good stats and a socket. It has to be checked in your bag, or be one of the Lesser
Desert, Storm, Robust and Resolve runes, which are remembered once you look with the stash's rune tab
open. If one of those could help and you've only had the currency tab open so far, the card asks for the
rune tab. The screen doesn't say whether a socket is empty, so the card leaves that to you, unless you
copied the item. If the game's options hide sockets, the card says once how to show them.

Fire, cold and lightning resistance count for more the less you have. A point counts in full up to 30%
in the campaign, half from there to 75%, and not at all past that. In maps, it counts in full up to 75%.
What you'd take off is left out first. So an item that raises your lowest resistance is likely to be one
to wear, and one that only adds to a high one isn't. The card says so when that decides it, such as "Your
fire resistance would drop to 17%." It goes by your character screen if that's up to date, and otherwise
by what your gear adds up to. When something else in your bag for the same slot is better still, the
card names it.

A flask is scored by how much it gives back and how fast, by how many drinks it holds, and by how fast it
fills up again. The card says it like that: "90 mana in 2.5 s, yours 70 in 3 s. 7 drinks, yours 6." That's
the same for every build, so `weights` doesn't need a flask's stats.

Once your resistances have been read on the character screen, the card for a helmet, body armour,
gloves or boots that you're wearing or should wear names the rune for its socket: Desert for fire,
Glacial for cold or Storm for lightning, whichever is lowest with that item on. It says so whether or
not you have the rune. At 75% there's nothing to raise, so it says nothing. The next step goes by the
same resistance. Until they've been read, or once they're likely out of date, the card asks you to look
at the character screen first. That's after gear with a resistance changed, after five levels, or once
you're in an area where the game lowers them.

When a reward offers charms, point at one that raises fire, cold or lightning resistance. The card says
to pick it if that's your lowest resistance, or else which one to pick. Other charms aren't compared, so
their cards only say what a charm is for.

When it offers runes, point at one, and the card says to pick it, or which other rune does more for what
you're wearing, and what to put it in. If nothing you wear has a free socket, that's the gear to add one
to with an Artificer's Orb. Only the lesser runes that Nevermore knows are compared.

A card that goes by something read before says at which level that was, such as "You last had 7, at level
11", unless it was at your level on the same day. From two levels later, for orbs, gear, skills, gems in
the stash and the room for supports, or five, for runes, it asks you to look again. It only says so when
you press a shortcut.

The numbers under the icons on the character screen can only be read surely on a screen 1600 pixels
tall. If the card has a ? for one, scroll the stats beneath them down to Resistances and look again.

Point at a skill in the game's build plan, and the card says which uncut gem makes it, and its least
level. The game lists skills from spirit gems when you cut a skill gem too, but picking one of those does
nothing. The build's note on the skill follows. While you're using an uncut gem that can level one of
your skills, the card says whether the skill you point at is the one to pick, or which one is.

Look once with the game's skills window open, and each skill's level there is remembered. Then an
uncut skill or spirit gem says which of the build's skills to level with it, and to what, or which
new one to cut once the build uses it at your level and the gem can cut it. A skill at the gem's
level or above it is skipped, and so is one from gear, a passive or an ascendancy. A level in blue is
raised by gear, and is taken to be above the gem's own by every level that your gear adds to skills.
With the skills window open, that skill's row is outlined. Look there again after using the gem, so the
level is up to date.

Point at an uncut support gem, and the card says which support to make from it and for which skill. The
skills you use at your level come first, in the order `play` has them, then the ones in
`support_order`, then the rest. Each gets its supports in the order the build file lists them. What the skill already has can't be read, because the skills
window only shows it as icons. So the card lists what to make next for up to three skills, to compare
with yours. Point at a support that's already made, and it says which skill to put it in. Where you
pick a support, it says whether the one you point at is the one to pick, or which one is.

A support takes 5 of an attribute. The game's skills window says how many more supports of each
attribute you have room for, so look there once, and again after you use a gem or change gear that
gives an attribute. That's remembered until such gear changes. Then a support you're too weak for is passed over, and the card says
how much more it could need, and at which level it last saw the room if that wasn't at yours. Until then
the card only says what the support takes.

An uncut gem or a support you've checked in your bag is also named on the card for what to do next,
with what to make from it or where to put it. So is one you've pointed at in the stash's gem tab, to
fetch it, when there's nothing to do with the ones in your bag. The gems there are only remembered once
you point at them. One is forgotten when it turns up in your bag, when the skills window shows a skill
that was cut from it or levelled with it, or when you look at the gem tab again and there's no gem of
its level left.

Point at a Jeweller's Orb, which gives a skill more support sockets, and the card says which skill to
use it on, if the build has a `support_order`. With the skills window open, that skill's row is
outlined, and an orb you've checked in your bag is named on the card. An orb works on any skill with
fewer sockets than it gives, so a Greater or Perfect one doesn't need a Lesser one first. How many a
skill has isn't read, so the card also names the next skill, for when the first has as many as that.

Point at a material that leaves a forgemark, and the card says what it does and which of your yellow
items to use it on. Look again on the screen where you pick the modifier, and it says which one. It
warns you there if yours is better than the item, because an item can only be reforged once. A
material is never suggested for shields, foci, bucklers or sceptres. Gear that was reforged before
Nevermore knew about this has to be pointed at once more.

Once you can salvage items, look once near the salvage bench, with its name on screen. From then on
the cards say when to salvage something, instead of stashing it for later.

Looking only reads the screen, once per press, however long you hold it. A press of
`judge_copy` or `wear_copy` sends the game one Ctrl+C, and one of `paste_search` one Ctrl+V, only while
the game is in front. Nothing else is ever sent. Your level and the area's come from the game's log.
From the game's settings file it reads only the build and filter you picked, and the options that change
what's on screen. It does nothing to the game on its own, and never reads its memory.

## Settings

Nevermore reads `%LOCALAPPDATA%/Nevermore/settings.json` when it starts. To open it, click the icon
and choose "Open settings file". If there's no file yet, that makes this one, with every default in it.
Nevermore never changes a file that's there. Anything you leave out keeps its default.

```json
{
  "shortcuts": {
    "look": ["F9"],
    "status": [],
    "hide": [],
    "judge_copy": [],
    "wear_copy": [],
    "mark_card": [],
    "copy_search": [],
    "paste_search": [],
    "update_filter": [],
    "quit": []
  },
  "filter": {
    "try_color": "#CD5AFF",
    "salvage_color": "#46DC5F",
    "white_jewellery_color": "#9646BE",
    "background_color": "#3E005C",
    "marker_color": "Purple",
    "beams": true,
    "map_icons": true,
    "sound": 3,
    "volume": 300,
    "high_tier_size": 45,
    "yellow_size": 43,
    "blue_size": 39,
    "last_area_level": 64,
    "color_key": true
  },
  "cards": {
    "opacity": 75
  },
  "record_presses": false,
  "recording_space_gb": 2
}
```

Each of the `shortcuts` can have any number of keys, such as `["F13", "Ctrl+Alt+L"]`. Add `twice` for
two quick presses. The same key can do something else when it's pressed once:

```json
"look": ["F13"],
"status": ["F13 twice"],
```

The first of two quick presses of `mark_card` marks nothing, so its key can do something else twice,
such as `"hide": ["F14 twice"]`.

| Name            | What it does                                                     |
| --------------- | ---------------------------------------------------------------- |
| `look`          | Look at the screen                                               |
| `status`        | Look at the screen too, but always say what to do next           |
| `hide`          | Take the card and outlines away at once, without looking         |
| `judge_copy`    | Judge the item by copying it                                     |
| `wear_copy`     | Copy the item and remember it as one you're wearing              |
| `mark_card`     | Mark the last card to look at later, for [recording](#recording) |
| `copy_search`   | Copy a search for the gear your build wants, to paste in sellers |
| `paste_search`  | Copy that search and paste it into the game's search box         |
| `update_filter` | The same as `nevermore filter`                                   |
| `quit`          | The same as `nevermore quit`                                     |

The keys are F1 to F24, Insert, Delete, Home, End, PageUp, PageDown, Pause and ScrollLock, with any of
Ctrl, Alt and Shift. Letters and digits need Ctrl or Alt, and Ctrl+C and Ctrl+V are taken by copying and
pasting. While Nevermore runs, no other program gets the shortcuts, so avoid ones you use elsewhere. So
that holding it can't paste twice or type, `paste_search` can't use V, and needs Ctrl with Alt or Shift.

The second press has to come within 600 milliseconds of the first, with the key up for at least 70 in
between. A single press never waits for another. When the second one comes while the screen is still being
read, only its card shows, and otherwise it replaces the first one. Either way the screen isn't read again.

With a controller, set one of its buttons to act as a key. Holding the button works like holding the
key. F13 to F24 are good ones, because few keyboards have them. In the stash, copying doesn't work with
a controller, and nor do some other keys, because they move you from the item to the search box.

Some controllers send a held button as many presses with short gaps, and a quick double tap may arrive as
one such string. Five or more short presses that are let go within about half a second count as `twice`,
and holding longer is still a hold. To see what yours sends, run `.\nevermore keys F13` with your key,
press the button, and stop it with Ctrl+C. It works while Nevermore runs, and only looks at that key.

`filter` is the look of the rules that `nevermore filter` writes, and of the cards that go with
them. Colours are written like `#CD5AFF`.

| Name                    | What it does                                                                                                                               |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `try_color`             | Gear worth trying: its label's border, the cards that say to wear or keep, and the bag's outlines                                          |
| `salvage_color`         | The same for gear to salvage if it's no use, and the cards that say to salvage                                                             |
| `white_jewellery_color` | The outline around white jewellery                                                                                                         |
| `background_color`      | The label's background                                                                                                                     |
| `marker_color`          | The beam of light and the map icon, in one of the game's names: Red, Green, Blue, Brown, White, Yellow, Cyan, Grey, Orange, Pink or Purple |
| `beams`, `map_icons`    | `false` leaves out the beams of light, or the icons on the map                                                                             |
| `sound`                 | The game's number for the sound of the best finds, from 1 to 16, or 0 for none                                                             |
| `volume`                | How loud that is, from 1 to 300                                                                                                            |
| `high_tier_size`        | The text size of yellow gear with a high tier, from 18 to 45                                                                               |
| `yellow_size`           | The text size of other yellow gear, from 18 to 45                                                                                          |
| `blue_size`             | The text size of blue gear, from 18 to 45                                                                                                  |
| `last_area_level`       | The last area level where the rules apply, from 1 to 100. After it, the rest of your filter takes over                                     |
| `color_key`             | `false` leaves out the count of each colour of outlines at the bottom of the cards                                                         |

The game refuses a whole filter over one value it doesn't accept, so these are checked before
anything is written.

`cards` is how the cards look. `opacity` is how solid their background is, from 0 to 100, so you see
the game through the rest. Their text and border, and the outlines, always stay solid.

Once you save the file, Nevermore switches to the new shortcuts and how the cards look. "Use changed
settings" in the icon's menu does the same. The filter's look is read each time the filter is updated,
from the menu, by `nevermore filter` or by the `update_filter` shortcut. Reload the filter in the
game's options after that.

When something in the file is wrong, or another program has a shortcut already, Nevermore says so on
a card. It carries on with the settings from before, or closes if it was only starting. Deleting the
file keeps them too, until Nevermore starts again. Updating the
filter says so too, and leaves your filter alone.

## Recording

A recording shows whether a card was right, and why. To turn recording on, set `record_presses` to
`true` in the settings, and give `mark_card` a shortcut. From then on, each press that looks at the
screen or copies an item saves:

- the picture of the game that the press read, and the text and colours found in it, or the copied text
- what Nevermore remembered before the press, and your level, area level and trip from the game's log
- your settings file, the build files picked in the game, and the game's options that change what's
  on screen
- the card it showed, and how long reading and judging took

It saves nothing between presses, and does its work once the card is up. When a card looks wrong, or you
aren't sure about it, press `mark_card` before the next press. That puts `marked_` in front of the
recording's name. If the card is still up, it also takes a picture of how the card and outlines look
over the game, and saves it beside the recording with `_card` at the end of its name. The next press
saves when Nevermore's own shortcuts were pressed, and how each press was taken, in a file that ends in
`_keys.txt`. It shows why pressing a shortcut twice marked the card instead of doing something else.

Recordings are in `%LOCALAPPDATA%/Nevermore/recordings`, named by date and time. Each is a `.json` file,
with a `.png` file beside it if there's a picture, of about 4 MB at 2560x1600. `recording_space_gb` in
the settings is how much space they may take, in GB as Windows shows the folder's size, from 1 to 1000.
Past it, the oldest are deleted, and marked ones only once no others are left. The default of 2 holds
about 450 presses. Nevermore deletes nothing else in that folder.

Pictures show everything the game did, such as names and chat, and the files can have your character's
and Windows account's names in them. Nothing leaves your computer, but look before you share one.

To judge a recording again as it was, run `.\nevermore replay <recording>.json`. It says if the card
isn't the one you saw. A screenshot is judged as if `look` was pressed, or `status` with
`.\nevermore replay --status <screenshot>.png`. To stop recording, set `record_presses` to `false`. To
delete what's there, delete the `recordings` folder.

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
  "pure_energy_shield_after_level": 16,
  "weights": [{ "stat": "#% increased Spell Damage", "weight": 0.5 }]
}
```

Better gear that needs more of an attribute than you have is kept, and the card says what's missing.
When it needs far more than the attribute passives planned in the file could give, the card says that
this build won't get there, and what to do with the item instead.

`slots` lists the kinds of item the build wears, and `granted_skills` the skill one of them has to
come with, plus the items that do. The weights are what a point of each stat is worth. The
level of a skill that an item grants can have one too, such as `Level # Bone Blast`. Without it, each
level of a skill from `granted_skills` is worth 1.

A slot can say when it starts, when the build only changes to that gear later, such as
`{ "class": "Staves", "needs_energy_shield": false, "from_level": 31 }`. Each of these fields says one
thing it waits for, and when there are several it waits for all of them:

- `from_level`: your level.
- `from_skill`: a skill the build names, once the game's skills window has shown it to Nevermore, such
  as `"from_skill": "Exsanguinate"`. `from_skill_level` adds the level it has to be at there.
- `from_gear`: a class of item you wear, such as `"from_gear": "Staves"`.

Until it's known to have everything, the card says to stash one that's already better than what you're
wearing, and what it waits for, and treats any other like gear that's no better. A level that isn't
known, or a skill that the skills window hasn't shown, isn't there yet. After that, it's judged like the
rest. A staff takes both hands, so it has to beat your wand and sceptre together, and the card names the
skills you'd lose with them. The filter goes by the area's level, and leaves gear that waits for a skill
or other gear out until it's updated after that's there.

`pure_energy_shield_after_level` is for a build that moves to energy shield. After that level, a body
armour, helmet, gloves or boots are only worth a look if their base has energy shield and no armour
or evasion, whatever their slot says. The filter goes by the area's level. The cards go by yours, and
still judge mixed armour you've identified by its stats. Leave it out if mixed armour is always worth
a look.

`play` says how to play the build, and is optional too. A stage starts the way a slot does, with
`from_level`, `from_skill`, `from_skill_level` and `from_gear`, and needs at least one of them. The
last stage in the list that has started is the one to play, so list them in the order they come. A
stage that waits for a skill starts once the skills window shows it, whatever your level, so it can
follow the skill instead of the level a guide guessed. When the next stage waits for a skill or gear,
and not a level, the card says so. Its `against` lists the cases the build plays differently, in its own words and order:
`what` each one is, `seen_as` for how to tell it on screen, and the skills to `use` on it, in order,
each with a few words on `how`. `rule` can say what decides between the cases, and `others` what the
rest of the skills are for. `rule`, `seen_as`, `how` and `others` can be left out. Look with the
game's skills window open to see them for your level. When there's nothing else to do, the card names
each case and its skills too. `sources` says where the skills that aren't cut from gems come from:
`passive`, or the class of the item that grants it. A skill from an item is left out while you wear
another one in its place, and so is a case that has no skill left.

```json
"play": {
  "sources": [{ "skill": "Bone Blast", "from": "Wands" }],
  "stages": [
    {
      "from_level": 14,
      "rule": "Cast Bone Cage, and switch to Bonestorm for whatever survives a couple of cages.",
      "against": [
        {
          "what": "Packs",
          "seen_as": "white and blue names",
          "use": [{ "skill": "Bone Cage", "how": "Cast it again and again as they reach you" }]
        },
        {
          "what": "One tough enemy",
          "seen_as": "a yellow name",
          "use": [
            { "skill": "Bone Cage", "how": "To pin it when it closes in" },
            { "skill": "Bonestorm", "how": "Hold until it's full, then let go" }
          ]
        }
      ],
      "others": [{ "skill": "Unearth", "how": "Only helps once something has died" }]
    }
  ]
}
```

The skills that `play` uses against its cases at your level are levelled first, in the order they first
come there, and then the rest, in the order the build file lists them. `level_order` can name some to
come before all of those, such as `"level_order": ["Bone Cage", "Unearth"]`. A skill the build uses
from a level on, as the build planner can say, is cut once you reach it.

`support_order` names the skills to give more support sockets, the first one first, such as
`"support_order": ["Bonestorm", "Bone Cage"]`. A skill you don't have yet is skipped. So is one from a
passive or an ascendancy, because its sockets come with your level and no orb adds one. One from gear can
be in the list. Without `support_order`, the card for a Jeweller's Orb only says how many you have.

Which supports each skill gets, and at which levels, comes from the build itself. `supports` can add what
the game's part of the file leaves out about each one: its `name` in the game, the `gem_level` of the
uncut gem that makes it, and the `attribute` it takes, which is Strength, Dexterity or Intelligence.

```json
"supports": [
  {
    "id": "SupportGemArcaneTempo",
    "name": "Rapid Casting I",
    "gem_level": 1,
    "attribute": "Intelligence"
  }
]
```

The `id` is the one from the build's `support_skills`, and everything else can be left out. A support
without a `name` goes by its `id`, such as Arcane Tempo. Without a `gem_level` or an `attribute`, the
card can suggest one that your gem can't make or that you're too weak for.

`search` names the stats the copied search looks for after the skills in `granted_skills`, in the
order they matter, as `weights` writes them, such as
`"search": ["+# to Level of all Spell Skills", "+# to maximum Life"]`. The search holds 250
characters, so the last ones are left out when there's no room.

Without `search`, it takes the stats a usual roll of is worth most: the weight times what the stat
typically rolls, so that life, which rolls in the hundreds, isn't behind a stat that rolls in single
digits. The typical rolls come from [Path of Building
Community](https://github.com/PathOfBuildingCommunity/PathOfBuilding-PoE2)'s data, and a stat it
doesn't have a roll for counts as a middling one. Stats only flasks and charms have are left out, as
are flasks and charms that none of the stats can be on, and stats that end the same are written as
one, such as `to (fire|cold) resistance`.

Every other field is needed. A `class` is one of Amulets, Belts, Body Armours, Boots, Bows, Bucklers,
Charms, Claws, Crest Shields, Crossbows, Daggers, Flails, Foci, Gloves, Helmets, Jewels, Life Flasks,
Mana Flasks, One Hand Axes, One Hand Maces, One Hand Swords, Quarterstaves, Quivers, Rings, Sceptres,
Spears, Staves, Talismans, Targes, Tower Shields, Traps, Two Hand Axes, Two Hand Maces, Two
Hand Swords or Wands. When something in the section is wrong, the card on your next press names it,
such as a missing field, a value of the wrong kind, or a field or class that's misspelled.

An item filter can't read a build, so `nevermore filter` writes rules into the filter you picked in
the game. Up to area level 64, or the one in your [settings](#settings), they colour the blue and
yellow weapons, off hands, jewellery and armour the build wears, with another border when there's
something to salvage, and outline white jewellery. They go between these two lines, which you add
where you want them. The rest of the filter is left alone.

```
# NEVERMORE START
# NEVERMORE END
```

The game uses the first rule that fits an item, so put the lines above any rules for the same gear. If
you wrote your own rules for the build's jewellery and armour, delete them once, then run
`nevermore filter` and reload the filter in the game's options. Keep the ones for gear the build can't
use, below the lines.

## Build

With [mise](https://mise.jdx.dev), run `mise install` and `mise run build`, then open
`nevermore.exe`. [CONTRIBUTING.md](CONTRIBUTING.md) explains how the code fits together.

## License

[MIT](LICENSE). The overlay's host started from
[roc-platform-template-zig](https://github.com/lukewilliamboswell/roc-platform-template-zig), which
has [its own license](overlay/LICENSE-roc-platform-template-zig).

This product isn't affiliated with or endorsed by Grinding Gear Games in any way.
