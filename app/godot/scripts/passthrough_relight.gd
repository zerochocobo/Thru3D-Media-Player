# Originally contributed by ghanshyam (github.com/ghanshyamv1) in public PR #9.
# The halo, room colour, smoothing and floor shadow were rewritten for 0.18.1.1.
extends Node
## Video-driven lighting over passthrough for the flat player (regular and 3D videos):
##  1. Passthrough relight: the real room is tinted and dimmed by the picture's colour
##     (Meta XR_META_passthrough_color_lut through the Godot OpenXR Vendors plugin).
##  2. A diffuse halo, or detailed stereo strips following the screen (screen_extension).
##  3. Floor contact shadow under the screen (passthrough_relight_floor).
## The maths is in passthrough_relight_model.gd.
##
## Sampling follows CinemaFilmLight: compositor-layer playback PixelCopies the layer's last
## buffer into a tiny bitmap; eye-buffer playback draws the bound frame into a small viewport.

const Model := preload("res://scripts/passthrough_relight_model.gd")
const Extension := preload("res://scripts/screen_extension.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const BlackBars := preload("res://scripts/video_black_bars.gd")
var _sample_trim := Vector4.ZERO
const Surround := preload("res://scripts/screen_surround.gd")
const ScreenEdge := preload("res://scripts/screen_edge_mask.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
const GLOW_SHADER := preload("res://shaders/passthrough_relight_glow.gdshader")
const FLOOR_SHADER := preload("res://shaders/passthrough_relight_floor.gdshader")

const LAYER_INTERVAL_MS := 80
const EYE_BUFFER_INTERVAL_MS := 250
## Glow plane offset along the screen normal: just behind a video panel, and behind the browser
## window's frame for a page (its layout pose sits 12 mm in front of the window), so opaque
## window parts occlude the halo. The halo is also drawn first among transparent surfaces.
const VIDEO_GLOW_Z := -0.002
const BROWSER_GLOW_Z := -0.015
## The edge dissolve lies on the picture and must be drawn after the hole that clears the eye
## buffer for the compositor layer: the video's hole has priority -128, the browser page's 25.
const EDGE_Z := 0.001
const SCENERY_DIMMING := 0.35
const VIDEO_EDGE_PRIORITY := -126
const BROWSER_EDGE_PRIORITY := 26
const BROWSER_INTERVAL_MS := 100
## Re-create the passthrough LUT at most this often, and only for a visible change.
const LUT_INTERVAL_MS := 100
const LUT_EPSILON := 1.5 / 255.0
const LUT_RESOLUTION := 16
## Floor shadow: its darkness, its depth in metres and its length as a share of the screen's
## width. It is full while the screen stands within FLOOR_NEAR of the floor (fading in over
## FLOOR_CONTACT so a screen on the floor has none), and thins to FLOOR_HIGH_SHARE by FLOOR_FAR.
const FLOOR_OPACITY := 0.13
const FLOOR_DEPTH := 0.2
const FLOOR_LENGTH := 0.65
const FLOOR_CONTACT := 0.1
const FLOOR_NEAR := 0.5
const FLOOR_FAR := 1.5
const FLOOR_HIGH_SHARE := 0.3
## The halo and shadow appear and leave over this long.
const FADE_DURATION := 0.2

var enabled := false
## Halo spread, 0 (a tight ring) to 1 (the whole room).
var reach := Model.DEFAULT_REACH
var brightness := Model.DEFAULT_BRIGHTNESS
## The picture's outer band dissolves into the halo, leaving no border between them, at the cost
## of the band itself: the glow covers it. Off, the halo stays behind a hard-edged picture.
var soft_edge := false
var color_room := true
var show_floor := true
var gentle := false
var _color_mode := "follow"
var _fixed := Color.WHITE
var _phase := 0.0
var samples := 0
var failures := 0
var path := ""
var lut_supported := false
## False over a panorama or an imported scene: there is no camera picture to tint.
var tint_room := true
## A scene with houses of its own beyond the screen: `halo_depth` tells how far off the light then stands.
var scene: Node3D
## Outer size of the halo frame, in metres.
var glow_size := Vector2.ZERO
## Debug A/B of each part's frame cost.
var debug_parts := {"sample": true, "glow": true, "edge": true, "floor": true}
## Debug A/B of the halo's output: "encode" (bool) and "dimming" (0..1) replace the values in use.
var debug_look := {}
var lut_updates := 0
## Sampling and LUT intervals in use; the Debug command relight_tune overrides them, with
## "tau_share" and "room_follow" for the easing.
var layer_interval_ms := LAYER_INTERVAL_MS
var eye_buffer_interval_ms := EYE_BUFFER_INTERVAL_MS
var browser_interval_ms := BROWSER_INTERVAL_MS
var lut_interval_ms := LUT_INTERVAL_MS
var debug_tune := {}
## Sampler timing in milliseconds, the last TIMING_KEEP values of each (see timing()).
const TIMING_KEEP := 240
var _timing := {}
var _lut_last_ms := 0

## Smoothed passthrough colour scale (white = untouched room).
var scale := Color.WHITE
var _latest := Color.WHITE
var _has_frame := false
var _bar_target := PackedVector3Array()
var _bar := PackedVector3Array()
## First easing stage of the halo (see Model.halo_tau); _bar is the second.
var _bar_mid := PackedVector3Array()
var _tau := Model.HALO_TAU_LIMITS.y
var _last_sample_ms := 0
var _sampled := false
var _gap_average := 0.0
var _visibility := 0.0

var _busy := false
## The room colour eases through the halo's two stages at the halo's pace, so the room and the
## halo change together. Off (Debug relight_tune "room_chain"), it eases on its own ROOM_FOLLOW.
var room_chain := true
var _room_mid := Color.WHITE
var _next_ms := 0
var _last_pts := -1
var _generation := 0
var _source := 0
var _source_key := []
var _sample_session := 0
var _extension: Extension
var _extend := false
var _radial := false
var wrap_angle := 0.0
var _viewer := Vector3.ZERO
var _follow_feather := false
var _extend_range := 0.55
var _extend_brightness := 1.0
var _page_sampler: Object

var _passthrough: Object
## RefCounted in OpenXR Vendors 5, a Resource in earlier releases.
var _lut: RefCounted
var _lut_scale := Color.WHITE
var _lut_next_ms := 0
var _lut_active := false
var _lut_busy := false
var _lut_allowed := false

var _glow: MeshInstance3D
var _glow_material: ShaderMaterial
var _halo_owner: Node
## The picture's edge dissolve (shader part 1): a quad of the picture's own size.
var _edge: MeshInstance3D
var _edge_material: ShaderMaterial
var _floor: MeshInstance3D
var _floor_material: ShaderMaterial


func _init() -> void:
	_bar_target.resize(Model.BAR_SIZE)
	_bar.resize(Model.BAR_SIZE)
	_bar_mid.resize(Model.BAR_SIZE)


func _ready() -> void:
	if Engine.has_singleton("OpenXRFbPassthroughExtension") and ClassDB.class_exists("OpenXRMetaPassthroughColorLut"):
		_passthrough = Engine.get_singleton("OpenXRFbPassthroughExtension")
		lut_supported = _passthrough.has_method("get_max_color_lut_resolution") \
			and bool(_passthrough.has_color_passthrough_capability()) and int(_passthrough.get_max_color_lut_resolution()) >= LUT_RESOLUTION


func set_enabled(value: bool) -> void:
	if enabled == value: return
	enabled = value
	if not enabled and _needs_strips(): _hide_extension()
	_generation += 1
	_last_pts = -1; _next_ms = 0


func set_look(new_reach: float, new_brightness: float) -> void:
	reach = clampf(new_reach, 0.0, 1.0)
	brightness = clampf(new_brightness, 0.0, 1.0)


func set_wrap(degrees: float, viewer: Vector3) -> void:
	wrap_angle = clampf(degrees, 0., 180.) if is_finite(degrees) else 0.0
	_viewer = viewer


func set_extension(wanted: bool, amount: float, intensity: float, radial := false) -> void:
	_extend_range = clampf(amount, 0.05, 1.0)
	_extend_brightness = clampf(intensity, 0.1, 1.0)
	var sharp := wanted and radial
	if wanted == _extend and sharp == _radial: return
	var was_sampling := _needs_strips()
	var change_rows := sharp != _radial
	_extend = wanted
	_radial = sharp
	# Reuse the paused picture across styles. The sharp layer path
	# needs a fresh request for the individual edge lines.
	if was_sampling != _needs_strips():
		_hide_extension()
	elif not change_rows:
		return
	_generation += 1
	_last_pts = -1; _next_ms = 0


func _needs_strips() -> bool:
	return _extend or _follow_feather


func _follow_edge(surface: Node) -> void:
	var before := _needs_strips()
	_follow_feather = surface != null and _color_mode == "follow" and debug_parts.glow \
		and surface.has_method("screen_feather_active") and surface.screen_feather_active()
	if before and not _needs_strips(): _hide_extension()


func _hide_extension() -> void:
	if _extension: _extension.clear()
	_has_frame = false
	_visibility = 0.0
	_place({}, 0.0)


## A constant colour needs no video readback. Invalidate any sample still in flight.
func set_color_mode(mode: String, color: Color) -> void:
	if _color_mode == mode and _fixed == color: return
	_color_mode = mode
	_fixed = color
	_phase = 0.0
	_generation += 1
	_last_pts = -1
	_next_ms = 0
	_has_frame = false


static func _behind(parent: Node, offset: float) -> float:
	var frame := parent.get_node_or_null("ScreenSurround") if parent else null
	return offset + (float(frame.rear_z()) if frame else 0.0)

## Per frame for a flat-format video, including a curved virtual screen.
func update(delta: float, video: Node, active: bool, floor_y: float, plain_camera := false) -> void:
	var held: bool = active and enabled and video != null and _source == video.get_instance_id() \
		and video.has_method("holding_seek_picture") and video.holding_seek_picture()
	# The first presented frame may precede the decoder's playing/paused event.
	var ready: bool = active and video != null and not held and not video.media.last_pair.is_empty() \
		and video.media.state in ["opening", "playing", "paused", "ended"]
	var showing := enabled and (held or ready)
	var key := _source_key if held else []
	var pair: Dictionary = video.media.last_pair if ready else {}
	_follow_edge(video if showing else null)
	if _needs_strips() and showing and ready:
		# A seek replaces the decoder, but the same movie still owns the strips.
		key = [pair.get("logical_session_id", pair.get("session_id")), video._binding.layer, video._binding.warped,
			video.stereo_sbs, video.top_bottom, pair.get("surface_rotation_degrees")]
		if _radial and video._binding.layer:
			key.append_array([pair.width, pair.height, video.active_mirror()])
			if video.stereo_sbs: key.append(Extension.layer_shift(video.material))
	_use_source(video, key, int(pair.get("session_id", 0)))
	if ready:
		var bars: BlackBars = video.black_bars if "black_bars" in video and video.trim_available() else null
		var margins := bars.margins() if bars else Vector4.ZERO
		if _sample_trim != margins:
			_sample_trim = margins
			_generation += 1
			_last_pts = -1
			_next_ms = 0
		var now := Time.get_ticks_msec()
		var lighting := showing and _color_mode == "follow" and bool(debug_parts.sample)
		if not _busy and (not lighting or now >= _next_ms):
			var probe: bool = bars != null and not video._waiting_first and bars.due(now, video.media.state == "playing",
				int(pair.get("pts_us", -1)), video._binding.layer)
			if lighting or probe: _sample(video, lighting, probe)
	var frame := {}
	var panel: MeshInstance3D = video.panel if video != null and "panel" in video else null
	if panel != null and is_instance_valid(panel):
		frame = {"surface": video, "transform": panel.global_transform, "size": video._flat.size,
			"flat": float(video.screen_curve) <= 0.0, "glow_z": _behind(panel, VIDEO_GLOW_Z),
			"edge_priority": VIDEO_EDGE_PRIORITY, "cutout": bool(video.alpha_wanted()), "plain_camera": plain_camera}
		if _needs_strips() and showing:
			frame.live = not video._binding.layer
			frame.held = held
			frame.rear = _behind(panel, 0.0)
		if showing and not frame.flat and (_needs_strips() or wrap_angle > 0.0):
			frame.bend = {"radius":video._curve_radius(), "rotation":video._curve_rotation(), "mode":video.effective_curve_mode()}
	# Freeze brightness, colour and breathing, but still follow the screen pose.
	_step(0.0 if held else delta, showing, active, frame, floor_y)


## Per frame for a web browser window (normal or focus-selected region, 2D or 3D): the page
## shown on its compositor layer lights the room the same way a video does.
func update_browser(delta: float, window: Node, active: bool, floor_y: float) -> void:
	var valid := window != null and is_instance_valid(window)
	var frame := {}
	var showing := false
	if valid:
		var page: Node = window.surface
		showing = enabled and active and page != null and page.hole != null and page.hole.visible and page.layer != null
		var layout: Dictionary = window.page_layout()
		# The browser owns its coverage. Never tint over text with the legacy dissolve.
		var depth: Variant = window.get("depth")
		var shape: Dictionary = window.page_shape(layout.size) if window.has_method("page_shape") else {}
		var flat := shape.is_empty()
		frame = {"surface": page, "transform": layout.pose, "size": layout.size, "flat": flat, "glow_z": _behind(page.hole if page else null, BROWSER_GLOW_Z),
			"edge_priority": BROWSER_EDGE_PRIORITY, "edge": false, "bend":shape, "page":true,
			"cutout": depth != null and bool(depth.matte) and not bool(window.get("selecting"))}
		frame.rear = frame.glow_z
	_follow_edge(window.surface if showing else null)
	_use_source(window if valid else null, [window.surface, window.focus_crop()] if showing and _needs_strips() else [])
	if showing and _color_mode == "follow" and not _busy and debug_parts.sample and Time.get_ticks_msec() >= _next_ms:
		_sample_browser(window)
	_step(delta, showing, active, frame, floor_y)


## A PC screen is already in the eye buffer. Sample the decoder input before AI
## conversion, as for a selected browser region, without capturing menus.
func update_pc(delta: float, screen: Node, active: bool, floor_y: float) -> void:
	var page: RefCounted = screen.depth if screen.switched else screen.desktop
	var showing: bool = enabled and active and page != null and screen.visible
	var shape: Dictionary = screen.shape
	var frame := {"surface":screen, "transform":screen.global_transform, "size":screen.size,
		"flat":shape.is_empty(), "bend":shape, "page":true, "edge":false, "cutout":false,
		"glow_z":BROWSER_GLOW_Z, "rear":BROWSER_GLOW_Z, "edge_priority":0}
	_follow_edge(screen if showing else null)
	_use_source(screen, [page, screen.crop] if showing else [])
	if showing and _color_mode == "follow" and not _busy and debug_parts.sample and Time.get_ticks_msec() >= _next_ms:
		_sample_surface(page, screen.pixels, screen.crop)
	_step(delta, showing, active, frame, floor_y)

func _use_source(source: Object, key: Array = [], session := 0) -> void:
	var id := source.get_instance_id() if source != null else 0
	var changed := id != _source or key != _source_key
	if not changed and session == _sample_session: return
	if changed and _needs_strips(): _hide_extension()
	_source_key = key
	_source = id
	# Drop in-flight readbacks and sample the new decoder even at the same PTS.
	_sample_session = session
	_generation += 1
	_last_pts = -1; _next_ms = 0


func _step(delta: float, showing: bool, active: bool, frame: Dictionary, floor_y: float) -> void:
	if _needs_strips() and not showing and (_has_frame or _visibility > 0.0):
		_hide_extension()
		_generation += 1
		_last_pts = -1
	# Nothing shown and nothing left to fade: idle frames stay free while the light is on.
	if not showing and _visibility <= 0.0 and not _lut_active and not _lut_busy and scale.is_equal_approx(Color.WHITE):
		_has_frame = false
		return
	if showing and _color_mode != "follow":
		if not _has_frame:
			_latest = _fixed.srgb_to_linear()
			_bar_target.fill(Vector3(_latest.r, _latest.g, _latest.b))
			_tau = Model.HALO_FOLLOW
			_has_frame = true
		if _color_mode == "breathing": _phase = fposmod(_phase + delta * TAU / 6.0, TAU)
	var response := maxf(_tau, .32) if gentle and _color_mode == "follow" else _tau
	# The room returns to white whenever no video is showing.
	if showing and _has_frame and room_chain:
		var weight := Model.ease_weight(response, delta)
		_room_mid = _room_mid.lerp(Model.color_scale(_latest), weight)
		scale = scale.lerp(_room_mid, weight)
	elif showing and _has_frame:
		scale = scale.lerp(Model.color_scale(_latest), Model.ease_weight(float(debug_tune.get("room_follow", Model.ROOM_FOLLOW)), delta))
		_room_mid = scale
	else:
		scale = scale.lerp(Color.WHITE, Model.ease_weight(Model.ROOM_RETURN, delta))
		_room_mid = scale
		if not showing: _has_frame = false
	# Samples arrive a few times a second at uneven gaps: two easing stages keep the halo moving
	# at a continuous speed between them; a cut still follows quickly (Model.halo_tau).
	var showing_frame := showing and _has_frame
	var follow := Model.ease_weight(response if showing_frame else Model.HALO_FOLLOW, delta)
	for i in Model.BAR_SIZE:
		var target: Vector3 = _bar_target[i] if showing_frame else Vector3.ZERO
		_bar_mid[i] = _bar_mid[i].lerp(target, follow)
		_bar[i] = _bar[i].lerp(_bar_mid[i], follow)
	var fade_step := maxf(delta, 0.0) / FADE_DURATION
	var visible_frame: bool = showing and (_has_frame or frame.get("live", false))
	_visibility = clampf(_visibility + (fade_step if visible_frame else -fade_step), 0.0, 1.0)
	_apply_passthrough(active and enabled and tint_room and color_room)
	_place(frame, floor_y)


func snapshot() -> Dictionary:
	return {"enabled": enabled, "samples": samples, "failures": failures, "path": path, "lut_supported": lut_supported,
		"extension": _extend, "extension_visible": _extend and _extension != null and _extension.visible,
		"feather_strips": _follow_feather and _extension != null and _extension.visible,
		"radial": _radial, "layer_edge_lines": _radial and _extension != null and _extension._lines != null,
		"extension_range": _extend_range, "extension_brightness": _extend_brightness, "wrap_angle": wrap_angle,
		"lut_updates": lut_updates, "reach": reach, "brightness": brightness,
		"scale": [snappedf(scale.r, .001), snappedf(scale.g, .001), snappedf(scale.b, .001)], "timing": timing(),
		"intervals": [layer_interval_ms, eye_buffer_interval_ms, browser_interval_ms, lut_interval_ms],
		"room_chain": room_chain, "tune": debug_tune}


## Debug A/B: "layer", "eye_buffer", "browser", "lut" intervals in ms; other keys go to debug_tune.
func tune(values: Dictionary) -> void:
	for key in values:
		match str(key):
			"layer": layer_interval_ms = int(values[key])
			"eye_buffer": eye_buffer_interval_ms = int(values[key])
			"browser": browser_interval_ms = int(values[key])
			"lut": lut_interval_ms = int(values[key])
			"room_chain": room_chain = bool(values[key])
			_: debug_tune[str(key)] = values[key]
	_timing.clear()


func _time(key: String, value: float) -> void:
	var ring: PackedFloat32Array = _timing.get(key, PackedFloat32Array())
	ring.append(value)
	if ring.size() > TIMING_KEEP: ring = ring.slice(ring.size() - TIMING_KEEP)
	_timing[key] = ring


## Median, 90th percentile and largest of each timing, milliseconds; read and cleared.
func timing() -> Dictionary:
	var out := {}
	for key in _timing:
		var values: PackedFloat32Array = _timing[key].duplicate()
		values.sort()
		var count := values.size()
		out[key] = {"n": count, "p50": snappedf(values[count / 2], .01), "p90": snappedf(values[mini(count - 1, count * 9 / 10)], .01),
			"max": snappedf(values[count - 1], .01)}
	_timing.clear()
	return out


## Never fade the previous rectangular light over a newly transparent picture.
## Invalidate pending samples and LUT uploads, but keep the nodes for the return.
func suspend() -> void:
	if not enabled and _visibility == 0.0 and not _lut_allowed and not _lut_active: return
	set_enabled(false)
	_visibility = 0.0
	_has_frame = false
	_bar.fill(Vector3.ZERO)
	_bar_mid.fill(Vector3.ZERO)
	scale = Color.WHITE
	_room_mid = Color.WHITE
	_apply_passthrough(false)
	_place({}, 0.0)


func release() -> void:
	_bind_halo(null, 0.0)
	if _extension:
		_extension.clear()
		_extension.queue_free()
		_extension = null
	set_enabled(false)
	scale = Color.WHITE
	_apply_passthrough(false)
	for node in [_glow, _edge, _floor]:
		if node: node.queue_free()
	_glow = null; _edge = null; _floor = null


func _exit_tree() -> void:
	_bind_halo(null, 0.0)
	if _lut_active and _passthrough: _passthrough.set_passthrough_filter(0)
	_lut_active = false


# ---- passthrough colour scale -------------------------------------------------------

func _apply_passthrough(allowed: bool) -> void:
	if not lut_supported or _passthrough == null: return
	_lut_allowed = allowed
	var tint := Model.room_tint(scale, _extend_brightness if _extend else brightness)
	var neutral := absf(tint.r - 1.0) < LUT_EPSILON and absf(tint.g - 1.0) < LUT_EPSILON and absf(tint.b - 1.0) < LUT_EPSILON
	if not allowed or (neutral and not enabled):
		if _lut_active:
			_passthrough.set_passthrough_filter(0) # PASSTHROUGH_FILTER_DISABLED
			_lut_active = false
			_lut = null
			_lut_scale = Color.WHITE
		return
	var now := Time.get_ticks_msec()
	if _lut_busy or now < _lut_next_ms: return
	var change := maxf(absf(tint.r - _lut_scale.r), maxf(absf(tint.g - _lut_scale.g), absf(tint.b - _lut_scale.b)))
	if _lut_active and change < LUT_EPSILON: return
	_lut_next_ms = now + lut_interval_ms
	if _lut_last_ms > 0: _time("lut_gap", now - _lut_last_ms)
	_lut_last_ms = now
	_refresh_lut(tint)


## The table is 4096 entries of script, built on a worker; only the hand-over runs here.
func _refresh_lut(tint: Color) -> void:
	_lut_busy = true
	var started := Time.get_ticks_usec()
	var built: Array[Image] = []
	var task := WorkerThreadPool.add_task(func() -> void: built.append(Model.scale_lut_image(tint, LUT_RESOLUTION)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_time("lut_build", (Time.get_ticks_usec() - started) / 1000.0)
	_lut_busy = false
	if not _lut_allowed or built.is_empty(): return
	var lut: RefCounted = ClassDB.class_call_static("OpenXRMetaPassthroughColorLut", "create_from_image", built[0], 3)
	if lut == null: return
	# Set the new table before the old one is released: freeing a LUT still in use makes
	# the plugin disable the filter (both run in order on the render thread).
	_passthrough.set_color_lut(1.0, lut)
	_lut = lut
	_lut_scale = tint
	_lut_active = true
	lut_updates += 1


# ---- halo and floor shadow -----------------------------------------------------------

## Only the surface actually lit by this halo should compensate its native mask.
func _bind_halo(surface: Node, peak: float, plain_camera := false) -> Dictionary:
	if is_instance_valid(_halo_owner) and _halo_owner != surface:
		_halo_owner.screen_halo(0.0)
	_halo_owner = surface if surface and surface.has_method("screen_halo") else null
	if not _halo_owner: return {}
	if plain_camera: return _halo_owner.screen_halo(peak, true)
	return _halo_owner.screen_halo(peak)


func _place(frame: Dictionary, floor_y: float) -> void:
	# A cut-out person has no screen to glow around: the halo's hole would show as a dark
	# rectangle through the transparent picture, and the floor shadow would hang under nothing.
	if _visibility <= 0.001 or frame.is_empty() or bool(frame.get("cutout", false)):
		_bind_halo(null, 0.0)
		if _extension and _extension.is_processing(): _extension.clear()
		if _glow: _glow.visible = false
		if _edge: _edge.visible = false
		if _floor: _floor.visible = false
		return
	var xform: Transform3D = frame.transform
	var size: Vector2 = frame.size
	var unit := size.y
	_ensure_nodes()
	var beyond: float = scene.halo_depth(xform.origin) if is_instance_valid(scene) else 0.0
	frame.beyond = beyond
	var flat := bool(frame.flat)
	var wrap_view := Vector2.ZERO
	if (wrap_angle > 0.0 or _radial) and minf(size.x, size.y) > 0.0:
		# One depth for both eyes, measured along the normal. Lateral head
		# motion keeps the same physical surface and its stereo parallax.
		var depth := (xform.affine_inverse() * _viewer).z
		if depth > 0.0: wrap_view = Vector2(deg_to_rad(wrap_angle * .5), depth / unit)
	var wrapped := wrap_view.x > 0.0
	var strips: bool = _needs_strips() and debug_parts.glow and frame.has("surface") and minf(size.x, size.y) > 0.0
	_glow.visible = (flat or wrapped) and debug_parts.glow and not _extend
	var profile := Model.halo_profile(reach)
	var strength := Model.halo_strength(brightness)
	var intensity := _extend_brightness if _extend else minf(1.0, profile.x * strength)
	# Keep the mask stable during the fade-in. A follow glow uses the same
	# picture as extension through the feather, then fades into the wide halo.
	var peak := ScreenEdge.MAX_HALO_ALPHA if strips else minf(0.80, intensity)
	var plain: bool = frame.get("plain_camera", false)
	var join := _bind_halo(frame.get("surface") if _glow.visible or strips else null, peak, plain)
	var strip_span := 0.0
	var join_at := 0.0
	if strips:
		_ensure_extension()
		var amount := _extend_range if _extend else lerpf(.08, .28 if flat or wrapped else .75, reach)
		var into_glow := _glow.visible and not join.is_empty()
		var distance := Extension.distance_for_range(amount, _extend)
		join_at = _extension.place(frame, distance, intensity * _visibility, join, peak, into_glow, wrap_view, _radial)
		# The native mask limits strip opacity. Compensate only that case.
		if join.get("overlay", false): strip_span = join_at
		join = {}
	elif _extension and _extension.is_processing():
		_extension.clear()
	var edge: Vector2 = join.get("edge", Vector2.ZERO)
	var joined := edge.y > 0.0
	var overlay: bool = join.get("overlay", false)
	_edge.visible = flat and not _extend and not strips and not joined and soft_edge and bool(frame.get("edge", true)) and debug_parts.edge
	if (flat or wrapped) and not _extend:
		_glow_material.render_priority = VIDEO_EDGE_PRIORITY - 1 if strips else VIDEO_EDGE_PRIORITY
		_glow_material.set_shader_parameter("strip_span", strip_span)
		var margin := Model.halo_margin(reach)
		glow_size = size + Vector2.ONE * margin * 2.0 * unit
		# Extend the same halo grid under the entire feather, including the rounded corners.
		var short_side := minf(size.x, size.y)
		# Browser holes draw late. Only the inner strip may draw over the current
		# hole, so the rest of the glow stays underneath neighbouring windows.
		var split := overlay and int(frame.edge_priority) == BROWSER_EDGE_PRIORITY
		# Put the inner row just under the picture. The single quad then clips
		# the subdivided ring, so both use the same multisample edge coverage.
		var mesh_edge := Vector2(0, .001) if plain else edge
		var bend: Dictionary = frame.get("bend", {}) if wrapped else {}
		var outline := [size, margin * unit, mesh_edge, split, wrapped, bend, join_at if wrapped else 0.]
		if _glow.mesh == null or _glow.get_meta("outline", []) != outline:
			_glow.set_meta("outline", outline)
			_glow.extra_cull_margin = 128.0 if wrapped else 0.0
			if wrapped:
				_glow.mesh = _wrapped_halo(size, margin, bend, mesh_edge, split, join_at)
			else:
				_glow.mesh = Model.halo_mesh(size, margin * unit, unit, mesh_edge, _glow_material, _edge_material if split else null)
		_glow_material.set_shader_parameter("wrap_view", wrap_view)
		_edge_material.set_shader_parameter("wrap_view", wrap_view if split else Vector2.ZERO)
		# In the eye buffer the page or projection hole attenuates the light itself.
		# Only native passthrough draws the light above the hole and needs a separate fade.
		var z := float(frame.glow_z)
		# Even a 2 mm offset exposes the room along one edge at an oblique angle.
		if plain or strips: z = 0.0
		_glow_material.set_shader_parameter("plain_camera", plain)
		if joined: z = 0.0 if wrapped or overlay else -0.0002
		_glow.global_transform = xform * Transform3D(Basis.IDENTITY, Vector3(0, 0, z))
		var pulse := .76 + .24 * cos(_phase) if _color_mode == "breathing" else 1.0
		_edge_material.set_shader_parameter("part", 0 if split else 1)
		_set_frame(_edge, size, (size - Vector2.ONE * Model.EDGE_BAND * 2.0 * unit).max(Vector2.ZERO))
		_edge.global_transform = xform * Transform3D(Basis.IDENTITY, Vector3(0, 0, EDGE_Z))
		_edge_material.render_priority = int(frame.edge_priority)
		for material in [_glow_material, _edge_material]:
			material.set_shader_parameter("surround_beyond", beyond)
			material.set_shader_parameter("overlay_feather", edge.y * short_side / unit if overlay else 0.0)
			material.set_shader_parameter("screen_feather_strength", join.get("strength", 1.0))
			material.set_shader_parameter("overlay_peak", peak)
			material.set_shader_parameter("bar", _bar)
			material.set_shader_parameter("unit", unit)
			material.set_shader_parameter("half_width", size.x * 0.5 / unit)
			material.set_shader_parameter("peak", profile.x)
			material.set_shader_parameter("width", profile.y)
			material.set_shader_parameter("power", Model.HALO_POWER)
			material.set_shader_parameter("band", edge.x * short_side / unit if joined else (Model.EDGE_BAND if _edge.visible else 0.0))
			material.set_shader_parameter("extent", margin)
			material.set_shader_parameter("display_referred", bool(debug_look.get("encode", true)))
			material.set_shader_parameter("dimming", float(debug_look.get("dimming", 1.0 if tint_room else SCENERY_DIMMING)))
			material.set_shader_parameter("strength", pulse * _visibility * strength)
	_place_floor(xform, size, floor_y)
	# Past the parapet there is no floor under the screen to shade.
	if not show_floor or beyond > 0.0 or not debug_parts.floor: _floor.visible = false


func _wrapped_halo(size: Vector2, margin: float, bend: Dictionary, edge: Vector2, split: bool, join_at: float) -> ArrayMesh:
	var half := size / (2.0 * size.y)
	var mesh := Surround.wrap_ring(half, margin, bend, size.y, join_at)
	mesh.surface_set_material(0, _glow_material)
	if edge.y > 0.0:
		var inner := Surround.feather_band(half, edge * minf(1.0, size.aspect()),
			float(bend.get("radius", 0.0)) / size.y, float(bend.get("rotation", 0.0)), bend.get("mode") == "spherical")
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, inner.surface_get_arrays(0))
		mesh.surface_set_material(1, _edge_material if split else _glow_material)
	return mesh


## A rectangular frame in the picture's plane, rebuilt only when its outline changes.
func _set_frame(node: MeshInstance3D, outer: Vector2, inner: Vector2) -> void:
	var outline := [outer, inner]
	if node.mesh != null and node.get_meta("outline", []) == outline: return
	node.set_meta("outline", outline)
	var o := outer * 0.5
	var i := inner * 0.5
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-o.x, -o.y, 0), Vector3(o.x, -o.y, 0), Vector3(o.x, o.y, 0), Vector3(-o.x, o.y, 0),
		Vector3(-i.x, -i.y, 0), Vector3(i.x, -i.y, 0), Vector3(i.x, i.y, 0), Vector3(-i.x, i.y, 0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 5, 0, 5, 4, 1, 2, 6, 1, 6, 5, 2, 3, 7, 2, 7, 6, 3, 0, 4, 3, 4, 7])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	node.mesh = mesh


func _place_floor(xform: Transform3D, size: Vector2, floor_y: float) -> void:
	var basis := xform.basis.orthonormalized()
	# Roll swaps the width and height at a quarter turn. Use the whole projected
	# rectangle instead of following what used to be the bottom edge.
	var across := xform.basis.x * size.x
	var up := xform.basis.y * size.y
	var height := xform.origin.y - (absf(up.y) + absf(across.y)) * .5 - floor_y
	if height < 0.0:
		_floor.visible = false
		return
	var share := lerpf(1.0, FLOOR_HIGH_SHARE, smoothstep(FLOOR_NEAR, FLOOR_FAR, height)) * clampf(height / FLOOR_CONTACT, 0.0, 1.0)
	var flat_right := Vector3.UP.cross(basis.z)
	if flat_right.length_squared() < 0.0001: flat_right = Vector3(basis.x.x, 0, basis.x.z)
	flat_right = flat_right.normalized()
	var forward := flat_right.cross(Vector3.UP)
	var length := (absf(across.dot(flat_right)) + absf(up.dot(flat_right))) * FLOOR_LENGTH
	var rise := basis.z.cross(flat_right)
	var bottom := xform.origin
	if rise.y > .01: bottom -= rise * (absf(across.dot(rise)) + absf(up.dot(rise))) * .5
	_floor.visible = true
	_floor.global_transform = Transform3D(Basis(flat_right * length, forward * FLOOR_DEPTH, Vector3.UP), Vector3(bottom.x, floor_y + 0.002, bottom.z))
	_floor_material.set_shader_parameter("opacity", FLOOR_OPACITY * share * _visibility)


func _ensure_nodes() -> void:
	if _glow == null or not is_instance_valid(_glow):
		_glow = MeshInstance3D.new()
		_glow.name = "PassthroughRelightGlow"
		_glow_material = ShaderMaterial.new()
		_glow_material.shader = GLOW_SHADER
		_glow_material.render_priority = VIDEO_EDGE_PRIORITY
		_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_glow)
	if _edge == null or not is_instance_valid(_edge):
		_edge = MeshInstance3D.new()
		_edge.name = "PassthroughRelightEdge"
		_edge_material = ShaderMaterial.new()
		_edge_material.shader = GLOW_SHADER
		_edge_material.set_shader_parameter("part", 1)
		_edge.material_override = _edge_material
		_edge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_edge)
	if _floor == null or not is_instance_valid(_floor):
		_floor = MeshInstance3D.new()
		_floor.name = "PassthroughRelightFloor"
		var plane := QuadMesh.new()
		plane.size = Vector2.ONE
		_floor.mesh = plane
		_floor_material = ShaderMaterial.new()
		_floor_material.shader = FLOOR_SHADER
		_floor_material.render_priority = 80
		_floor.material_override = _floor_material
		_floor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_floor)


