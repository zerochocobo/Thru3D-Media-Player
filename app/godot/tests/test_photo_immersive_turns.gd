extends SceneTree
## Turning between immersive pictures: neighbours are fetched ahead, the next one is decoded out of spare memory,
## and "cut" keeps the old picture until the new one stands there whole. Real files, decoding and textures.
const Photo := preload("res://scripts/photo_display.gd")
const Fixtures := preload("res://tests/test_photo_preload.gd")
const Presentation := preload("res://tests/test_photo_presentation.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const MIB := 1024 * 1024
var checks := 0
var failures: Array[String] = []
var folder := "user://photo_immersive_%d" % Time.get_ticks_usec()
var colors := [Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW]

class Host extends Fixtures.Host:
	var policy := {"spare_bytes":4096 * MIB, "cache_limit":768 * MIB, "retain":true, "work":true}
	var hold_opens := false
	var failing := false
	var hold_preloads := false # downloads stay half here
	func complete() -> void:
		if not hold_preloads: super.complete()
	func has_java_method(method: String) -> bool:
		return (method == "background_resource_policy" and not policy.is_empty()) or method in ["copy_layer_band"] or super.has_java_method(method)
	func background_resource_policy() -> String: return JSON.stringify(policy)
	func open_photo(uri: String) -> int:
		if not hold_opens and not failing: return super.open_photo(uri)
		opens += 1
		var file := make_file(uri)
		if failing: ready.call_deferred(file.id, '{"state":"error"}')
		else: pending[file.id] = file.path
		return int(file.id)
	func create_layer_image(_slot: int, _w: int, _h: int, _levels: int, _static: bool) -> bool: return true
	func acquire_layer_image(_slot: int) -> int: return 1
	func copy_layer_band(_slot: int, _texture: int, _row: int, _rows: int) -> bool: return true
	func release_layer_image(_slot: int, _mips: bool) -> bool: return true
	func destroy_layer_image(_slot: int) -> void: pass

class Layer extends Presentation.Layer:
	var panos: Array[Vector4] = []
	func show(surface: Node3D, origin: XROrigin3D, source: int = SURFACE, size := Vector2(SURFACE_SIZE, SURFACE_SIZE), stereo: int = -1,
			inset := Vector2.ZERO, pano := Vector4(0, 0, 1, 1), blend := OPAQUE, extras: Array = [], processed := false) -> bool:
		panos.append(pano)
		submissions += 1; keys.append(surface._layer_key)
		return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func _initialize() -> void: run.call_deferred()

func make(names: Array, layered := false, policy: Variant = null) -> Node3D:
	var photo := Photo.new(); photo.history_enabled = false; photo.auto_depth = false
	photo.mode_memory = Memory.new("user://immersive-%d" % photo.get_instance_id())
	root.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
	var host := Host.new(); host.folder = ProjectSettings.globalize_path(folder); host.ready = photo._on_ready
	if policy != null: host.policy = policy
	photo.platform = host; photo.screen_curve = 0
	photo.autoplay.set_effect("cut")
	var origin := XROrigin3D.new(); photo.add_child(origin)
	var camera := XRCamera3D.new(); origin.add_child(camera); photo.view_camera = camera
	if layered: photo.video_layer = Layer.new(host)
	var entries: Array[Dictionary] = []
	for name in names: entries.append({"uri":"file://" + ProjectSettings.globalize_path(folder.path_join(name)), "title":name})
	photo.open_image(entries[0].uri, entries[0].title, entries)
	return photo

## Frames until [done], at most five seconds.
func until(photo: Node3D, done: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		if not photo.platform.hold_opens: photo.platform.complete()
		photo._process(1.0 / 72.0)
		if done.call(): return true
		await process_frame
	return false

func settled(photo: Node3D) -> bool:
	return await until(photo, func(): return not photo.loading and not photo._presentation_pending and not photo._transition_active and photo._reveal_seconds == 0.0)

func has_pixels(photo: Node3D, at: int) -> bool:
	return photo._prefetched.get(at, {}).get("result", {}).has("image")

func fetched(photo: Node3D, at: int) -> bool:
	return photo._prefetched.get(at, {}).has("info")

## The eye buffers or the layer show a picture in this frame.
func visible(photo: Node3D) -> bool:
	return photo.panel.visible and float(photo.material.get_shader_parameter("presentation_opacity")) == 1.0 and not photo.placeholder_visible() and not photo._transition_active

func colour(photo: Node3D) -> Color:
	var image: Image = photo._texture.get_image()
	return image.get_pixel(image.get_width() / 2, image.get_height() / 2)

func shows(photo: Node3D, at: int) -> bool:
	var seen := colour(photo); var wanted: Color = colors[at]
	return absf(seen.r - wanted.r) < 0.1 and absf(seen.g - wanted.g) < 0.1 and absf(seen.b - wanted.b) < 0.1

func close(photo: Node3D) -> void:
	photo.close_image()
	while photo._thread: photo._process(0.01); await process_frame
	photo.queue_free(); await process_frame

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	for i in colors.size():
		var image := Image.create(4096, 2048, false, Image.FORMAT_RGB8); image.fill(colors[i])
		image.save_jpg(folder.path_join("dome%d_180_sbs.jpg" % i))
		image.resize(1600, 1200); image.save_jpg(folder.path_join("plain%d.jpg" % i))
	var domes := range(4).map(func(i): return "dome%d_180_sbs.jpg" % i)

	# Neighbours ahead, the next one decoded, and turning without opening anything again.
	var photo := make(domes, true)
	var host: RefCounted = photo.platform
	check(await settled(photo) and photo.geometry != 0 and photo.stereo_sbs and shows(photo, 0), "The first dome is shown")
	check(await until(photo, func(): return has_pixels(photo, 1)), "The next dome is fetched and decoded ahead")
	check(photo._prefetched.keys() == [1] and host.preloads == 1, "The far end of the folder is not fetched: turning stops there")
	check(photo.navigate(1) and not photo.loading and photo.index == 1, "A decoded neighbour is there in the same frame")
	check(visible(photo) and shows(photo, 1) and photo._texture_full, "It stands there whole, with nothing sliding")
	check(host.opens == 1, "Nothing was opened again")
	check(fetched(photo, 0) and has_pixels(photo, 0), "The one before is kept for turning back")
	check(await until(photo, func(): return has_pixels(photo, 2)), "The one after next follows")
	check(photo.navigate(-1) and not photo.loading and photo.index == 0 and shows(photo, 0) and host.opens == 1, "Back is as quick")
	# Short of memory the files stay and the pixels go.
	host.policy.spare_bytes = 200 * MIB; photo.resource_budget.poll_at = 0
	photo._process(0.01)
	host.policy.retain = false; photo.resource_budget.poll_at = 0
	photo._process(0.01)
	check(not has_pixels(photo, 1) and fetched(photo, 1), "Under memory pressure only the file is kept")
	await close(photo)

	for policy in [{}, {"spare_bytes":60 * MIB, "cache_limit":768 * MIB, "retain":true, "work":true}]:
		photo = make(domes, false, policy); host = photo.platform
		await settled(photo)
		check(await until(photo, func(): return photo._prefetched.get(1, {}).get("decoded", false)), "The file comes ahead without spare memory: " + str(policy))
		for i in 20: photo._process(0.01); await process_frame
		check(not has_pixels(photo, 1), "Its pixels do not: " + str(policy))
		check(photo.navigate(1) and photo.loading and host.opens == 1, "Turning reads the file already here: " + str(policy))
		check(visible(photo) and shows(photo, 0) and photo.index == 0, "The old dome stays while it is decoded: " + str(policy))
		var covered := true
		var arrived := false
		for i in 600:
			photo._process(1.0 / 72.0)
			covered = covered and visible(photo)
			if not photo.loading: arrived = true; break
			await process_frame
		check(arrived and covered and shows(photo, 1), "No frame between them is empty: " + str(policy))
		await close(photo)

	# Pressing again before the next one came, and one that never comes.
	photo = make(domes); host = photo.platform
	await settled(photo)
	for at in photo._prefetched.keys(): photo._drop_prefetch(at)
	host.hold_opens = true
	check(photo.navigate(1) and photo.loading and photo.slideshow.holding() and visible(photo), "Not yet fetched: the old dome waits")
	check(photo.navigate(1) and photo.pending_index == 2 and photo.slideshow.holding() and visible(photo), "Pressed twice, it still waits")
	photo._apply_geometry()
	check(photo.slideshow.holding() and visible(photo), "Adjusting the view meanwhile does not bring the placeholder")
	host.hold_opens = false
	check(await settled(photo) and photo.index == 2 and shows(photo, 2), "Only the last one pressed is shown")
	for at in photo._prefetched.keys(): photo._drop_prefetch(at)
	host.failing = true
	photo.navigate(1)
	check(await until(photo, func(): return not photo.loading) and not photo.error.is_empty() and visible(photo) and photo.index == 2 and shows(photo, 2) and not photo.slideshow.busy(), "A failed one leaves the old dome")
	await close(photo)

	# The slide keeps its placeholder while the file is on its way. Once it is here only its decoding is waited for,
	# and the old dome stays for that whatever the effect.
	photo = make(domes); photo.autoplay.set_effect("slide"); host = photo.platform
	await settled(photo)
	await until(photo, func(): return photo._prefetched.get(1, {}).get("decoded", false))
	photo._prefetched[1].erase("result"); photo._prefetched[1]["ahead"] = true
	check(photo.navigate(1) and photo.loading and photo.slideshow.holding() and visible(photo) and not photo.placeholder_visible(), "With the file here the old dome waits, whatever the effect")
	check(await settled(photo) and shows(photo, 1) and host.opens == 1, "And gives way to the picture")
	for at in photo._prefetched.keys(): photo._drop_prefetch(at)
	check(photo.navigate(1) and photo.placeholder_visible() and not photo.slideshow.busy(), "Other transitions answer with the placeholder when nothing is here")
	check(await settled(photo) and shows(photo, 2), "And end on the picture")
	await close(photo)

	# A folder with both kinds.
	photo = make(["dome0_180_sbs.jpg", "plain1.jpg", "dome2_180_sbs.jpg"])
	await settled(photo)
	await until(photo, func(): return photo._prefetched.get(1, {}).get("decoded", false))
	check(photo.navigate(1) and await settled(photo) and photo.geometry == 0 and visible(photo) and shows(photo, 1), "Dome to flat cuts")
	check(not photo.slideshow.locked() and photo.panel.transform.is_equal_approx(photo.flat_pose), "The flat window is its own size and place")
	await until(photo, func(): return photo._prefetched.get(2, {}).get("decoded", false))
	check(photo.navigate(1), "Flat to dome")
	check(await settled(photo) and photo.geometry != 0 and visible(photo) and shows(photo, 2) and photo._texture_full, "Flat to dome cuts")
	await close(photo)

	# The layer: the old dome stays submitted, and the stand-in texture goes once the new one is on it.
	photo = make(domes, true); host = photo.platform
	check(await until(photo, func(): return photo.layer_shown and has_pixels(photo, 1)), "The first dome is on the layer")
	check(not photo._texture_full, "With only a small texture in the eye buffers")
	photo._prefetched[1].erase("result"); photo._prefetched[1]["ahead"] = true
	var before: int = photo.video_layer.submissions
	var key: String = photo._layer_key
	photo.navigate(1)
	for i in 3: photo._process_layer()
	check(photo.loading and photo.layer_shown and photo.video_layer.submissions == before + 3 and photo._layer_key == key, "The old dome stays on the layer while the next is read")
	check(photo.video_layer.panos.back() == Vector4(0, 0, 1, 1), "With its own shape")
	check(await until(photo, func(): return not photo.loading) and photo._texture_full and visible(photo), "The new dome is whole before it reaches the layer")
	check(await until(photo, func(): return photo.layer_shown) and photo._layer_key == "color:%d" % photo._display_request, "It moves to the layer")
	check(not photo._texture_full and photo._texture.get_width() <= photo.PROXY_SIZE and photo.material.get_shader_parameter("photo_texture") == photo._texture, "The stand-in texture is given up there")
	await close(photo)

	# Twice the picture is enough spare memory for the next one, whatever else is open. Over the limit it is not kept.
	for limit in [768, 40]:
		photo = make(domes, false, {"spare_bytes":90 * MIB, "cache_limit":limit * MIB, "retain":true, "work":true}); await settled(photo)
		await until(photo, func(): return photo._prefetched.get(1, {}).get("decoded", false))
		if limit == 768: check(await until(photo, func(): return has_pixels(photo, 1)), "Room for the next picture")
		else:
			for i in 60: photo._process(0.01); await create_timer(0.01).timeout
			check(not has_pixels(photo, 1) and not photo._thread, "No room for it over the limit")
		await close(photo)

	# An 8K picture is given back by a worker, and really is.
	photo = make(domes); await settled(photo)
	var big := Image.create(8192, 4096, false, Image.FORMAT_RGBA8); var gone: WeakRef = weakref(big)
	photo._prefetched[7] = {"id":-7, "info":{}, "result":{"image":big}, "decoded":true}; big = null
	photo._drop_prefetch(7)
	check(gone.get_ref() != null and photo._left_pixels.size() == 1, "Dropping it does not free it in the same frame")
	check(await until(photo, func(): return gone.get_ref() == null and photo._giving_back < 0), "A worker does, and is waited for")
	await close(photo)

	# Turned to while its file is still coming: that download goes on, and is not begun again.
	for turn in ["whole", "preview", "error", "left"]:
		photo = make(domes, true); host = photo.platform; host.hold_preloads = true
		await settled(photo)
		check(await until(photo, func(): return photo._prefetch_request > 0), "The next file is on its way: " + turn)
		var coming: int = photo._prefetch_request
		var path: String = host.pending[coming]
		if turn == "whole": photo.autoplay.set_effect("slide")
		check(photo.navigate(1) and photo.loading and photo._request == coming, "It is the one waited for: " + turn)
		check(visible(photo) and shows(photo, 0), "The dome stays around the viewer meanwhile, whatever the effect: " + turn)
		check(host.opens == 1 and not coming in host.cancelled, "Neither asked for again nor ended: " + turn)
		for i in 5: photo._process(0.01); await process_frame
		check(host.preloads == 1, "No other download takes its place: " + turn)
		host.pending.erase(coming); host.hold_preloads = false
		match turn:
			"whole":
				photo._on_ready(coming, JSON.stringify({"state":"ready", "path":path, "cache_bytes":4096}))
				check(await settled(photo) and photo.index == 1 and shows(photo, 1) and host.opens == 1 and coming in host.activated, "It is shown from the joined file")
				check(await until(photo, func(): return host.preloads == 2), "And the one after it follows")
			"preview", "error":
				photo._on_ready(coming, JSON.stringify({"state":"ready", "path":path, "cache_bytes":4096, "preview_only":true} if turn == "preview" else {"state":"error"}))
				check(host.opens == 2 and photo._request != coming and photo.loading, "What a preload cannot give is opened as ever: " + turn)
				check(await settled(photo) and photo.index == 1 and shows(photo, 1), "And shown: " + turn)
			"left":
				photo.navigate(1)
				check(coming in host.cancelled and photo.pending_index == 2 and photo._prefetch_request == 0, "Turned past, it is ended")
				check(await settled(photo) and photo.index == 2 and shows(photo, 2), "And the one after is shown")
		await close(photo)

	for file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(ProjectSettings.globalize_path(folder.path_join(file)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))
	print("Immersive picture turns: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
