import pf.Overlay

import Color

## Reads the number the game draws in the top left of a stack. It's too small and too close to the
## picture for Windows to read, but each digit is always drawn exactly the same.
Digits :: [].{

	## Where the number is in a stack's square, with room for four digits.
	area : Overlay.ScreenArea -> Overlay.ScreenArea
	area = |{ left, top, .. }|
		{ left: left + 12, top: top + 10, right: left + 124, bottom: top + 50 }

	## One cell for each pixel of a screen 1600 pixels tall, which is the only size that the digits
	## are known at. On another one they don't match, so nothing is read.
	grid : { columns : U32, rows : U32 }
	grid = { columns: 56, rows: 20 }

	## A cell of a shape that has to be white, or has to be dark.
	Mark : { column : U64, row : U64, is_white : Bool }

	## The shapes in a drawing, which has them side by side with a space between. Each line is a row
	## of cells, where "#" is white and "o" is dark. Anything goes for the rest.
	shapes_in : List(Str) -> List({ width : U64, marks : List(Mark) })
	shapes_in = |drawing_rows| {
		names = (drawing_rows.first() ?? "").split_on(" ")
		names.map_with_index(
			|_, index| {
				pictured = drawing_rows.map(|line| (line.split_on(" ").get(index) ?? "").to_utf8())
				marks = pictured
					.map_with_index(
						|line, row| line.map_with_index(|mark, column| { mark, column, row }),
					)
					.join_map(|line| line.drop_if(|{ mark, .. }| mark == '.'))
					.map(|{ mark, column, row }| { column, row, is_white: mark == '#' })
				{ width: (pictured.first() ?? []).len(), marks }
			},
		)
	}

	## Whether a byte of text is a digit from 0 to 9.
	is_digit : U8 -> Bool
	is_digit = |byte| byte >= '0' and byte <= '9'

	## The number in that area, if every digit of it is certain.
	read : List(U32) -> Try(U64, [Unsure])
	read = |colors| {
		if colors.len() != columns * rows {
			return Err(Unsure)
		}
		var $number = Err(Unsure)
		var $left = 0
		while True {
			match next_digit(colors, $left) {
				Ok({ value, misfits, after }) if misfits <= most_misfits => {
					$number = Ok(($number ?? 0) * 10 + value)
					$left = after
				}

				# Something that's nearly a digit can be one that's partly covered.
				Ok(_) => {
					return Err(Unsure)
				}
				Err(NoDigit) => {
					return $number
				}
			}
		}
	}
}

rows : U64
rows = 20

## The digit that fits best within the next few columns, how much of it doesn't fit, and where to
## look for the one after it.
next_digit : List(U32), U64 -> Try({ value : U64, misfits : U64, after : U64 }, [NoDigit])
next_digit = |colors, left| {
	var $best = Err(NoDigit)
	for start in left..<(left + 5) {
		for { value, width, marks } in digits {
			if start + width <= columns {
				misfits = marks.count_if(|mark| !fits(colors, { mark, left: start }))
				least = $best.map_ok(|best| best.misfits) ?? marks.len() // 4
				if misfits < least {
					$best = Ok({ value, misfits, after: start + width - 1 })
				}
			}
		}
	}
	$best
}

Digit : { value : U64, width : U64, marks : List(Digits.Mark) }

digits : List(Digit)
digits = Digits.shapes_in(drawn).map_with_index(|{ width, marks }, value| { value, width, marks })

## The white insides of each digit are "#", and the black outline right beside them is "o". The rest
## shows what's behind the digit, or blends with it.
drawn : List(Str)
drawn = zero_to_four.map2(five_to_nine, |low, high| "${low} ${high}")

zero_to_four : List(Str)
zero_to_four = [
	"............. ........ ........... ........... ...........",
	"............. .....o.. ........... ........... ........oo.",
	"....oooooo... ...oo.o. .ooooooo... .ooooooo... .......o..o",
	"...o.#####... .oo.##.o o.#####.o.. o.#####.o.. ......o.##o",
	"..o########.. o.#####o o##.o.###o. o##.o.##.o. ......o###o",
	".o##.ooo.###o o.#####o o##o.o###o. o##o.o###o. .....o####o",
	".o##o...o###o .ooo###o .oo..o.##.o .oo..o###o. ....o.#.##o",
	"o.##o...o.##. ...o###o .....o.##o. .....o##.o. ....o#.o##o",
	"o##.o....o### ...o###o .....o###o. .....##.o.. ...o.#oo##o",
	"o##.o....o### ...o###o .....o##.o. ...o###oo.. ...o#.o.##o",
	"o##.o....o### ...o###o ....o.##o.. ...o.###.o. ..o##oo.##o",
	"o###o....o##. ...o###o ...o.##.... ....oo###o. .o.#.oo.##o",
	"o###o....o##. ...o###o ...o##o.... .....o.##.o .o##ooo.##o",
	"o.##o...o.##o ...o###o ..o##.o.... .....o.##.o .o#########",
	".o###o..o##.o ...o###o .o##oooooo. .....o.##.o o.#########",
	".o.##.oo###o. ...o###o o#########o .....o###o. .oooooo.##o",
	"..o.#####.o.. ...o##.o o########.o ..ooo.##.o. ......o.##o",
	"...oo...oo... ....ooo. .ooooooooo. oo..###.o.. ......o.##o",
	".....ooo..... ........ ........... .####.oo... ......o.##o",
	"............. ........ ........... oooooo..... .......ooo.",
]

