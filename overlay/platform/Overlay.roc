import Host

## A card shown over other windows when a keyboard shortcut is pressed, and an icon with a menu.
##
## The card never takes the keyboard or mouse, and hides itself after a few seconds. Holding the
## shortcut keeps it up until it's let go instead, even with a controller that sends a held button
## as many quick presses. Pressing a shortcut twice can do something else than pressing it once.
Overlay :: [].{

	## A shortcut, with the numbers Windows has for it, and whether it has to be pressed twice
	## quickly.
	Keys : { name : Str, modifiers : U32, key : U32, is_double : Bool }

	## Colours are written as 0xRRGGBB, and sizes in pixels at 100% display scaling.
	Line : { text : Str, color : U32, size : U32, bold : Bool }

	## Part of the screen, measured as a [Overlay.ScreenLine] is.
	ScreenArea : { left : U32, top : U32, right : U32, bottom : U32 }

	## How an outline is drawn, so that it's told from others by more than its colour. Corner marks
	## are only the corners of a plain one, and a filled corner is added to a plain one.
	Style : [Plain, Dashed, CornerMarks, FilledCorner]

	## A box drawn around part of what [Overlay.read_screen!] just saw, for as long as the card
	## shows.
	Outline : { area : ScreenArea, color : U32, style : Style }

	## What a line of a key has before it: a small outline, a filled dot, which says nothing of how
	## outlines are drawn, or the top edge of an outline, which only says how one is drawn.
	Mark : [Dot, Frame(Style), TopEdge(Style)]

	## A line with a mark before it in its colour.
	KeyLine : { text : Str, color : U32, size : U32, bold : Bool, mark : Mark }

	## The card moves aside when it would cover an outline. The rows under its lines are a key to
	## the outlines. The lines of a row go side by side, as many as fit across.
	Card : {
		lines : List(Line),
		rows : List(List(KeyLine)),
		outlines : List(Outline),
		background : U32,
		border : U32,
		seconds : U32,
	}

	## Makes a model, then waits for shortcuts, and for choices from the menu of an icon in the
	## notification area. Each one's message goes to [Overlay.update!]. However long a shortcut is
	## held, that's one press, and pressing it again before [Overlay.update!] is done with it does
	## nothing, unless there's a message for pressing it twice. The first press has been handled by
	## then, or is being handled, but its card isn't shown any more. Once the watched file is saved
	## with something new in it, its message goes to [Overlay.update!] too, but not when it's
	## deleted. Returns once the overlay's window is closed, or right away if one with this title is
	## open.
	run! : {
		title : Str,
		menu : List({ label : Str, message : message }),
		watched : { path : Str, message : message },
		shortcuts : model -> List({ keys : Keys, message : message }),
		init! : () => model,
		update! : model, message => { model : model, card : Try(Card, [NoCard]) },
	} => Try({}, [AlreadyRunning, ShortcutUnavailable(Str)])
	run! = |{ title, menu, watched, shortcuts, init!, update! }| {
		if !Host.open!(title) {
			return Err(AlreadyRunning)
		}

		var $model = init!()
		change_shortcuts!({ from: [], to: shortcuts($model).map(|shortcut| shortcut.keys) })?
		Host.show_icon!({ tooltip: title, menu: menu.map(|entry| entry.label) })
		Host.watch_file!(watched.path)
		while True {
			known = shortcuts($model)
			doubles = known.keep_if(|{ keys, .. }| keys.is_double)
			can_double = doubles.map(|{ keys, .. }| numbers_in(keys))
			chosen = match Host.next_choice!({ can_double: can_double }) {
				Err(Closed) => {
					return Ok({})
				}
				Ok(Shortcut({ modifiers, key, is_double })) => {
					is_chosen = |{ keys, .. }|
						numbers_in(keys) == { modifiers, key } and keys.is_double == is_double
					known.find_first(is_chosen).map_ok(|shortcut| shortcut.message)
				}
				Ok(MenuEntry(index)) => menu.get(index.to_u64())
					.map_ok(|entry| entry.message)
					.map_err(|_| NotFound)
				Ok(FileSaved) => Ok(watched.message)
			}
			match chosen {
				Ok(message) => {
					next = update!($model, message)
					$model = next.model
					match next.card {
						Ok(card) => show!(card)
						Err(NoCard) => {}
					}
				}
				Err(NotFound) => {}
			}
		}
	}

	## Switches to other shortcuts while [Overlay.run!] waits, which is for [Overlay.update!] to do
	## before it changes what the model's shortcuts are. If another program has a new one, the old
	## ones all stay.
	change_shortcuts! :
		{ from : List(Keys), to : List(Keys) } => Try({}, [ShortcutUnavailable(Str)])
	change_shortcuts! = |{ from, to }| {
		var $added = []
		for keys in missing_from(from, to) {
			if Host.register_shortcut!(numbers_in(keys)) {
				$added = $added.append(keys)
			} else {
				for added in $added {
					Host.unregister_shortcut!(numbers_in(added))
				}
				return Err(ShortcutUnavailable(keys.name))
			}
		}
		for dropped in missing_from(to, from) {
			Host.unregister_shortcut!(numbers_in(dropped))
		}
		Ok({})
	}

	## Shows a card right away, for when there's more to do once it's up. The card of a press that
	## has become a double one stays away, because another is coming.
	show! : Card => {}
	show! = |card| if (Overlay.is_pressed_twice!()) {} else Host.show_card!(card)

	## Whether the shortcut that's being handled has been pressed again, and there's a message for
	## that. What's left to do for the first press can be skipped then.
	is_pressed_twice! : () => Bool
	is_pressed_twice! = || Host.is_pressed_twice!()

	## What was seen of the shortcuts' keys lately, a line for each thing: when Windows said one was
	## pressed and what that was taken for, when the press had been handled, and what the watch for
	## its second press saw. It's there to find out why a press wasn't taken the way it was meant.
	key_history! : () => Str
	key_history! = || Host.key_history!()

	## Reads a shortcut such as "F9", "Ctrl+Alt+D" or "F9 twice". No other program gets the keys of
	## a shortcut, so a letter or digit needs Ctrl or Alt, and Ctrl+C and Ctrl+V are left for
	## [Overlay.copy_from!] and [Overlay.paste_into!].
	parse_keys : Str -> Try(Keys, [UnknownKeys, NeededElsewhere])
	parse_keys = |name| {
		lowercase = name.with_ascii_lowercased().trim()
		is_double = lowercase.ends_with(" twice")
		parts = lowercase.drop_suffix(" twice").split_on("+").map(|part| part.trim())
		held = parts.drop_last(1)
		if held.any(|part| !["alt", "ctrl", "shift"].contains(part)) {
			return Err(UnknownKeys)
		}
		last_part = parts.last() ? |_| UnknownKeys
		{ key, is_for_typing } = key_named(last_part) ? |_| UnknownKeys
		modifier = |part, number| if (held.contains(part)) number else 0
		modifiers = modifier("alt", 1) + modifier("ctrl", 2) + modifier("shift", 4)
		is_typed = is_for_typing and (modifiers == 0 or modifiers == 4)
		is_sent = modifiers == 2 and [key_of_c, key_of_v].contains(key)
		if (is_typed or is_sent) Err(NeededElsewhere) else Ok({ name, modifiers, key, is_double })
	}

	## Whether two shortcuts are the same, however they're written. One key can be used both ways,
	## once and twice.
	is_same_keys : Keys, Keys -> Bool
	is_same_keys = |one, other|
		numbers_in(one) == numbers_in(other) and one.is_double == other.is_double

	## Takes the card, its outlines and the sign off the screen at once. A shortcut that's held no
	## longer keeps the card up.
	hide! : () => {}
	hide! = || Host.hide_card!()

	## How solid the background of the card and the sign is from now on, from 0 to 100 percent.
	## Their text and border, and the outlines, stay solid. It's solid until this is used.
	set_card_opacity! : U8 => {}
	set_card_opacity! = |percent| Host.set_card_opacity!(percent)

	## Waits until a key is down, or until it's up. It only looks at the key, so it doesn't matter
	## which program uses it.
	wait_for_key! : Keys, { is_down : Bool } => Try({}, [NotWatched])
	wait_for_key! = |{ key, .. }, { is_down }|
		if (Host.wait_for_key!({ key, is_down })) Ok({}) else Err(NotWatched)

	## Shows a card for its time without waiting for shortcuts, and ends this program's overlay if
	## it had one.
	show_alone! : Card => {}
	show_alone! = |card| {
		_ = Host.open!("")
		Host.show_card!(card)
		Host.wait_until_hidden!()
	}

	## Closes the overlay with this title that another program is running, and waits until it has.
	close_other! : { title : Str } => Try({}, [NotRunning, StillRunning])
	close_other! = |{ title }| Host.close_other!(title)

	## Hides the card of the overlay with this title that another program is running.
	hide_other! : { title : Str } => Try({}, [NotRunning])
	hide_other! = |{ title }| Host.hide_other!(title)

	## Presses Ctrl+C in the window with this title, and returns what it copied.
	copy_from! : Str => Try(Str, [NotInFront, NothingCopied])
	copy_from! = |window_title| Host.copy_from!(window_title)

	## Presses Ctrl+V once in the window with this title and class, and nothing else. Nothing is
	## pressed unless that window is in front. The class is there because other windows can have the
	## same title, such as a folder's.
	paste_into! : { title : Str, class : Str } => Try({}, [NotInFront])
	paste_into! = |window| Host.paste_into!(window)

	## Whether holding a shortcut leaves [Overlay.paste_into!] at one paste. Sending a V lets go of
	## one that's held, so holding it on would count as another press. Alt and Shift stay lifted
	## without Ctrl, so the key that's held with them would reach the window by itself.
	can_hold_while_pasting : Keys -> Bool
	can_hold_while_pasting = |{ modifiers, key, .. }|
		key != key_of_v and ![1, 4, 5].contains(modifiers)

	## Puts text on the clipboard, in place of what was copied before.
	put_on_clipboard! : Str => Try({}, [NotCopied])
	put_on_clipboard! = |text| if (Host.put_on_clipboard!(text)) Ok({}) else Err(NotCopied)

	## Text found on screen. Positions are measured as if the window were 3200 pixels tall, and the
	## colour is written as 0xRRGGBB. Each of its words has a colour of its own too.
	ScreenLine : {
		text : Str,
		left : U32,
		top : U32,
		right : U32,
		bottom : U32,
		color : U32,
		word_colors : List(U32),
	}

	## The text read from a window or a picture, and the width of what was read.
	ScreenText : { width : U32, lines : List(ScreenLine) }

	## Reads the text showing in the window with this title, without touching it. Once it has the
	## picture, a small sign shows that the press was noticed, where the card will be.
	read_screen! : Str => Try(ScreenText, [NotInFront, Unreadable])
	read_screen! = |window_title| Host.read_screen!(window_title)

	## Reads a screenshot from a file, as if [Overlay.read_screen!] had just seen it.
	read_picture! : Str => Try(ScreenText, [Unreadable])
	read_picture! = |path| Host.read_picture!(path)

	## Saves the picture that was just read to a PNG file, the size it was on screen. It's done in
	## the background, so nothing waits for it. If it can't be saved, there's just no file.
	save_picture! : Str => {}
	save_picture! = |path| Host.save_picture!(path)

	## Saves a picture of the window with this title to a PNG file, as it looks with the card and
	## outlines over it. With no card up, or another window in front, there's just no file.
	save_with_card! : { title : Str, path : Str } => {}
	save_with_card! = |picture| Host.save_with_card!(picture)

	## Looks again at part of what [Overlay.read_screen!] just saw, which finds short words it
	## missed.
	read_area! : ScreenArea => List(ScreenLine)
	read_area! = |area| Host.read_area!(area)

	## Splits part of what [Overlay.read_screen!] just saw into a grid, and averages the colour of
	## each cell. It goes along each row in turn.
	colors_in! : ScreenArea, { columns : U32, rows : U32 } => List(U32)
	colors_in! = |{ left, top, right, bottom }, { columns, rows }|
		Host.colors_in!({ left, top, right, bottom, columns, rows })

	## The folder of the program that owns the window with this title.
	program_folder! : Str => Try(Str, [NotRunning])
	program_folder! = |window_title| Host.program_folder!(window_title)

	## Where Windows keeps this person's documents.
	documents_folder! : () => Str
	documents_folder! = || Host.documents_folder!()

	## Reads a whole file as text.
	read_file! : Str => Try(Str, [NotFound])
	read_file! = |path| Host.read_file!(path)

	## Deletes a file, if it's there.
	delete_file! : Str => {}
	delete_file! = |path| Host.delete_file!(path)

	## The files in a folder, without the folders in it. Without the folder, there are none.
	files_in! : Str => List({ name : Str, bytes : U64 })
	files_in! = |folder| Host.files_in!(folder)

	## The lines in a file with any of these texts in them, in order. Only the last 16 MB are
	## searched, so it's quick in a log that keeps growing. Without the file, there are none.
	lines_with! : { path : Str, texts : List(Str) } => List(Str)
	lines_with! = |search| Host.lines_with!(search)

	## Where [Overlay.save!] and [Overlay.read_settings!] have their files, and anything else the
	## app keeps can go.
	app_folder! : { app_name : Str } => Str
	app_folder! = |{ app_name }| "${Host.app_data_folder!()}/${app_name}"

	## Reads the text last given to [Overlay.save!], even by an earlier run. There's none at first.
	load! : { app_name : Str } => Try(Str, [NothingSaved, Unreadable])
	load! = |{ app_name }|
		match Host.read_file!(app_file!(app_name, saved_file)) {
			Ok(text) => Ok(text)
			Err(NotFound) if is_in_app_folder!(app_name, saved_file) => Err(Unreadable)
			Err(NotFound) => Err(NothingSaved)
		}

	## Keeps the app's state, to [Overlay.load!] on the next start.
	save! : { app_name : Str, text : Str } => Try({}, [NotWritten])
	save! = |{ app_name, text }| write_file!({ path: app_file!(app_name, saved_file), text })

	## Replaces a file in one step, so it's never left half written.
	write_file! : { path : Str, text : Str } => Try({}, [NotWritten])
	write_file! = |file| if (Host.write_file!(file)) Ok({}) else Err(NotWritten)

	## Gives what [Overlay.save!] keeps another name beside it, so the next [Overlay.save!] starts a
	## new file. A file that already has that name is never replaced.
	set_aside! : { app_name : Str, name : Str } => Try({}, [Taken, NotRenamed])
	set_aside! = |{ app_name, name }|
		if is_in_app_folder!(app_name, name) {
			Err(Taken)
		} else {
			rename_file!({ from: app_file!(app_name, saved_file), to: app_file!(app_name, name) })
		}

	## Waits for pictures that are still being saved, in case it's one of those.
	rename_file! : { from : Str, to : Str } => Try({}, [NotRenamed])
	rename_file! = |names| if (Host.rename_file!(names)) Ok({}) else Err(NotRenamed)

	## Reads settings.json.
	read_settings! : { app_name : Str } => Try(Str, [NotFound])
	read_settings! = |{ app_name }| Host.read_file!(Overlay.settings_file!({ app_name: app_name }))

	## Opens settings.json in whatever program this person uses for it. If there's none yet, it's
	## made first, with the text to start from.
	open_settings! : { app_name : Str, to_start_from : Str } => Try({}, [NotOpened])
	open_settings! = |{ app_name, to_start_from }| {
		path = Overlay.settings_file!({ app_name: app_name })
		_ = Host.create_file!({ path, text: to_start_from })
		if (Host.open_file!(path)) Ok({}) else Err(NotOpened)
	}

	## Where settings.json is, beside what [Overlay.save!] keeps.
	settings_file! : { app_name : Str } => Str
	settings_file! = |{ app_name }| app_file!(app_name, "settings.json")

	## The date and time where this computer is, such as "2026-12-15 21:06:10.042".
	local_time! : () => Str
	local_time! = || Host.local_time!()

	## Counts up steadily, to measure how long something takes.
	milliseconds! : () => U64
	milliseconds! = || Host.milliseconds!()

	## Makes [Overlay.run!] return once the current message is handled.
	close! : () => {}
	close! = || Host.close!()

	## Prints a line in the terminal the app was started from, if there is one.
	log! : Str => {}
	log! = |message| Host.log!(message)
}

