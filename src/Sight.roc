import pf.Overlay

import Crafting
import Fixture
import Forgemark
import Gear
import GemTab
import Gems
import Item
import Kind
import Panel
import Resistances
import Resisted
import Squares
import Support
import Tooltip
import Verdict
import Window

## Makes sense of what was read from the screen, without knowing anything from before.
Sight :: [].{

	## Everything read from the screen for one press. The gear, bag and stash are empty if they
	## weren't showing. The stash is each of its slots in turn, as `Stash` compares them. If the
	## currency tab is open, the numbers on [Memory.orb_places] come after them. In the crafting
	## menu, the slots and the bag's edges are only where `Crafting` looks for the frame, and the
	## rest is empty. The squares of a seller's window or a stash tab are read like the bag's, where
	## [Window.gear_grid] says they are.
	Screen : {
		width : Panel.Width,
		lines : List(Tooltip.Line),
		slots : List(Gear.SlotPicture),
		bag : Squares.Seen,
		stash : List(Squares.Picture),
		window_squares : Squares.Picture,
	}

	## The item on the screen for picking one of its modifiers, what happens to the one that's
	## picked, and the modifiers to pick from.
	Picking : {
		effect : Forgemark.PickEffect,
		item : Try(Item, Tooltip.Problem),
		choices : List(Str),
	}

	## What a screen shows.
	Seen : {
		## The item on the screen for picking one of its modifiers, as `Crafting` finds it.
		picking : Try(Picking, [NotPicking]),
		pointed_at : Try(Item, Tooltip.Problem),

		## The worn item, which is shown next to the one that's pointed at, or is that one.
		worn : Try(Item, Tooltip.Problem),

		## The item that's pointed at, unless it's for sale.
		owned : Try(Item, Tooltip.Problem),
		price : [NotForSale, Unclear, Gold(U64)],
		gold : Try(U64, [Unclear]),

		## The random item that's pointed at, which is for sale without showing its stats.
		random_item : Try(Tooltip.Random, [NotRandom]),
		usable_orb : Try(Str, [NoOrb]),

		## The orbs that the game says can't be used on the item in the crafting menu.
		refused_orbs : List(Verdict.Orb),

		## The skill gem pointed at in the build plan, or where an uncut gem is spent.
		planned_gem : Try(Tooltip.SkillGem, [NoGem]),

		## The skills that the uncut gem being spent can level, with the one pointed at first.
		gem_offers : List(Gems.Offer),

		## The screen where a support is picked for a skill, if one is pointed at there.
		support_to_pick : Try(Support.Screen, [NoSupport]),

		## Where the item is that the crafting menu is open for.
		crafting_on : Try(Crafting.Target, [NotCrafting]),

		## What the open window is for, as `Window` says it.
		purpose : Try(Window.Purpose, [NoWindow]),
		sells_random : Bool,
		is_reward : Bool,
		is_stash_open : Bool,
		is_skills_open : Bool,

		## The rows of the skills window, if it's open.
		skill_rows : List(Gems.Row),

		## How many supports there's room for, if the skills window is open.
		support_room : Support.Room,

		## The headings of the stash's gem tab and the gem that's pointed at in it, if it's open.
		gem_tab :
			Try(
				{ listing : GemTab.Listing, pointed_at : Try(GemTab.Gem, [NoGem]) },
				[NotOpen],
			),

		## The gem that's pointed at in the bag.
		gem_in_bag : Try(GemTab.Gem, [NoGem]),
		is_salvage_bench_near : Bool,
		is_gear_shown : Bool,

		## Whether an item was picked up and isn't put down yet.
		is_holding_item : Bool,

		## Where tooltips could be over something.
		covered : List(Overlay.ScreenArea),

		## Where the gear slots are that nothing covers, if the gear is showing.
		gear_frames : List({ slot : Kind.Slot, frame : Overlay.ScreenArea }),

		## Whether a tooltip is over any of the gear slots or the bag.
		is_panel_covered : Bool,

		## The gear, without what something on screen makes look different.
		gear : List(Gear.SlotPicture),

		## The gear slots that a tooltip could reach.
		near_tooltip : List(Kind.Slot),

		## The bag, without what's under text.
		bag : Squares.Seen,
		free_squares : U64,
		place_in_bag : Try(Squares.Place, [NotInBag]),
		panel_side : Try(U32, [UnknownShape]),
		stash : List(Squares.Picture),

		## The squares of a seller's window or a stash tab, and the ones nothing could be over.
		in_window :
			Try(
				{ grid : Window.Grid, squares : Squares.Picture, uncovered : List(Squares.Place) },
				[NoGrid],
			),

		## The resistances, if the character screen is open.
		resistances : Try(Resisted.Known, [NotShown]),
	}

	## Makes sense of one look at the screen.
	of : Screen -> Seen
	of = |{ width, lines, slots, bag, stash, window_squares }| {
		panel_side = Panel.side(width)
		tooltips = Tooltip.read(lines)
		pointed_at = item_in(tooltips.pointed_at)
		worn = item_in(tooltips.worn)
		purpose = Window.purpose(lines)
		planned_gem = match Tooltip.gem(lines) {
			Ok(gem) if gem.can_level or Window.is_build_plan(lines) => Ok(gem)
			_ => Err(NoGem)
		}
		is_gear_shown = panel_side.map_ok(|side| Gear.is_shown(lines, side)) ?? False
		covered = Tooltip.covered_areas(lines)
		crafting_on =
			if Crafting.is_open(lines) {
				Ok(Crafting.target({ sides: slots, lines_in_bag: bag.edges }))
			} else {
				Err(NotCrafting)
			}

		is_holding_item = lines.any(|line| line.text.ends_with("Return Item"))

		# Disenchanting and salvaging grey the gear out, which hides what's worn. The slots an item
		# fits in are lit up while it's held.
		is_greyed_out = match purpose {
			Ok(Disenchant) | Ok(Salvage) => True
			Ok(Sell) | Err(NoWindow) => False
		}
		is_gear_recoloured = is_greyed_out or crafting_on.is_ok() or is_holding_item
		gear =
			if is_gear_recoloured {
				[]
			} else if pointed_at == Err(NoTooltip) {
				slots
			} else {
				Gear.without_empty(slots)
			}
		near_tooltips = |side| Gear.slots_near(Tooltip.boxes(lines), side)
		without_text = |side| Squares.without_text(bag, { lines, panel_side: side })

		# Comparing an item for sale can leave just the worn one to read.
		price = if (pointed_at.is_ok() and pointed_at == worn) NotForSale else Tooltip.price(lines)
		place_in_bag = if (worn.is_ok()) Err(NotInBag) else Squares.pointed_at(bag)

		# The square isn't always found while the cursor slides to it, but a controller's hints say
		# that the item can be stashed.
		is_in_bag = place_in_bag.is_ok() or lines.any(|line| line.text.ends_with("Y Stash"))
		gem = match pointed_at {
			Ok(item) => GemTab.gem_in(item).map_err(|_| NoGem)
			Err(_) => Err(NoGem)
		}
		{
			picking: Crafting.picking(lines).map_ok(
				|{ effect, item, choices }| { effect, item: item_in(item), choices },
			),
			pointed_at,
			worn,
			owned: if (price == NotForSale) pointed_at else Err(NoTooltip),
			price,
			gold: panel_side.map_ok(|side| Gear.gold(lines, side)) ?? Err(Unclear),
			random_item: Tooltip.random_item(lines),
			usable_orb: Crafting.usable_orb(lines),
			refused_orbs: Crafting.refused_orbs(lines),
			crafting_on,
			planned_gem,
			gem_offers: match planned_gem {
				Ok({ name, level: to, can_level, .. }) => {
					pointed = if (can_level) [{ name, to }] else []
					pointed.concat(Gems.offers_in(lines))
				}
				Err(NoGem) => []
			},
			support_to_pick: match pointed_at {
				Ok({ class: SupportGems, .. }) if Window.is_picking_gem(lines) =>
					Ok(Gems.picking_screen(lines))
				_ => Err(NoSupport)
			},
			purpose,
			sells_random: Window.sells_random(lines),
			is_reward: Window.is_reward(lines),
			is_stash_open: Window.is_stash(lines),
			is_skills_open: Window.is_skills(lines),
			skill_rows: if (Window.is_skills(lines)) Gems.rows_in(lines) else [],
			support_room: Gems.support_room_in(lines),
			gem_tab: GemTab.read(lines).map_ok(
				|listing| { listing, pointed_at: if (is_in_bag) Err(NoGem) else gem },
			),
			gem_in_bag: if (is_in_bag) gem else Err(NoGem),
			is_salvage_bench_near: lines.any(is_salvage_bench),
			is_gear_shown,
			is_holding_item,
			covered,
			gear_frames: match panel_side {
				Ok(side) if is_gear_shown => Gear.visible_slots(side, covered).map(
					|{ slot, frame, .. }| { slot, frame },
				)
				_ => []
			},
			is_panel_covered: panel_side.map_ok(|side| covers_panel(Tooltip.boxes(lines), side))
				?? False,
			gear,
			near_tooltip: panel_side.map_ok(near_tooltips) ?? [],
			bag: panel_side.map_ok(without_text) ?? bag,
			free_squares: Squares.count_free(bag),
			place_in_bag,
			panel_side,
			stash,
			in_window: Window.gear_grid(lines, width).map_ok(
				|grid| {
					grid,
					squares: window_squares,
					uncovered: Window.uncovered(grid, covered),
				},
			),
			resistances: Resistances.read(lines),
		}
	}

	## What's read from a screen that has no text, or can't be read.
	unreadable : Screen
	unreadable = {
		width: Err(UnknownLayout),
		lines: [],
		slots: [],
		bag: Squares.hidden,
		stash: [],
		window_squares: [],
	}
}