five_to_nine : List(Str)
five_to_nine = [
	"............ .....oooooo.. ........... ...oooooo... ............",
	"............ ....o.####.o. ........... ..o.#####... ............",
	"............ ....####.##.o .oooooooooo .o.##..###o. ....oooooo..",
	"oooooooooo.. ..o###ooooo.o o.########. .o##.ooo##.o ..oo#####.o.",
	"o#########o. .o.##.o....o. .o########. .o##.o.o##.o .o.##..###o.",
	"o#########o. .o###o....... ..o....###o .o###o.o##o. .o##.ooo###o",
	"o##......oo. .o###ooooo... ...oooo##.o .o####o.#.o. o.##o..o###o",
	"o##oooooo... o.########... ......o##o. ...#####.o.. o###o..o.##.",
	"o##o........ o.####.####o. .....o.##o. ...o####.o.. o###o...o###",
	"o##oooo..... o.##oooo.##.o .....o##.o. ..o.#####.o. o###o...o###",
	"o#####.oo... o.##o...o###o ....o.##o.. .o.#.o.###.o o.##.oooo###",
	"o#######oo.. o.##.o..o###o ....o##.o.. .o##o.o.###o .o####..####",
	"oooo.####oo. o.##.o..o###o ....o##o... o.#.o..o.##. ...########.",
	"....oo####o. .o###o..o##.o ...o.#.o... o###o...o##. ...oo.oo.##o",
	".....o####o. .o.##o..o##o. ...o##o.... o.##o..o.##o .....o.o###o",
	"......o###.o ..o###oo##.o. ..o.##o.... .o###oo.##.o .......o##.o",
	"......o###.o ..o.#####.o.. ..o##.o.... .o.######.o. .oooooo###o.",
	"......o###o. ...oo...oo... .o.##o..... ..oo....oo.. o.#...###.o.",
	".....o.###o. .....ooo..... .o.#.o..... ....oooo.... .o######.o..",
	".....o####o. ............. ..ooo...... ............ ..oo..ooo...",
]

fits : List(U32), { mark : Digits.Mark, left : U64 } -> Bool
fits = |colors, { mark: { column, row, is_white }, left }| {
	color = colors.get(row * columns + left + column) ?? 0
	if (is_white) is_bright(color) else is_dark(color)
}

columns : U64
columns = 56

is_bright : U32 -> Bool
is_bright = |color| {
	{ red, green, blue } = Color.channels(color)
	[red, green, blue].all(|channel| channel >= 140)
}

is_dark : U32 -> Bool
is_dark = |color| Color.brightness(color) <= 110

## What's behind a digit can shine through at its edges. Another digit has seven times as many.
most_misfits : U64
most_misfits = 4

## A number as the game draws it, over something grey.
drawing : Str -> List(U32)
drawing = |number| {
	var $colors = List.repeat(0x808080, columns * rows)
	var $left = 1
	no_digit = { value: 0, width: 0, marks: [] }
	for digit in number.to_utf8() {
		{ width, marks, .. } = digits.get((digit - '0').to_u64()) ?? no_digit
		for { column, row, is_white } in marks {
			color = if (is_white) 0xffffff else 0x000000
			$colors = $colors.set(row * columns + $left + column, color) ?? $colors
		}
		$left = $left + width - 1
	}
	$colors
}

expect {
	numbers = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 117, 5000]
	numbers.map(|number| Digits.read(drawing(number.to_str()))) == numbers.map(|number| Ok(number))
}
expect [[], drawing("")].map(Digits.read) == [Err(Unsure), Err(Unsure)]

# Half of the 2 is covered, which mustn't make it a 1.
expect {
	half_covered = |color, index| if (index // columns >= 14) 0x101010 else color
	Digits.read(drawing("12").map_with_index(half_covered)) == Err(Unsure)
}