# ---- frame sampling --------------------------------------------------------------------

func _ensure_extension() -> void:
	if not _extension:
		_extension = Extension.new()
		add_child(_extension)


## Keep a packed pair for the outer strips. Only analyse a thumbnail of one
## eye for the room tint, as before. Never retain the decoder's surface.
func _sample_light(image: Image, copy: bool, pair: Dictionary = {}, margins := Vector4.ZERO, lines: Image = null) -> Dictionary:
	if image == null: return {}
	var strips := _needs_strips()
	if strips:
		_ensure_extension()
		if copy:
			_extension.accept_copy(image, lines, Vector2i(pair.width, pair.height) if lines else Vector2i.ZERO)
			var crop := eye_crop(pair)
			image = image.get_region(Rect2i(Vector2i.ZERO, Vector2i(image.get_width() * crop.z, image.get_height() * crop.w)))
	if margins != Vector4.ZERO:
		var shown := BlackBars.rect(margins)
		var size := Vector2(image.get_size())
		var start := (shown.position * size).round()
		image = image.get_region(Rect2i(Vector2i(start), Vector2i((shown.end * size).round() - start)))
	if image.get_size() != Model.SAMPLE_SIZE:
		image.resize(Model.SAMPLE_SIZE.x, Model.SAMPLE_SIZE.y, Image.INTERPOLATE_BILINEAR)
	var result := await _analyse(image, strips and not _radial and margins == Vector4.ZERO)
	if strips and margins != Vector4.ZERO: result.inset = Vector2.ZERO
	return result

