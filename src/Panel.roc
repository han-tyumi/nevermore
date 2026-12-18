## Where the game puts the gear and the bag when it's played with a controller. Like text, it's
## measured on a picture 3200 pixels tall.
Panel :: [].{

	## The shape of a screen, by its width. Others are unknown.
	Shape : [SixteenByTen, SixteenByNine, Unknown]

	## How wide a screen is, unless it's laid out in a way that isn't known however wide it is, as
	## without a controller.
	Width : Try(U32, [UnknownLayout])

	## The shape of a screen this wide. Only the ones that screenshots have shown are known.
	shape : Width -> Shape
	shape = |screen_width| {
		is_about = |shown_width|
			screen_width.map_ok(|width| width.abs_diff(shown_width) <= rounding) ?? False
		if is_about(5120) {
			SixteenByTen
		} else if is_about(5688) {
			SixteenByNine
		} else {
			Unknown
		}
	}

	## How far the panel's right side is from the left of the screen. Everything in the panel is
	## measured from there. On a screen of an unknown shape, nothing is looked for in it.
	side : Width -> Try(U32, [UnknownShape])
	side = |screen_width| {
		width = screen_width ? |_| UnknownShape
		match Panel.shape(screen_width) {
			SixteenByTen => Ok(width)
			SixteenByNine => Ok(width - 220)
			Unknown => Err(UnknownShape)
		}
	}
}

## Screens such as 1366x768 aren't quite 16:9.
rounding : U32
rounding = 4

# 16:10, 16:9, 1366x768, 21:9 and 3:2.
expect [5120, 5688, 5691, 7644, 4800].map(|width| Panel.side(Ok(width))) == [
	Ok(5120),
	Ok(5468),
	Ok(5471),
	Err(UnknownShape),
	Err(UnknownShape),
]
expect Panel.side(Err(UnknownLayout)) == Err(UnknownShape)
expect Panel.shape(Err(UnknownLayout)) == Unknown
