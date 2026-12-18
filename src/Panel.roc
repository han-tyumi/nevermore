## Where the game puts the gear and the bag when it's played with a controller. Like text, it's
## measured on a picture 3200 pixels tall.
Panel :: [].{

	## The shape of a screen, by its width. Others are unknown.
	Shape : [SixteenByTen, SixteenByNine, Unknown]

	## Stands for a screen that isn't laid out in a way that's known, however wide it is.
	unknown_width : U32
	unknown_width = 0

	## The shape of a screen this wide. Only the ones that screenshots have shown are known.
	shape : U32 -> Shape
	shape = |screen_width|
		if screen_width.abs_diff(5120) <= rounding {
			SixteenByTen
		} else if screen_width.abs_diff(5688) <= rounding {
			SixteenByNine
		} else {
			Unknown
		}

	## How far the panel's right side is from the left of the screen. Everything in the panel is
	## measured from there. On a screen of an unknown shape, nothing is looked for in it.
	side : U32 -> Try(U32, [UnknownShape])
	side = |screen_width|
		match Panel.shape(screen_width) {
			SixteenByTen => Ok(screen_width)
			SixteenByNine => Ok(screen_width - 220)
			Unknown => Err(UnknownShape)
		}
}

## Screens such as 1366x768 aren't quite 16:9.
rounding : U32
rounding = 4

# 16:10, 16:9, 1366x768, 21:9 and 3:2.
expect [5120, 5688, 5691, 7644, 4800, Panel.unknown_width].map(Panel.side) == [
	Ok(5120),
	Ok(5468),
	Ok(5471),
	Err(UnknownShape),
	Err(UnknownShape),
	Err(UnknownShape),
]
