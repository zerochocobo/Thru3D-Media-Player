extends SceneTree
## Preview of the − and + buttons on the flat screen's distance and size sliders.
const Menu := preload("res://scripts/player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/slider-nudge")
var state := {"has_video": true, "title": "旅行 · Travel", "geometry": 0, "source_uri": "file:///fixture.mp4", "duration_ms": 120000,
	"position_ms": 60000, "playing": true, "screen_distance": 3.05, "screen_scale": 101.0, "screen_dimensions": Vector2(3.2, 1.8)}
func _initialize() -> void: call_deferred("run")
func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1500, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60; viewport.add_child(camera)
	var failed := false
	for shot in [["zh", 3.05, "placement-zh"], ["en", 50.0, "placement-en-limit"]]:
		I18n.use(shot[0]); state.screen_distance = shot[1]
		var menu := Menu.new(); viewport.add_child(menu); menu.set_process(false)
		menu.state_provider = func(): return state.duplicate(true)
		menu.visible = true; menu.position = Vector3(0, -0.42, -1.15); menu.section = 1; menu._adjustment = "screen"; menu.refresh()
		if not menu._adjust_rows.values().any(func(row): return row.key == "screen_distance"): menu._activate(Menu.SCREEN_PLACEMENT_GROUP)
		for frame in 3: await process_frame; await RenderingServer.frame_post_draw
		failed = failed or viewport.get_texture().get_image().save_png(output.path_join(shot[2] + ".png")) != OK
		menu.free()
	print("Slider nudge previews failed=%s" % failed)
	quit(1 if failed else 0)
