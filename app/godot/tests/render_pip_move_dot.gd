extends SceneTree
## Renders a picture-in-picture window with the eyes' move dot under its bar (eye_move_handle.gd):
## at rest (no bar, no dot), looked at, and with the eyes on the dot.
const PipTest := preload("res://tests/test_video_pip.gd")
const Handle := preload("res://scripts/eye_move_handle.gd")
const I18n := preload("res://scripts/i18n.gd")

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/eye-move-handle")
	DirAccess.make_dir_recursive_absolute(output)
	I18n.use("zh")
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1200, 900); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var origin := Node3D.new(); viewport.add_child(origin)
	var camera := Camera3D.new(); camera.fov = 50; origin.add_child(camera)
	var video := PipTest.Surface.new(); origin.add_child(video); video.geometry = 3; video.stereo_sbs = true; video._apply_geometry()
	video.panel.visible = false
	video.pip.toggle_slot(1, camera.global_transform)
	var window: Node3D = video.pip.windows[1]
	window.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 0.08, -1.2))
	var picture := Image.create(480, 270, false, Image.FORMAT_RGB8)
	for y in 270:
		for x in 480: picture.set_pixel(x, y, Color(0.12 + 0.5 * x / 480.0, 0.25 + 0.3 * y / 270.0, 0.55 - 0.3 * x / 480.0))
	window.show_image(ImageTexture.create_from_image(picture)); window.frame.visible = true
	var handle: Node3D = Handle.new(); viewport.add_child(handle)
	await process_frame
	for name in ["rest", "looked-at", "on-dot"]:
		window.move_dot = true
		window.controls = name != "rest"; window.refresh()
		var target: Node3D = window if window.move_dot_point() != null else null
		var rays := {}
		if name == "on-dot": rays["right_hand"] = [camera.global_position, (window.to_global(window.move_dot_point()) - camera.global_position).normalized()]
		handle.place(target, rays, camera.global_position, false)
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("pip-%s.png" % name))
	quit(0)
