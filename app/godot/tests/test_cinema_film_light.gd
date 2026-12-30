extends SceneTree

const FilmLight := preload("res://scripts/environments/cinema_film_light.gd")
var checks := 0
var failures: Array[String] = []

class DelayedLight extends "res://scripts/environments/cinema_film_light.gd":
	signal sample_ready
	func _layer_image(_video: Node, _pair: Dictionary) -> Image:
		await sample_ready
		var image := Image.create(SAMPLE_SIZE.x, SAMPLE_SIZE.y, false, Image.FORMAT_RGBA8)
		image.fill(Color.RED)
		return image

class VideoFixture extends Node:
	var mirror := Vector2i.ZERO
	var held := false
	var reversing := false
	func holding_seek_picture() -> bool: return held
	func active_mirror() -> Vector2i: return mirror
	var media := {"state": "playing", "last_pair": {"pts_us": 100}}
	var _binding := {"layer": true}
	var platform: Object

class ClockLight extends "res://scripts/environments/cinema_film_light.gd":
	var now := 0
	var input := Image.create(SAMPLE_SIZE.x, SAMPLE_SIZE.y, false, Image.FORMAT_RGBA8)
	var missing := false
	var read_ms := 0
	var pins := 0
	func _now_ms() -> int: return now
	func _layer_image(_video: Node, _pair: Dictionary) -> Image:
		now += read_ms
		return null if missing else input
	func _eye_buffer_image(_video: Node, _pair: Dictionary) -> Image:
		pins += 1
		return input
	func tick(video: Node, ms: int, delta := 1./72.) -> void:
		now = ms
		update(delta, video, true, 1.0)

class FailedProbe extends RefCounted:
	var calls := 0
	var reject := true
	var pending := false
	func request_mpv_eye_light(_session: int, _token: int) -> int:
		calls += 1
		return 0 if reject else calls
	func take_mpv_eye_light(_session: int, _id: int) -> PackedByteArray:
		if pending: return PackedByteArray()
		var frame := Image.create(16,9,false,Image.FORMAT_RGBA8)
		frame.fill(Color.GREEN)
		return frame.get_data()

func check(ok: bool, message: String, detail: Variant = null) -> void:
	checks += 1
	if not ok: failures.append(message + ("" if detail == null else ": " + str(detail)))

## The scene's water wants the picture itself; the averages stay those of the small sample.
func picture_kept() -> void:
	var video := VideoFixture.new()
	video.media.last_pair = {"pts_us": 100, "session_id": 3, "slot_token": 5}
	var light := ClockLight.new(); root.add_child(light)
	light.input = Image.create(FilmLight.DETAIL_SIZE.x, FilmLight.DETAIL_SIZE.y, false, Image.FORMAT_RGBA8)
	light.input.fill(Color.BLUE)
	light.input.fill_rect(Rect2i(0, 0, 10, FilmLight.DETAIL_SIZE.y), Color.RED)
	check(light.picture == null, "No picture before the first sample")
	light.tick(video, 1000)
	check(light.picture == light.input and light.picture.get_size() == FilmLight.DETAIL_SIZE, "The larger sample is kept whole")
	check(light._target[0].r > 1 and light._target[2].b > 1 and light._target[2].r == 0 and light._previous.size() == 576, "The averages take a small copy of it", light._target)
	light.set_enabled(false)
	check(light.picture == null, "Nothing is kept once the light is off")
	light.free(); video.free()


## 72 Hz frames until the colour is within about 5/255 of the target as seen.
func frames_to_settle(from: Color, to: Color) -> int:
	var current := from
	for frame in 300:
		if absf(sqrt(current.r) - sqrt(to.r)) <= .02: return frame
		current = FilmLight.settle(current, to, 1.0 / 72.0)
	return 300


