extends SceneTree
## Pictures of the "Stabilization" row of an Insta360 recording, both layouts and four languages (run with a window).
const Menu := preload("res://scripts/modern_ui/player.gd")
const I18n := preload("res://scripts/i18n.gd")

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/insta360/render")
	DirAccess.make_dir_recursive_absolute(output)
	var view := SubViewport.new(); view.size = Vector2i(1500, 1000); view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(view)
	var camera := Camera3D.new(); camera.fov = 52; view.add_child(camera)
	var state := {"has_video": true, "title": "VID_20010103_120000_00_005.insv", "geometry": 3, "stereo": false, "viewing_eye": 0,
		"insta360_steady_available": true, "insta360_steady": true, "duration_ms": 26000, "position_ms": 4000, "playing": true}
	for layout in ["classic", "modern"]:
		var menu: Node3D = Menu.new()
		menu.ui_prefs.layout = layout
		menu.state_provider = func(): return state
		camera.add_child(menu); menu.position = Vector3(0, -.3, -1.8)
		for language in ["zh", "zh_Hant", "en", "ja"]:
			I18n.use(language)
			if not menu.visible: menu.toggle()
			menu._activate(Menu.SCREEN_SETTINGS)
			menu.refresh()
			for i in 4: await RenderingServer.frame_post_draw
			if view.get_texture().get_image().save_png(output.path_join("%s_%s.png" % [layout, language])) != OK: push_error("Cannot save")
			menu.dismiss()
		menu.queue_free()
		await process_frame
	quit()
