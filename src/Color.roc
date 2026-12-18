## A colour on screen, written as 0xRRGGBB.
Color :: [].{
	Channels : { red : U32, green : U32, blue : U32 }

	channels : U32 -> Channels
	channels = |color| { red: color // 0x10000, green: color // 0x100 % 0x100, blue: color % 0x100 }

	## How bright the brightest of red, green and blue is.
	brightness : U32 -> U32
	brightness = |color| {
		{ red, green, blue } = Color.channels(color)
		U32.max(red, U32.max(green, blue))
	}
}

expect Color.channels(0x0a141e) == { red: 10, green: 20, blue: 30 }
expect [0x0a141e, 0x1e140a, 0x141e0a].map(Color.brightness) == [30, 30, 30]