## A readback can finish between the seek request and our next update.
func _current_sample(video: Node, pair: Dictionary, generation: int) -> bool:
	return generation == _generation and enabled and is_instance_valid(video) \
		and video.media.last_pair.get("session_id") == pair.get("session_id") \
		and not video.holding_seek_picture()


func _sample(video: Node, lighting := true, probe := false) -> void:
	var pair: Dictionary = video.media.last_pair
	var layer: bool = video._binding.layer
	var epoch: int = video.black_bars.epoch if probe else -1
	var rotation := 0 if layer else int(pair.get("rotation_degrees", 0))
	var raw := _sample_trim
	if raw != Vector4.ZERO: raw = BlackBars.turned(BlackBars.mirrored(raw, video.active_mirror()), rotation)
	if probe or (_needs_strips() and layer):
		# A manual layout change can precede the next decoder ticket.
		pair = pair.merged({"stereo_sbs":video.stereo_sbs, "top_bottom":video.top_bottom}, true)
	var stereo_probe := probe and bool(pair.get("stereo_sbs", false))
	var top_bottom := bool(pair.get("top_bottom", false))
	_next_ms = Time.get_ticks_msec() + (layer_interval_ms if layer else eye_buffer_interval_ms)
	if not probe and not _wants_sample(int(pair.get("pts_us", -1)), layer, video.media.state == "playing"):
		_time("same_frame", 1.0)
		return
	_last_pts = int(pair.get("pts_us", -1))
	_busy = true
	var generation := _generation
	var started := Time.get_ticks_usec()
	var image: Image
	var edges := {}
	if layer and lighting and _radial:
		edges = _request_edges(video, pair, raw)
	if layer: image = await _layer_image(video, pair, probe)
	else: image = await _eye_buffer_image(video, pair, probe)
	var lines: Image
	if not edges.is_empty():
		lines = await _take_copy(edges.platform, edges.request, edges.size)
	var copied := Time.get_ticks_usec()
	_time("copy", (copied - started) / 1000.0)
	if probe:
		var observation := {}
		if image != null:
			var task := WorkerThreadPool.add_task(func(): observation.merge(BlackBars.measure_frame(image, stereo_probe, top_bottom)))
			while not WorkerThreadPool.is_task_completed(task): await get_tree().process_frame
			WorkerThreadPool.wait_for_task_completion(task)
		if is_instance_valid(video) and video.media.session_id == int(pair.session_id):
			video.accept_trim(observation, epoch, rotation)
	if not lighting:
		_busy = false
		return
	# Only the compositor's extension needs the packed copy. Room tint and
	# halo always use one eye, including frames shared with a stereo probe.
	if stereo_probe and image != null and not (layer and _needs_strips()):
		image = image.get_region(Rect2i(Vector2i.ZERO, BlackBars.SAMPLE))
	var light := await _sample_light(image, layer, pair, raw, lines) if _current_sample(video, pair, generation) else {}
	_time("analyse", (Time.get_ticks_usec() - copied) / 1000.0)
	_busy = false
	if not _current_sample(video, pair, generation): return
	if light.is_empty():
		failures += 1
		_last_pts = -1
		return
	_apply(light, "layer" if layer else "eye_buffer")


