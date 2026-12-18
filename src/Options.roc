## The game's own options that change what's on screen, from the lines of its settings file such as
## "hdr=false". Only the lines of these options are kept, because the file has account details too.
## Anything missing or unknown is taken to be how the game starts out.
Options := { lines : List(Str) }.{
	is_eq : _

	## Keeps the lines of the options that matter.
	from_lines : List(Str) -> Options
	from_lines = |lines|
		{ lines: lines.keep_if(|line| wanted.any(|start| line.starts_with(start))) }

	## What a line has to contain to be worth reading.
	wanted : List(Str)
	wanted = names.map(|name| "${name}=")

	## The kept lines of the game's settings file, as they were read.
	to_lines : Options -> List(Str)
	to_lines = |{ lines }| lines

	## Before the game's settings file was read.
	unknown : Options
	unknown = { lines: [] }

	## HDR changes the colours in a picture of the game.
	is_hdr_on : Options -> Bool
	is_hdr_on = |options| value(options, "hdr") == Ok("true")

	## Whether the gear and bag can be where a controller's panels are.
	can_use_controller : Options -> Bool
	can_use_controller = |options| {
		mode = value(options, "user_input_mode") ?? "gamepad"
		mode == "gamepad" or value(options, "auto_input_method_switching") != Ok("false")
	}

	## Whether a socket shows on its item, so that someone can see if it's empty.
	sockets : Options -> [Shown, Hidden, Unknown]
	sockets = |options|
		match value(options, sockets_name) {
			Ok("true") => Shown
			Ok("false") => Hidden
			_ => Unknown
		}

	## The option that shows sockets.
	sockets_name : Str
	sockets_name = "always_show_sockets"
}

names : List(Str)
names = ["hdr", "user_input_mode", "auto_input_method_switching", Options.sockets_name]

## The last value the file gives an option.
value : Options, Str -> Try(Str, [NotFound])
value = |{ lines }, name|
	lines.keep_oks(|line| line.split_first("="))
		.find_last(|{ before, .. }| before == name)
		.map_ok(|{ after, .. }| after)

options_of : List(Str) -> Options
options_of = Options.from_lines

# Nothing else in the file is kept, not even an option whose name ends like one that matters.
expect {
	options = options_of([
		"[LOGIN]",
		"account_name=Someone",
		"hdr=false",
		"use_hdr=true",
		"always_show_sockets=true",
	])
	options.to_lines() == ["hdr=false", "always_show_sockets=true"]
}

expect options_of(["hdr=true"]).is_hdr_on()
expect !options_of(["hdr=false"]).is_hdr_on()
expect !Options.unknown.is_hdr_on()

# The game writes the last value it has.
expect options_of(["hdr=false", "hdr=true"]).is_hdr_on()

expect {
	sockets_with = |shown| options_of(["always_show_sockets=${shown}"]).sockets()
	["true", "false", "", "yes"].map(sockets_with) == [Shown, Hidden, Unknown, Unknown]
}
expect Options.unknown.sockets() == Unknown

# Mouse and keyboard only move the panels when the game can't switch to a controller.
expect {
	can_use = |lines| options_of(lines).can_use_controller()
	[
		[],
		["user_input_mode=gamepad", "auto_input_method_switching=false"],
		["user_input_mode=mouse_and_keyboard", "auto_input_method_switching=true"],
		["user_input_mode=mouse_and_keyboard"],
		["user_input_mode=mouse_and_keyboard", "auto_input_method_switching=false"],
	].map(can_use) == [True, True, True, True, False]
}
