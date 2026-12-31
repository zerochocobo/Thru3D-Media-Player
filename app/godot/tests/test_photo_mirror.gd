extends SceneTree

const Photo := preload("res://scripts/photo_display.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const Main := preload("res://scripts/main.gd")
const Info := preload("res://scripts/image_info.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok: failures.append(description)

func _initialize() -> void: call_deferred("_run")

func settle(photo: Node3D) -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while photo.loading and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	check(not photo.loading and photo.error.is_empty(), "Decoded photo is ready")

## What the eyes are given: the flip, and whether they trade their pictures.
func seen(photo: Node3D) -> Array:
	return [photo.material.get_shader_parameter("mirror_axes"), photo.material.get_shader_parameter("swap_eyes")]

## The background made of a flipped panorama shows what the picture did: for every way a camera turns its files, and
## each eye its own half.
func backgrounds(photo: Node3D) -> void:
	var kept := [photo._metadata, photo.stereo_sbs, photo.top_bottom, photo._mirror_axes, photo._size]
	photo.set_projection(3)
	for orientation in range(1, 9):
		var file := Image.create(6, 4, false, Image.FORMAT_RGB8)
		for y in 4: for x in 6: file.set_pixel(x, y, Color8(x * 40, y * 60, 0))
		for packing in 3:
			for axes: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
				photo.stereo_sbs = packing > 0; photo.top_bottom = packing == 2; photo._mirror_axes = axes
				photo._metadata = {"path": "x.jpg", "orientation": orientation, "width": 4096, "height": 2048 if packing == 0 else (4096 if packing == 2 else 1024)}
				var source: Dictionary = photo.background_source()
				if source.is_empty(): check(false, "A panorama can be the background: %d %d" % [orientation, packing]); continue
				var upright: Image = file.duplicate(); Info.orient(upright, orientation)
				var given: Image = file.duplicate(); Info.orient(given, source.orientation)
				for eye in 2:
					var expected := half(upright, packing, (eye + (axes.x if packing else 0)) % 2)
					if axes.x: expected.flip_x()
					if axes.y: expected.flip_y()
					var shown := half(given, packing, 1 - eye if source.swap_eyes else eye)
					check(shown.get_data() == expected.get_data(), "Background of orientation %d, packing %d, flipped %s, eye %d" % [orientation, packing, axes, eye])
	photo._metadata = kept[0]; photo.stereo_sbs = kept[1]; photo.top_bottom = kept[2]; photo._mirror_axes = kept[3]; photo._size = kept[4]

func half(image: Image, packing: int, eye: int) -> Image:
	if packing == 0: return image.duplicate()
	var size := image.get_size() / (Vector2i(2, 1) if packing == 1 else Vector2i(1, 2))
	return image.get_region(Rect2i(Vector2i(size.x * eye, 0) if packing == 1 else Vector2i(0, size.y * eye), size))

func _run() -> void:
	var main := Main.new()
	var photo := Photo.new()
	root.add_child(photo)
	main.photo_active = true
	main.photo = photo
	main.video = preload("res://scripts/mpv_video_display.gd").new()
	root.add_child(main.video)
	main.video.set_process(false)
	var dir := ProjectSettings.globalize_path("res://../../build/photo-mirror-tests/memory-%d" % Time.get_ticks_usec())
	photo.mirror_memory = Photo.MirrorMemory.new(dir)
	main.video.mode_memory.directory = dir
	var image := Image.create(16, 8, false, Image.FORMAT_RGB8)
	DirAccess.make_dir_recursive_absolute(dir)
	var entries := []
	for name in ["first.png", "second.png"]:
		var path := dir.path_join(name)
		image.save_png(path)
		entries.append({"uri": "file://" + path, "title": name, "kind": "image"})
	photo.open_image(entries[0].uri, entries[0].title, entries)
	await settle(photo)
	photo.rotate_clockwise()
	var menu := Menu.new()
	root.add_child(menu)
	menu.state_provider = photo.snapshot
	menu.adjustment_requested.connect(main._on_photo_adjustment)
	menu.visible = true
	menu.section = 1
	menu._adjustment = "photo_view"
	menu.refresh()
	for step in [[Menu.MIRROR_HORIZONTAL, Vector2i.RIGHT], [Menu.MIRROR_VERTICAL, Vector2i.ONE]]:
		menu._activate(step[0])
		check(photo.active_mirror() == step[1], "Picture controls change each axis independently")
		check(menu._mirror_state.text == Menu.I18n.t(Menu.MIRROR_STATES[step[1].x + 2 * step[1].y]), "Current selection follows the buttons")
	check(photo.mode_memory.lookup(photo.local_uri).is_empty(), "Flipping does not save a projection override")
	main._execute_shortcut("mirror_photo")
	check(photo.active_mirror() == Vector2i.DOWN, "Shortcut preserves vertical flip")
	photo.navigate(1)
	await settle(photo)
	check(photo.active_mirror() == Vector2i.ZERO, "Another picture starts neutral")
	photo.mirror_memory = Photo.MirrorMemory.new(dir)
	photo.mirror_memory.load_saved()
	photo.navigate(-1)
	await settle(photo)
	check(photo.active_mirror() == Vector2i.DOWN, "Fresh reader restores this picture")
	# 180, fisheye and 360 alike: the same row, key and memory as the flat picture.
	for projection in [1, 2, 3]:
		photo.set_projection(projection)
		menu._activate(Menu.PHOTO_ADJUST_BACK); menu.section = 0; menu.refresh()
		check(menu._adjustment.is_empty() and menu._buttons.any(func(b): return b.target == Menu.PHOTO_ADJUST and b.enabled), "Projection %d leads to the page" % projection)
		menu._activate(Menu.PHOTO_ADJUST)
		check(photo.active_mirror() == Vector2i.DOWN and seen(photo) == [Vector2(0, 1), false], "The flip goes with the picture into projection %d" % projection)
		for target in [Menu.MIRROR_HORIZONTAL, Menu.MIRROR_VERTICAL, Menu.MIRROR_RESET]:
			check(menu._buttons.any(func(b): return b.target == target and b.enabled), "Projection %d has the whole row" % projection)
		main._execute_shortcut("mirror_photo")
		check(photo.active_mirror() == Vector2i.ONE and seen(photo) == [Vector2(1, 1), true], "The key flips left to right and the eyes trade their pictures")
		menu.refresh_values()
		menu._activate(Menu.MIRROR_VERTICAL)
		check(photo.active_mirror() == Vector2i.RIGHT and seen(photo) == [Vector2(1, 0), true], "Up and down is a choice of its own")
		photo.swap_eyes = true; photo._apply_geometry()
		check(seen(photo) == [Vector2(1, 0), false], "On top of eyes the user swapped")
		photo.swap_eyes = false; photo._apply_geometry()
		var again := Photo.MirrorMemory.new(dir); again.load_saved()
		check(again.lookup(photo.local_uri).get("horizontal", false) and not again.lookup(photo.local_uri).get("vertical", true), "Remembered for this picture")
		menu._activate(Menu.MIRROR_RESET)
		check(photo.active_mirror() == Vector2i.ZERO and seen(photo) == [Vector2.ZERO, false], "Back as it was")
		menu._activate(Menu.MIRROR_VERTICAL)
	backgrounds(photo)
	photo.set_projection(0)
	menu.refresh_values()
	check(photo.active_mirror() == Vector2i.DOWN, "And back on the flat screen")
	menu._activate(Menu.MIRROR_RESET)
	check(photo.active_mirror() == Vector2i.ZERO and photo.screen_rotation == 90, "Reset preserves rotation")
	photo.mirror_memory.load_saved()
	photo.restore_picture_mirror()
	check(photo.active_mirror() == Vector2i.ZERO, "Reset survives reload")
	main.photo_active = false
	main.video.local_uri = "file:///sample.mp4"
	main._execute_shortcut("mirror_video")
	check(main.video.active_mirror() == Vector2i.RIGHT, "Flat video shortcut toggles the video")
	main.video.geometry = 3
	main._execute_shortcut("mirror_video")
	check(main.video.active_mirror() == Vector2i.RIGHT, "The flat binding stays independent of VR controls")
	main._execute_shortcut("mirror_immersive")
	check(main.video.active_mirror() == Vector2i.ZERO, "VR shortcut toggles only the horizontal axis")
	main.video.disc.menu_session = true
	main._execute_shortcut("mirror_immersive")
	main.video.disc.menu_session = false
	main.video.geometry = 0
	check(main.video.active_mirror() == Vector2i.ZERO, "Disc navigation refuses mirror shortcuts")
	var keys: RefCounted = main.controller_bindings
	for pair in [["mirror_video", "video_flat"], ["mirror_immersive", "video_immersive"], ["mirror_photo", "photo"]]:
		check(keys.definition(pair[0]).scope == pair[1] and keys.bindings(pair[0]).is_empty(), "Binding defaults and scope")
		var binding: Dictionary = keys.bind("left_hand", "primary_click")
		check(keys.place(pair[0], binding, pair[1]).get("ok", false) and keys.resolve("left_hand", "primary_click", pair[1]) == pair[0], "Configured button resolves in its own context")
	menu.free()
	main.video.free()
	photo.free()
	main.free()
	for failure in failures: push_error(failure)
	print("Photo mirror: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