func check_response(hz: int, gpu: int, expected: int, lag_limit: float) -> void:
	var video := VideoFixture.new()
	var light := ClockLight.new("Adreno (TM) %d" % gpu)
	root.add_child(video); root.add_child(light)
	var dt := 1./hz
	var largest_step := 0.
	var before := 0.
	var lag := 0.
	for frame in 3*hz:
		var ms := floori(frame*1000./hz)
		video.media.last_pair.pts_us = 200000 * floori(ms/200.)
		var gray := roundi(162.*frame/(3*hz))
		light.input.fill(Color8(gray,gray,gray))
		light.tick(video, ms, dt)
		var linear := light.colors[1].r*FilmLight.REFERENCE
		var x := Color(linear,linear,linear).linear_to_srgb().r*255./162.
		if frame >= hz:
			largest_step = maxf(largest_step, absf(x-before)*255.)
			lag = maxf(lag, frame*dt-3.*x)
		before = x
	var detail := [hz,gpu,light.samples,lag,largest_step]
	print("Film light [Hz, Adreno, samples in 3s, max fade lag (s), largest step /255] ", detail)
	check(light.samples == expected, "Layer cadence is independent of the 200 ms playback position poll", detail)
	check(light._cuts == 0 and largest_step < 4. and lag < lag_limit, "A gradual fade remains smooth and follows its sample rate",detail)
	light.input.fill(Color.BLACK)
	# The slowest cadence does not divide evenly into three seconds.
	light.tick(video, light._next_ms, dt)
	check(light.colors[0] == Color.BLACK and light._cuts == 1, "Cut to black takes effect on the first available sample",detail)
	light.input.fill(Color.WHITE)
	light.tick(video, light._next_ms, dt)
	check(light.colors[2].r == FilmLight.MAX_GAIN and light._cuts == 2, "Cut to bright takes effect on the first available sample",detail)
	light.input.fill(Color.BLACK)
	light.tick(video, light._next_ms, dt)
	light.input.fill_rect(Rect2i(0,7,16,1),Color.WHITE)
	light.tick(video, light._next_ms, dt)
	check(light._cuts == 3 and light.colors[0].r < light._target[0].r, "A small bright strip crossing all three zones is not a cut")
	light.input.fill(Color.BLACK)
	light.tick(video, light._next_ms, dt)
	light.input.fill_rect(Rect2i(0,0,6,9),Color.WHITE)
	light.tick(video, light._next_ms, dt)
	check(light._cuts == 3 and light.colors[0].r < light._target[0].r, "A one-sided highlight is not a whole-screen cut")
	light.input.fill(Color.BLACK)
	light.tick(video, light._next_ms, dt)
	light.input.fill_rect(Rect2i(0,0,6,9),Color.WHITE)
	light.input.fill_rect(Rect2i(6,0,5,9),Color8(44,44,44))
	light.now = light._next_ms
	light.update(dt, video, true, .25)
	check(light._cuts == 4 and is_equal_approx(light.colors[0].r, .25/FilmLight.REFERENCE), "A broad asymmetric cut snaps even on a letterboxed screen and preserves the area gain")
	light.tick(video, light._next_ms, dt)
	check(light._cuts == 4, "Resizing the same picture is not another cut")
	light.free(); video.free()


