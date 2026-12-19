import pf.Overlay

import Color
import Digits

## Reads a percentage that the game writes in its own letters on something dark, such as "18%" over
## the icon of a resistance. Windows misses most of those, but a letter is always drawn the same.
Percent :: [].{

	## Where a percentage is, with room for "-120%" around the middle. It starts at an even number,
	## so that each cell is one pixel.
	area : { middle : U32, top : U32 } -> Overlay.ScreenArea
	area = |around| {
		left = around.middle.minus_saturated(96) // 2 * 2
		top = around.top // 2 * 2
		{ left, top, right: left + 192, bottom: top + 64 }
	}

	## One cell for each pixel of a screen 1600 pixels tall, which is the only size that the letters
	## are known at. On another one they don't match, so nothing is read.
	grid : { columns : U32, rows : U32 }
	grid = { columns: 96, rows: 32 }

	## The percentage in that area, if every letter of it is certain and nothing else is there. It
	## can have any colour.
	read : List(U32) -> Try(I64, [Unsure])
	read = |colors| {
		lit = lit_cells(colors)

		# The "%" reaches as high as any digit, so the first lit row is the top of the letters.
		top = lit.find_first_index(|is_lit| is_lit).map_ok(|cell| cell // columns) ? |_| Unsure
		every_row = (0..<rows).iter() |> List.from_iter
		lit_columns = (0..<columns)
			.iter()
			.keep_if(|column| every_row.any(|row| is_lit_at(lit, { column, row })))
			|> List.from_iter
		first = lit_columns.first() ? |_| Unsure
		last = lit_columns.last() ? |_| Unsure
		if (first + last).abs_diff(both_ends) > most_off_center {
			return Err(Unsure)
		}
		var $text = ""
		var $after = first
		while !$text.ends_with("%") {
			start = lit_columns.find_first(|column| column >= $after) ? |_| Unsure
			if start > $after + most_apart {
				return Err(Unsure)
			}
			{ name, after } = letter_at(lit, { start, top })?
			$text = $text.concat(name)
			$after = after
		}
		if last >= $after {
			return Err(Unsure)
		}
		I64.from_str($text.drop_suffix("%")).map_err(|_| Unsure)
	}
}

rows : U64
rows = 32

## Whether each cell is at least half as bright as the brightest one, whatever its colour.
lit_cells : List(U32) -> List(Bool)
lit_cells = |colors| {
	brightness = colors.map(Color.brightness)
	brightest = brightness.max() ?? 0
	brightness.map(|cell| cell * 2 > brightest)
}

## The first and last lit column added up, for a number in the middle of the area. Their middle is
## about one pixel right of the icon's.
both_ends : U64
both_ends = 98

## How far from that they can be. Without its first digit or minus, a number is off by at least 9.
most_off_center : U64
most_off_center = 5

## The most columns between two letters. A digit in between would take 9 of them.
most_apart : U64
most_apart = 5

## The letter that starts at a column, if all of it fits, and the column after it. Its first column
## can be too faint to be lit.
letter_at :
	List(Bool), { start : U64, top : U64 } -> Try({ name : Str, after : U64 }, [Unsure])
letter_at = |lit, { start, top }| {
	for left in [start, start.minus_saturated(1)] {
		for { name, width, marks } in letters {
			fits = |{ column, row, is_white }|
				is_lit_at(lit, { column: left + column, row: top + row }) == is_white
			if marks.all(fits) {
				return Ok({ name, after: left + width })
			}
		}
	}
	Err(Unsure)
}

is_lit_at : List(Bool), { column : U64, row : U64 } -> Bool
is_lit_at = |lit, { column, row }| lit.get(row * columns + column) ?? False

columns : U64
columns = 96

Letter : { name : Str, width : U64, marks : List(Digits.Mark) }

letters : List(Letter)
letters = [
	Digits.shapes_in(zero_to_four),
	Digits.shapes_in(five_to_nine),
	Digits.shapes_in(minus_and_percent),
]
	.join()
	.map2(
		["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "-", "%"],
		|{ width, marks }, name| { name, width, marks },
	)

## Each letter from the top of the "%" down to the lowest tail. The minus is the game's hyphen, as
## in "low-level", because no resistance below 0 has been seen.
zero_to_four : List(Str)
zero_to_four = [
	"oooooooooooooo ooooooo ooooooooooo oooooooooooo ooooooooooooo",
	"oooooooooooooo ooooooo ooooooooooo oooooooooooo ooooooooooooo",
	"oooooooooooooo ooooooo ooooooooooo oooooooooooo ooooooooooooo",
	"oooo.######ooo ooo.##. o.######.oo oo#######ooo ooooooo###ooo",
	"ooo#########oo o###### #########.o o#########oo oooooo.###ooo",
	"oo###.oo.####o .###### ###ooo####o o###ooo####o ooooo.####ooo",
	"o.##.oooo.###. o#oo### ##.oooo###o o##.ooo.###o ooooo#####ooo",
	"o###oooooo#### oooo### ooooooo###o ooooooo.###o oooo##.###ooo",
	".##.oooooo.### oooo### ooooooo###o ooooooo###.o oooo##o###ooo",
	".##oooooooo### oooo### ooooooo###o oooooo.##.oo ooo##.o###ooo",
	"###oooooooo### oooo### oooooo###.o ooooo###.ooo oo.##oo###ooo",
	"###oooooooo### oooo### oooooo###oo oooo.####.oo oo##.oo###ooo",
	"###oooooooo### oooo### ooooo###ooo oooooo#####o o.##ooo###ooo",
	"###.ooooooo### oooo### oooo.##.ooo ooooooo####o o##.ooo###ooo",
	"####ooooooo### oooo### oooo##.oooo oooooooo###. .##oooo###ooo",
	".###ooooooo### oooo### ooo###ooooo oooooooo###. #############",
	"o###.ooooo###o oooo### oo###oooooo oooooooo###. #############",
	"o####oooo.##.o oooo### o##.oooooo. oooooooo###o .......###.oo",
	"oo####..####oo oooo### ########### ooooooo####o ooooooo###ooo",
	"ooo#######.ooo oooo### ########### oooooo####oo ooooooo###ooo",
	"ooooo.#..ooooo ooooooo ooooooooooo oooo.####ooo ooooooo###ooo",
	"oooooooooooooo ooooooo ooooooooooo .######.oooo ooooooo###ooo",
	"oooooooooooooo ooooooo ooooooooooo o.#..ooooooo ooooooo###ooo",
]

five_to_nine : List(Str)
five_to_nine = [
	"ooooooooooo oooooo....ooo ooooooooooo oooo....oooo ooooooooooooo",
	"ooooooooooo oooo#######.o ooooooooooo oo#######.oo ooooooooooooo",
	"ooooooooooo ooo####..###o ooooooooooo o###.o.###oo ooooooooooooo",
	"o#########o oo###.ooooo#o ########### .##.oooo###o oooo######ooo",
	"o#########o o####oooooooo ########### ###ooooo###o oo.########oo",
	"o##......oo o###ooooooooo o#########o ###.oooo##.o oo###ooo####o",
	"o##oooooooo .###ooooooooo ooooooo###o ####oooo##oo o###ooooo###o",
	"o##oooooooo ###.ooooooooo oooooo.##oo o####.o##.oo o###ooooo###.",
	"o##oooooooo ###o######ooo oooooo###oo o.######.ooo .###ooooo####",
	"o#####.oooo ###########oo oooooo##.oo oo.#####oooo .###ooooo.###",
	"o#######ooo ###ooooo####o ooooo###ooo oo.######ooo .###oooooo###",
	"oooo.####oo ###ooooo.###o ooooo###ooo o.##o#####oo .###oooooo###",
	"oooooo####o ###oooooo###o oooo.##oooo .##ooo#####o o####ooooo###",
	"oooooo.###o ###oooooo###. oooo###oooo ##.oooo.###. o.####..#####",
	"ooooooo###. ###.ooooo###o ooo.##ooooo ##oooooo#### oo#######.###",
	"ooooooo###. ####ooooo###o ooo###ooooo ##oooooo.### oooo...oo.###",
	"ooooooo###o .###ooooo###o ooo##.ooooo ##.ooooo.##. ooooooooo###.",
	"oooooo.###o o###.ooo.##oo oo###oooooo ###ooooo###o ooooooooo###o",
	"oooooo####o o.####..##.oo oo##.oooooo .###..####.o oooooooo.###o",
	"ooooo####oo oo.######.ooo o.##ooooooo o.#######ooo o.oooooo###oo",
	"ooo.####ooo oooo....ooooo o###ooooooo ooo....ooooo o##.oo####.oo",
	"######.oooo ooooooooooooo ###oooooooo oooooooooooo o########.ooo",
	"o##.ooooooo ooooooooooooo .#ooooooooo oooooooooooo oo.#####ooooo",
]

minus_and_percent : List(Str)
minus_and_percent = [
	"oooooooo ooo###.oooooooo##ooo",
	"oooooooo o#######oooooo###ooo",
	"oooooooo .##oo.##.ooooo##.ooo",
	"oooooooo ##oooo###oooo###oooo",
	"oooooooo ##oooo.##ooo.##ooooo",
	"oooooooo ##oooo.##ooo##oooooo",
	"oooooooo ##oooo.##oo##.oooooo",
	"oooooooo ##.ooo##.o.##ooooooo",
	"oooooooo .##.o.##oo##oooooooo",
	"oooooooo o#####.oo##.oooooooo",
	"oooooooo ooo..ooo.##ooo...ooo",
	"oooooooo oooooooo##oo.#####.o",
	".####### ooooooo##.o.##oo###o",
	".######o oooooo###oo##oooo###",
	"oooooooo ooooo.##oo.##oooo###",
	"oooooooo ooooo##.oo.##oooo.##",
	"oooooooo oooo###ooo.##oooo.##",
	"oooooooo ooo.##ooooo##.ooo##.",
	"oooooooo ooo##.ooooo###oo.##o",
	"oooooooo oo###ooooooo######oo",
	"oooooooo ooooooooooooo...oooo",
	"oooooooo oooooooooooooooooooo",
	"oooooooo oooooooooooooooooooo",
]

# The area is around the middle, and each cell is a whole pixel even if the text was found at an odd
# place.
expect [{ middle: 241, top: 1320 }, { middle: 243, top: 1321 }].map(Percent.area) == [
	{ left: 144, top: 1320, right: 336, bottom: 1384 },
	{ left: 146, top: 1320, right: 338, bottom: 1384 },
]

## What the game drew for a resistance of 28%. Each digit or letter is the brightness of a pixel,
## from 4 to d.
drawn_by_game : List(Str)
drawn_by_game = [
	"...................7776..........8995........98.......",
	".................9cddddb6......8ccbdd8......8db.......",
	"................adc7.6bdc.....7d9..6cd7.....cd6.......",
	"..7bcddca5.....7dd5....cd8....bd....9da....ad9........",
	".8ddb9addc6....9dd.....bd9....db....7db...7db.........",
	".bdb...9ddb....9dd5....bd7....dc....7db...cc..........",
	".8b7....ddd....9ddc....cc.....dd....7da..ad7..........",
	"........cdd.....cddc5.ac6.....cd7...9d5.7da...........",
	"........cdc.....6cddcbc6......7dc6.7c9..cc............",
	"........dda......6cddda........9cddc7..ad6............",
	".......8dd5......6bcdddc.........75...7d9...777.......",
	".......cda......6ca.adddc.............cc..7cccdc6.....",
	"......9dc......5cb...8dddb...........bc6.7d9..8dc.....",
	".....6cc6......ad7....7ddd7.........9d9..cc....ad9....",
	".....cd7.......cd......9dd9........5cb..5db....8da....",
	"....bd8........dd......7dd9........cc5..7db....7da....",
	"...ac8.........dd6.....7dd6.......9d9...7dc....7d9....",
	"..ac6......5...cdb.....cdc.......6db.....dd5...ad5....",
	".adddddddddd...7ddb778cdc5.......cc5.....adb..7d9.....",
	".bddddddddc8....7cddddda........ad9.......bdccc9......",
	"..................6777.....................677........",
	"......................................................",
	"......................................................",
]

expect {
	shade_at = |column, row| {
		byte = drawn_by_game.get(row - 9).map_ok(|line| line.to_utf8().get(column - 24) ?? '.')
		match byte ?? '.' {
			'.' => 0
			digit if Digits.is_digit(digit) => (digit - '0').to_u32()
			letter => (letter - 'a').to_u32() + 10
		}
	}
	colors = List.repeat({}, columns * rows).map_with_index(
		|_, cell| {
			column = cell % columns
			row = cell // columns
			if (column < 24 or row < 9) 0x101010 else shade_at(column, row) * 0x101010
		},
	)
	Percent.read(colors) == Ok(28)
}

## A text in the game's letters, in the middle of the area, on something nearly black.
drawing : Str, { color : U32 } -> List(U32)
drawing = |text, { color }| {
	written = text.to_utf8().keep_oks(
		|byte| letters.find_first(|letter| letter.name.to_utf8() == [byte]),
	)
	width = written.map(|letter| letter.width + 2).sum()
	var $colors = List.repeat(0x101010, columns * rows)
	var $left = (columns + 2 - width) // 2 + 1
	for letter in written {
		for { column, row, is_white } in letter.marks {
			if is_white {
				cell = (row + 4) * columns + $left + column
				$colors = $colors.set(cell, color) ?? $colors
			}
		}
		$left = $left + letter.width + 2
	}
	$colors
}

pale : { color : U32 }
pale = { color: 0xd2d0c6 }

# One to three digits, with each of the ten, and below 0.
expect {
	percents = [0, 6, 7, 10, 16, 23, 45, 75, 89, 100, 118, -5, -30, -60, -112]
	read = percents.map(|percent| Percent.read(drawing("${percent.to_str()}%", pale)))
	read == percents.map(|percent| Ok(percent))
}

# Any colour will do, as long as it stands out.
expect {
	red_blue_and_dim = [{ color: 0xff2020 }, { color: 0x4040ff }, { color: 0x605038 }]
	read = red_blue_and_dim.map(|color| Percent.read(drawing("-18%", color)))
	read == [Ok(-18), Ok(-18), Ok(-18)]
}

# Nothing is there, the area is off the screen, or it isn't a percentage.
expect Percent.read([]) == Err(Unsure)
expect ["", "18", "%", "-%", "1-8%", "18%6", "18%%"].map(
	|text| Percent.read(drawing(text, pale)),
) == List.repeat(Err(Unsure), 7)

## The number with some of its columns hidden by something dark.
hidden : Str, (U64 -> Bool) -> List(U32)
hidden = |text, is_hidden|
	drawing(text, pale).map_with_index(
		|color, cell| if (is_hidden(cell % columns)) 0x101010 else color,
	)

# With its first digit or minus hidden, what's left isn't in the middle. With another one hidden,
# there's a gap.
expect Percent.read(hidden("18%", |column| column < 36)) == Err(Unsure)
expect Percent.read(hidden("-30%", |column| column < 30)) == Err(Unsure)
expect Percent.read(hidden("110%", |column| column >= 30 and column < 38)) == Err(Unsure)

# Something lighter behind it doesn't matter.
expect {
	lighter = drawing("10%", pale).map(|color| if (color == pale.color) color else 0x505050)
	Percent.read(lighter) == Ok(10)
}

# Half of the 8 is hidden, or a pixel of it isn't lit, or one is lit inside the 0.
expect Percent.read(hidden("8%", |column| column < 37)) == Err(Unsure)
expect {
	colors = drawing("8%", pale)
	bright = colors.find_first_index(|color| color == pale.color)?
	Percent.read(colors.set(bright, 0x101010)?) == Err(Unsure)
}
expect {
	inside = (4 + 10) * columns + 38
	Percent.read(drawing("0%", pale).set(inside, pale.color)?) == Err(Unsure)
}
