import Color

## How the item filter and the cards look, as far as someone can change it in settings.json.
Look :: [].{

	## Colours are written as 0xRRGGBB. The game only knows its own names for the colour of an
	## effect and of a map icon, and the label's background is its own choice, so those stay
	## separate. Everything else follows from these.
	Choices : {
		## Gear worth trying, on the label's border, the card and the outlines in the bag.
		try_color : U32,

		## Gear worth trying, that can be salvaged if it's no use, the same way.
		salvage_color : U32,

		## The border of the outline around white jewellery.
		white_jewellery_color : U32,

		## The background of the label of gear worth trying.
		background_color : U32,

		## One of the game's names for colours, for the beam of light and the map icon.
		marker_color : Str,
		shows_beams : Bool,
		shows_map_icons : Bool,

		## The game's number for the sound of the best finds.
		sound : Try(U64, [Silent]),
		volume : U64,

		## The sizes of the labels of yellow gear with a high tier, other yellow gear, and blue
		## gear.
		high_tier_size : U64,
		yellow_size : U64,
		blue_size : U64,

		## Later on, the rest of the filter takes over.
		last_area_level : U64,

		## Whether the cards count the outlines of each colour and say what they're for.
		shows_color_key : Bool,
	}

	## The look when settings.json doesn't choose one.
	defaults : Choices
	defaults = {
		try_color: 0xcd5aff,
		salvage_color: 0x46dc5f,
		white_jewellery_color: 0x9646be,
		background_color: 0x3e005c,
		marker_color: "Purple",
		shows_beams: True,
		shows_map_icons: True,
		sound: Ok(3),
		volume: 300,
		high_tier_size: 45,
		yellow_size: 43,
		blue_size: 39,
		last_area_level: 64,
		shows_color_key: True,
	}

	## A range of numbers the game accepts.
	Limit : { least : U64, most : U64 }

	## The label sizes settings.json may choose, which the game allows.
	size_limit : Limit
	size_limit = { least: 18, most: 45 }

	## The game's sounds settings.json may choose, by number, and 0 for none.
	sound_limit : Limit
	sound_limit = { least: 0, most: 16 }

	## How loud settings.json may make a sound, in percent.
	volume_limit : Limit
	volume_limit = { least: 1, most: 300 }

	## The area levels settings.json may give.
	area_level_limit : Limit
	area_level_limit = { least: 1, most: 100 }

	## Finds the game's name for a colour, however it's written.
	named_color : Str -> Try(Str, [NotNamed])
	named_color = |text|
		named_colors.find_first(|name| name.caseless_ascii_equals(text)).map_err(|_| NotNamed)

	## Reads a colour written like "#CD5AFF".
	color_from : Str -> Try(U32, [NotAColor])
	color_from = |text| {
		digits = text.drop_prefix("#").to_utf8()
		if !text.starts_with("#") or digits.len() != 6 {
			return Err(NotAColor)
		}
		var $color = 0.U32
		for digit in digits {
			$color = $color * 16 + digit_value(digit)?
		}
		Ok($color)
	}

	## Writes a colour like "#CD5AFF".
	color_text : U32 -> Str
	color_text = |color| {
		digit = |place| hex_digits.get((color // place % 16).to_u64()) ?? ""
		"#${[0x100000, 0x10000, 0x1000, 0x100, 0x10, 1].map(digit) |> Str.join_with("")}"
	}

	## A colour the way the filter writes it, as red, green and blue from 0 to 255.
	in_filter : U32 -> Str
	in_filter = |color| {
		{ red, green, blue } = Color.channels(color)
		"${red.to_str()} ${green.to_str()} ${blue.to_str()}"
	}
}

## The names the game knows for the colour of an effect or a map icon.
named_colors : List(Str)
named_colors = [
	"Red",
	"Green",
	"Blue",
	"Brown",
	"White",
	"Yellow",
	"Cyan",
	"Grey",
	"Orange",
	"Pink",
	"Purple",
]

digit_value : U8 -> Try(U32, [NotAColor])
digit_value = |digit|
	if digit >= '0' and digit <= '9' {
		Ok((digit - '0').to_u32())
	} else if digit >= 'a' and digit <= 'f' {
		Ok((digit - 'a').to_u32() + 10)
	} else if digit >= 'A' and digit <= 'F' {
		Ok((digit - 'A').to_u32() + 10)
	} else {
		Err(NotAColor)
	}

hex_digits : List(Str)
hex_digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F"]

expect Look.color_from("#CD5AFF") == Ok(0xcd5aff)
expect Look.color_from("#cd5aff") == Ok(0xcd5aff)
expect Look.color_from("#000000") == Ok(0)

# Colours as the game's own filters write them, or with a letter that isn't a digit, are no good.
expect ["205 90 255", "CD5AFF", "#CD5AF", "#CD5AFFF", "#CD5AFG", "#", "", "purple"].all(
	|text| Look.color_from(text) == Err(NotAColor),
)

expect [0xcd5aff, 0x012345, 0x6789ab, 0].map(Look.color_text) == [
	"#CD5AFF",
	"#012345",
	"#6789AB",
	"#000000",
]

expect Look.in_filter(Look.defaults.try_color) == "205 90 255"
expect Look.in_filter(Look.defaults.salvage_color) == "70 220 95"
expect Look.in_filter(Look.defaults.white_jewellery_color) == "150 70 190"
expect Look.in_filter(Look.defaults.background_color) == "62 0 92"
expect Look.in_filter(0) == "0 0 0"

expect Look.named_color("purple") == Ok("Purple")
expect Look.named_color("GREY") == Ok("Grey")
expect Look.named_color("Gray") == Err(NotNamed)
