extends "res://tests/render_cinema_player.gd"
## Use the imported VFD, actual transport clock and in-engine pixels. A close
## camera makes each of the 42 glass segments individually testable.
const Halls := preload("res://scripts/environments/cinema_halls.gd")
## counter() in tools/cinema/build_vhs_room.py: the middle of the glass, and DECK, its scale across.
const DECK := 0.7
const GLASS := Vector3(.164 * DECK, .445, .1602)

class Page extends Node3D:
	var window_id := 2

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/cinema-counter")
	if not await _start_player(): await _finish(); return
	await _prepare_cinema_capture()
	_close_menus()
	var video: Node = main.video
	var uri: String = video.local_uri
	video.local_uri = ""
	for id in Halls.PUBLIC: Halls.record(main.settings, id, "")
	check(main._switch_cinema_hall(Halls.VHS, "A01"), "Enter VHS")
	var room: Node = main.cinema_environment
	var deadline := Time.get_ticks_msec() + 30000
	while (room.loading or main.shader_warmup.busy()) and Time.get_ticks_msec() < deadline: await process_frame
	main._sync_cinema_screen()
	check(room.active and room._vhs_counter != null and not main.shader_warmup.busy(), "Ready counter surface")
	if not failures.is_empty(): await _finish(); return
	room.tracking_paused = true
	viewport.size = Vector2i(1440, 640)
	viewport.msaa_3d = Viewport.MSAA_4X
	main.xr_camera.global_transform = Transform3D(Basis.IDENTITY, GLASS + Vector3(-.024, 0, .378))
	main.xr_camera.fov = 22.0
	await _read("idle", "000000")
	video.local_uri = uri
	video.control.observe(5025999, 359999999)
	await _read("playing", "012345")
	await _deck("deck-playing-012345")
	video.media.state = "paused"
	video.requested_play = false
	await _read("paused", "012345")
	video.control.seek_absolute(287349100)
	await _read("seek", "794909")
	video.control.take_pending()
	video.control.first_frame(287348980)
	await _read("landed", "794908")
	video.media.state = "buffering"
	await _read("buffering", "794908")
	video.media.state = "ended"
	await _read("ended", "000000")
	video.media.state = "playing"
	video._waiting_first = true
	await _read("opening", "000000")
	video._waiting_first = false
	video.control.observe(360000000, 360000000)
	await _read("limit", "995959")
	video.local_uri = ""
	await _read("closed", "000000")
	await _deck("deck-idle-000000")
	var browser: RefCounted = main.recent_menu.web_browser
	var page := Page.new()
	var original: Dictionary = browser.data
	browser.data = {"focused_window":1, "videos":[{"time":3600}], "windows":[{"id":2, "videos":[
			{"time":55.0, "playing":true}, {"time":123.45, "fullscreen":true}]}]}
	check(main._vhs_position_ms(page) == 123450, "Only the page on the CRT drives the counter")
	browser.data = {"windows":[{"id":2, "videos":[{"time":67.0}]}]}
	check(main._vhs_position_ms(page) == 67000, "New browser snapshot updates the same window")
	browser.data = original
	page.free()
	room._release_hall()
	check(room._vhs_counter == null, "Counter released with the room")
	await _finish()

func _deck(label: String) -> void:
	var camera: Camera3D = main.xr_camera
	var saved := camera.global_transform
	var fov := camera.fov
	main.cinema_environment.set_lighting("on", false)
	main.cinema_environment._process(1.0)
	camera.global_position = Vector3(.27, .53, .82)
	camera.look_at(Vector3(.06, .445, .16))
	camera.fov = 28
	await _shot(label)
	camera.fov = fov
	camera.global_transform = saved

func _read(label: String, expected: String) -> void:
	main._sync_cinema_screen()
	var frame := await _shot(label + "-" + expected)
	var offsets := [-.066, -.045, -.0105, .0105, .045, .066]
	var segments := [Vector2(0,2), Vector2(1,1), Vector2(1,-1), Vector2(0,-2), Vector2(-1,-1), Vector2(-1,1), Vector2(0,0)]
	var digits := ["abcdef", "bc", "abdeg", "abcdg", "bcfg", "acdfg", "acdefg", "abc", "abcdefg", "abcdfg"]
	var observed := ""
	for i in offsets.size():
		var glowing := ""
		for j in segments.size():
			var point := GLASS + Vector3((offsets[i] + segments[j].x*.006) * DECK, segments[j].y*.006, 0)
			var pixel := frame.get_pixelv(Vector2i(main.xr_camera.unproject_position(point)))
			if pixel.g > .2: glowing += "abcdefg"[j]
		observed += str(digits.find(glowing))
	check(observed == expected, "Rendered " + label + " " + expected, observed)
