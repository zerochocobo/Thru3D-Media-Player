extends SceneTree
## About > Open source licenses: what this package carries, and every text opens.
## PCVR_NOTICES names the runtime folder of a built package, and whole=1 says that it is one.
const Menu := preload("res://pcvr/library.gd")
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
var checks := 0
var failed := false

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+what)

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	if not OS.has_environment("PCVR_NOTICES"):
		OS.set_environment("PCVR_NOTICES",preload("res://pcvr/inference.gd").program().get_base_dir())
	var app := Harness.new()
	root.add_child(app)
	for i in 30: await process_frame
	var menu: Node = app.recent_menu
	var listed: Array = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/licenses.json"))
	var ids := listed.map(func(entry): return entry.id)
	check(ids.has("pcvr-ffmpeg") and ids.has("pcvr-onnx") and ids.has("mnn") and not ids.has("geckoview") and not ids.has("ncnn"),"The components of this player")
	menu.tab = Menu.ABOUT_TAB
	menu._activate(Menu.NAV_BASE+Menu.Section.SETTINGS)
	menu.open_settings_page("licenses")
	check(menu.rows.size()==listed.size(),"Every one is listed")
	var whole := "whole=1" in OS.get_cmdline_user_args()
	var most := 0
	var letters := 0
	for entry in listed:
		if entry.id in ["godot","godot-third-party"] or not whole and entry.id.begins_with("pcvr"): continue
		var text: String = menu._desktop_license_text(entry.id)
		check(text.length()>150 and not text.contains(char(0xFFFD)),"Text of "+str(entry.id)+": "+str(text.length()))
	for row in menu.rows.duplicate():
		var began := Time.get_ticks_msec()
		menu._choose(row)
		most = maxi(most,Time.get_ticks_msec()-began)
		letters = maxi(letters,"".join(menu.account_panel.license_lines).length())
		check(menu.account_panel.view=="license" and menu.account_panel.license_lines.size()>(5 if whole else 0),"Reader opens "+str(row.title))
		check(menu.account_panel.license_lines.all(func(line): return line.length()<=40 or menu.text_width(line,19)<=1.121),"Lines fit: "+str(row.title))
		menu.account_panel.close()
		menu.refresh()
	print("PCVR_TEST slowest ms=",most," longest=",letters)
	check(most<3000,"No long wait: %d ms"%most)
	menu.close_settings_page()
	menu.open_settings_page("credits")
	check(menu.rows.size()==listed.size(),"The same ones are thanked")
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