covers_panel : List(Overlay.ScreenArea), U32 -> Bool
covers_panel = |boxes, panel_side| {
	uncovered = |areas| Gear.visible_slots(panel_side, areas).len()
	uncovered(boxes) < uncovered([]) or Squares.is_under(boxes, panel_side)
}

item_in : Try(Str, Tooltip.Problem) -> Try(Item, Tooltip.Problem)
item_in = |tooltip|
	match tooltip {
		Ok(text) => Item.parse(text).map_err(|_| Unclear)
		Err(problem) => Err(problem)
	}

## The name over the bench. It's taken to show only once the bench can be used.
is_salvage_bench : Tooltip.Line -> Bool
is_salvage_bench = |line| line.text.caseless_ascii_equals("Salvage Bench")

## An item in the stash pointed at beside the panel, with its name this far from the left.
beside_panel : { left : U32, top : U32 } -> Sight.Seen
beside_panel = |{ left, top }| {
	line = |text, { down, width }| {
		text,
		left,
		top: top + down,
		right: left + width,
		bottom: top + down + 48,
		color: 0xc9c9c9,
	}
	Sight.of({
		..Sight.unreadable,
		width: Ok(5120),
		lines: [
			line("SANCTUARY SWORD", { down: 0, width: 546 }),
			line("ONE HAND SWORD", { down: 113, width: 546 }),
			line("ATTACKS PER SECOND: 1.45", { down: 180, width: 546 }),
		],
	})
}

