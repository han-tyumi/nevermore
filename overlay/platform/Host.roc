## The calls the Zig host provides. Apps use `Overlay` instead.
Host := [].{
	log! : Str => {}
	clipboard_text! : {} => Str
	close! : {} => {}
	open! : Str => {}
	register_shortcut! : { id : U32, modifiers : U32, key : U32 } => Bool
	next_shortcut! : {} => Try(U32, [Closed])
	show_card! : { lines : List({ text : Str, color : U32, size : U32, bold : Bool }), background : U32, border : U32, seconds : U32 } => {}
}
