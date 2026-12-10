extends SceneTree
## Renders Settings > General as first shown, and scrolled to its end, with the internet speed row.
const Menu := preload("res://scripts/library_menu.gd")
class Host extends RefCounted:
	func web_browser_navigate(_url: String) -> void: pass
	func has_java_method(method: String) -> bool: return has_method(method)
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/network-diag").simplify_path()
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1400, 900); viewport.own_world_3d = true; viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60; viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu); menu.set_process(false); menu.visible = true
	menu.platform = Host.new()
	menu.section = Menu.Section.SETTINGS; menu.tab = Menu.GENERAL_TAB
	menu.I18n.use("zh"); menu.refresh()
	var titles: Array = []
	for row in menu.rows: titles.append(str(row.get("title", "")))
	print("ROWS ", titles)
	for name in ["top", "end"]:
		if name == "end": menu._set_scroll(menu.rows.size())
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("general-%s.png" % name))
	menu.visible = false; viewport.queue_free(); await process_frame
	quit(0)
