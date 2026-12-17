## The game's own options that change what's on screen, from the lines of its settings file such as
## "hdr=false". Only the lines of these options are kept, because the file has account details too.
## Anything missing or unknown is taken to be how the game starts out.
Options := { lines : List(Str) }.{
	is_eq : _

	## What a line has to contain to be worth reading.
	wanted : List(Str)
	wanted = names.map(|name| "${name}=")

	## Keeps the lines of the options that matter.
	from_lines : List(Str) -> Options
	from_lines = |lines| { lines: lines.keep_if(|line| wanted.any(|start| line.starts_with(start))) }

	to_lines : Options -> List(Str)
	to_lines = |{ lines }| lines

	unknown : Options
	unknown = { lines: [] }

	## HDR changes the colours in a picture of the game.
	is_hdr_on : Options -> Bool
	is_hdr_on = |options| value(options, "hdr") == Ok("true")

	## Whether the gear and bag can be where a controller's panels are.
	can_use_controller : Options -> Bool
	can_use_controller = |options| value(options, "user_input_mode").ok_or("gamepad") == "gamepad" or value(options, "auto_input_method_switching") != Ok("false")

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
value = |{ lines }, name| lines.keep_oks(|line| line.split_first("=")).keep_if(|{ before, .. }| before == name).last().map_ok(|{ after, .. }| after).map_err(|_| NotFound)

options_of : List(Str) -> Options
options_of = Options.from_lines

# Nothing else in the file is kept, not even an option whose name ends like one that matters.
expect options_of(["[LOGIN]", "account_name=Someone", "hdr=false", "use_hdr=true", "always_show_sockets=true"]).to_lines() == ["hdr=false", "always_show_sockets=true"]

expect Options.is_hdr_on(options_of(["hdr=true"])) and !(Options.is_hdr_on(options_of(["hdr=false"]))) and !(Options.is_hdr_on(Options.unknown))

# The game writes the last value it has.
expect Options.is_hdr_on(options_of(["hdr=false", "hdr=true"]))

expect ["true", "false", "", "yes"].map(|shown| Options.sockets(options_of(["always_show_sockets=${shown}"]))) == [Shown, Hidden, Unknown, Unknown]
expect Options.sockets(Options.unknown) == Unknown

# Mouse and keyboard only move the panels when the game can't switch to a controller.
expect {
	can_use = |lines| Options.can_use_controller(options_of(lines))
	[
		[],
		["user_input_mode=gamepad", "auto_input_method_switching=false"],
		["user_input_mode=mouse_and_keyboard", "auto_input_method_switching=true"],
		["user_input_mode=mouse_and_keyboard"],
		["user_input_mode=mouse_and_keyboard", "auto_input_method_switching=false"],
	].map(can_use) == [True, True, True, True, False]
}
