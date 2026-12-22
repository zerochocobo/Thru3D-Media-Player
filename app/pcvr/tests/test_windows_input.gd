extends SceneTree
## Exercise text already committed by Windows. Composition and candidate windows
## need an actual IME session. Input events stay inside this test viewport.
class Host extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var passed := 0
var failures := 0
func check(value: bool, msg: String) -> void:
	if value: passed += 1
	else:
		failures += 1
		push_error(msg)

func _initialize() -> void:
	run.call_deferred()

func type_key(key: Key, point: int=0) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	event.unicode = point
	root.push_input(event)
	event.pressed = false
	root.push_input(event)

func run() -> void:
	var app := Host.new()
	app.settings_path = "user://pcvr-keyboard-test.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	var keyboard: RefCounted = app.recent_menu.system_text_input
	var live := []
	var accepted := []
	keyboard.begin("smb_host","",64,func(t): live.append(t),func(t): accepted.append(t),Callable(),Callable(),true)
	await process_frame
	check(keyboard.editor.has_focus() and not keyboard.custom,"Windows input focus")
	type_key(KEY_A,97)
	type_key(KEY_NONE,0x4E2D)
	await process_frame
	check(not live.is_empty() and live.back()=="a中","Committed Unicode text")
	type_key(KEY_BACKSPACE)
	type_key(KEY_ENTER)
	await process_frame
	check(accepted==["a"] and not keyboard.active() and not keyboard.editor.has_focus(),"Backspace and submit")
	keyboard.begin("smb_password","",36,func(_t): pass,func(_t): pass,Callable(),Callable(),true,true)
	await process_frame
	check(keyboard.editor.secret and keyboard.editor.has_focus(),"Secret input")
	type_key(KEY_C,99)
	keyboard.cancel()
	check(not keyboard.editor.has_focus() and not keyboard.editor.visible,"Secret input dismissal")
	var library: Node = app.recent_menu
	library.show()
	library._activate(library.NAV_BASE+library.Section.MEDIA_SERVER)
	await create_timer(0.2).timeout
	var panel: RefCounted = library.account_panel
	panel.open("server")
	panel.choose(panel.rows().filter(func(row): return row.get("account_provider","")=="emby").front())
	panel.field = "name"
	panel._use_system_keyboard()
	await process_frame
	check(keyboard.active("account_name") and keyboard.editor.has_focus(),"Account form opens the engine editor")
	type_key(KEY_B,98)
	type_key(KEY_NONE,0x6587)
	await process_frame
	check(panel._input_draft("name")=="b文","Composed account name reaches the PC form")
	panel.close()
	check(not keyboard.active(),"Leaving the form ends editing")
	print("PCVR_SYSTEM_INPUT passed=",passed," failed=",failures)
	app.queue_free()
	await process_frame
	quit(1 if failures else 0)
