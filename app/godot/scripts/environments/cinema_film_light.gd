extends Node
## Film-driven cinema light. Samples the playing picture into left, centre and
## right linear colours that scale the baked screen-zone light (see
## tools/cinema/build_full_lighting.py). Nothing here lights in real time: the
## shaders only multiply baked irradiance by these three colours.
##
## Compositor-layer playback: the platform PixelCopies the layer surface's last
## buffer straight into a tiny bitmap. The render bridge can sample eye-buffer
## frames asynchronously. Only the compatibility path needs a small viewport.

const Binding := preload("res://scripts/pair_texture_binding.gd")
const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
const Follow := preload("res://scripts/passthrough_relight_model.gd")
const EyeLight := preload("res://scripts/environments/eye_film_light.gd")
const Quality := preload("res://scripts/display_quality.gd")

const ZONES := 3
## Three zone averages need few pixels, and this runs on the main thread at each sample.
const SAMPLE_SIZE := Vector2i(16, 9)
## For a scene that shows the picture itself in its water.
const DETAIL_SIZE := Vector2i(32, 18)
const FAST_INTERVAL_MS := 33
const LAYER_INTERVAL_MS := 125
const LOW_LAYER_INTERVAL_MS := 200
const EYE_BUFFER_INTERVAL_MS := 250
const MISS_RETRY_MS := 80
const RETRY_MS := 3000
const EYE_MISS_LIMIT := 3
## Reflected light has no delay of its own: a lagging hall reads as someone working
## a dimmer. Smoothing only hides sample steps, so it gives way as the gap grows.
const TAU_STEADY := 0.12
const TAU_CUT := 0.03
## Gap in sqrt(linear), roughly as seen, where smoothing starts and stops giving way.
const JUMP_STEADY := 0.02
const JUMP_CUT := 0.10
## Linear grey that throws the full baked screen light. Twice a typical frame:
## real halls reflect far less than the bake, so a mid-grey frame lights at half.
const REFERENCE := 0.36
const MAX_GAIN := 2.0
## With no film the blank screen throws no light; with the house lights off as well only
## the aisle lamps are left (see CinemaEnvironment._update_light_target).
const IDLE_GLOW := Color.BLACK

## Smoothed, normalised linear colours for the three zones (shader inputs).
var colors: Array[Color] = [Color.BLACK, Color.BLACK, Color.BLACK]
## The last sample as it stands on the screen, not mirrored; larger than the averages need with [detail]. Never written to again.
var picture: Image
var detail := false
var samples := 0
var failures := 0
var path := ""
var enabled := true
## Scene owners may further restrict fast sampling, e.g. in a lightweight room.
var fast_layer := false
var _layer_interval_ms := LAYER_INTERVAL_MS
var eye_buffer_interval_ms := EYE_BUFFER_INTERVAL_MS
## Lightweight rooms specify a slower old-device rate and never allocate a viewport.
var layer_only_interval_ms := 0
var _generation := 0
var _session := -1
var _movie := 0
var _epoch := -1
var _layer := false
var _showing := false
var _eye_failed := -1
var _eye_supported := -1

var _target: Array[Color] = [Color.BLACK, Color.BLACK, Color.BLACK]
var _averages: Array[Color] = []
var _fraction := 1.0
var _mid: Array[Color] = [Color.BLACK, Color.BLACK, Color.BLACK]
var _flipped := false
var _snap := false
var _previous := PackedByteArray()
var _tau := TAU_STEADY
var _gap := 0.0
var _last_sample_ms := -1
var _copy_ms := 0
var _cuts := 0
## Debug only. Hold the current colour (-1), automatic (0) or compare 33 and 80 ms.
var debug_interval_ms := 0
var _misses := 0
var _busy := false
var _next_ms := 0
var _last_pts := -1

## Only the sampler is capped. Never change OpenXR refresh, light intensity or
## smoothness settings because a film is expensive. _busy limits us to one copy.
func _init(adapter: String = RenderingServer.get_video_adapter_name()) -> void:
	var gpu := Quality.adreno_number(adapter)
	fast_layer = gpu >= 700
	if fast_layer: return
	if gpu >= 0 and gpu < 650:
		_layer_interval_ms = LOW_LAYER_INTERVAL_MS
		eye_buffer_interval_ms = 500
	else:
		# XR2 Gen 1 and unrecognized adapters.
		eye_buffer_interval_ms = 350

func _reset_source() -> void:
	_generation += 1
	_last_pts = -1
	_next_ms = 0
	_last_sample_ms = -1
	_gap = 0.0
	_misses = 0
	_snap = false
	_previous = PackedByteArray()
	_averages.clear()
	picture = null
	_target = [IDLE_GLOW, IDLE_GLOW, IDLE_GLOW]
	path = ""

