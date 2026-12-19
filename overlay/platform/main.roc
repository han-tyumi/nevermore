platform ""
	requires {
		main! : List(Str) => Try({}, _)
	}
	exposes [Overlay]
	packages {}
	provides { "roc_main": main_for_host! }
	hosted {
		"overlay_app_data_folder": Host.app_data_folder!,
		"overlay_close": Host.close!,
		"overlay_close_other": Host.close_other!,
		"overlay_colors_in": Host.colors_in!,
		"overlay_copy_from": Host.copy_from!,
		"overlay_create_file": Host.create_file!,
		"overlay_delete_file": Host.delete_file!,
		"overlay_documents_folder": Host.documents_folder!,
		"overlay_files_in": Host.files_in!,
		"overlay_hide_card": Host.hide_card!,
		"overlay_hide_other": Host.hide_other!,
		"overlay_is_pressed_twice": Host.is_pressed_twice!,
		"overlay_key_history": Host.key_history!,
		"overlay_lines_with": Host.lines_with!,
		"overlay_local_time": Host.local_time!,
		"overlay_log": Host.log!,
		"overlay_milliseconds": Host.milliseconds!,
		"overlay_next_choice": Host.next_choice!,
		"overlay_open": Host.open!,
		"overlay_open_file": Host.open_file!,
		"overlay_paste_into": Host.paste_into!,
		"overlay_program_folder": Host.program_folder!,
		"overlay_put_on_clipboard": Host.put_on_clipboard!,
		"overlay_read_area": Host.read_area!,
		"overlay_read_file": Host.read_file!,
		"overlay_read_picture": Host.read_picture!,
		"overlay_read_screen": Host.read_screen!,
		"overlay_register_shortcut": Host.register_shortcut!,
		"overlay_rename_file": Host.rename_file!,
		"overlay_save_picture": Host.save_picture!,
		"overlay_save_with_card": Host.save_with_card!,
		"overlay_set_card_opacity": Host.set_card_opacity!,
		"overlay_show_card": Host.show_card!,
		"overlay_show_icon": Host.show_icon!,
		"overlay_unregister_shortcut": Host.unregister_shortcut!,
		"overlay_wait_for_key": Host.wait_for_key!,
		"overlay_wait_until_hidden": Host.wait_until_hidden!,
		"overlay_watch_file": Host.watch_file!,
		"overlay_write_file": Host.write_file!,
	}
	targets: {
		inputs_dir: "targets/",
		x64win: { inputs: ["host.lib", app, "app.res", "msvc_runtime.lib", "advapi32.lib", "api-ms-win-core-winrt-l1-1-0.lib", "api-ms-win-core-winrt-string-l1-1-0.lib", "api-ms-win-crt-conio-l1-1-0.lib", "api-ms-win-crt-convert-l1-1-0.lib", "api-ms-win-crt-environment-l1-1-0.lib", "api-ms-win-crt-filesystem-l1-1-0.lib", "api-ms-win-crt-heap-l1-1-0.lib", "api-ms-win-crt-locale-l1-1-0.lib", "api-ms-win-crt-math-l1-1-0.lib", "api-ms-win-crt-multibyte-l1-1-0.lib", "api-ms-win-crt-private-l1-1-0.lib", "api-ms-win-crt-process-l1-1-0.lib", "api-ms-win-crt-runtime-l1-1-0.lib", "api-ms-win-crt-stdio-l1-1-0.lib", "api-ms-win-crt-string-l1-1-0.lib", "api-ms-win-crt-time-l1-1-0.lib", "api-ms-win-crt-utility-l1-1-0.lib", "dwmapi.lib", "gdi32.lib", "kernel32.lib", "ntdll.lib", "ole32.lib", "shell32.lib", "user32.lib"] },
	}

import Host
import Overlay

main_for_host! : List(Str) => I32
main_for_host! = |args|
	match main!(args) {
		Ok({}) => 0
		Err(Exit(code)) => code
		Err(problem) => {
			Overlay.log!("Stopped: ${Str.inspect(problem)}")
			1
		}
	}
