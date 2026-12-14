extends SceneTree
## Renders the Space Pro settings row and the shared footer with the music controls.
const Menu := preload("res://scripts/library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")

class Plugin extends RefCounted:
	func has_java_method(method: String) -> bool: return method in ["gaze_pinch_state", "is_space_pro"]
	func is_space_pro() -> bool: return true
	func gaze_pinch_state() -> int: return Gaze.ON | Gaze.SYSTEM_PINCH

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/eye-switch")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1050); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60
	viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu)
	menu.settings_provider = func(): return {"version": "0.19.13"}
	menu.toggle(); menu.section = Menu.Section.SETTINGS; menu.tab = Menu.CONTROLS_TAB
	var gaze := Gaze.new()
	gaze.start(Plugin.new(), true)
	menu.session_controls_provider = func(): return {"eye_switch": gaze.quick_switch, "eye_pointing": gaze.active(), "passthrough_visible": true}
	menu.controls_page.gaze_pinch = gaze; menu.controls_page.mode = 1
	I18n.use(OS.get_environment("EYE_SWITCH_LANGUAGE") if OS.has_environment("EYE_SWITCH_LANGUAGE") else "zh")
	for name in ["on", "off", "temporary-on", "footer-eyes", "footer-hand", "footer-music"]:
		if name == "off": gaze.choose(false)
		if name == "temporary-on": gaze.choose(true, false)
		if name == "footer-eyes":
			menu.section = Menu.Section.RECENT
			viewport.size = Vector2i(1600, 240)
			camera.projection = Camera3D.PROJECTION_ORTHOGONAL
			camera.size = 0.24
			menu.position = Vector3(0.12, 0.65, -1.4)
		if name == "footer-hand": gaze.choose(false, false)
		if name == "footer-music": menu.music_quick.expanded = true
		menu.refresh()
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("%s-%s.png" % [I18n.choice, name]))
	quit(0)