func set_enabled(value: bool) -> bool:
	if enabled == value: return false
	enabled = value
	_reset_source()
	_showing = false
	colors = [Color.BLACK, Color.BLACK, Color.BLACK]
	_mid = colors.duplicate()
	return true


func fast_eye_active(video: Node) -> bool:
	if not fast_layer or video == null or video._binding == null or video._binding.layer: return false
	var session := int(video.media.last_pair.get("session_id", -1))
	if session <= 0 or session == _eye_failed: return false
	if _eye_supported < 0: _eye_supported = int(EyeLight.supported(video))
	return _eye_supported == 1


func _now_ms() -> int:
	return Time.get_ticks_msec()


func _interval() -> int:
	if debug_interval_ms > 0: return debug_interval_ms
	if fast_layer: return FAST_INTERVAL_MS
	return maxi(layer_only_interval_ms, _layer_interval_ms)


## Advances smoothing and starts a sample when due. Returns true when colours changed.
func update(delta: float, video: Node, active: bool, picture_fraction: float) -> bool:
	if not enabled: return false
	if active and video != null and video.has_method("holding_seek_picture") and video.holding_seek_picture():
		return false
	var showing: bool = active and video != null and video.media.state in ["opening", "playing", "paused", "ended"] \
		and not video.media.last_pair.is_empty()
	if showing:
		var pair: Dictionary = video.media.last_pair
		var session := int(pair.get("session_id", -1))
		var movie := int(pair.get("logical_session_id", 0))
		var epoch := int(pair.get("source_epoch", -1))
		var layer: bool = video._binding.layer
		if not _showing or session != _session or epoch != _epoch or layer != _layer:
			if _showing:
				_reset_source()
				# The new decoder's first colour read can lag behind its picture.
				if movie > 0 and movie == _movie and session != _session:
					_target = colors.duplicate()
					if _flipped: _target.reverse()
			_session = session
			_movie = movie
			_epoch = epoch
			_layer = layer
		# A paused picture can move from a wide screen to a taller one without
		# changing its timestamp. Apply the new area before limiting the gain.
		var fraction := clampf(picture_fraction, 0.0, 1.0)
		if not is_equal_approx(_fraction, fraction):
			_fraction = fraction
			if not _averages.is_empty():
				_target = _zone_gains(_averages, _fraction)
				_snap = true
		var now := _now_ms()
		if debug_interval_ms >= 0 and not _busy and now >= _next_ms:
			_sample(video)
	elif _showing:
		_reset_source()
	_showing = showing
	var changed := false
	# Both samplers read the original decoder image. Keep targets in source order
	# so a paused frame can change sides without another readback.
	var flip_sides: bool = showing and video.has_method("active_mirror") and video.active_mirror().x != 0
	if _flipped != flip_sides:
		_flipped = flip_sides
		colors.reverse()
		_mid.reverse()
		changed = true
	var follow := Follow.ease_weight(_tau, delta)
	for zone in ZONES:
		var target: Color = _target[ZONES - 1 - zone if flip_sides else zone]
		var next: Color
		if _snap:
			_mid[zone] = target
			next = target
		elif path == "layer" or path == "eye_async":
			_mid[zone] = _mid[zone].lerp(target, follow)
			next = colors[zone].lerp(_mid[zone], follow)
		else:
			next = settle(colors[zone], target, delta)
			_mid[zone] = next
		if not next.is_equal_approx(colors[zone]): changed = true
		colors[zone] = next
	_snap = false
	return changed


## One smoothing step: a cut lands within a frame or two, small changes stay soft.
static func settle(current: Color, target: Color, delta: float) -> Color:
	var jump := maxf(absf(sqrt(current.r) - sqrt(target.r)), maxf(absf(sqrt(current.g) - sqrt(target.g)), absf(sqrt(current.b) - sqrt(target.b))))
	var tau := lerpf(TAU_STEADY, TAU_CUT, smoothstep(JUMP_STEADY, JUMP_CUT, jump))
	return current.lerp(target, 1.0 - exp(-maxf(delta, 0.0) / tau))


func snapshot() -> Dictionary:
	var now := _now_ms()
	return {"samples": samples, "failures": failures, "path": path,
		"gap_ms": roundi(_gap * 1000), "copy_ms": _copy_ms, "cuts": _cuts,
		"fast": fast_layer, "eye_failed": _eye_failed >= 0 and _session == _eye_failed,
		"now_ms": now, "misses": _misses, "fps": Engine.get_frames_per_second(),
		"interval_ms": eye_buffer_interval_ms if path == "eye_buffer" else _interval(),
		"debug_interval_ms": debug_interval_ms,
		"colors": colors.map(func(c: Color): return [snappedf(c.r, .001), snappedf(c.g, .001), snappedf(c.b, .001)])}