func check_sampling() -> void:
	var video := VideoFixture.new()
	var light := ClockLight.new("Adreno 740")
	root.add_child(video); root.add_child(light)
	light.input.fill(Color.RED)
	light.tick(video, 0)
	check(light.samples == 1 and light.fast_layer, "A high-end headset starts at full cadence")
	light.tick(video, 32)
	check(light.samples == 1, "Fast sampling still has a minimum interval")
	light.tick(video, 33)
	check(light.samples == 2, "Playing layer reads again without a new PTS")
	video.media.state = "paused"
	light.tick(video, 66)
	light.update(.016, video, true, .25)
	check(light.samples == 2 and is_equal_approx(light.colors[0].r, .25 / FilmLight.REFERENCE), "A paused film moves to a smaller screen without a copy or a second gain limit")
	light.update(.016, video, true, 1.)
	check(light.samples == 2 and light.colors[0].r == FilmLight.MAX_GAIN, "Full coverage restores the original gain")
	video.media.state = "ended"
	light.tick(video, 99)
	check(light.samples == 2, "Pause and end keep their last sample")
	video.media.last_pair.source_epoch = 2
	light.tick(video, 100)
	check(light.samples == 3, "Seeking refreshes even a repeated timestamp")
	video.media.last_pair.session_id = 27
	light.tick(video, 101)
	check(light.samples == 4, "A new movie with the same timestamp gets its own sample")
	video.media.state = "playing"
	light.read_ms = 70
	for n in 3: light.tick(video,13200+n*100)
	check(light.snapshot().interval_ms == 33 and light.samples == 7, "Repeated slow reads never latch high-end devices to a slower cadence")
	light.missing = true
	light.read_ms = 0
	for n in 3: light.tick(video,13600+n*100)
	light.tick(video, 14000)
	check(light.failures == 3 and light._target[0] == Color.BLACK, "Inaccessible layers back off after initial retries and fade out")
	light.missing = false
	light.tick(video,16800)
	check(light.path == "layer" and light._target[0].r > 1., "Sampling resumes after backoff")
	video._binding.layer = false
	video.media.last_pair.slot_token = 1
	var detector := FailedProbe.new()
	video.platform = detector
	light.tick(video,17000)
	light.tick(video,17079)
	check(detector.calls == 1 and light.fast_eye_active(video) and not light.pins, "One rejected token waits for a new frame without switching paths")
	light.tick(video,17080)
	detector.reject = false
	light.tick(video,17160)
	await process_frame
	check(light.path == "eye_async" and light.snapshot().misses == 0 and light._target[0].g > 1., "Successful retry resets both misses")
	detector.reject = true
	video.media.last_pair.pts_us += 1
	for n in 2: light.tick(video,17300+n*80)
	check(light.fast_eye_active(video) and not light.pins and light._target[0].g > 1., "Two transient failures preserve the last good sample")
	light.tick(video,17460)
	light.tick(video,17461)
	light.tick(video,17711)
	check(detector.calls == 6 and light.pins == 1 and light.path == "eye_buffer", "Three consecutive failures fall back once and deduplicate the pinned frame")
	video.media.last_pair.pts_us += 1
	light.tick(video,18000)
	check(light.pins == 2 and detector.calls == 6, "A new eye frame uses the fallback for this session")
	video.media.last_pair.session_id = 28
	light.tick(video,18001)
	check(detector.calls == 7 and light.fast_eye_active(video), "A different movie may try asynchronous sampling again")
	video.media.state = "paused"
	detector.reject = false
	detector.pending = true
	light.tick(video,18081)
	var deadline := Time.get_ticks_msec() + 1000
	while light._busy and Time.get_ticks_msec() < deadline:
		await process_frame
	check(detector.calls == 8 and light.snapshot().misses == 2 and light.fast_eye_active(video), "A GPU timeout counts as one miss alongside the refused request", light.snapshot())
	detector.pending = false
	light.tick(video,18161)
	await process_frame
	check(light.snapshot().misses == 0 and light.path == "eye_async" and light.pins == 2, "The same paused frame recovers on the next read")
	video.media.state = "playing"
	light.tick(video,18194)
	check(detector.calls == 9, "No second GPU copy of an unchanged eye frame")
	video.media.last_pair.pts_us += 1
	light.tick(video,18208)
	await process_frame
	check(detector.calls == 10 and light.path == "eye_async", "A late eye frame samples on arrival without another 33 ms wait")
	light.free(); video.free()

