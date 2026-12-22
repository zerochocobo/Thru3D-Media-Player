extends SceneTree
const Library := preload("res://scripts/modern_ui/library.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const Hybrid := preload("res://scripts/quest_hybrid.gd")
const I18n := preload("res://scripts/i18n.gd")

class Bridge extends RefCounted:
	var panel := false
	var available := true
	var calls := 0
	func is_panel() -> bool: return panel
	func can_switch() -> bool: return available and calls == 0
	func switch_mode() -> void: calls += 1

class Host extends Node:
	var settings := ConfigFile.new()
	var settings_path := "user://test-hybrid.cfg"
	var xr_camera := Camera3D.new()
	var menu: Node3D
	var _menu_touched_ms := 0
	var playing := false
	func _active_menu() -> Node3D: return menu
	func _has_open_media() -> bool: return playing

var checks := 0
var failed := false
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL ", label)
		failed = true

func _initialize() -> void:
	run.call_deferred()

func has_switch(menu: Node3D) -> bool:
	return menu._buttons.any(func(b): return b.target == menu.SWITCH_QUEST_MODE)

func check_row(menu: Node3D, eye: bool) -> void:
	var row := [menu.MUSIC_OPEN, menu.SWITCH_QUEST_MODE]
	if eye: row.append(menu.EYE_SWITCH)
	row.append_array([menu.FOLLOW, menu.TEMP_PASSTHROUGH])
	var previous := Rect2()
	for target in row:
		var found: Array = menu._buttons.filter(func(b): return b.target == target)
		check(found.size() == 1, "one footer action %s" % target)
		if found.size() != 1: continue
		var rect: Rect2 = found[0].rect
		if previous.has_area():
			check(previous.end.x < rect.position.x, "no overlap, correct order")
			check(is_equal_approx(previous.get_center().y, rect.get_center().y), "same row")
		previous = rect

func run() -> void:
	var host := Host.new()
	root.add_child(host)
	host.add_child(host.xr_camera)
	var menu := Library.new()
	host.menu = menu
	menu.experience._catalog.clear()
	menu.catalog = Demo.Catalog.new()
	host.add_child(menu)
	menu.visible = true
	menu.position = Vector3(0, -0.05, -1.4)
	menu.set_process(false)
	var session := {"eye_switch": false, "passthrough_visible": true, "attic_settings": true, "seat_posture": "sit"}
	menu.session_controls_provider = func(): return session
	menu.refresh()
	check(not has_switch(menu), "absent without bridge")
	for panel in [false, true]:
		var bridge := Bridge.new()
		bridge.panel = panel
		var hybrid := Hybrid.new(host, bridge)
		menu.quest_hybrid = hybrid
		host.add_child(hybrid)
		for layout in ["classic", "modern"]:
			menu.ui_prefs.layout = layout
			for locale in ["zh", "zh_Hant", "ja", "en"]:
				I18n.use(locale)
				bridge.calls = 0
				session.eye_switch = false
				menu.refresh()
				check_row(menu, false)
				session.eye_switch = true
				menu.refresh_session_controls()
				check_row(menu, true)
				menu.music_quick.expanded = true
				menu.refresh_music_quick_controls()
				check_row(menu, true)
				menu.music_quick.expanded = false
				menu.refresh_music_quick_controls()
				session.eye_switch = false
				menu.refresh_session_controls()
				var buttons := menu._buttons.filter(func(b): return b.target == menu.SWITCH_QUEST_MODE)
				check(buttons.size() == 1, "one switch")
				if buttons.size() != 1: continue
				var button: Dictionary = buttons[0]
				var label: Label3D = button.node.get_child(0)
				check(label.text.is_empty(), "icon only")
				check(menu._tips[menu.SWITCH_QUEST_MODE] == I18n.t("Immersive mode" if panel else "Window mode"), "destination")
				var center: Vector3 = button.node.global_position
				var hit := menu.ray_hit(Vector3.ZERO, center.normalized())
				check(hit.get("target") == menu.SWITCH_QUEST_MODE, "ray hit")
				if panel:
					var tap := InputEventScreenTouch.new()
					tap.position = host.xr_camera.unproject_position(center)
					check(root.get_visible_rect().has_point(tap.position), "inside panel")
					var half := Vector3.ONE * menu.FOOTER_HIT_SIZE * 0.5
					for sign_x in [-1, 1]:
						for sign_y in [-1, 1]:
							var corner: Vector3 = center + Vector3(sign_x * half.x, sign_y * half.y, 0)
							check(root.get_visible_rect().has_point(host.xr_camera.unproject_position(corner)), "whole hit area visible")
					tap.pressed = true
					hybrid._input(tap)
					tap.pressed = false
					hybrid._input(tap)
				else:
					menu.press_pointer("right_hand", Vector3.ZERO, center.normalized(), true)
					menu.release_pointer("right_hand", Vector3.ZERO, center.normalized(), true)
				check(bridge.calls == 1, "one switch on input")
				check(not has_switch(menu), "hidden while switching")
				menu._activate(menu.SWITCH_QUEST_MODE)
				check(bridge.calls == 1, "no repeat during switch")
		bridge.calls = 0
		bridge.available = false
		menu.refresh()
		check(not has_switch(menu), "no unsupported switch")
		menu._activate(menu.SWITCH_QUEST_MODE)
		check(bridge.calls == 0, "no unsupported dispatch")
		bridge.available = true
		menu.refresh_session_controls()
		check(has_switch(menu), "available after refresh")
		host.playing = true
		menu.refresh_session_controls()
		check(not has_switch(menu), "hidden during playback")
		check(is_equal_approx(menu.music_quick.anchor.x, menu.MUSIC_ENTRY_X), "restore music")
		menu._activate(menu.SWITCH_QUEST_MODE)
		check(bridge.calls == 0, "stale click ignored during playback")
		host.playing = false
		menu.section = menu.Section.LOCAL
		menu.refresh()
		check(not has_switch(menu), "home only")
		menu.section = menu.Section.RECENT
		menu.quest_hybrid = null
		hybrid.free()
	host.free()
	print("Quest hybrid checks=", checks, " failed=", failed)
	quit(1 if failed else 0)