## The shortcuts in the second list that aren't in the first, however they're written. One that's
## used both once and twice is only there once.
missing_from : List(Overlay.Keys), List(Overlay.Keys) -> List(Overlay.Keys)
missing_from = |known, others| {
	is_in = |list, keys| list.any(|other| numbers_in(keys) == numbers_in(other))
	add_if_missing = |missing, keys|
		if (is_in(known, keys) or is_in(missing, keys)) missing else missing.append(keys)
	others.fold([], add_if_missing)
}

key_of_c : U32
key_of_c = 67

key_of_v : U32
key_of_v = 86

## Letters and digits have their own character codes, and the function keys are in order.
key_named : Str -> Try({ key : U32, is_for_typing : Bool }, [NotFound])
key_named = |name|
	match (name.to_utf8(), U32.from_str(name.drop_prefix("f"))) {
		([byte], _) if byte >= 'a' and byte <= 'z' =>
			Ok({ key: byte.to_u32() - 32, is_for_typing: True })
		([byte], _) if byte >= '0' and byte <= '9' =>
			Ok({ key: byte.to_u32(), is_for_typing: True })
		(['f', ..], Ok(number)) if number >= 1 and number <= 24 =>
			Ok({ key: 0x6F + number, is_for_typing: False })
		_ => {
			found = other_keys.find_first(|other| other.name == name)
			found.map_ok(|other| { key: other.key, is_for_typing: False })
		}
	}

