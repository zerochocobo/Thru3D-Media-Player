extends SceneTree
## Pictures of the sample content's invitations on both layouts, and of a photo's 3D half way through its sweep.
const Render := preload("res://tests/render_second_ui.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const PhotoHost := preload("res://scripts/modern_ui/photo.gd")
const Photo := preload("res://scripts/photo_display.gd")
const Presentation := preload("res://tests/test_photo_presentation.gd")
const Experience := preload("res://scripts/builtin_experience.gd")
const I18n := preload("res://scripts/i18n.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/sample-guide")
var view := SubViewport.new()
var camera := Camera3D.new()
var failures: Array[String] = []
var checks := 0
var samples := Experience.new()

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func grab(name: String) -> Image:
	for frame in 3: await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	image.save_png(output.path_join(name + ".png"))
	return image

func plates(menu: Node3D, name: String) -> void:
	var edge: Vector2 = menu._backdrop.mesh.size * 0.5
	var before := -INF
	var row: Array = menu._invited.duplicate()
	row.sort_custom(func(a, b): return a.node.position.x < b.node.position.x)
	for button in row:
		var plate: MeshInstance3D = button.invite_plate
		var x: float = button.node.position.x + plate.position.x
		var half: float = plate.mesh.size.x * 0.5
		check(x - half >= before, name + ": the plates do not overlap")
		check(absf(x - menu._backdrop.position.x) + half <= edge.x + 0.001, name + ": the plate stays on the bar")
		var arrow: MeshInstance3D = button.invite_arrow
		check(is_zero_approx(plate.position.x + arrow.position.x), name + ": arrow points at its own button centre")
		check(absf(arrow.position.x) + arrow.mesh.size.x * 0.5 <= half, name + ": the arrow starts under its own caption")
		check(plate.position.y + arrow.position.y - arrow.mesh.size.y * 0.5 > button.rect.size.y * 0.5, name + ": arrow clears the button")
		for decoration in [plate, arrow]:
			var hit: Dictionary = menu.ray_hit(decoration.to_global(Vector3(0, 0, 0.4)), -decoration.global_basis.z)
			check(hit.is_empty(), name + ": reading the invitation does not aim at a control")
		var face := Rect2(Vector2(x, button.node.position.y + plate.position.y) - plate.mesh.size * 0.5, plate.mesh.size)
		for other in menu._buttons:
			if other == button or other.node.get_parent() != menu or not other.node.visible: continue
			check(not face.intersects(other.rect), "%s: the plate leaves button %d free" % [name, other.target])
		before = x + half

func gaze(menu: Node3D, name: String) -> void:
	menu.head_pointers["right_hand"] = true
	menu.eye_pointers["right_hand"] = true
	for button in menu._invited:
		var node: Node3D = button.node
		var origin := node.to_global(Vector3(0, 0, 0.4))
		menu.update_pointer("right_hand", origin, -node.global_basis.z, true)
		check(menu._hover.right_hand == button.target, name + ": gaze hits the original button")
		for other in menu._invited:
			var color: Color = other.node.material_override.get_shader_parameter("surface_color")
			check((color != other.base_color) == (other.target == button.target), name + ": only the gazed button lights up")
		if name.ends_with("-zh"): await grab("%s-hover-%d" % [name, button.target])
		menu.update_pointer("right_hand", origin, -node.global_basis.z, false)
		check(node.material_override.get_shader_parameter("surface_color") == button.base_color, name + ": looking away restores the original face")
	check(menu.inviting(), name + ": looking does not consume an invitation")
	if menu._invited.is_empty(): return
	# Exercise both choices on the portrait, including the shared completion after a single press.
	var chosen: Node3D = menu._invited[0 if name.ends_with("-zh") else -1].node
	var start := chosen.to_global(Vector3(0, 0, 0.4))
	var direction := -chosen.global_basis.z
	menu.update_pointer("right_hand", start, direction, true)
	menu.press_pointer("right_hand", start, direction, true)
	menu.release_pointer("right_hand", start, direction, true)
	check(not menu.inviting() and menu.sample_guides.is_empty(), name + ": using either effect ends the sample's guidance")
	menu.refresh()
	check(not menu.inviting(), name + ": no invitation after redraw")

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	view.size = Vector2i(1500, 560); view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	camera.fov = 24; camera.position = Vector3(0, 0.02, 0); view.add_child(camera)
	var film := Render.video_state().merged({"title": "陶艺工作室", "source_uri": "file:///pottery.mp4", "depth_requested": false, "alpha_requested": false,
		"depth_enabled": false, "alpha_available": true, "depth_available": true}, true)
	var portrait := Render.photo_state().merged({"title": "窗边人像", "source_uri": "file:///portrait.jpg", "geometry": 0, "layout": 0, "count": 2, "index": 0}, true)
	for layout in ["classic", "modern"]:
		for sample in [["video-3d", Player, film, "pottery-studio"], ["video-passthrough", Player, film, "studio-portrait"],
				["photo-both", PhotoHost, portrait, "window-portrait"], ["photo-3d", PhotoHost, portrait, "greenhouse-after-rain"]]:
			for language in I18n.ids():
				I18n.use(language)
				var menu: Node3D = sample[1].new()
				menu.ui_prefs.layout = layout
				menu.ui_prefs.apply_theme(ConfigFile.new())
				var entry: Dictionary = samples.entries(language, false).filter(func(item): return item.experience_id == sample[3])[0]
				var state: Dictionary = sample[2].merged({"title": entry.title, "source_uri": entry.uri}, true)
				menu.state_provider = func(): return state.duplicate()
				menu.sample_guides = {entry.uri: Experience.GUIDES[entry.experience_id]}
				view.add_child(menu); menu.set_process(false); menu.position.z = -2.2
				menu.visible = true; menu.refresh()
				var name := "%s-%s-%s" % [layout, sample[0], language]
				check(menu._invited.size() == (2 if sample[0] == "photo-both" else 1), name + ": %d invited" % menu._invited.size())
				plates(menu, name)
				await grab(name)
				await gaze(menu, name)
				menu.free()
	await settings()
	I18n.use("zh")
	await sweep()
	for message in failures: push_error(message)
	print("Sample guide render: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

## The sweep's own switch among the 2D to 3D settings.
func settings() -> void:
	view.size = Vector2i(1500, 1060); camera.fov = 50
	var library := preload("res://scripts/modern_ui/library.gd").new()
	library.settings_provider = func(): return {}
	view.add_child(library); library.set_process(false); library.position.z = -1.7
	while library.experience.preparing(): await process_frame
	library.toggle()
	library.section = library.Section.SETTINGS; library.tab = library.VIDEO_TAB
	library.settings_page = "depth"
	for layout in ["classic", "modern"]:
		library.ui_prefs.layout = layout
		library.scale = Vector3.ONE * library.ui_prefs.size_factor(true)
		library.ui_prefs.apply_theme(ConfigFile.new())
		for language in I18n.ids():
			I18n.use(language)
			library.refresh()
			var row: int = library.rows.find_custom(func(item): return item.get("key") == "depth_sweep")
			library._set_scroll(row - 3)
			check(row >= 0 and library.choices.targets.values().any(func(item): return item.get("key", "") == "depth_sweep"), layout + " the 3D sweep-in has its switch " + language)
			await grab("%s-settings-%s" % [layout, language])
	library.free()

func sweep() -> void:
	view.size = Vector2i(1200, 800); camera.fov = 50
	for turned in [0.0, 90.0]:
		var photo := Photo.new(); photo.auto_depth = false; photo.history_enabled = false
		view.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
		photo.platform = Presentation.Host.new()
		var entry: Dictionary = samples.entries("en", false).filter(func(item): return item.experience_id == "greenhouse-after-rain")[0]
		var picture := Image.load_from_file(entry.uri.trim_prefix("file:///").uri_decode())
		picture.convert(Image.FORMAT_RGBA8); picture.resize(1200, 1200 * picture.get_height() / picture.get_width()); picture.generate_mipmaps()
		photo.queue.assign([{"uri": entry.uri, "title": "Greenhouse"}])
		photo.index = 0; photo.local_uri = entry.uri; photo._display_request = 10; photo._request = 10
		photo._size = picture.get_size(); photo.screen_curve = 0; photo.flat_pose.origin = Vector3(0, 0, -3)
		photo.base_screen_rotation = turned
		photo._texture = ImageTexture.create_from_image(picture)
		photo.material.set_shader_parameter("photo_texture", photo._texture)
		photo._display_info = {"width": picture.get_width(), "height": picture.get_height(), "path": "unused.jpg"}
		photo._apply_geometry(); photo.panel.visible = true
		photo.screen_scale = 0.8; photo._apply_geometry()
		await grab("sweep-%d-before" % turned)
		# The stand-in pair is shifted and tinted so that the picture shows where it already took over.
		var pair := Image.create(picture.get_width() * 2, picture.get_height(), false, Image.FORMAT_RGBA8)
		var shifted := picture.duplicate() as Image
		shifted.clear_mipmaps(); shifted.adjust_bcs(1.0, 1.0, 1.5)
		for eye in 2: pair.blit_rect(shifted, Rect2i(Vector2i.ZERO, picture.get_size()), Vector2i(picture.get_width() * eye, 0))
		var near := Image.create(8, 8, false, Image.FORMAT_RF); near.fill(Color(0.5, 0, 0))
		photo.set_depth_by_hand(true)
		photo._finish_depth(10, {"image": near, "rect": Vector4(0, 0, 1, 1), "stereo_image": pair, "strength": photo.depth_strength,
			"rotation": photo._stereo_rotation(), "convergence": photo.DepthPosition.convergence(photo.depth_position)}, false)
		check(photo.slideshow.fading, "The photo sweeps at %d degrees" % turned)
		for step in 27: photo.slideshow.tick(1.0 / 60.0)
		await grab("sweep-%d-halfway" % turned)
		photo.free()
