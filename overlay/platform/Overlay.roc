import Host

## A card shown over other windows when a keyboard shortcut is pressed.
##
## It never takes the keyboard or mouse, and hides itself after a few seconds.
Overlay := [].{

	## Colours are written as 0xRRGGBB, and sizes in pixels at 100% display scaling.
	Line : { text : Str, color : U32, size : U32, bold : Bool }

	## A box drawn around part of what `read_screen!` just saw, for as long as the card shows.
	Outline : { area : ScreenArea, color : U32 }

	## The card moves aside when it would cover an outline.
	Card : { lines : List(Line), outlines : List(Outline), background : U32, border : U32, seconds : U32 }

	## Makes a model, then waits for shortcuts such as "Ctrl+Alt+D", passing each one's
	## message to `update!`.
	## Returns once the overlay's window is closed, or right away if one with this title is open.
	run! : { title : Str, shortcuts : List({ keys : Str, message : message }), init! : {} => model, update! : model, message => { model : model, card : Try(Card, [NoCard]) } } => Try({}, [AlreadyRunning, ShortcutUnavailable(Str)])
	run! = |{ title, shortcuts, init!, update! }| {
		if !(Host.open!(title)) {
			return Err(AlreadyRunning)
		}

		var $id = 0
		for shortcut in shortcuts {
			match parse_keys(shortcut.keys) {
				Ok({ modifiers, key }) =>
					if !(Host.register_shortcut!({ id: $id, modifiers, key })) {
						return Err(ShortcutUnavailable(shortcut.keys))
					}
				Err(_) => {
					return Err(ShortcutUnavailable(shortcut.keys))
				}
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

	## Shows a card for its time without waiting for shortcuts, and ends this program's overlay if it
	## had one.
	show_alone! : Card => {}
	show_alone! = |card| {
		_ = Host.open!("")
		Host.show_card!(card)
		Host.wait_until_hidden!({})
	}

	## Closes the overlay with this title that another program is running, and waits until it has.
	close_other! : { title : Str } => Try({}, [NotRunning, StillRunning])
	close_other! = |{ title }| Host.close_other!(title)

	## Presses Ctrl+C in the window with this title, and returns what it copied.
	copy_from! : Str => Try(Str, [NotInFront, NothingCopied])
	copy_from! = |window_title| Host.copy_from!(window_title)

	## Text found on screen. Positions are measured as if the window were 3200 pixels tall, and the
	## colour is written as 0xRRGGBB.
	ScreenLine : { text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32 }

	## Reads the text showing in the window with this title, without touching it.
	read_screen! : Str => Try({ width : U32, lines : List(ScreenLine) }, [NotInFront, Unreadable])
	read_screen! = |window_title| Host.read_screen!(window_title)

	## Reads a screenshot from a file, as if `read_screen!` had just seen it.
	read_picture! : Str => Try({ width : U32, lines : List(ScreenLine) }, [Unreadable])
	read_picture! = |path| Host.read_picture!(path)

	ScreenArea : { left : U32, top : U32, right : U32, bottom : U32 }

	## Looks again at part of what `read_screen!` just saw, which finds short words it missed.
	read_area! : ScreenArea => List(ScreenLine)
	read_area! = |area| Host.read_area!(area)

	## Splits part of what `read_screen!` just saw into a grid, and averages the colour of each
	## cell. It goes along each row in turn.
	colors_in! : ScreenArea, { columns : U32, rows : U32 } => List(U32)
	colors_in! = |{ left, top, right, bottom }, { columns, rows }| Host.colors_in!({ left, top, right, bottom, columns, rows })

	## The folder of the program that owns the window with this title.
	program_folder! : Str => Try(Str, [NotRunning])
	program_folder! = |window_title| Host.program_folder!(window_title)

	## Where Windows keeps this person's documents.
	documents_folder! : {} => Str
	documents_folder! = |{}| Host.documents_folder!({})

	read_file! : Str => Try(Str, [NotFound])
	read_file! = |path| Host.read_file!(path)

	## Replaces a file in one step, so it's never left half written.
	write_file! : { path : Str, text : Str } => Try({}, [NotWritten])
	write_file! = |file| if (Host.write_file!(file)) Ok({}) else Err(NotWritten)

	## The lines in a file with any of these texts in them, in order. Only the last 16 MB are
	## searched, so it's quick in a log that keeps growing. Without the file, there are none.
	lines_with! : { path : Str, texts : List(Str) } => List(Str)
	lines_with! = |search| Host.lines_with!(search)

	## Reads the text last given to `save!`, even by an earlier run. It's empty at first.
	load! : { app_name : Str } => Str
	load! = |{ app_name }| Host.read_file!(state_file!(app_name)).ok_or("")

	save! : { app_name : Str, text : Str } => Try({}, [NotWritten])
	save! = |{ app_name, text }| write_file!({ path: state_file!(app_name), text })

	## Makes `run!` return once the current message is handled.
	close! : {} => {}
	close! = |{}| Host.close!({})

	log! : Str => {}
	log! = |message| Host.log!(message)
}

state_file! : Str => Str
state_file! = |app_name| "${Host.app_data_folder!({})}/${app_name}/state.json"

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
			"F13" => {
				$key = 0x7C
			}
			"F14" => {
				$key = 0x7D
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
expect parse_keys("F13") == Ok({ modifiers: 0, key: 0x7C })
