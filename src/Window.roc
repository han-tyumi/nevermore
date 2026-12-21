import pf.Overlay

import Panel
import Squares

## Tells which of the game's windows is open, from the text on screen.
Window :: [].{

	## Where the top left of a window's squares is, and how many rows there are. Like text, it's
	## measured on a picture 3200 pixels tall. The squares are the size of the bag's, and as many go
	## across.
	Grid : { left : U32, top : U32, rows : U64 }

	## The squares of gear in a seller's window or the stash, if one is open. Their places are only
	## known at 16:10. A seller of random items doesn't show what they are.
	gear_grid : List({ text : Str, .. }), Panel.Width -> Try(Grid, [NoGrid])
	gear_grid = |lines, screen_width|
		match Window.purpose(lines) {
			_ if Panel.shape(screen_width) != SixteenByTen or Window.sells_random(lines) =>
				Err(NoGrid)
			Ok(Sell) => Ok({ left: 130, top: 770, rows: 11 })
			Ok(Disenchant) | Ok(Salvage) => Err(NoGrid)
			Err(NoWindow) =>
				if (Window.is_stash(lines)) Ok({ left: 700, top: 498, rows: 12 }) else Err(NoGrid)
		}

	## What a window can be for, as the verdict on an item that belongs there.
	Purpose : [Disenchant, Salvage, Sell]

	## What the open window is for, if that can be told. A tooltip can cover a window's title, so
	## the tooltip's own text counts too. The salvage bench's name is also over it in the world, so
	## its window is told by the rest of its text.
	purpose : List({ text : Str, .. }) -> Try(Purpose, [NoWindow])
	purpose = |lines| {
		shows = |known| lines.any(|line| known.any(|text| line.text.caseless_ascii_equals(text)))
		if shows(["Your Offer", "Disenchants for:"]) {
			Ok(Disenchant)
		} else if shows(["Salvage equipment items with quality or sockets"]) or lines.any(
			|line| Window.is_button(line.text, "Exit Salvage Bench"),
		) {
			Ok(Salvage)
		} else if shows(["Buy or Sell", "Buyback"]) or lines.any(
			|line| Window.is_button(
				line.text,
				"Buy Item",
			) or Window.is_button(line.text, "Sell Item"),
		) {
			Ok(Sell)
		} else {
			Err(NoWindow)
		}
	}

	## Whether the item that's pointed at is offered as a reward. Often it's one of a few.
	is_reward : List({ text : Str, .. }) -> Bool
	is_reward = |lines| lines.any(|line| Window.is_button(line.text, "Take Item"))

	## Whether a gem is being picked for a skill, from the panel that can be searched by build.
	is_picking_gem : List({ text : Str, .. }) -> Bool
	is_picking_gem = |lines|
		lines.any(|line| Window.is_button(line.text, "Search/Select Build"))

	## Whether this is the button with that name. The one to press can be read along with it, as in
	## "Y Buy Item".
	is_button : Str, Str -> Bool
	is_button = |text, name| text == name or text.ends_with(" ${name}")

	## Whether this is the window of a seller with random items.
	sells_random : List({ text : Str, .. }) -> Bool
	sells_random = |lines| lines.any(|line| line.text.caseless_ascii_equals("Obscurities"))

	## Whether a stash is open, going by the box under it that searches it.
	is_stash : List({ text : Str, .. }) -> Bool
	is_stash = |lines|
		lines.any(|line| line.text.with_ascii_lowercased().starts_with("enter keywords here"))

	## All of a grid, to read as the bag is read.
	area : Grid -> Overlay.ScreenArea
	area = |grid|
		Window.frame(grid, { column: 0, row: 0, columns: Squares.bag_columns, rows: grid.rows })

	## How many cells of a picture of all of a grid go across and down, as many to a square as in
	## the bag.
	cells : Grid -> { columns : U32, rows : U32 }
	cells = |{ rows, .. }| {
		columns: (Squares.bag_columns * Squares.cells).to_u32_wrap(),
		rows: (rows * Squares.cells).to_u32_wrap(),
	}

	## The squares of a grid that none of these areas are over.
	uncovered : Grid, List(Overlay.ScreenArea) -> List(Squares.Place)
	uncovered = |grid, covering| {
		is_under = |square, cover| {
			{ left, top, right, bottom } = Window.frame(grid, square)
			cover.left < right and left < cover.right and cover.top < bottom and top < cover.bottom
		}
		var $squares = []
		for row in 0..<grid.rows {
			for column in 0..<Squares.bag_columns {
				square = { column, row, columns: 1, rows: 1 }
				$squares = if covering.any(|cover| is_under(square, cover)) {
					$squares
				} else {
					$squares.append(square)
				}
			}
		}
		$squares
	}

	## The edges of some squares of a grid on screen.
	frame : Grid, Squares.Place -> Overlay.ScreenArea
	frame = |{ left, top, .. }, { column, row, columns, rows }| {
		square_left = left + column.to_u32_wrap() * square_size
		square_top = top + row.to_u32_wrap() * square_size
		{
			left: square_left,
			top: square_top,
			right: square_left + columns.to_u32_wrap() * square_size,
			bottom: square_top + rows.to_u32_wrap() * square_size,
		}
	}

	## Whether the game's build plan is open, where the skills to cut are.
	is_build_plan : List({ text : Str, .. }) -> Bool
	is_build_plan = |lines| lines.any(|line| line.text.caseless_ascii_equals("Build Plan"))

	## Whether the game's window with the skills in use is open.
	is_skills : List({ text : Str, .. }) -> Bool
	is_skills = |lines| lines.any(|line| line.text.starts_with("SUPPORT GEM CAPACITY"))
}