## Reversing hands the layer to another producer: it cannot be read until that one's first picture, 1.7 s later for 8K.
func check_reversing() -> void:
	for room_ms in [0, 330]:
		var video := VideoFixture.new()
		video.media.last_pair.session_id = 9
		var light := ClockLight.new("Adreno 740")
		light.layer_only_interval_ms = room_ms
		root.add_child(video); root.add_child(light)
		light.input.fill(Color.WHITE)
		light.tick(video, 0)
		for ms in range(20, 500, 20): light.tick(video, ms)
		var lit: Color = light.colors[1]
		check(lit.r > 1. and light.failures == 0, "The hall is lit by the film", [room_ms, lit])
		video.reversing = true
		video.media.state = "paused"
		light.missing = true
		var tries := light.failures
		for ms in range(500, 2200, 20):
			video.media.last_pair.pts_us = 100 + ms
			light.tick(video, ms)
		check(light.colors[1].is_equal_approx(lit), "The light stays while a reversed film brings up its first picture", [room_ms, light.colors[1]])
		check(light.failures - tries > 10, "It goes on looking for that picture", [room_ms, light.failures])
		light.missing = false
		light.input.fill(Color(.5, .5, .5))
		for ms in range(2200, 2900, 20):
			video.media.last_pair.pts_us = 100 + ms
			light.tick(video, ms)
		check(light.colors[1].r < lit.r * .8, "And follows the reversed pictures at once", [room_ms, light.colors[1]])
		video.reversing = false
		video.media.state = "playing"
		light.missing = true
		for ms in range(2900, 4200, 20): light.tick(video, ms)
		check(light.colors[1].r < .01, "A layer that cannot be read while playing forward still goes dark", [room_ms, light.colors[1]])
		light.free(); video.free()

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	check_response(72,740,72,.10)
	check_response(90,840,90,.10)
	check_response(72,650,24,.23)
	check_response(72,540,15,.36)
	for tier in [["Adreno 840",33,250], ["Adreno 740",33,250], ["Adreno 650",125,350], ["Adreno 630",200,500], ["",125,350]]:
		var probe := ClockLight.new(tier[0])
		check(probe._interval() == tier[1] and probe.eye_buffer_interval_ms == tier[2], "Tier caps layer and viewport independently", tier)
		var source := VideoFixture.new()
		source._binding.layer = false
		probe.tick(source, 0)
		source.media.last_pair.pts_us += 1
		probe.tick(source, tier[2]-1)
		check(probe.pins == 1, "A new PTS cannot exceed the viewport cap", tier)
		probe.tick(source, tier[2])
		check(probe.pins == 2, "The viewport samples again when due", tier)
		if not probe.fast_layer:
			source._binding.layer = true
			probe.missing = true
			probe.tick(source, 1000)
			probe.tick(source, 1000+tier[1]-1)
			check(probe.failures == 1, "A refused layer copy also respects the hardware cap", tier)
		source.free()
		probe.layer_only_interval_ms = 330
		check(probe._interval() == (33 if probe.fast_layer else 330), "Older rooms retain their stricter cap", tier)
		probe.free()
	await check_sampling()
	check_reversing()
	var image := Image.create(FilmLight.SAMPLE_SIZE.x, FilmLight.SAMPLE_SIZE.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.BLACK)
	var third := FilmLight.SAMPLE_SIZE.x / 3
	image.fill_rect(Rect2i(0, 0, third, FilmLight.SAMPLE_SIZE.y), Color.WHITE)
	var zones: Array[Color] = FilmLight.zone_colors(image, 1.0)
	check(zones[0].is_equal_approx(Color(FilmLight.MAX_GAIN, FilmLight.MAX_GAIN, FilmLight.MAX_GAIN)),
		"A white left third lights only the left strip, clamped to the maximum gain", zones)
	check(zones[1].r < .2 and zones[2].is_equal_approx(Color.BLACK), "Dark centre and right strips stay nearly unlit", zones)
	image.fill(Color(.5, .5, .5))
	zones = FilmLight.zone_colors(image, .5)
	var expected := Color(.5, .5, .5).srgb_to_linear().r * .5 / FilmLight.REFERENCE
	check(absf(zones[1].r - expected) < .01, "Mid-grey is linearised, normalised to the reference and scaled by picture area", zones[1])
	image.fill(Color(1, 0, 0))
	zones = FilmLight.zone_colors(image, 1.0)
	check(zones[2].r > 1 and zones[2].g == 0 and zones[2].b == 0, "A red frame throws red light", zones[2])
	image.fill(Color(1, .8, .2))
	zones = FilmLight.zone_colors(image, 1.0)
	var source := Color(1, .8, .2).srgb_to_linear()
	check(is_equal_approx(zones[1].r, FilmLight.MAX_GAIN) and absf(zones[1].g / zones[1].r - source.g / source.r) < .001
		and absf(zones[1].b / zones[1].r - source.b / source.r) < .001, "The gain limit keeps a bright frame's hue", zones[1])
	check(frames_to_settle(Color(2, 2, 2), Color.BLACK) <= 36, "A cut to black clears the hall within half a second, not seconds")
	check(frames_to_settle(Color.BLACK, Color(2, 2, 2)) <= 18, "A cut to bright lights the hall within a quarter second")
	check(FilmLight.SAMPLE_SIZE.x * FilmLight.SAMPLE_SIZE.y <= 144, "The sample stays cheap on the main thread", FilmLight.SAMPLE_SIZE)
	picture_kept()
	image.fill(Color.BLACK)
	image.fill_rect(Rect2i(FilmLight.SAMPLE_SIZE.x - 1, 0, 1, FilmLight.SAMPLE_SIZE.y), Color.WHITE)
	zones = FilmLight.zone_colors(image, 1.0)
	check(zones[2].r > 0 and zones[0].r == 0 and zones[1].r == 0, "The sample's last column belongs to the right strip", zones)
	var soft_share := (FilmLight.settle(Color(.5, .5, .5), Color(.504, .504, .504), 1.0 / 72.0).r - .5) / .004
	var cut_share := 1.0 - FilmLight.settle(Color(2, 2, 2), Color.BLACK, 1.0 / 72.0).r / 2.0
	check(soft_share < .15 and cut_share > .3, "Tiny differences stay soft while a cut moves at once", [soft_share, cut_share])
	# Run the two-stage layer filter at each cap, including the old 80 ms reference.
	for gpu in [740,650,540,0]:
		var fade := ClockLight.new("Adreno %d" % gpu)
		if gpu == 0: fade.debug_interval_ms = 80
		var film := VideoFixture.new()
		var largest_step := 0.0
		for frame in 144:
			# Ramp and measure in sRGB. A square root exaggerates 8-bit rounding near black.
			var gray := roundi(frame * 162.0 / 144.0)
			fade.input.fill(Color8(gray, gray, gray))
			var before := (fade.colors[0] * FilmLight.REFERENCE).linear_to_srgb().r
			fade.tick(film, floori(frame * 1000. / 72.))
			var after := (fade.colors[0] * FilmLight.REFERENCE).linear_to_srgb().r
			largest_step = maxf(largest_step, absf(after - before) * 255.0 / 162.0)
		check(largest_step * 255.0 < 4.0 and fade.colors[0].r > .5, "A slow fade at the layer sample rate does not visibly staircase", [gpu,largest_step * 255.0])
		fade.free()
		film.free()
	check(FilmLight.eye_crop({"stereo_sbs": true}) == Vector4(0, 0, .5, 1)
		and FilmLight.eye_crop({"stereo_sbs": true, "top_bottom": true}) == Vector4(0, 0, 1, .5)
		and FilmLight.eye_crop({}) == Vector4(0, 0, 1, 1), "Stereo sources sample the left eye only")
	var light := FilmLight.new()
	root.add_child(light)
	light.colors = [Color(2, 2, 2), Color(2, 2, 2), Color(2, 2, 2)]
	check(light.update(.05, null, false, 1.0), "Without a picture the colours start fading")
	check(light.colors[0].r < 2 and light.colors[0].r > 0, "Fading is smoothed, not an instant cut", light.colors[0])
	for i in 60: light.update(.05, null, false, 1.0)
	check(light.colors[0].r < .01, "With no film the blank screen throws no light", light.colors[0])
	light.set_enabled(false)
	for i in 60: light.update(.05, null, true, 1.0)
	check(light.colors.all(func(color): return color == Color.BLACK), "Disabled screen light stays black without idle glow")
	light.set_enabled(true); light.update(.1, null, false, 1.0)
	check(light.enabled and light.colors[0].r < .01, "Re-enabling with no film keeps the blank screen dark")
	var delayed := DelayedLight.new()
	var video := VideoFixture.new()
	root.add_child(delayed); root.add_child(video)
	delayed.update(.016, video, true, 1.0)
	check(delayed._busy, "Fixture holds a real asynchronous sample in flight")
	delayed.set_enabled(false); delayed.set_enabled(true)
	delayed.sample_ready.emit()
	check(delayed._target[0] == Color.BLACK and delayed._last_pts == -1 and delayed.samples == 0,
		"An in-flight sample cannot restore stale colours after toggling off and on")
	video.media.last_pair.session_id = 1
	delayed.update(.016, video, true, 1.0)
	video.media.last_pair = {"session_id":2,"pts_us":100}
	delayed.sample_ready.emit()
	check(delayed.samples == 0 and delayed._target[0] == Color.BLACK, "A completed sample cannot follow a movie switch")
	delayed.update(.016, video, true, 1.0)
	delayed.update(.016, video, false, 1.0)
	delayed.sample_ready.emit()
	check(delayed.samples == 0 and delayed._target[0] == Color.BLACK, "A completed sample cannot relight a hidden screen")
	video.media.last_pair.logical_session_id = 1
	delayed.update(.016, video, true, 1.0)
	delayed.colors = [Color.GREEN, Color.BLUE, Color.YELLOW]
	var held := delayed.colors.duplicate()
	video.held = true
	delayed.sample_ready.emit()
	video.media = {"state":"opening", "last_pair":{}}
	delayed.update(2., video, true, 1.0)
	check(delayed.samples == 0 and delayed.colors == held, "Seek holds the room light and rejects an old copy")
	video.held = false
	video.media.last_pair = {"session_id":3,"logical_session_id":1,"pts_us":100}
	delayed.update(.5, video, true, 1.0)
	check(delayed._busy and delayed.colors == held, "New session waits for its first sample without fading")
	delayed.sample_ready.emit()
	check(delayed.samples == 1 and delayed._target[0].r > 1., "The new picture lights the room")
	delayed.free()
	delayed = DelayedLight.new()
	root.add_child(delayed)
	video.media.state = "paused"
	delayed._last_pts = 100
	delayed._target = [Color.RED, Color.BLACK, Color.BLUE]
	for axes: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.ONE, Vector2i.DOWN]:
		video.mirror = axes
		delayed.update(2.0, video, true, 1.0)
		check(delayed.colors[0].is_equal_approx(Color.BLUE if axes.x else Color.RED) and delayed.colors[2].is_equal_approx(Color.RED if axes.x else Color.BLUE) and delayed.samples == 0, "Paused source lighting reflects horizontal mirror exactly once")
	delayed.free(); video.free(); light.free()
	for failure in failures: push_error(failure)
	print("Cinema film light: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
