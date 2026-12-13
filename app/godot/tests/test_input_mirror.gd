extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://tests/test_web_browser_panel.gd")
const Favorites := preload("res://scripts/favorite_store.gd")
var checks := 0
var failures := 0

class Platform extends "res://tests/account_platform_fixture.gd":
	var inputs := {}
	func account_input_draft(id: int, field: String) -> String:
		return inputs.get(id, {}).get(field, "")
	func account_input(id: int, field: String, action: String, value: String) -> void:
		if field not in ["password", "sms"]: super(id, field, action, value); return
		if not inputs.has(id): inputs[id] = {}
		inputs[id][field] = (account_input_draft(id, field) if action == "append" else "") + value
		account_sessions[id][field + "_length"] = inputs[id][field].length()
		account_sessions[id].revision += 1

class Draft extends RefCounted:
	var state := {"ready": true, "revision": 1, "text": "", "anchor": 0, "caret": 0}
	func system_keyboard_draft() -> String: return JSON.stringify(state)

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures += 1; push_error(message)

func press(menu: Node, id: int) -> void:
	var found: Array = menu._buttons.filter(func(b): return b.target == id)
	check(found.size() == 1, "One target %d" % id)
	if found.is_empty(): return
	var node: Node3D = found[0].node
	var normal := node.global_basis.z.normalized()
	check(menu.ray_hit(node.global_position + normal, -normal).get("target") == id, "Ray reaches %d" % id)
	menu._activate(id)

func _initialize() -> void: run.call_deferred()

