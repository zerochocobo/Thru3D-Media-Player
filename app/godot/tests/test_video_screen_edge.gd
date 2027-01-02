extends SceneTree
## Exercise the production layer planner without an XR runtime.
const Mask := preload("res://scripts/screen_edge_mask.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Layer := preload("res://scripts/video_layer.gd")
const Relight := preload("res://scripts/passthrough_relight.gd")
var checks := 0
var failures: Array[String] = []

class TestLayer extends "res://scripts/video_layer.gd":
	var submission := PackedFloat32Array()
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func _apply(_count: int, values: PackedFloat32Array, _orders := PackedInt32Array()) -> bool:
		submission = values
		return true

class Host extends RefCounted:
	var copies := 0
	var releases := 0
	var accept := true
	func create_layer_image(slot: int, w: int, h: int, _levels: int, _static: bool) -> bool:
		return slot == Layer.MAGNIFIER_SLOT and w == Mask.SIZE and h == Mask.SIZE
	func acquire_layer_image(_slot: int) -> int: return 1
	func copy_layer_texture(_slot: int, _id: int) -> bool:
		copies += 1
		return accept
	func release_layer_image(_slot: int, _mips: bool) -> bool:
		releases += 1
		return true
	# What picture quality asks of the plugin.
	func set_layer_picture_quality(_on: bool) -> void: pass
	func enhance_frame_texture() -> int: return 0
	func enhance_layer_texture() -> int: return 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	for aspect in [2.0, 0.5, 1.0]:
		var image := Mask.create(aspect, Vector2(0.1, 0.0625))
		check(image.get_pixel(256, 256).a == 1.0, "Opaque centre")
		for x in [0, 511]:
			for y in [0, 511]: check(image.get_pixel(x, y).a == 0.0, "All corners are transparent")
		for i in 32:
			var horizontal := image.get_pixel(i, 256).a
			var vertical := image.get_pixel(256, i).a
			check(absf(horizontal - smoothstep(0, 32, (i + 0.5) * maxf(1, aspect))) < 0.005, "Horizontal gradient")
			check(absf(vertical - smoothstep(0, 32, (i + 0.5) * maxf(1, 1.0 / aspect))) < 0.005, "Vertical gradient")
			check(horizontal == image.get_pixel(511 - i, 256).a and vertical == image.get_pixel(256, 511 - i).a, "Mirror symmetry")
	var corners := Mask.create(1.0, Vector2(0.08, 0))
	var last_mid := 1.
	for strength in [.05, .25, .65, .95, 1.]:
		var mid := Mask._feather(.075, .15, 0., strength)
		check(mid < last_mid and mid >= .5, "Strength changes the fade profile")
		last_mid = mid
		for peak in [0., .96]:
			check(Mask._feather(0., .15, peak, strength) == 0. and Mask._feather(.15, .15, peak, strength) == 1.,
				"Both ends of the fade remain continuous")
	check(corners.get_pixel(1, 1).a == 0.0 and corners.get_pixel(1, 256).a == 1.0, "Rounding alone preserves the straight edge")
	var origin := XROrigin3D.new()
	root.add_child(origin)
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	video.geometry = 0
	video.stereo_sbs = true
	video._flat.size = Vector2(3.2, 1.8)
	var host := Host.new()
	var layer := TestLayer.new(host)
	video.video_layer = layer
	video.platform = host
	video._layer_session = true
	layer.alpha_blend = true
	layer.runtime_layers = 16
	var feather := Vector2(0.06, 0.05)
	video.set_screen_style(feather, false)
	check(not video.screen_halo(.7).overlay and video._hole_material.render_priority > Relight.VIDEO_EDGE_PRIORITY,
		"Virtual scenery and light are erased together")
	video.screen_halo(0.0)
	check(video._hole_material.render_priority == -128 and video._alignment_border.render_priority == -127,
		"Leaving the shared edge restores the original depth order")
	check(video._hole_material.get_shader_parameter("screen_edge") == video._screen_edge, "Virtual scenery uses the eye-buffer hole")
	video._sync_window_mask(origin, false)
	check(host.copies == 0 and layer.window_mask_owner == null and video._layer_wanted(), "No native mask or decoder change over scenery")
	video.set_screen_style(feather, true)
	for blend in [true, false]:
		layer.alpha_blend = blend
		video._layer_alpha_allowed = not blend
		video._sync_window_mask(origin, false)
		check(not video._layer_wanted() and video.layer_block_reason() == "feather", "A platform veto or missing blend extension puts feather on the shader")
		check(host.copies == 0 and layer.window_mask_owner == null, "No destination alpha mask while leaving the layer")
		check(video.material.get_shader_parameter("screen_edge") == video._screen_edge, "The movie itself carries the feather")
	layer.alpha_blend = true
	video._layer_alpha_allowed = false
	video.captures.recording = {"id": 1}
	check(video._layer_wanted(), "Feather waits for an existing decoder recording to end")
	video.captures.recording.clear()
	var style := Vector2(0.06, 0.0)
	video.set_screen_style(style, true)
	check(video._layer_wanted(), "Hard rounded corners keep the decoder layer")
	# Space Pro's December system loses the mask under a film picture quality draws.
	video.picture_quality = true
	layer.picture_quality = true
	check(video._quality_wanted() and video._layer_wanted(), "Rounded corners and picture quality stay on the layer on every other headset")
	video._alpha_picture_allowed = true
	video._sync_window_mask(origin, false)
	check(video._quality_wanted() and not video._layer_wanted() and video.layer_block_reason() == "round",
		"Space Pro draws rounded corners with picture quality in the eye buffers")
	check(layer.window_mask_owner == null and video.material.get_shader_parameter("screen_edge") == video._screen_edge, "without a mask: the movie itself is rounded")
	video._layer_session = false
	check(video.picture_quality_available() and not video._layer_wanted(), "and keeps both there")
	video._layer_session = true
	video.set_screen_style(style, false)
	check(video._layer_wanted(), "Over scenery the pair stays on the layer")
	video.set_screen_style(Vector2.ZERO, true)
	check(video._layer_wanted(), "So does picture quality on a plain screen")
	video.set_screen_style(style, true)
	video.picture_quality = false
	check(video._layer_wanted(), "and rounded corners without picture quality")
	video._alpha_picture_allowed = false
	video._layer_alpha_allowed = true
	video.set_screen_style(feather, true)
	check(video._layer_wanted(), "A runtime supporting destination alpha keeps hardware playback and interpolation")
	check(video._hole_material.get_shader_parameter("screen_edge") == Vector4.ZERO, "No double feather over passthrough")
	for curve in [0.0, 75.0]:
		video.screen_curve = curve
		video._sync_window_mask(origin, false)
		check(layer.window_mask_owner == video and layer.window_mask[0] == float(curve > 0), "Native mask follows quad or cylinder")
		for source in [Layer.SURFACE, Layer.PICTURE]:
			check(layer.show(video, origin, source) and layer.window_mask_applied, "One mask beneath both original video layers")
			var values := layer.submission
			check(values.size() == 3 * Layer.STRIDE and values[27] == Layer.MASKED and values[Layer.STRIDE + 27] == Layer.MASKED, "Both eyes masked")
			check(values[19] == source and values[Layer.STRIDE + 19] == source and values[2 * Layer.STRIDE + 27] == (Layer.MASK_WRITE | Layer.SOURCE_ALPHA), "Original source kept")
	video._flat.size *= 1.5
	video.set_screen_style(feather, true)
	video._sync_window_mask(origin, false)
	check(host.copies == 1, "No new upload for moving, curving or uniformly resizing a screen")
	layer.runtime_layers = layer.reserved_layers + 2
	check(layer.show(video, origin) and not layer.window_mask_applied and layer.submission[27] == Layer.OPAQUE, "Limited layer budget leaves video intact")
	layer.generation += 1
	video._sync_window_mask(origin, false)
	check(host.copies == 2, "A fresh XR session receives its own mask")
	video._layer_alpha_allowed = false
	video._sync_window_mask(origin, false)
	check(layer.window_mask_owner == null and layer.window_mask.is_empty() and host.copies == 2, "Switching to the shader clears the previous layer mask")
	video.set_screen_style(style, true)
	video._sync_window_mask(origin, false)
	video._sync_window_mask(origin, true)
	check(layer.window_mask_owner == null, "An existing portrait mask takes priority")
	host.accept = false
	for i in 3: video._sync_window_mask(origin, false)
	check(host.copies == 4 and host.releases == 4 and layer.window_mask_owner == null, "Failed upload releases the image and does not retry every refresh")
	layer.alpha_blend = false
	video._sync_window_mask(origin, false)
	check(layer.window_mask_owner == null and video._layer_session, "No blend extension keeps the original session")
	host.accept = true
	video.screen_curve = 0
	layer.alpha_blend = true
	video._layer_alpha_allowed = true
	layer.runtime_layers = 16
	video.set_screen_style(feather, true)
	video._sync_window_mask(origin, false)
	video.video_layer_shown = layer.show(video, origin)
	var lamp := Relight.new()
	origin.add_child(lamp)
	lamp.set_color_mode("breathing", Color.BLUE)
	var frame := {"surface": video, "transform": Transform3D.IDENTITY, "size": video._flat.size, "flat": true,
		"glow_z": Relight.VIDEO_GLOW_Z, "edge_priority": Relight.VIDEO_EDGE_PRIORITY}
	var before := host.copies
	var pulse := 0.0
	for i in 30:
		frame.transform = Transform3D(Basis(Vector3.UP, i * .03), Vector3(0, .5, -1 - .1 * i))
		lamp._step(.1, true, true, frame, 0.0)
		video._sync_window_mask(origin, false)
		if i == 1: pulse = lamp._glow_material.get_shader_parameter("strength")
	check(host.copies == before + 1 and video._uploaded_halo_alpha > 0.0, "Breathing and moving only upload the joined mask once")
	check(lamp._glow_material.get_shader_parameter("strength") < pulse * .6, "The colour still pulses")
	check(lamp._glow_material.get_shader_parameter("overlay_feather") > 0 and lamp._glow.global_basis.is_equal_approx(frame.transform.basis),
		"The projection tracks the native feather through rotation")
	layer.runtime_layers = layer.reserved_layers + 2
	layer.show(video, origin)
	lamp._place(frame, 0.0)
	check(lamp._glow_material.get_shader_parameter("overlay_feather") == 0.0, "No veil over a native movie when the mask slot is unavailable")
	lamp._step(.3, false, false, frame, 0.0)
	video._sync_window_mask(origin, false)
	check(host.copies == before + 2 and video._uploaded_halo_alpha == 0.0, "Closing the light restores the ordinary mask once")
	lamp.free()
	video.video_layer_shown = false
	video.geometry = 1
	video.set_screen_style(feather, true)
	check(video.material.get_shader_parameter("screen_edge") == Vector4.ZERO, "Immersive presentations keep full coverage")
	video.video_layer = null
	video.platform = null
	video._layer_session = false
	origin.free()
	for failure in failures: push_error(failure)
	print("Video screen edge: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
