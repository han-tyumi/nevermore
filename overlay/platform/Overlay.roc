import Host

## A card shown over other windows when a keyboard shortcut is pressed.
##
## It never takes the keyboard or mouse, and hides itself after a few seconds.
Overlay := [].{

	## Colours are written as 0xRRGGBB, and sizes in pixels at 100% display scaling.
	Line : { text : Str, color : U32, size : U32, bold : Bool }

	Card : { lines : List(Line), background : U32, border : U32, seconds : U32 }

	## Makes a model, then waits for shortcuts such as "Ctrl+Alt+D", passing each one's message to `update!`.
	## Returns once the overlay's window is closed.
	run! : { title : Str, shortcuts : List({ keys : Str, message : message }), init! : {} => model, update! : model, message => { model : model, card : Try(Card, [NoCard]) } } => Try({}, [ShortcutUnavailable(Str)])
	run! = |{ title, shortcuts, init!, update! }| {
		Host.open!(title)

		var $id = 0
		for shortcut in shortcuts {
			{ modifiers, key } = parse_keys(shortcut.keys) ? |_| ShortcutUnavailable(shortcut.keys)
			if !(Host.register_shortcut!({ id: $id, modifiers, key })) {
				return Err(ShortcutUnavailable(shortcut.keys))
			}
			$id = $id + 1
		}

		var $model = init!({})
		while True {
			match Host.next_shortcut!({}) {
				Err(Closed) => {
					return Ok({})
				}
				Ok(id) =>
					match shortcuts.get(id.to_u64()) {
						Ok({ message, .. }) => {
							next = update!($model, message)
							$model = next.model
							match next.card {
								Ok(card) => Host.show_card!(card)
								Err(NoCard) => {}
							}
						}
						Err(_) => {}
					}
			}
		}
	}

	clipboard_text! : {} => Str
	clipboard_text! = |{}| Host.clipboard_text!({})

	## Presses Ctrl+C in the window with this title, and returns what it copied.
	copy_from! : Str => Try(Str, [NotInFront, NothingCopied])
	copy_from! = |window_title| Host.copy_from!(window_title)

	## The folder of the program that owns the window with this title.
	program_folder! : Str => Try(Str, [NotRunning])
	program_folder! = |window_title| Host.program_folder!(window_title)

	## Searches a file from the end, so it's quick in a log that keeps growing.
	last_line_with! : { path : Str, text : Str } => Try(Str, [NotFound])
	last_line_with! = |search| Host.last_line_with!(search)

	## Reads the text last given to `save!`, even by an earlier run. It's empty at first.
	load! : {} => Str
	load! = |{}| Host.load!({})

	save! : Str => {}
	save! = |text| Host.save!(text)

	## Makes `run!` return once the current message is handled.
	close! : {} => {}
	close! = |{}| Host.close!({})

	log! : Str => {}
	log! = |message| Host.log!(message)
}

## The modifier numbers are the ones Windows uses, and letters and digits are their own key codes.
parse_keys : Str -> Try({ modifiers : U32, key : U32 }, [UnknownKeys])
parse_keys = |keys| {
	var $modifiers = 0
	var $key = 0
	for part in keys.split_on("+") {
		match part {
			"Alt" => {
				$modifiers = $modifiers + 1
			}
			"Ctrl" => {
				$modifiers = $modifiers + 2
			}
			"Shift" => {
				$modifiers = $modifiers + 4
			}
			_ =>
				match part.to_utf8() {
					[byte] if (byte >= 'A' and byte <= 'Z') or (byte >= '0' and byte <= '9') => {
						$key = byte.to_u32()
					}
					_ => {
						return Err(UnknownKeys)
					}
				}
		}
	}
	if $key == 0 {
		Err(UnknownKeys)
	} else {
		Ok({ modifiers: $modifiers, key: $key })
	}
}

expect parse_keys("Ctrl+Alt+D") == Ok({ modifiers: 3, key: 68 })
expect parse_keys("Ctrl+Wheel") == Err(UnknownKeys)
expect parse_keys("Ctrl") == Err(UnknownKeys)
