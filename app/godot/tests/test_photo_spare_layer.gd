extends SceneTree
## The next picture goes into a second layer image while the shown one is looked at, and turning trades the two.
## Every frame is asked what the reader sees: a whole picture on the layer, never one that is still being filled and
## never the small stand-in of the eye buffers. Real files, decoding and textures; the layer is counted.
const Photo := preload("res://scripts/photo_display.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Turns := preload("res://tests/test_photo_immersive_turns.gd")
const Presentation := preload("res://tests/test_photo_presentation.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const MIB := 1024 * 1024
const FRONT := VideoLayer.PICTURE_SLOT
const SPARE := VideoLayer.SPARE_SLOT
var checks := 0
var failures: Array[String] = []
var folder := "user://photo_spare_%d" % Time.get_ticks_usec()
var seen: Array[String] = []

class Host extends Turns.Host:
	var slots := {}
	var swaps := 0
	var can_swap := true
	var broken := "" # the step that fails in the spare
	var made := [] # slots created
	func has_java_method(method: String) -> bool:
		if method == "swap_layer_images": return can_swap
		return method == "destroy_layer_image" or super.has_java_method(method)
	func create_layer_image(slot: int, w: int, h: int, _levels: int, _static: bool) -> bool:
		if slot == 8 and broken == "create": return false
		made.append(slot); slots[slot] = {"rows":0, "height":h, "width":w, "whole":false}
		return true
	func acquire_layer_image(slot: int) -> int: return 1 if slots.has(slot) else 0
	func copy_layer_band(slot: int, _texture: int, _row: int, rows: int) -> bool:
		if slot == 8 and broken == "copy": return false
		slots[slot].rows += rows
		return true
	func release_layer_image(slot: int, _mips: bool) -> bool:
		if slot == 8 and broken == "release": return false
		slots[slot].whole = slots[slot].rows == slots[slot].height
		return slots[slot].whole
	func destroy_layer_image(slot: int) -> void: slots.erase(slot)
	func swap_layer_images(a: int, b: int) -> bool:
		if broken == "swap": return false
		swaps += 1
		var first: Variant = slots.get(a); var second: Variant = slots.get(b)
		slots.erase(a); slots.erase(b)
		if second != null: slots[a] = second
		if first != null: slots[b] = first
		return true

class Layer extends Presentation.Layer:
	var sent := 0
	func show(surface: Node3D, _origin: XROrigin3D, _source: int = SURFACE, _size := Vector2(SURFACE_SIZE, SURFACE_SIZE), _stereo: int = -1,
			_inset := Vector2.ZERO, _pano := Vector4(0, 0, 1, 1), _blend := OPAQUE, _extras: Array = [], _processed := false) -> bool:
		submissions += 1; sent = 1; keys.append(surface._layer_key)
		return true
	func hide(_owner: Object = null) -> void: sent = 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func _initialize() -> void: run.call_deferred()

func make(names: Array, effect := "cut", change := {}) -> Node3D:
	var photo := Photo.new(); photo.history_enabled = false; photo.auto_depth = false
	photo.mode_memory = Memory.new("user://spare-%d" % photo.get_instance_id())
	root.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
	var host := Host.new(); host.folder = ProjectSettings.globalize_path(folder); host.ready = photo._on_ready
	for key in change: host.set(key, change[key])
	photo.platform = host; photo.screen_curve = 0
	photo.autoplay.set_effect(effect)
	var origin := XROrigin3D.new(); photo.add_child(origin)
	var camera := XRCamera3D.new(); origin.add_child(camera); photo.view_camera = camera
	photo.video_layer = Layer.new(host)
	var entries: Array[Dictionary] = []
	for name in names: entries.append({"uri":"file://" + ProjectSettings.globalize_path(folder.path_join(name)), "title":name})
	photo.open_image(entries[0].uri, entries[0].title, entries)
	return photo

## What is in front of the reader in this frame.
func view(photo: Node3D) -> String:
	if photo.video_layer.sent > 0:
		return "layer:%d" % photo.index if photo.platform.slots.get(FRONT, {}).get("whole", false) else "HALF"
	if photo.placeholder_visible(): return "card"
	if not photo.panel.visible or float(photo.material.get_shader_parameter("presentation_opacity")) < 1.0: return "nothing"
	return "eyes:%d" % photo.index if photo._texture_full else "small:%d" % photo.index

func frame(photo: Node3D) -> void:
	photo.platform.complete()
	photo._process(1.0 / 72.0)
	seen.append(view(photo))

func until(photo: Node3D, done: Callable, seconds := 8.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		frame(photo)
		if done.call(): return true
		await process_frame
	return false

func rested(photo: Node3D) -> bool:
	return await until(photo, func(): return photo.layer_shown and not photo.loading and photo._upload.is_empty() and photo._thread == null)

func spare_filled(photo: Node3D, at: int) -> bool:
	return await until(photo, func(): return photo._prefetched.has(at) and photo._spare_key == "color:%d" % int(photo._prefetched[at].id))

func close(photo: Node3D) -> void:
	photo.close_image()
	while photo._thread: photo._process(0.01); await process_frame
	check(photo.platform.slots.is_empty(), "Closing gives every layer image back")
	photo.queue_free(); await process_frame

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	for i in 5:
		var image := Image.create(4096, 2048, false, Image.FORMAT_RGB8); image.fill(Color.from_hsv(i / 5.0, 1, 1))
		image.save_jpg(folder.path_join("dome%d_180_sbs.jpg" % i))
		image.save_jpg(folder.path_join("flat%d_sbs.jpg" % i))
		image.resize(1600, 1200); image.save_jpg(folder.path_join("plain%d.jpg" % i))
	var domes := range(5).map(func(i): return "dome%d_180_sbs.jpg" % i)
	var flats := range(5).map(func(i): return "flat%d_sbs.jpg" % i)

	# One after the other with time to look: each is whole from its first frame, forwards and back.
	for kind in [["domes, cut", domes, "cut"], ["domes, slide", domes, "slide"], ["flat pairs, cut", flats, "cut"]]:
		var photo := make(kind[1], kind[2])
		var host: RefCounted = photo.platform
		check(await rested(photo), kind[0] + ": the first is on the layer")
		for at in [1, 2, 3]:
			check(await spare_filled(photo, at), "%s: %d waits in the spare" % [kind[0], at])
			check(photo.layer_shown and host.slots[FRONT].whole and host.slots[SPARE].whole, "%s: the shown one was not touched" % kind[0])
			var front: int = host.made.count(FRONT)
			seen.clear()
			photo.navigate(1)
			check(not photo.loading and photo.index == at and view(photo) == "layer:%d" % at, "%s: %d is whole in the frame it is turned to, not %s" % [kind[0], at, view(photo)])
			for i in 40: frame(photo); await process_frame
			check(seen.all(func(what): return what == "layer:%d" % at), "%s: and nothing changes after it: %s" % [kind[0], str(seen.filter(func(what): return what != "layer:%d" % at))])
			check(host.made.count(FRONT) == front, "%s: the shown image was never filled again" % kind[0])
			check(not photo._texture_full, "%s: no full texture stands in for it" % kind[0])
		check(host.opens == 1, kind[0] + ": nothing was opened twice")
		await close(photo)

	# What the spare is for: with one image the new picture first stood in the eye buffers and then changed over.
	var old_way := make(domes, "slide", {"can_swap":false})
	await rested(old_way)
	await until(old_way, func(): return old_way._prefetched.get(1, {}).get("result", {}).has("image"))
	seen.clear(); old_way.navigate(1)
	for i in 20: frame(old_way); await process_frame
	check("eyes:1" in seen, "Without it this test sees the stand-in of the eye buffers: " + str(seen))
	await close(old_way)

	# The one just left still waits in the spare until the next needs the room.
	var photo := make(domes); var host: RefCounted = photo.platform
	await rested(photo); await spare_filled(photo, 1)
	var first := "color:%d" % photo._display_request
	photo.navigate(1)
	check(photo._spare_key == first and host.slots[SPARE].whole, "The one just left is in the spare")
	photo.navigate(-1)
	check(photo.index == 0 and view(photo) == "layer:0" and host.swaps == 2, "Turned straight back it is there at once")
	await close(photo)

	# Turned before the spare is full, before it has begun, and before it is decoded: the old one stays until then.
	for early in ["filling", "decoded", "file"]:
		photo = make(domes); host = photo.platform
		await rested(photo)
		if early == "filling":
			check(await until(photo, func(): return photo._filling_spare() and int(photo._upload.row) > 0), "Filling has begun")
		else:
			host.can_swap = false
			check(await until(photo, func(): return photo._prefetched.get(1, {}).get("result", {}).has("image")), "Decoded, not in the spare")
			host.can_swap = true
			if early == "file": photo._prefetched[1].erase("result"); photo._prefetched[1]["ahead"] = true
		seen.clear()
		photo.navigate(1); seen.append(view(photo))
		check(await until(photo, func(): return not photo.loading), early + ": it arrives")
		for i in 30: frame(photo); await process_frame
		check(seen.all(func(what): return what in ["layer:0", "layer:1"]) and "layer:0" in seen and seen.back() == "layer:1", "%s: old, then new, nothing between: %s" % [early, str(seen)])
		await close(photo)

	# Pressed again and again: the last one pressed is shown, and no image stays behind.
	photo = make(domes); host = photo.platform
	await rested(photo)
	seen.clear()
	for i in 3:
		photo.navigate(1)
		for j in 3: frame(photo); await process_frame
	check(await until(photo, func(): return not photo.loading and photo.layer_shown and photo.index == 3), "Three quick presses end on the third")
	check(seen.all(func(what): return what.begins_with("layer:")), "With a whole picture in every frame: " + str(seen.filter(func(what): return not what.begins_with("layer:"))))
	await close(photo)

	# Heat does not hold it back, missing memory does; then the old way still works.
	photo = make(domes, "cut", {"policy":{"spare_bytes":4096 * MIB, "cache_limit":768 * MIB, "retain":true, "work":false, "ahead":true, "thermal":3}}); host = photo.platform
	await rested(photo)
	check(await spare_filled(photo, 1), "A hot headset still reads ahead")
	host.policy.retain = false; host.policy.ahead = false; photo.resource_budget.poll_at = 0
	frame(photo); frame(photo)
	check(photo._spare_key.is_empty() and not host.slots.has(SPARE) and host.slots[FRONT].whole and photo.layer_shown, "Short of memory the spare goes, the shown one stays")
	photo.navigate(1)
	check(await until(photo, func(): return photo.index == 1 and photo.layer_shown and not photo.loading) and not host.slots.has(SPARE), "And turning works as before")
	await close(photo)

	# A spare that cannot be made, filled or traded: the picture still comes, and it is not tried every frame.
	for step in ["create", "copy", "release", "swap"]:
		photo = make(domes, "cut", {"broken":step}); host = photo.platform
		await rested(photo)
		await until(photo, func(): return photo._prefetched.get(1, {}).get("result", {}).has("image"))
		for i in 60: frame(photo); await process_frame
		check(host.made.count(SPARE) <= 1 and photo.layer_shown, step + " fails: tried once, the shown one stays")
		photo.navigate(1)
		check(await until(photo, func(): return photo.index == 1 and photo.layer_shown and not photo.loading) and view(photo) == "layer:1", step + " fails: the next one still arrives")
		await close(photo)

	# A new session ends the old images by itself.
	photo = make(domes); host = photo.platform
	await rested(photo); await spare_filled(photo, 1)
	host.slots.clear(); photo.video_layer.generation += 1
	frame(photo)
	check(photo._spare_key.is_empty() and photo._front_key.is_empty(), "Nothing is believed to be in the spare after a new session")
	photo.close_image()
	while photo._thread: photo._process(0.01); await process_frame
	photo.queue_free(); await process_frame

	# 3D made here has its own path: nothing of this starts for it.
	photo = make(range(3).map(func(i): return "plain%d.jpg" % i)); host = photo.platform
	await rested(photo)
	check(photo._keeps_ahead(), "Plain pictures without 3D are kept ahead")
	photo.auto_depth = true
	check(not photo._keeps_ahead(), "With 3D they are not: the pair is shown, not the picture")
	photo.auto_depth = false
	await close(photo)

	for file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(ProjectSettings.globalize_path(folder.path_join(file)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))
	print("Spare photo layer: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