func _sample(video: Node) -> void:
	var pair: Dictionary = video.media.last_pair
	var layer: bool = video._binding.layer
	var async_eye := not layer and fast_eye_active(video)
	if layer_only_interval_ms > 0 and not layer and not async_eye: return
	var started := _now_ms()
	var interval := _interval() if layer or async_eye else eye_buffer_interval_ms
	# Layer pairs track playback position at ~5 Hz. PixelCopy sees every queued
	# frame, so like PassthroughRelight only deduplicate pinned or paused pictures.
	if not (layer and video.media.state == "playing") and int(pair.get("pts_us", -1)) == _last_pts:
		# If the next eye frame is one refresh late, don't waste a whole sampling period.
		if not async_eye or video.media.state != "playing": _next_ms = started + interval
		return
	_next_ms = started + interval
	_busy = true
	var generation := _generation
	var image: Image
	if layer: image = await _layer_image(video, pair)
	elif async_eye: image = await EyeLight.capture(self, video, pair)
	else: image = await _eye_buffer_image(video, pair)
	_busy = false
	if generation != _generation or not enabled or not is_instance_valid(video): return
	if video.has_method("holding_seek_picture") and video.holding_seek_picture(): return
	var current: Dictionary = video.media.last_pair
	if current.is_empty() or int(current.get("session_id", -1)) != _session or int(current.get("source_epoch", -1)) != _epoch \
			or current.get("generation") != pair.get("generation") or video._binding.layer != layer: return
	var now := _now_ms()
	_copy_ms = now - started
	if image == null or image.is_empty():
		failures += 1
		_misses += 1
		if async_eye:
			# A displayed token may have been retired between enqueue and draw.
			# Retry the latest claim on a later refresh, keeping the last good colours.
			if _misses < EYE_MISS_LIMIT:
				_next_ms = now + MISS_RETRY_MS
				return
			_eye_failed = _session
			_next_ms = now
		if layer and video.get("reversing") == true:
			# A film played backwards hands the layer to another producer, and its first picture can be two seconds
			# away. The old picture stays on show until then, and so does its light.
			_misses = 0
			_next_ms = now + maxi(MISS_RETRY_MS, interval)
		elif layer and layer_only_interval_ms <= 0 and _misses < 3:
			# The first frame may not have reached the Surface yet.
			_next_ms = now + maxi(MISS_RETRY_MS, interval)
		elif layer or layer_only_interval_ms > 0:
			# A protected or inaccessible layer must not keep flashing the last sample.
			_reset_source()
			_next_ms = now + RETRY_MS
		return
	_misses = 0
	_last_pts = int(pair.get("pts_us", -1))
	path = "layer" if layer else ("eye_async" if async_eye else "eye_buffer")
	samples += 1
	picture = image
	if async_eye and int(pair.get("rotation_degrees", 0)) != 0:
		# Copied as it was filmed. A layer's copy is upright already.
		picture = image.duplicate()
		match posmod(int(pair.rotation_degrees), 360):
			90: picture.rotate_90(CLOCKWISE)
			180: picture.rotate_180()
			270: picture.rotate_90(COUNTERCLOCKWISE)
	if image.get_size() != SAMPLE_SIZE:
		image = image.duplicate()
		image.resize(SAMPLE_SIZE.x, SAMPLE_SIZE.y, Image.INTERPOLATE_BILINEAR)
	_accept(image, now, interval)


func _accept(image: Image, now: int, interval: int) -> void:
	var elapsed := now - _last_sample_ms
	if _last_sample_ms < 0 or elapsed > maxi(interval * 4, 400):
		_gap = 0.0
		elapsed = interval
	_gap = Follow.average_gap(_gap, elapsed * .001)
	_last_sample_ms = now
	var averages := _zone_averages(image)
	var next := _zone_gains(averages, _fraction)
	if path != "eye_buffer":
		# A cut belongs to the picture. A letterboxed screen reflects less light
		# but should still react to the same edits as a full screen.
		var before := _zone_gains(_averages, 1.0) if not _averages.is_empty() else _target
		var after := _zone_gains(averages, 1.0) if _fraction < 1.0 else next
		var jump := 0.0
		var second := 0.0
		for zone in ZONES:
			var distance := 0.0
			for channel in 3:
				distance = maxf(distance, absf(sqrt(before[zone][channel]) - sqrt(after[zone][channel])))
			second = maxf(second, minf(jump, distance))
			jump = maxf(jump, distance)
		var pixels := image.get_data()
		# A subtitle or moving highlight can change a zone average on a dark frame.
		# An asymmetric edit needs wider coverage than a change across two zones.
		if second >= Follow.HALO_JUMP_CUT:
			_snap = _broad_change(_previous, pixels, .2)
		else:
			_snap = jump >= .35 and second >= .15 and _broad_change(_previous, pixels, .5)
		if _snap: _cuts += 1
		_previous = pixels
		_tau = Follow.halo_tau(_gap, jump)
	_averages = averages
	_target = next


