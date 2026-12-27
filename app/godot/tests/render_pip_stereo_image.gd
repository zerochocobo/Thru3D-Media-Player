extends SceneTree
## Each eye reads its own half of a stereo picture in a picture window, without the other eye's edge.
const PipWindow := preload("res://scripts/video_pip_window.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func shot(viewport: SubViewport, path: String) -> Image:
	for frame in 4: await process_frame
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.save_png(path)
	return image

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/video-pip/stereo")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1200, 900); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 50; viewport.add_child(camera)
	var window := PipWindow.new(); viewport.add_child(window)
	window.position = Vector3(0, 0.05, -0.8)
	window.controls = true
	for packing in [["side", {"stereo": true}, false], ["swapped", {"stereo": true, "swap": true}, true], ["stacked", {"stereo": true, "top_bottom": true}, false]]:
		var stacked: bool = packing[1].get("top_bottom", false)
		var image := Image.create(320, 640, false, Image.FORMAT_RGBA8) if stacked else Image.create(960, 270, false, Image.FORMAT_RGBA8)
		image.fill(Color.RED)
		var part := Vector2i(image.get_width(), image.get_height() / 2) if stacked else Vector2i(image.get_width() / 2, image.get_height())
		image.fill_rect(Rect2i(image.get_size() - part, part), Color.BLUE)
		image.generate_mipmaps()
		window.show_image(ImageTexture.create_from_image(image), packing[1])
		for eye in 2:
			window.image_material.set_shader_parameter("test_eye", eye)
			var seen := await shot(viewport, output.path_join("%s-%d.png" % [packing[0], eye]))
			var wrong := 0; var right := 0
			for x in range(-9, 10):
				for y in range(-9, 10):
					var spot := camera.unproject_position(window.to_global(Vector3(x * window.size.x / 20, y * window.size.y / 20, 0)))
					var color := seen.get_pixel(int(spot.x), int(spot.y))
					var blue := color.b > color.r
					if blue == ((eye == 1) != packing[2]) and minf(color.r, color.b) < 0.02: right += 1
					else: wrong += 1
			check(wrong == 0, "%s, eye %d sees its half alone: %d right, %d wrong" % [packing[0], eye, right, wrong])
	for failure in failures: push_error(failure)
	print("Picture window stereo render: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