## A frame not sampled yet. The compositor layer shows every decoded frame, but Godot claims a
## frame pair only now and then (about five a second, PICO 4 2026-12-06): while playing, the layer
## is read whatever the pair says, or samples would wait for the pair's next timestamp. A paused
## picture, or the eye buffer's pinned pair, is read once.
func _wants_sample(pts: int, layer: bool, playing: bool) -> bool:
	return (layer and playing) or pts != _last_pts or not _has_frame


func _accept(image: Image, from: String) -> void:
	_apply(_light(image), from)


func _apply(light: Dictionary, from: String) -> void:
	if _needs_strips() and _extension and light.has("inset"): _extension.set_inset(light.inset)
	path = from
	samples += 1
	_latest = light.average
	var now := Time.get_ticks_msec()
	var nominal: int = {"layer": layer_interval_ms, "browser": browser_interval_ms}.get(from, eye_buffer_interval_ms)
	var gap := float(now - _last_sample_ms if _has_frame and _sampled else nominal) / 1000.0
	if _has_frame and _sampled: _time("gap", gap * 1000.0)
	_last_sample_ms = now
	_sampled = true
	# A new source or a resumed picture starts the average again.
	if not _has_frame: _gap_average = 0.0
	_gap_average = Model.average_gap(_gap_average, gap)
	var bar: PackedVector3Array = light.bar
	# A cut is measured between samples: the halo itself lags a steady change by design.
	_tau = Model.halo_tau(_gap_average, Model.bar_jump(_bar_target if _has_frame else _bar, bar),
		float(debug_tune.get("tau_share", Model.HALO_TAU_SHARE)))
	_bar_target = bar.duplicate()
	_has_frame = true