other_keys : List({ name : Str, key : U32 })
other_keys = [
	{ name: "pause", key: 0x13 },
	{ name: "pageup", key: 0x21 },
	{ name: "pagedown", key: 0x22 },
	{ name: "end", key: 0x23 },
	{ name: "home", key: 0x24 },
	{ name: "insert", key: 0x2D },
	{ name: "delete", key: 0x2E },
	{ name: "scrolllock", key: 0x91 },
]

numbers_in : Overlay.Keys -> { modifiers : U32, key : U32 }
numbers_in = |{ modifiers, key, .. }| { modifiers, key }

is_in_app_folder! : Str, Str => Bool
is_in_app_folder! = |app_name, file| {
	listed = Host.files_in!(Overlay.app_folder!({ app_name: app_name }))
	listed.any(|entry| entry.name.caseless_ascii_equals(file))
}

saved_file : Str
saved_file = "state.json"

app_file! : Str, Str => Str
app_file! = |app_name, file| "${Overlay.app_folder!({ app_name: app_name })}/${file}"

numbers_of : Str -> Try((U32, U32), [UnknownKeys, NeededElsewhere])
numbers_of = |name| Overlay.parse_keys(name).map_ok(|keys| (keys.modifiers, keys.key))

expect numbers_of("Ctrl+Alt+D") == Ok((3, 68))
expect numbers_of("shift + alt + pageup") == Ok((5, 0x21))
expect ["F1", "F13", "F24"].map(numbers_of) == [Ok((0, 0x70)), Ok((0, 0x7C)), Ok((0, 0x87))]
expect {
	unknown = ["F0", "F25", "Wheel", "Ctrl", "Ctrl+", "D+Ctrl", "Win+D", ""]
	unknown.all(|name| numbers_of(name) == Err(UnknownKeys))
}

