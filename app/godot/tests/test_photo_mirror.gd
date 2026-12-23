extends SceneTree

const Photo := preload("res://scripts/photo_display.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const Main := preload("res://scripts/main.gd")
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
	for projection in [1, 2, 3]:
		photo.set_projection(projection)
		main._execute_shortcut("mirror_photo")
		menu.refresh_values()
		check(photo.active_mirror() == Vector2i.ZERO and not menu._buttons.any(func(b): return b.target == Menu.MIRROR_HORIZONTAL), "Immersive picture suspends the mirror")
	photo.set_projection(0)
	menu.refresh_values()
	check(photo.active_mirror() == Vector2i.DOWN, "Returning to flat restores the picture")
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