static func _light(image: Image) -> Dictionary:
	var px := Model.linear_pixels(image)
	return {"average": Model.screen_average(px, image.get_width(), image.get_height()),
		"bar": Model.halo_bar(px, image.get_width(), image.get_height())}


## The perimeter blur is several milliseconds of script per sample, so it runs on a worker
## and the frame loop only waits for it. Empty when there was no picture.
func _analyse(image: Image, find_inset := false) -> Dictionary:
	if image == null or image.is_empty(): return {}
	var out := {}
	var task := WorkerThreadPool.add_task(func() -> void:
		out.merge(_light(image))
		if find_inset: out.inset = Extension.picture_inset(image)
	)
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return out


## Left eye of the decoded frame (the left half of a side-by-side frame).
static func eye_crop(pair: Dictionary) -> Vector4:
	var stereo := bool(pair.get("stereo_sbs", false))
	if stereo and bool(pair.get("top_bottom", false)): return Vector4(0, 0, 1, .5)
	if stereo: return Vector4(0, 0, .5, 1)
	return Vector4(0, 0, 1, 1)


func _request_edges(video: Node, pair: Dictionary, margins: Vector4) -> Dictionary:
	var platform: Object = video.platform
	if not PlatformMethods.supports(platform, "request_mpv_layer_edges"): return {}
	var size := Vector2i(pair.width, pair.height)
	var stereo := bool(pair.get("stereo_sbs",false))
	var tb := bool(pair.get("top_bottom",false))
	var eye := size
	if stereo:
		if (size.y if tb else size.x) % 2 != 0: return {}
		eye /= Vector2i(1,2) if tb else Vector2i(2,1)
	var stride := maxi(eye.x, eye.y)
	if stride > 8192 or mini(eye.x, eye.y) < 2: return {}
	var shift := Extension.layer_shift(video.material) if stereo else Vector2.ZERO
	var endpoints := Extension.layer_lines(size, int(pair.get("surface_rotation_degrees",0)), stereo, tb, margins, shift)
	var request: int = platform.request_mpv_layer_edges(int(pair.session_id), endpoints, stride)
	if request <= 0: return {}
	return {"platform":platform, "request":request, "size":Vector2i(stride,8 if stereo else 4)}


