## The calls the Zig host provides. Apps use `Overlay` instead.
Host := [].{
	app_data_folder! : () => Str
	close! : () => {}
	close_other! : Str => Try({}, [NotRunning, StillRunning])
	colors_in! : {
		left : U32,
		top : U32,
		right : U32,
		bottom : U32,
		columns : U32,
		rows : U32,
	} => List(U32)
	copy_from! : Str => Try(Str, [NotInFront, NothingCopied])
	create_file! : { path : Str, text : Str } => Bool
	delete_file! : Str => {}
	documents_folder! : () => Str
	files_in! : Str => List({ name : Str, bytes : U64 })
	hide_card! : () => {}
	hide_other! : Str => Try({}, [NotRunning])
	key_history! : () => Str
	lines_with! : { path : Str, texts : List(Str) } => List(Str)
	local_time! : () => Str
	log! : Str => {}
	milliseconds! : () => U64
	is_pressed_twice! : () => Bool
	next_choice! : { can_double : List({ modifiers : U32, key : U32 }) } => Try(
		[Shortcut({ modifiers : U32, key : U32, is_double : Bool }), MenuEntry(U32), FileSaved],
		[Closed],
	)
	open! : Str => Bool
	open_file! : Str => Bool
	paste_into! : { title : Str, class : Str } => Try({}, [NotInFront])
	program_folder! : Str => Try(Str, [NotRunning])
	put_on_clipboard! : Str => Bool
	read_area! : { left : U32, top : U32, right : U32, bottom : U32 } => List(
		{
			text : Str,
			left : U32,
			top : U32,
			right : U32,
			bottom : U32,
			color : U32,
			word_colors : List(U32),
		},
	)
	read_file! : Str => Try(Str, [NotFound])
	read_picture! : Str => Try(
		{
			width : U32,
			lines : List(
				{
					text : Str,
					left : U32,
					top : U32,
					right : U32,
					bottom : U32,
					color : U32,
					word_colors : List(U32),
				},
			),
		},
		[Unreadable],
	)
	read_screen! : Str => Try(
		{
			width : U32,
			lines : List(
				{
					text : Str,
					left : U32,
					top : U32,
					right : U32,
					bottom : U32,
					color : U32,
					word_colors : List(U32),
				},
			),
		},
		[NotInFront, Unreadable],
	)
	register_shortcut! : { modifiers : U32, key : U32 } => Bool
	rename_file! : { from : Str, to : Str } => Bool
	save_picture! : Str => {}
	save_with_card! : { title : Str, path : Str } => {}
	set_card_opacity! : U8 => {}
	show_card! : {
		lines : List({ text : Str, color : U32, size : U32, bold : Bool }),
		rows : List(
			List(
				{
					text : Str,
					color : U32,
					size : U32,
					bold : Bool,
					mark : [
						Dot,
						Frame([Plain, Dashed, CornerMarks, FilledCorner]),
						TopEdge([Plain, Dashed, CornerMarks, FilledCorner]),
					],
				},
			),
		),
		outlines : List(
			{
				area : { left : U32, top : U32, right : U32, bottom : U32 },
				color : U32,
				style : [Plain, Dashed, CornerMarks, FilledCorner],
			},
		),
		background : U32,
		border : U32,
		seconds : U32,
	} => {}
	show_icon! : { tooltip : Str, menu : List(Str) } => {}
	unregister_shortcut! : { modifiers : U32, key : U32 } => {}
	wait_for_key! : { key : U32, is_down : Bool } => Bool
	wait_until_hidden! : () => {}
	watch_file! : Str => {}
	write_file! : { path : Str, text : Str } => Bool
}
