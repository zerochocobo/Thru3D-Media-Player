extends SceneTree
## A focused panorama in a gallery layout leaves no other preview floating inside it.
const Photo := preload("res://scripts/photo_display.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
var checks := 0
var failures: Array[String] = []
var folder := "user://photo_wall_panorama_%d" % Time.get_ticks_usec()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func settle(photo: Node3D) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while photo.loading and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	await process_frame

func step(photo: Node3D, frames: int) -> void:
	for f in frames:
		photo.gallery._process(0.016); await process_frame

func shown(photo: Node3D, except: int = -2) -> Array:
	return photo.gallery.cards.keys().filter(func(i): return i != except and photo.gallery.cards[i].node.visible)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var entries: Array[Dictionary] = []
	for i in 12:
		var size := Vector2i(400, 200) if i == 1 else Vector2i(150, 150)
		var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8); image.fill(Color.from_hsv(i / 12.0, 0.7, 0.9))
		var path := ProjectSettings.globalize_path(folder.path_join("%02d.png" % i)); image.save_png(path)
		entries.append({"uri": "file://" + path, "title": "%02d.png" % i, "kind": "image"})
	var photo := Photo.new(); photo.history_enabled = false
	photo.mode_memory = Memory.new(folder.path_join("modes")); root.add_child(photo)
	var camera := Camera3D.new(); camera.position.y = 1.6; root.add_child(camera); photo.view_camera = camera
	photo.flat_pose.origin = Vector3(0, 1.6, -3)
	photo.open_image(str(entries[0].uri), "00.png", entries); await settle(photo)
	photo.set_layout_mode(photo.Gallery.Layout.WALL); await step(photo, 30)
	check(shown(photo).size() == 12, "The wall overview shows every preview")
	photo.gallery.activate(1); await settle(photo); await step(photo, 40)
	check(shown(photo, 1).size() == 11, "A flat focused photo keeps the dimmed wall behind it")
	for projection in [3, 1, 2]:
		photo.set_projection(projection); await step(photo, 5)
		check(shown(photo).is_empty(), "A focused panorama hides every preview: %d" % projection)
	photo.set_projection(3)
	photo.gallery.return_focus(); await step(photo, 40)
	check(shown(photo).size() == 12, "Returning from a panorama brings the wall back")
	photo.gallery.activate(1)
	var leaked := false
	for f in 40:
		await step(photo, 1)
		if not shown(photo, 1).is_empty(): leaked = true
	check(not leaked, "No other preview shows while a panorama zooms in or loads")
	photo.gallery.return_focus(); await step(photo, 40)
	photo.gallery.activate(2)
	var blanked := false
	for f in 30:
		await step(photo, 1)
		if shown(photo, 2).size() < 10: blanked = true
	check(not blanked, "Focusing a flat photo after a panorama never blanks the wall")
	photo.gallery.return_focus(); await step(photo, 40)
	photo.set_layout_mode(photo.Gallery.Layout.SIDES); photo.navigate(-1); await settle(photo); await step(photo, 30)
	check(photo.geometry != 0 and shown(photo).is_empty(), "Side previews leave a panorama")
	photo.set_projection(0); await step(photo, 5)
	check(not photo.gallery.cards.is_empty() and shown(photo).size() == photo.gallery.cards.size(), "Side previews return for a flat photo")
	photo.queue_free(); camera.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Photo wall panorama: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