func _layer_image(video: Node, pair: Dictionary, probe := false) -> Image:
	var platform: Object = video.platform
	if platform == null: return null
	var crop := Vector4(0,0,1,1) if probe or _needs_strips() else eye_crop(pair)
	var size := Model.SAMPLE_SIZE
	if probe:
		size = BlackBars.sample_size(pair.get("stereo_sbs", false), pair.get("top_bottom", false))
	elif _needs_strips():
		var eye := eye_crop(pair)
		size = Vector2i(Extension.COPY_SIZE.x / eye.z, Extension.COPY_SIZE.y / eye.w)
	var called := Time.get_ticks_usec()
	var request: int = platform.request_mpv_layer_thumbnail(int(pair.session_id), int(pair.width), int(pair.height),
		int(pair.get("surface_rotation_degrees", 0)), PackedFloat32Array([crop.x, crop.y, crop.z, crop.w]), size.x, size.y, probe or _radial)
	# The request's cost on the frame loop (PixelCopy may run its copy before returning).
	_time("request", (Time.get_ticks_usec() - called) / 1000.0)
	if request <= 0: return null
	return await _take_copy(platform, request, size)


func _take_copy(platform: Object, request: int, size: Vector2i) -> Image:
	var deadline := Time.get_ticks_msec() + 500
	while Time.get_ticks_msec() < deadline:
		var state: String = platform.get_mpv_layer_thumbnail_state(request)
		if state == "pending":
			await get_tree().process_frame
			continue
		if state != "ready": return null
		var pixels: PackedByteArray = platform.take_mpv_layer_thumbnail(request)
		if pixels.size() != size.x * size.y * 4: return null
		return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, pixels)
	# Still pending: free the slot, the result store is shared with library thumbnails.
	platform.cancel_mpv_layer_snapshot(request)
	return null


