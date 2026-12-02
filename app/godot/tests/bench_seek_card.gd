extends SceneTree
## Desktop timing of what the seek-bar still card adds per pointer update and per still.
## Numbers are for comparing the paths with each other, not for predicting a headset.
const Menu := preload("res://scripts/player_menu.gd")
const Points := preload("res://scripts/timeline_points.gd")
const Pictures := preload("res://scripts/timeline_point_pictures.gd")

class Host extends RefCounted:
	signal media_list(id: int, payload: String)
	var requests := 0
	func media_server_request(_body: String) -> int:
		requests += 1; return requests
	func media_server_cancel(_id: int) -> void: pass

func _initialize() -> void: call_deferred("_run")

func point(menu: Node3D, position_ms: int) -> void:
	var start: Vector3 = menu.to_global(Vector3(-menu.BAR_SEEK / 2 + menu.BAR_SEEK * position_ms / 300000.0, -0.08, 1))
	menu.update_pointer("left_hand", start, -menu.global_basis.z, true)

func timed(count: int, body: Callable) -> float:
	var start := Time.get_ticks_usec()
	for i in count: body.call(i)
	return float(Time.get_ticks_usec() - start) / count

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var chapters: Array = []
	for i in 5: chapters.append({"title": "Chapter %d" % i, "position_ms": i * 60000})
	var state := {"has_video": true, "title": "Bench", "duration_ms": 300000, "position_ms": 40000, "source_uri": "file:///film.mp4",
		"bookmark_scope": "bench", "bookmarks": [], "timeline_points": [], "bookmark_ready": true, "bookmark_seekable": true, "bookmark_revision": 1}
	var menu := Menu.new(); menu.state_provider = func(): return state
	var host := Host.new(); menu.point_pictures.platform = host
	root.add_child(menu); menu.toggle(); menu.set_process(false)
	var picture := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	for y in 180:
		for x in 320: picture.set_pixel(x, y, Color(x / 320.0, y / 180.0, fposmod(x * y * 0.001, 1.0)))
	var jpeg := picture.save_jpg_to_buffer(0.8)
	var encoded := Marshalls.raw_to_base64(jpeg)

	# 1. A local file: the hover tracker must return at its first test.
	point(menu, 100000)
	var local_tracker := timed(200000, func(_i): menu._track_seek_hover("left_hand", Vector3.ZERO, Vector3.FORWARD, true))
	var local_pointer := timed(3000, func(i): point(menu, 100000 + i % 50 * 1000))
	var local_requests := host.requests

	# 2. A server video with stills along it: every second pointed at is already fetched.
	state.source_uri = "medialib://profile/scene/film"; state.timeline_points = Points.from_metadata({"markers": chapters}); menu.refresh()
	for i in 20:
		point(menu, 100000 + i * 10000 % 200000)
		host.media_list.emit(host.requests, JSON.stringify({"state": "ready", "generation": menu.point_pictures._generation, "available": true,
			"start_ms": 100000 + i * 10000 % 200000, "end_ms": 110000 + i * 10000 % 200000, "image": encoded}))
		while menu.point_pictures._decoding: await process_frame
	var before := host.requests
	var server_pointer := timed(3000, func(i): point(menu, 100000 + i % 200 * 1000))
	var server_requests := host.requests - before
	var still_pointer := timed(3000, func(i): point(menu, 100000))
	var track := timed(3000, func(i): menu._track_seek_hover("left_hand", menu.to_global(Vector3(-0.41 + 0.82 * (100000 + i % 200 * 1000) / 300000.0, -0.08, 1)), -menu.global_basis.z, true))
	print("  server: pointer at rest %.1f  tracker while sweeping %.1f" % [still_pointer, track])
	var empty := timed(200000, func(_i): pass)
	var status := timed(3000, func(i): menu._seek_hover["left_hand"] = 100000 + i % 200 * 1000; menu._refresh_status())
	var card := timed(3000, func(i): menu._seek_hover["left_hand"] = 100000 + i % 200 * 1000; menu._refresh_seek_card())
	var caption := timed(3000, func(i): menu._chapter_caption())
	print("  parts: empty call %.3f  status %.1f  card %.1f  caption %.1f" % [empty, status, card, caption])

	# 3. One still. Parsing, decoding and cropping run on a worker thread; the main thread only starts
	# the task and uploads the texture.
	var payload := JSON.stringify({"state": "ready", "generation": 1, "available": true, "start_ms": 0, "end_ms": 10000, "image": encoded})
	var loader := Pictures.new(); loader.platform = host
	var main_start := 0.0; var main_finish := 0.0; var waited := 0.0
	for i in 50:
		loader._generation = 1; loader._pending = 7; loader._pending_key = "preview:medialib://profile/scene/film"; loader._preview_uri = "medialib://profile/scene/film"
		var t0 := Time.get_ticks_usec(); loader._receive(7, payload); main_start += Time.get_ticks_usec() - t0
		var t1 := Time.get_ticks_usec()
		while loader._decoding: OS.delay_usec(200); await process_frame
		waited += Time.get_ticks_usec() - t1
		var image := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
		var t2 := Time.get_ticks_usec(); ImageTexture.create_from_image(image); main_finish += Time.get_ticks_usec() - t2
	print("  one still on the main thread: start task %.0f + upload texture %.0f; worker turnaround about %.0f" % [main_start / 50, main_finish / 50, waited / 50])
	# For comparison, the same work done inline: base64 and JPEG decode, eye crop, texture upload.
	var decode := timed(200, func(_i):
		var image := Image.new(); image.load_jpg_from_buffer(Marshalls.base64_to_raw(encoded))
		ImageTexture.create_from_image(Pictures.crop(image, {"top_bottom": false, "half": false, "second": false})))
	var parse := timed(200, func(_i): JSON.parse_string(JSON.stringify({"state": "ready", "available": true, "image": encoded})))

	print("Seek card bench (desktop, microseconds):")
	print("  local file   hover tracker alone      %.3f" % local_tracker)
	print("  local file   whole pointer update     %.1f   server requests %d" % [local_pointer, local_requests])
	print("  server video whole pointer update     %.1f   server requests %d (all stills held)" % [server_pointer, server_requests])
	print("  one still    decode + crop + texture  %.0f   payload parse %.0f   jpeg %d bytes" % [decode, parse, jpeg.size()])
	menu.free()
	quit()