static func _broad_change(before: PackedByteArray, after: PackedByteArray, share: float) -> bool:
	if before.is_empty() or before.size() != after.size(): return false
	var needed := ceili(after.size() * share / 4.0)
	for i in range(0, after.size(), 4):
		if absi(before[i] - after[i]) >= 40 or absi(before[i+1] - after[i+1]) >= 40 or absi(before[i+2] - after[i+2]) >= 40:
			needed -= 1
			if needed == 0: return true
	return false


## Linear zone averages, normalised to the reference grey and scaled by how much
## of the physical screen the picture covers.
static func zone_colors(image: Image, picture_fraction: float) -> Array[Color]:
	return _zone_gains(_zone_averages(image), picture_fraction)


static func _zone_averages(image: Image) -> Array[Color]:
	var sums: Array[Color] = [Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0)]
	var counts := [0, 0, 0]
	var width := image.get_width()
	for y in image.get_height():
		for x in width:
			var zone := mini(ZONES - 1, x * ZONES / width)
			var pixel := image.get_pixel(x, y).srgb_to_linear()
			sums[zone] += Color(pixel.r, pixel.g, pixel.b, 0)
			counts[zone] += 1
	for zone in ZONES:
		sums[zone] /= maxf(1.0, counts[zone])
	return sums


static func _zone_gains(averages: Array[Color], picture_fraction: float) -> Array[Color]:
	var result: Array[Color] = []
	var scale := picture_fraction / REFERENCE
	for average in averages:
		# Limit by the strongest channel so a bright saturated frame keeps its hue.
		var limit := minf(1.0, MAX_GAIN / maxf(maxf(average.r, maxf(average.g, average.b)) * scale, 0.001))
		result.append(Color(average.r * scale * limit, average.g * scale * limit, average.b * scale * limit))
	return result


## Left eye of the decoded frame, the way the library thumbnail crops it.
static func eye_crop(pair: Dictionary) -> Vector4:
	var stereo := bool(pair.get("stereo_sbs", false))
	if stereo and bool(pair.get("top_bottom", false)): return Vector4(0, 0, 1, .5)
	if stereo: return Vector4(0, 0, .5, 1)
	return Vector4(0, 0, 1, 1)


func _layer_image(video: Node, pair: Dictionary) -> Image:
	var platform: Object = video.platform
	if platform == null: return null
	var crop := eye_crop(pair)
	var size := DETAIL_SIZE if detail else SAMPLE_SIZE
	var request: int = platform.request_mpv_layer_thumbnail(int(pair.session_id), int(pair.width), int(pair.height),
		int(pair.get("surface_rotation_degrees", 0)), PackedFloat32Array([crop.x, crop.y, crop.z, crop.w]), size.x, size.y, true)
	if request <= 0: return null
	var deadline := Time.get_ticks_msec() + 500
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var state: String = platform.get_mpv_layer_thumbnail_state(request)
		if state == "pending": continue
		if state != "ready": return null
		var pixels: PackedByteArray = platform.take_mpv_layer_thumbnail(request)
		if pixels.size() != size.x * size.y * 4: return null
		return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, pixels)
	platform.cancel_mpv_layer_snapshot(request)
	return null


func _eye_buffer_image(video: Node, pair: Dictionary) -> Image:
	var platform: Object = video.platform
	if platform == null or not platform.pin_mpv_pair(int(pair.session_id), int(pair.slot_token)): return null
	# Own wrappers, so a close cannot detach or rebind the readback source.
	var binding := Binding.new()
	var target := ShaderMaterial.new()
	var image: Image = null
	if binding.bind(target, pair):
		var stereo := bool(pair.get("stereo_sbs", false)) or binding.warped
		var tb := stereo and bool(pair.get("top_bottom", false))
		var scale: Array = pair.get("color_uv_scale", [1.0, 1.0])
		image = await Thumbnails.capture(self, binding.color_texture(), str(binding.ticket.get("color_target", "")) == "external",
			stereo, Vector4(0, 0, 1, 1), Vector2(float(scale[0]), float(scale[1])), tb, SAMPLE_SIZE)
		binding.unbind()
	platform.release_mpv_pair_pin(int(pair.session_id), int(pair.slot_token))
	return image