## media.last_pair is the original ticket, unlike the display binding's
## stereo ticket. Pin the same slot, but read the mono colour for detection.
## A seek freeze can hold only the already-warped picture.
static func sample_ticket(pair: Dictionary, original: bool) -> Dictionary:
	if not original or int(pair.get("warp_texture_id", 0)) <= 0: return pair
	if int(pair.get("frozen_frame_id", 0)) > 0 or bool(pair.get("stereo_sbs", false)): return {}
	var mono := pair.duplicate()
	mono.erase("warp_texture_id")
	return mono

func _eye_buffer_image(video: Node, pair: Dictionary, probe := false) -> Image:
	pair = sample_ticket(pair, probe or _sample_trim != Vector4.ZERO)
	if pair.is_empty(): return null
	var platform: Object = video.platform
	if platform == null or not platform.pin_mpv_pair(int(pair.session_id), int(pair.slot_token)): return null
	var binding := Binding.new()
	var target := ShaderMaterial.new()
	var image: Image = null
	if binding.bind(target, pair):
		var stereo := bool(pair.get("stereo_sbs", false)) or binding.warped
		var tb := stereo and bool(pair.get("top_bottom", false))
		var uv_scale: Array = pair.get("color_uv_scale", [1.0, 1.0]) if not binding.warped else [1.0, 1.0]
		image = await _capture_image(binding.color_texture(), str(binding.ticket.get("color_target", "")) == "external",
			stereo, Vector2(float(uv_scale[0]), float(uv_scale[1])), tb, probe)
		binding.unbind()
	platform.release_mpv_pair_pin(int(pair.session_id), int(pair.slot_token))
	return image


