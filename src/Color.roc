## A colour on screen, written as 0xRRGGBB.
Color :: [].{

	## How bright the brightest of red, green and blue is.
	brightness : U32 -> U32
	brightness = |color| {
		{ red, green, blue } = Color.channels(color)
		red.max(green.max(blue))
	}

	## A colour on screen split into its parts, each from 0 to 255.
	Channels : { red : U32, green : U32, blue : U32 }

	## Splits a colour such as 0xcd5aff.
	channels : U32 -> Channels
	channels = |color| { red: color // 0x10000, green: color // 0x100 % 0x100, blue: color % 0x100 }
}

expect Color.channels(0x0a141e) == { red: 10, green: 20, blue: 30 }
expect [0x0a141e, 0x1e140a, 0x141e0a].map(Color.brightness) == [30, 30, 30]