## The same as the bag's.
square_size : U32
square_size = 160

purpose_of : List(Str) -> Try(Window.Purpose, [NoWindow])
purpose_of = |texts| Window.purpose(texts.map(|text| { text, left: 0 }))

expect purpose_of(["BUY OR SELL", "LI", "Buyback", "Enter keywords here..."]) == Ok(Sell)
expect ["Y Buy Item", "Sell Item"].map(|button| purpose_of(["Enter keywords here...", button])) == [
	Ok(Sell),
	Ok(Sell),
]
expect ["X Take Item", "Y Sell Item"].map(|text| Window.is_reward([{ text, left: 0 }])) == [
	True,
	False,
]
expect ["YOUR OFFER", "DISENCHANTS FOR:"].map(|text| purpose_of([text, "ACCEPT"])) == [
	Ok(Disenchant),
	Ok(Disenchant),
]

expect ["Salvage equipment items with quality or sockets", "B Exit Salvage Bench"].map(
	|text| purpose_of(["SALVAGE BENCH", text]),
) == [Ok(Salvage), Ok(Salvage)]
expect purpose_of(["Salvage Bench"]) == Err(NoWindow)

# The way there has the name in it too.
expect ["OBSCURITIES", "Buy Obscurities"].map(|text| Window.sells_random([{ text, left: 0 }])) == [
	True,
	False,
]

# Notes a player has over the game, and the rest of what's on screen, aren't windows.
expect purpose_of([
	"INVENTORY",
	"4. Blue or yellow name? Disenchant it.",
	"5. Plain white: sell it.",
	"SALVAGE BENCH",
	"ACCEPT",
]) == Err(NoWindow)

expect {
	is_skills = |texts| Window.is_skills(texts.map(|text| { text, left: 0 }))
	screens = [
		["SKILLS", "LVL:5 BONE CAGE", "SUPPORT GEM CAPACITY:"],
		["for SKILLS, BUFF and DEBUFF information."],
	]
	screens.map(is_skills) == [True, False]
}

# The inventory has a button for the notes of the build.
expect [["BUILD PLAN", "UNEARTH"], ["INVENTORY", "R) Show Build Planner Notes"]]
	.map(|texts| Window.is_build_plan(texts.map(|text| { text, left: 0 }))) == [
	True,
	False,
]

expect [["INVENTORY", "Enter keywords here..."], ["INVENTORY"]]
	.map(|texts| Window.is_stash(texts.map(|text| { text, left: 0 }))) == [
	True,
	False,
]

# A seller's window and the stash have their gear in squares, and a seller of random items doesn't
# show it. Where they are is only known at 16:10.
expect {
	grid_of = |texts, screen_width|
		Window.gear_grid(texts.map(|text| { text, left: 0 }), Ok(screen_width)).map_ok(
			|{ top, rows, .. }| { top, rows },
		)
	seller = ["BUY OR SELL", "Enter keywords here..."]
	shown = [
		(seller, 5120),
		(seller, 5688),
		(seller.append("OBSCURITIES"), 5120),
		(["INVENTORY", "Enter keywords here..."], 5120),
		(["YOUR OFFER", "Enter keywords here..."], 5120),
		(["INVENTORY"], 5120),
	]
	shown.map(|(texts, screen_width)| grid_of(texts, screen_width)) == [
		Ok({ top: 770, rows: 11 }),
		Err(NoGrid),
		Err(NoGrid),
		Ok({ top: 498, rows: 12 }),
		Err(NoGrid),
		Err(NoGrid),
	]
}

# A square that a tooltip is partly over is left out.
expect {
	grid = { left: 130, top: 770, rows: 11 }
	tooltip = { left: 0, top: 0, right: 300, bottom: 931 }
	uncovered = Window.uncovered(grid, [tooltip])
	uncovered.len() == 11 * 12 - 2 * 2
}
expect {
	grid = { left: 130, top: 770, rows: 11 }
	tooltip = { left: 0, top: 0, right: 300, bottom: 931 }
	uncovered = Window.uncovered(grid, [tooltip])
	!uncovered.contains({ column: 1, row: 1, columns: 1, rows: 1 })
}
expect {
	grid = { left: 130, top: 770, rows: 11 }
	tooltip = { left: 0, top: 0, right: 300, bottom: 931 }
	uncovered = Window.uncovered(grid, [tooltip])
	uncovered.contains({ column: 2, row: 0, columns: 1, rows: 1 })
}