## Thumbnails.capture with the viewport kept between samples: this runs four times a second
## for as long as a video plays, where a thumbnail is drawn once.
var _capture: SubViewport
var _capture_material: ShaderMaterial
var _captures := {}

func _capture_image(color: RID, decoder: bool, stereo: bool, uv_scale: Vector2, top_bottom: bool, probe := false) -> Image:
	# Retain each size. Resizing a render target at every probe would stall the GPU.
	var size := BlackBars.sample_size(stereo, top_bottom) if probe else Model.SAMPLE_SIZE
	if _captures.has(size):
		_capture = _captures[size][0]
		_capture_material = _captures[size][1]
	else:
		_capture = SubViewport.new()
		_capture.size = size
		_capture.own_world_3d = true
		_capture.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var camera := Camera3D.new()
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 1.0
		camera.position = Vector3(0, 0, 1)
		_capture.add_child(camera)
		var quad := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = Vector2(float(size.x) / size.y, 1.0)
		quad.mesh = mesh
		_capture_material = ShaderMaterial.new()
		quad.material_override = _capture_material
		_capture.add_child(quad)
		add_child(_capture)
		_captures[size] = [_capture, _capture_material]
	var shader: Shader = Thumbnails.SHADER_OES if decoder else Thumbnails.SHADER_2D
	if _capture_material.shader != shader: _capture_material.shader = shader
	_capture_material.set_shader_parameter("stereo_sbs", stereo and not probe)
	_capture_material.set_shader_parameter("top_bottom", top_bottom)
	_capture_material.set_shader_parameter("crop", Vector4(0, 0, 1, 1))
	_capture_material.set_shader_parameter("color_uv_scale", uv_scale)
	RenderingServer.material_set_param(_capture_material.get_rid(), "color_texture", color)
	_capture.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := _capture.get_texture().get_image()
	RenderingServer.material_set_param(_capture_material.get_rid(), "color_texture", null)
	return image


## The browser page has no Godot texture: GeckoView draws straight into the layer's Android
## surface. PixelCopy reads the surface's last frame, cropped to the focus-selected region
## (the whole page when nothing is focused). In 3D mode this is the flat page before the
## depth conversion, i.e. the picture the user selected.
func _sample_browser(window: Node) -> void:
	var page: Node = window.surface
	_sample_surface(page.layer, page.pixels, window.focus_crop())

func _sample_surface(layer: RefCounted, pixels: Vector2i, crop: Rect2) -> void:
	_next_ms = Time.get_ticks_msec() + browser_interval_ms
	if _page_sampler == null:
		if OS.get_name() != "Android": return
		_page_sampler = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.LayerThumbnail")
		if _page_sampler == null: return
	var input: Object = layer.input_surface() if layer else null
	if input == null: return
	var size := Extension.COPY_SIZE if _needs_strips() else Model.SAMPLE_SIZE
	var called := Time.get_ticks_usec()
	var request: int = int(_page_sampler.requestSurface(input, pixels.x, pixels.y,
		crop.position.x, crop.position.y, crop.size.x, crop.size.y, size.x, size.y))
	JavaClassWrapper.get_exception()
	_time("request", (Time.get_ticks_usec() - called) / 1000.0)
	if request <= 0:
		failures += 1
		return
	_busy = true
	var generation := _generation
	var image: Image = null
	var deadline := Time.get_ticks_msec() + 500
	var pending := true
	while pending and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var state := str(_page_sampler.surfaceState(request))
		if state == "pending": continue
		pending = false
		if state == "ready":
			var rgba: PackedByteArray = _page_sampler.takeSurface(request)
			if rgba.size() == size.x * size.y * 4:
				image = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, rgba)
	if pending: _page_sampler.cancelSurface(request)
	var copied := Time.get_ticks_usec()
	_time("copy", (copied - called) / 1000.0)
	var light := await _sample_light(image, true) if generation == _generation and enabled else {}
	_time("analyse", (Time.get_ticks_usec() - copied) / 1000.0)
	_busy = false
	if generation != _generation or not enabled: return
	if light.is_empty():
		failures += 1
		return
	_apply(light, "browser")
