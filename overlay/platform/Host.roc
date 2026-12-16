## The calls the Zig host provides. Apps use `Overlay` instead.
Host := [].{
	close! : {} => {}
	copy_from! : Str => Try(Str, [NotInFront, NothingCopied])
	last_line_with! : { path : Str, text : Str } => Try(Str, [NotFound])
	load! : {} => Str
	log! : Str => {}
	next_shortcut! : {} => Try(U32, [Closed])
	open! : Str => {}
	program_folder! : Str => Try(Str, [NotRunning])
	register_shortcut! : { id : U32, modifiers : U32, key : U32 } => Bool
	save! : Str => {}
	show_card! : { lines : List({ text : Str, color : U32, size : U32, bold : Bool }), background : U32, border : U32, seconds : U32 } => {}
	watch_buttons! : { id : U32, buttons : U32, hold : Bool } => {}
}