# A tooltip that ends beside the panel covers nothing in it, and one further right covers gear or
# the bag, depending on how far down it is. Text in the panel, such as the gold, doesn't count.
expect [
	beside_panel({ left: 1868, top: 920 }),
	beside_panel({ left: 2400, top: 920 }),
	beside_panel({ left: 2400, top: 2000 }),
	beside_panel({ left: 1868, top: 2000 }),
].map(|seen| seen.is_panel_covered) == [False, True, True, False]
expect {
	gold = { text: "3,300", left: 3981, top: 2832, right: 4106, bottom: 2874, color: 0xc7ac58 }
	!Sight.of({ ..Sight.unreadable, width: Ok(5120), lines: [gold] }).is_panel_covered
}

# While a support is picked, where a name is tells the skill it's for, and its colour tells what
# can't be made.
expect {
	seen_with = |text|
		Sight.of({ ..Sight.unreadable, width: Ok(5120), lines: Fixture.lines(text) })
			.support_to_pick
	elsewhere = Fixture.picking_support.replace_each("Search/Select Build", "Back")
	[Fixture.picking_support, elsewhere].map(seen_with) == [
		Ok({ titles: ["BONESTORM"], greyed: ["BRUTALITY II", "SUPPORT REQUIREMENTS:"] }),
		Err(NoSupport),
	]
}

# The gear's slots are only framed while the gear can be seen.
expect Sight.of({ ..Sight.unreadable, width: Ok(5120) }).gear_frames == []

# Windows that grey the gear out hide whether it has changed. A seller's doesn't.
expect ["Disenchants for:", "Exit Salvage Bench", "Buyback"].map(
	|text| {
		line = { text, left: 0, top: 0, right: 500, bottom: 48, color: 0xc9c9c9 }
		belt = { slot: Belt, picture: List.repeat(0x606060, 36) }
		Sight.of({ ..Sight.unreadable, lines: [line], slots: [belt] }).gear.len()
	},
) == [0, 0, 1]

## The gem pointed at in the stash's gem tab and the one in the bag, for these lines and bag.
gems_pointed_at :
	Str,
	Squares.Seen -> {
		in_tab : Try(Try(GemTab.Gem, [NoGem]), [NotOpen]),
		in_bag : Try(GemTab.Gem, [NoGem]),
	}
gems_pointed_at = |rows, bag| {
	{ gem_tab, gem_in_bag, .. } = Sight.of({
		..Sight.unreadable,
		width: Ok(5120),
		lines: Fixture.lines(rows),
		bag,
	})
	{ in_tab: gem_tab.map_ok(|{ pointed_at, .. }| pointed_at), in_bag: gem_in_bag }
}

# A gem that's pointed at while the gem tab is open is in the tab, unless its square in the bag is
# found or the game offers to stash it.
expect {
	in_tab = Fixture.pointed_in_gem_tab
	pointed_square = Fixture.bag_in(Fixture.linen_belt)
	[
		gems_pointed_at(in_tab, Squares.hidden),
		gems_pointed_at(in_tab, pointed_square),
		gems_pointed_at(in_tab.replace_each("Y Unstash", "Y Stash"), Squares.hidden),
		gems_pointed_at(Fixture.gem_tab_lines, Squares.hidden),
		gems_pointed_at(in_tab.replace_each("RESERVE", ""), Squares.hidden),
	] == [
		{ in_tab: Ok(Ok(UncutSkill(4))), in_bag: Err(NoGem) },
		{ in_tab: Ok(Err(NoGem)), in_bag: Ok(UncutSkill(4)) },
		{ in_tab: Ok(Err(NoGem)), in_bag: Ok(UncutSkill(4)) },
		{ in_tab: Ok(Err(NoGem)), in_bag: Err(NoGem) },
		{ in_tab: Err(NotOpen), in_bag: Err(NoGem) },
	]
}
