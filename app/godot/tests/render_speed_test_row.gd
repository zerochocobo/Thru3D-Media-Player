extends SceneTree
## Renders the Network tab, with the internet speed row, manual proxy and bypass controls.
const Menu := preload("res://scripts/library_menu.gd")
const Host := preload("res://tests/test_network_settings.gd").Host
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
	menu.section = Menu.Section.SETTINGS
	for lang in preload("res://scripts/i18n.gd").ids():
		menu.I18n.use(lang)
		for name in ["default", "browser", "playback", "advanced"]:
			menu.platform.config.merge({"browser_mode": "default" if name == "default" else "manual",
				"browser_host": "192.168.1.100", "playback_host": "proxy.example.net",
				"playback_mode": "default" if name == "default" else "browser" if name == "browser" else "manual",
				"restart_required": name != "default"}, true)
			menu._activate(Menu.TAB_BASE + Menu.NETWORK_TAB)
			if name == "playback": menu._set_scroll(menu._max_scroll())
			if name == "advanced": menu._choose(menu.rows.back())
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join("network-%s-%s.png" % [lang, name]))
	menu.visible = false; viewport.queue_free(); await process_frame
	quit(0)
