## The calls the Zig host provides. Apps use `Overlay` instead.
Host := [].{
	app_data_folder! : {} => Str
	close! : {} => {}
	close_other! : Str => Try({}, [NotRunning, StillRunning])
	colors_in! : { left : U32, top : U32, right : U32, bottom : U32, columns : U32, rows : U32 } => List(U32)
	copy_from! : Str => Try(Str, [NotInFront, NothingCopied])
	create_file! : { path : Str, text : Str } => Bool
	documents_folder! : {} => Str
	lines_with! : { path : Str, texts : List(Str) } => List(Str)
	log! : Str => {}
	next_choice! : {} => Try([Shortcut({ modifiers : U32, key : U32 }), MenuEntry(U32)], [Closed])
	open! : Str => Bool
	open_file! : Str => Bool
	program_folder! : Str => Try(Str, [NotRunning])
	read_area! : { left : U32, top : U32, right : U32, bottom : U32 } => List({ text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32 })
	read_file! : Str => Try(Str, [NotFound])
	read_picture! : Str => Try({ width : U32, lines : List({ text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32 }) }, [Unreadable])
	read_screen! : Str => Try({ width : U32, lines : List({ text : Str, left : U32, top : U32, right : U32, bottom : U32, color : U32 }) }, [NotInFront, Unreadable])
	register_shortcut! : { modifiers : U32, key : U32 } => Bool
	show_card! : { lines : List({ text : Str, color : U32, size : U32, bold : Bool }), outlines : List({ area : { left : U32, top : U32, right : U32, bottom : U32 }, color : U32 }), background : U32, border : U32, seconds : U32 } => {}
	show_icon! : { tooltip : Str, menu : List(Str) } => {}
	unregister_shortcut! : { modifiers : U32, key : U32 } => {}
	wait_until_hidden! : {} => {}
	write_file! : { path : Str, text : Str } => Bool
}
