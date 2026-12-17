extends SceneTree
## Media-server sign-in forms can hand any field to the system keyboard (fnOS user with a Chinese
## user name, 2026-12-08), as the SMB editor does.
const Menu := preload("res://scripts/library_menu.gd")
const Chinese := preload("res://scripts/chinese_input.gd")
const Qiyu := preload("res://scripts/qiyu_controller.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

class Platform extends "res://tests/account_platform_fixture.gd":
	var secrets := {}
	func account_input(id: int, field: String, action: String, text: String) -> void:
		if not account_sessions.has(id): return
		var data: Dictionary = account_sessions[id]
		if action != "replace": super(id, field, action, text); return
		if field == "password": secrets[id] = text; data.password_length = text.length()
		else: data.fields[field] = text
		data.revision += 1

func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)
func type_text(value: String) -> void:
	for index in value.length():
		var event := InputEventKey.new()
		event.unicode = value.unicode_at(index); event.pressed = true; root.push_input(event)
		event = event.duplicate(); event.pressed = false; root.push_input(event)
func button(menu: Node, id: int) -> Dictionary:
	var found: Array = menu._buttons.filter(func(item): return item.target == id)
	return found[0] if not found.is_empty() else {}

func run() -> void:
	var saved := [Chinese.android, Chinese.quest, Chinese.pico, Qiyu.runtime, Chinese.selected]
	# PICO, Quest without and with the in-app Chinese keyboard.
	for profile in [[false, true, false], [true, false, false], [true, false, true]]:
		Chinese.android = true; Chinese.quest = profile[0]; Chinese.pico = profile[1]; Qiyu.runtime = false
		I18n.use("zh"); Chinese.configure(profile[2])
		var platform := Platform.new()
		var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.visible = true; menu.set_process(false)
		menu.section = Menu.Section.MEDIA_SERVER
		var panel: RefCounted = menu.account_panel
		panel.kind = "server"
		panel.start("server", "fnos")
		await process_frame
		var editor: RefCounted = menu.system_text_input
		var label := "profile %s: " % [profile]
		check(panel.field == "host" and not editor.active(), label + "the domain or IP field starts on the form's own keys")
		var switch_button := button(menu, panel.BASE + 31)
		check(not switch_button.is_empty() and switch_button.enabled and switch_button.rect.size.x >= 0.5, label + "the form shows a system input button")
		if switch_button.is_empty(): menu.queue_free(); continue
		var overlap: Array = menu._buttons.filter(func(item): return item.node.get_parent() == menu and item.target != switch_button.target and switch_button.rect.intersects(item.rect))
		check(overlap.is_empty(), label + "the button avoids its neighbours: %s" % [overlap.map(func(item): return item.target)])
		var point: Vector3 = switch_button.node.global_position
		var normal: Vector3 = switch_button.node.global_basis.z.normalized()
		menu.press_pointer("right_hand", point + normal, -normal, true)
		menu.release_pointer("right_hand", point + normal, -normal, true)
		await process_frame
		check(editor.active("account_host") and not editor.custom and not Chinese.active() and editor.editor.has_focus(), label + "the ray press opens the system editor on the address")
		check(button(menu, panel.KEY).is_empty(), label + "the form's own letter keys leave")
		type_text("192.168.1.5：5666"); await process_frame
		var state: Dictionary = platform.account_sessions[panel.session]
		check(state.fields.host == "192.168.1.5:5666", label + "a full-width colon in the address becomes half-width: %s" % state.fields.host)
		menu._activate(panel.FIELD + panel.fields.find("port")); await process_frame
		check(editor.active("account_port") and not editor.custom, label + "the port has its own field on the system keyboard")
		type_text("5666"); await process_frame
		check(state.fields.port == "5666", label + "the port reaches the session: %s" % state.fields.port)
		menu._activate(panel.FIELD + panel.fields.find("username")); await process_frame
		check(editor.active("account_username") and not editor.custom and not editor.editor.secret, label + "the user name stays on the system keyboard")
		type_text("张三"); await process_frame
		check(state.fields.username == "张三", label + "a Chinese user name reaches the session: %s" % state.fields.username)
		menu._activate(panel.FIELD + panel.fields.find("password")); await process_frame
		check(editor.active("account_password") and editor.editor.secret and editor.editor.virtual_keyboard_type == LineEdit.KEYBOARD_TYPE_PASSWORD, label + "the password asks for a masked editor")
		type_text("密码Ab9"); await process_frame
		check(platform.secrets.get(panel.session, "") == "密码Ab9" and not menu.text_snapshot().contains("密码Ab9"), label + "the password stays out of the labels")
		var calls: int = platform.account_calls.size()
		menu._activate(panel.BASE + 6); await process_frame
		check(platform.account_calls.size() == calls + 1 and platform.account_calls.back()[1] == "save_server" and not editor.active(), label + "Test and save ends the text session")
		check(state.fields.username == "张三" and platform.secrets[panel.session] == "密码Ab9", label + "saving keeps what was typed")
		panel.start("server", "fnos"); await process_frame
		check(not panel.system_keyboard and not button(menu, panel.KEY).is_empty(), label + "a new form starts on its own keys again")
		panel.close(); menu.free(); platform.free(); await process_frame
	# QIYU shows no system keyboard in VR.
	Chinese.android = true; Chinese.quest = false; Chinese.pico = false; Qiyu.runtime = true; Chinese.configure(true)
	var qiyu_platform := Platform.new()
	var qiyu_menu := Menu.new(); root.add_child(qiyu_menu); qiyu_menu.attach_platform(qiyu_platform); qiyu_menu.visible = true; qiyu_menu.set_process(false)
	qiyu_menu.account_panel.kind = "server"; qiyu_menu.account_panel.start("server", "fnos"); await process_frame
	check(button(qiyu_menu, qiyu_menu.account_panel.BASE + 31).is_empty(), "QIYU has no system input button")
	qiyu_menu.account_panel.close(); qiyu_menu.free(); qiyu_platform.free()
	Chinese.android = saved[0]; Chinese.quest = saved[1]; Chinese.pico = saved[2]; Qiyu.runtime = saved[3]; Chinese.configure(saved[4])
	print("account system input: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL ", failure)
	quit(1 if not failures.is_empty() else 0)
