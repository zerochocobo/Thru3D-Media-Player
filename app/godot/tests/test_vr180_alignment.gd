extends SceneTree
const Detect := preload("res://scripts/vr180_alignment.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Layer := preload("res://tests/test_layer_thumbnail.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok: failures.append(why)

class Bridge extends Layer.BridgeProbe:
	var pixels: PackedByteArray
	func take_mpv_layer_thumbnail(_request: int) -> PackedByteArray:
		return pixels

static func frame(dx: int, dy: int, tb := false, split := false) -> Image:
	var source := Image.create_empty(80, 80, false, Image.FORMAT_L8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 415
	for y in 80:
		for x in 80:
			var n := rng.randf()
			source.set_pixel(x, y, Color(n, n, n))
	source.resize(160, 160, Image.INTERPOLATE_BILINEAR)
	var size := Detect.size_for(tb)
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_L8)
	var left := Vector2i(0, 20) if tb else Vector2i(20, 0)
	var right := Vector2i(0, 820) if tb else Vector2i(820, 0)
	image.blit_rect(source, Rect2i(0, 0, 160, 160), left)
	for y in 160:
		for x in 160:
			var offset := -dy if split and x >= 80 else dy
			var shade := source.get_pixel(posmod(x - dx, 160), posmod(y - offset, 160))
			image.set_pixelv(right + Vector2i(x, y), shade)
	return image

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	for tb in [false, true]:
		for offset in [Vector2i(0, 0), Vector2i(-8, 0), Vector2i(-14, 4), Vector2i(6, -4)]:
			var measured := Detect.measure(frame(offset.x, offset.y, tb), tb)
			check(absf(measured - offset.y) < 0.35, "Offset %s tb=%s measured %s" % [offset, tb, measured])
	check(is_inf(Detect.measure(frame(0, 4, false, true), false)), "Opposite displacements across the frame are not global")
	check(is_inf(Detect.measure(Image.create_empty(1000, 160, false, Image.FORMAT_L8), false)), "A black frame abstains")
	check(is_inf(Detect.measure(null, false)), "Unreadable frames abstain")
	check(absf(Detect.natural_dy(40, 30, -80)) < 0.001 and Detect.natural_dy(40, 30, -30) > 0.2, "Spherical correction uses both longitudes")
	var vote := Detect.new()
	for value in [4.0, INF, -4.0, 3.9, -3.7, 4.2, 0.1]: vote.observe(value)
	check(vote.percent == 0.0, "Inconsistent matches never produce a correction")
	vote = Detect.new()
	for i in Detect.MAX_READS:
		check(vote.ready(i * 2000000, i * 2000), "Distinct frame accepted")
		vote.observe(INF)
		check(not vote.ready(i * 2000000, i * 2000 + 1900), "A paused frame cannot vote twice")
	check(vote.done and not vote.ready(90000000, 90000), "Unreadable frames stop at a finite budget")
	vote = Detect.new()
	for ms in range(0, 20000, 50):
		if vote.ready(ms * 1000, ms):
			vote.observe(INF if ms < 15000 else 4.35)
	check(vote.done and is_equal_approx(vote.percent, 0.55), "A 15-second opening without usable detail does not exhaust the budget")
	await layer_checks()
	print("VR180 alignment checks=%d failures=%d" % [checks, failures.size()])
	for why in failures: push_error(why)
	quit(0 if failures.is_empty() else 1)

func layer_checks() -> void:
	var bridge := Bridge.new()
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	video.platform = bridge
	video._binding = Layer.BindingProbe.new()
	video.media.begin(3)
	video.media.state = "playing"
	video.requested_play = true
	video.media.last_pair = {"width":8192,"height":4096,"session_id":3,"slot_token":8,"color_target":"layer","pts_us":100}
	video._binding.bind(ShaderMaterial.new(), video.media.last_pair)
	video.geometry = 1
	video.stereo_sbs = true
	video._apply_geometry()
	video._tick_autofocus(0.02)
	check(bridge.requests.is_empty() and not video.auto_vertical, "Default playback has no extra requests")
	for dy in [0, 4, -4]:
		var image := frame(-8, dy)
		image.convert(Image.FORMAT_RGBA8)
		bridge.pixels = image.get_data()
		video.set_auto_vertical(true)
		for i in 4:
			video.media.last_pair.pts_us += 500000
			if i > 0: video._alignment_probe.next_ms = 0
			await video._tick_vertical_alignment()
			if i < 3: check(video.shown_stereo_vertical() == 0.0, "No change before confirmation")
		var want := float(dy) / 8.0
		check(is_equal_approx(video.shown_stereo_vertical(), want), "Voted vertical offset %s" % want)
		check(video.stereo_vertical == 0 and video.stereo_focus_mode == 0, "No change to manual settings or focus")
		var shader: Vector2 = video.material.get_shader_parameter("stereo_offset")
		check(shader.is_equal_approx(Vector2(0, want / 100)) and shader.is_equal_approx(video.stereo_offset_uv()), "Same signed correction in shader and layer")
		var before := bridge.requests.size()
		video._tick_autofocus(0.02)
		check(bridge.requests.size() == before, "Stop reading after consensus")
		video.toggle_eye_order()
		check(is_equal_approx(video.shown_stereo_vertical(), -want), "Eye swap reverses the compensation")
		video.toggle_eye_order()
		video.set_auto_vertical(false)
		check(video.shown_stereo_vertical() == 0, "Switching off immediately restores manual value")
	check(bridge.requests.size() == 12 and bridge.requests[0].background and bridge.requests[0].size == Detect.SIZE, "One background copy per sample")
	video.set_auto_vertical(true)
	video.media.last_pair.pts_us += 500000
	bridge.pending = 2
	video._tick_vertical_alignment()
	video.set_stereo_alignment("stereo_vertical", 0.35)
	for i in 5: await process_frame
	check(not video.auto_vertical and video._alignment_probe == null and is_equal_approx(video.shown_stereo_vertical(), 0.35), "A late copy cannot undo manual takeover")
	video.free()