func run() -> void:
	var menu := Menu.new()
	root.add_child(menu); menu.visible = true; menu.set_process(false)
	var platform := Platform.new()
	menu.attach_platform(platform)
	var input := menu.system_text_input
	var panel: RefCounted = menu.account_panel
	var secret := "Test_9见!"
	for provider in ["fnos", "emby", "jellyfin", "xbvr", "stash", "webdav", "thunder", "115"]:
		var cloud: bool = provider in ["webdav", "thunder", "115"]
		menu.section = Menu.Section.CLOUD if cloud else Menu.Section.MEDIA_SERVER
		panel.kind = "cloud" if cloud else "server"
		panel.start(panel.kind, provider, "saved")
		platform.account_sessions[panel.session].has_password = true
		press(menu, panel.FIELD + panel.fields.find("password"))
		panel.input("append", secret)
		check(not menu.text_snapshot().contains(secret), "Hidden " + provider)
		press(menu, panel.REVEAL)
		check(menu.text_snapshot().contains(secret) and not JSON.stringify(panel.data).contains(secret), "Only in the visible label " + provider)
		check(not str(Menu._title_cache).contains(secret) and not str(menu._tips).contains(secret), "No persistent caption or tooltip")
		press(menu, panel.BASE + 31)
		check(input.editor.text == secret and input.editor.secret and not input.editor.has_selection(), "Switch preserves password draft")
		input.editor.caret_column = 2
		var generation := input.generation
		press(menu, panel.REVEAL)
		check(input.generation == generation and input.editor.caret_column == 2 and not menu.text_snapshot().contains(secret), "No focus reset")
		press(menu, panel.REVEAL)
		menu._on_android_lifecycle("pause")
		check(not panel.revealed and not menu.text_snapshot().contains(secret), "Pause conceals")
		menu._on_android_lifecycle("resume")
		if provider == "115":
			platform.account_sessions[panel.session].state = "sms"
			platform.account_input(panel.session, "sms", "append", "035619")
			panel.poll()
			check(menu.text_snapshot().contains("035619"), "SMS preserves leading zero")
		panel.close()
	menu.section = Menu.Section.SMB
	menu._open_editor({"host": "nas", "has_password": true})
	press(menu, Menu.FIELD_BASE + 3)
	menu._editor.password = secret
	press(menu, Menu.EDITOR_REVEAL)
	check(menu.text_snapshot().contains(secret), "SMB reveals new input")
	press(menu, Menu.EDITOR_SYSTEM_KEYBOARD)
	check(input.editor.text == secret and not input.editor.has_selection(), "SMB switch retains draft")
	press(menu, Menu.EDITOR_REVEAL)
	check(not menu.text_snapshot().contains(secret), "SMB hides")
	press(menu, Menu.CANCEL)
	menu.section = Menu.Section.DLNA
	menu._open_editor({})
	check(input.mirror.points_at(menu, Menu.FIELD_BASE), "DLNA IP shows a caret")
	press(menu, Menu.FIELD_BASE + 1)
	check(input.mirror.points_at(menu, Menu.FIELD_BASE + 1), "DLNA port shows a caret")
	press(menu, Menu.CANCEL)
	menu.section = Menu.Section.SMB
	menu.settings_provider = func(): return {"show_typed_passwords": true}
	menu._open_editor({"host": "nas"})
	check(menu._editor_revealed, "Preference applies on new form")
	press(menu, Menu.CANCEL)
	menu.section = Menu.Section.RECENT
	menu.collections.store = Favorites.new(ProjectSettings.globalize_path("res://../../build/input-20261213/favorites"))
	var pins := menu.collections
	pins.open_password("enable")
	press(menu, pins.KEY + 7); press(menu, pins.KEY + 9)
	check(menu.text_snapshot().contains("7 9 ○ ○"), "PIN visible")
	press(menu, pins.REVEAL)
	check(menu.text_snapshot().contains("● ● ○ ○"), "PIN hidden")
	pins.close()
	menu.free(); platform.free()
	menu = Menu.new(); root.add_child(menu)
	var web := Browser.Platform.new()
	menu.attach_platform(web); menu.toggle(); menu.set_process(false)
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	input = menu.system_text_input
	var draft := Draft.new()
	input.draft_source = draft
	var url := "https://example.test/" + "folder/".repeat(32) + "tail789"
	menu.web_video.address = url
	menu.web_video.home.action(menu.web_video.home.BASE)
	check(input.mirror.present() and menu.text_snapshot().contains("tail789"), "Opening a long URL shows its end")
	menu._hover.left = menu.web_video.home.BASE
	check(menu._eye_dot_needed("left"), "Eye dot over active field")
	menu._hover.left = menu.web_video.home.PASTE
	check(not menu._eye_dot_needed("left"), "Eye dot stays off elsewhere")
	draft.state.merge({"text": url, "revision": 2, "anchor": 8, "caret": 15}, true)
	input.tick(0.1)
	check(is_instance_valid(input.mirror.highlight) and menu.text_snapshot().contains("example.test"), "Selection brings start into view")
	draft.state.anchor = 120; draft.state.caret = 120
	input.tick(0.1)
	check(input.mirror.selection.x == 120 and not is_instance_valid(input.mirror.highlight), "Selection-only move syncs")
	check(menu.web_video.address == url, "Scrolling leaves URL intact")
	input.tick(0.7)
	check(not input.mirror.bar.visible, "Caret blinks")
	input.cancel()
	menu.web_browser.open(url)
	var browser: RefCounted = menu.web_browser
	browser.tick()
	browser._edit_address(url)
	var window: Node = browser.windows[1]
	window._hover.left = browser.BASE + 3
	check(window._eye_dot_needed("left"), "Address bar gaze, visible=%s, focused=%d, active=%s, target=%d" % [window.visible, browser.focused_window, input.context, input.mirror.target])
	check(window.text_snapshot().contains("tail789"), "Address bar scrolls, caret=%d, buttons=%d" % [input.editor.caret_column, window._buttons.size()])
	browser.close()
	browser.choose({"web_browser": "bookmarks"}); browser.tick()
	browser.library._edit({"url": url})
	browser.library._field("url")
	check(input.mirror.present() and menu.text_snapshot().contains("tail789"), "Bookmark editor tracks end")
	menu.free(); web.free()
	var video := preload("res://tests/test_web_video_panel.gd").Platform.new()
	menu = Menu.new(); root.add_child(menu); menu.attach_platform(video); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	menu.web_video.choose(menu.rows[0])
	check(menu.system_text_input.mirror.present(), "Video URL caret appears while empty")
	menu.system_text_input.set_text("web_video", "https://test/" + "a".repeat(90) + "end123")
	check(menu.text_snapshot().contains("end123"), "Video URL follows the last character")
	menu.free(); video.free()
	print("Input mirror checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