# These are for typing, copying and pasting.
expect ["D", "7", "Shift+D", "Ctrl+C", "Ctrl+V"].all(
	|name| numbers_of(name) == Err(NeededElsewhere),
)
expect numbers_of("Ctrl+Alt+V") == Ok((3, 86))

# Holding any of the others would paste again, or send the window the key without Alt or Shift.
expect {
	names = ["F9", "Ctrl+K", "Ctrl+Alt+K", "Ctrl+Shift+F9", "Ctrl+Alt+Shift+K"]
		.concat(["Ctrl+Alt+V", "Alt+V", "Alt+K", "Shift+F9", "Alt+Shift+K"])
	can_hold = |name| Overlay.parse_keys(name).map_ok(Overlay.can_hold_while_pasting)
	names.map(can_hold) == List.repeat(Ok(True), 5).concat(List.repeat(Ok(False), 5))
}

# Only what changed is let go of or asked for, so a shortcut that stays can't be lost on the way.
expect {
	keys_named = |names| names.keep_oks(Overlay.parse_keys)
	missing = |known, others|
		missing_from(keys_named(known), keys_named(others)).map(|keys| keys.name)
	before = ["F9", "Ctrl+Alt+Q"]
	after = ["F13", "alt+ctrl+q", "Shift+F9"]
	missing(before, after) == ["F13", "Shift+F9"] and missing(after, before) == ["F9"]
}

# Windows only knows a shortcut that's pressed twice as the same one, so it's only asked for once.
expect {
	keys_named = |names| names.keep_oks(Overlay.parse_keys)
	missing = |known, others|
		missing_from(keys_named(known), keys_named(others)).map(|keys| keys.name)
	both = ["F13", "F13 twice"]
	[
		missing([], both),
		missing(["F13"], both),
		missing(both, ["F13"]),
		missing(["F13 twice"], []),
	] == [["F13"], [], [], []]
}

expect {
	twice = |name|
		Overlay.parse_keys(name).map_ok(|keys| (keys.modifiers, keys.key, keys.is_double))
	["F13", "F13 twice", "ctrl+alt+l  Twice"].map(twice) == [
		Ok((0, 0x7C, False)),
		Ok((0, 0x7C, True)),
		Ok((3, 76, True)),
	]
}
expect {
	unknown = ["twice", "F13twice", "twice F13", "F13 twice twice"]
	unknown.all(|name| numbers_of(name) == Err(UnknownKeys))
}
expect ["K twice", "Ctrl+C twice"].all(|name| numbers_of(name) == Err(NeededElsewhere))
