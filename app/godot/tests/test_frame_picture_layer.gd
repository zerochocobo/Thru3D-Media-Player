extends SceneTree
## Profile 5 and software decode: MPV's RGBA frames copied once per frame into the picture layer,
## shown with the surface's own shape and eyes; the eye buffers keep the file when the layer cannot.
const Video := preload("res://scripts/mpv_video_display.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const MonoMenu := preload("res://scripts/mono_menu_capture.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var created: Array = []
	var copied: Array = []
	var refuse_create := false
	func create_layer_image(slot: int, w: int, h: int, _levels: int, _static: bool) -> bool:
		if refuse_create: return false
		if created.is_empty() or created[-1] != [slot, w, h]: created.append([slot, w, h])
		return true
	func acquire_layer_image(_slot: int) -> int: return 1
	func copy_layer_texture(slot: int, texture: int) -> bool:
		copied.append([slot, texture])
		return true
	func release_layer_image(_slot: int, _mipmaps: bool) -> bool: return true
	func set_mpv_rgba_frames(_enabled: bool) -> void: pass
	func close_mpv_video(_id: int) -> void: pass
	func detach_mpv_pair(_id: int, _token: int) -> void: pass

class Layers extends "res://scripts/video_layer.gd":
	var shown := PackedFloat32Array()
	func update_session() -> void: pass
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func _apply(count: int, values: PackedFloat32Array, _orders := PackedInt32Array()) -> bool:
		shown = values
		return count > 0

class TimedPictures extends Layers:
	var now := 1000000000
	func predicted_display_ns() -> int: return now
	func refresh_period_ns() -> int: return 13888889

class ConvertedHost extends Host:
	var pushes: Array = []
	var phases: Array = []
	var delay := 0.0
	var refuse := false
	func set_layer_picture_quality(_on: bool) -> void: pass
	func enhance_layer_texture(slot, texture, _w, _h, _x, _y, _amount, _grade, _step, _tolerance) -> bool:
		return copy_layer_texture(slot, texture)
	func interpolate_frame_push(texture, w, h, id, before, direct, _amount, _grade, _step, _tolerance) -> bool:
		pushes.append([texture, w, h, id, before, direct])
		return not refuse
	func interpolate_pair_show(_slot, _before, _after, _phase) -> bool: return true
	func interpolate_pair_show_phase(_slot, before, after, phase) -> float:
		phases.append([before, after, phase])
		return phase
	func interpolate_pair_draw_phase(slot, before, after, phase, _w, _h, _amount, _grade, _step, _tolerance) -> float:
		return interpolate_pair_show_phase(slot, before, after, phase)
	func set_mpv_pair_delay(_session, ms) -> bool:
		delay = ms
		return true
	func interpolate_pair_release() -> void: pass

class EffectHost extends Host:
	var layers: Array[bool] = []
	var positions: Array[int] = []
	var session := 0
	func mpv_supported() -> bool: return true
	func set_mpv_video_layer(enabled: bool) -> void: layers.append(enabled)
	func open_mpv_video(_uri: String, at: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool, _tb: bool, _exact: bool) -> int:
		positions.append(at)
		session += 1
		return session
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, _at: int, _depth: bool, _tb: bool, _exact: bool, _forward_keyframe: bool = false) -> int:
		session += 1
		return session
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func remap_layer_fisheye() -> void: pass
	func draw_layer_chroma() -> void: pass

class Reopen extends "res://scripts/mpv_video_display.gd":
	var opens: Array = []
	func open_local(uri: String, _title: String, start_ms: int = 0, _restore_mode: bool = true,
			_alpha: bool = false, _basename: String = "", _metadata: Dictionary = {}) -> bool:
		opens.append({"uri": uri, "position": start_ms, "eye_buffer": _eye_buffer_only, "read_compat": _network_interleave_next})
		if opens.size() > 3: return false # the device recursed through close_video
		close_video()
		media.begin(media.session_id + 1)
		_layer_requested = false
		return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _frame(token: int, session: int = 5) -> Dictionary:
	return {"session_id": session, "color_target": "texture", "color_texture_id": 40 + token, "width": 3840, "height": 1920, "slot_token": token}

func _check_yvr(origin: XROrigin3D) -> void:
	const MAP := "xr/openxr/default_action_map"
	var previous: Variant = ProjectSettings.get_setting(MAP)
	ProjectSettings.set_setting(MAP, "res://addons/quest_player/bin/yvr_input.tres")
	var video := Video.new()
	var host := EffectHost.new()
	origin.add_child(video); video.set_process(false)
	video.view_camera = Camera3D.new(); origin.add_child(video.view_camera)
	video.platform = host; video.video_layer = Layers.new(null)
	check(not MonoMenu.native_runtime("YVR XR Runtime", "YVR YVR1", false), "YVR zero-parallax controls avoid the equirect layer")
	check(not MonoMenu.native_runtime("OpenXR", "", false), "The vendor selection covers devices with different runtime names")
	ProjectSettings.set_setting(MAP, previous)
	check(MonoMenu.native_runtime("OpenXR", "", false), "Generic OpenXR retains native zero-parallax controls")
	check(video.open_local("file:///yvr_180_LR.mp4", "yvr_180_LR.mp4") and video.geometry == Geometry.Geometry.HALF_EQUIRECT
		and host.layers == [false], "A known VR180 source opens directly in the eye buffer")
	for projection in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.EQUIRECT_360, Geometry.Geometry.FISHEYE]:
		video.geometry = projection
		for stereo in [false, true]:
			video.stereo_sbs = stereo
			check(not video._layer_wanted(), "Immersive YVR video skips the decoder surface")
			video._layer_blocked_uri = video.local_uri; video._binding.ticket = _frame(7, host.session)
			check(not video._frame_picture_wanted(), "RGBA frames cannot reintroduce the rejected layer")
			video._layer_blocked_uri = ""; video._binding.ticket = {}
		video.chroma.requested = true
		check(not video._chroma_layer_config(), "Chroma key also stays in the eye buffer")
		video.chroma.requested = false
	check(not video._fisheye_layer_config(), "Fisheye remapping cannot reintroduce the equirect layer")
	video.cast_token = 3
	check(not video._cast_frame_copy_allowed(false), "Immersive casts do not request an unused layer copy")
	video.cast_token = 0
	video.geometry = Geometry.Geometry.FLAT
	for stereo in [false, true]:
		video.stereo_sbs = stereo
		check(video._layer_wanted(), "Flat YVR video keeps the decoder surface, including SBS")
	# This fixture supplies dimensions only. Resolve them without waiting for a decoded image to analyse.
	video.match_frames = false
	video.match_ratio = true
	check(video.open_local("file:///unmarked.mp4", "unmarked.mp4") and host.layers == [false, true], "Provisional flat playback uses the layer after VR")
	video.media.state = "playing"; video.media.frame_counter = 1; video._layer_session = true
	video._update_layer()
	check(video.video_layer_shown, "The initial flat layer is submitted")
	video.media.format = {"width": 4096, "height": 2048, "pixel_aspect": 1.0, "unapplied_rotation_degrees": 0}
	video._thumbnail_busy = true # Hold the layout revision across a render tick.
	video._complete_layout()
	check(video.geometry == Geometry.Geometry.HALF_EQUIRECT and video._pending_revision.get("stereo", false), "The decoded format resolves to VR180 SBS")
	video._update_layer()
	check(not video.video_layer_shown and video.video_layer.shown.is_empty(), "Late VR detection hides the old layer even before the revision settles")
	video._thumbnail_busy = false; video._try_revision()
	video.media.state = "playing"; video.media.frame_counter = 1
	video.media.last_pair = {"pts_us": 12500000}
	video._update_layer()
	check(host.layers == [false, true, false] and host.positions.back() == 12500, "Late VR detection reopens on the eye buffer at the shown position")
	video._waiting_first = false; video._thumb_after_ms = -1
	video.media.state = "playing"; video.media.frame_counter = 1
	video.media.last_pair = {"pts_us": 13400000}
	video._update_layer()
	check(host.layers.size() == 3, "Immersive playback stays on the eye buffer without reopening again")
	video.geometry = Geometry.Geometry.FLAT
	video._update_layer()
	check(host.layers == [false, true, false, true] and host.positions.back() == 13400, "Returning to flat restores the decoder surface at the new position")
	video._spatial_video = true; video.stereo_sbs = true
	video._binding.ticket = _frame(10, host.session)
	check(video._show_frame_picture(origin, []) and video.spatial_layer_frames == 1, "YVR stereo pair still reaches the picture layer and is timed")
	check(video._show_frame_picture(origin, []) and video.spatial_layer_frames == 1, "A repeated submission does not count as another copy")
	video._spatial_video = false; video._binding.ticket = _frame(11, host.session)
	check(video._show_frame_picture(origin, []) and video.spatial_layer_frames == 1, "Ordinary YVR SBS copies are not timed")
	video.view_camera.free(); video.free()
	var generic := Video.new()
	origin.add_child(generic); generic.set_process(false)
	generic.platform = Host.new(); generic.video_layer = Layers.new(null)
	generic.geometry = Geometry.Geometry.FLAT; generic.stereo_sbs = true; generic._spatial_video = true
	generic._binding.ticket = _frame(10)
	check(generic._show_frame_picture(origin, []) and generic.spatial_layer_frames == 0, "Other devices submit the same spatial pair without YVR timing")
	generic.free()

func _check_converted(origin: XROrigin3D) -> void:
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	var host := ConvertedHost.new()
	var layers := TimedPictures.new(null)
	video.platform = host
	video.video_layer = layers
	layers._flip = true
	layers.picture_quality = true
	video.geometry = Geometry.Geometry.FLAT
	video.media.session_id = 5
	video.media.state = "playing"
	video.media.playback = {"details": {"container_fps": "25", "hdr_source": true}, "depth_updates": 0}
	video.requested_play = true
	video._waiting_first = false
	video.local_uri = "file:///converted.mkv"
	video._block_layer_for_hdr()
	video.picture_quality = true
	video.picture_interpolation = true
	video.picture_upscale = 0
	video._binding.ticket = _frame(1)
	video._binding.ticket.pts_us = 0
	check(video.picture_interpolation_blocker() == "mode", "Conversion without a picture layer cannot accept interpolation")
	video._frame_picture = video._frame_picture_wanted()
	check(video._frame_picture and video.picture_interpolating(), "Tone-mapped frames can use picture-layer interpolation")
	video.stereo_sbs = true
	check(video.picture_interpolation_blocker() == "mode", "A packed stereo frame cannot use single-picture motion")
	video.stereo_sbs = false
	video.media.playback.details.container_fps = "50"
	check(video.picture_interpolation_blocker() == "fps", "The conversion still respects the film rate limit")
	video.media.playback.details.container_fps = "25"
	video._binding.ticket.width = 7680
	check(video.picture_interpolation_blocker() == "size", "Use the actual converted texture size for the limit")
	video._binding.ticket.width = 3840
	check(video._show_frame_picture(origin, []) and host.copied == [[VideoLayer.PICTURE_SLOT, 41]], "The first converted frame shows immediately")
	for tick in range(1, 10):
		layers.now += layers.refresh_period_ns()
		if tick % 3 == 0:
			video._binding.ticket = _frame(1 + int(tick / 3))
			video._binding.ticket.pts_us = int(tick / 3) * 40000
		check(video._show_frame_picture(origin, []), "Converted picture at refresh %d" % tick)
	check(host.pushes.size() == 4 and host.pushes[1] == [42, 3840, 1920, 1, 0, true], "Each converted colour texture is kept once")
	check(host.phases.any(func(p): return p[2] > 0.0 and p[2] < 1.0), "25 fps frames produce intermediate pictures at 72 Hz")
	check(host.delay > 67.0 and host.delay < 68.0, "Audio follows the converted picture hold")
	video.video_layer_shown = true
	check(video.interpolation_sample(200).get("between", 0) > 0, "The HUD counts converted frames without decoder-copy statistics")
	var first := host.phases.size()
	var token := 4
	for refresh in range(1, 73):
		layers.now += layers.refresh_period_ns()
		var next := 4 + refresh * 25 / 72
		if token != next:
			token = next
			video._binding.ticket = _frame(token)
			video._binding.ticket.pts_us = (token - 1) * 40000
		check(video._show_frame_picture(origin, []), "The converted layer stays visible at 72 Hz")
	check(host.phases.size() - first == 60 and host.pushes.size() == 29,
		"25 converted frames produce 60 pictures in one second, got %d" % [host.phases.size() - first])
	layers.now += 200000000
	check(video._show_frame_picture(origin, []) and host.copied.back()[1] == 40 + token, "A paused video settles on the latest converted frame")
	video._binding.ticket = _frame(token + 1)
	video._binding.ticket.pts_us = token * 40000
	host.refuse = true
	check(video._show_frame_picture(origin, []) and host.copied.back()[1] == 41 + token, "Failure falls back to the converted source frame")
	check(video.picture_interpolation_blocker() == "load" and host.delay == 0.0, "Failure clears audio delay and reports a stop")
	video.retry_interpolation()
	check(video.picture_interpolation_blocker() == "", "A stopped conversion can retry")
	video.free()

func _run() -> void:
	var origin := XROrigin3D.new()
	root.add_child(origin)
	_check_yvr(origin)
	_check_converted(origin)
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	var host := Host.new()
	video.platform = host
	video.video_layer = Layers.new(null)
	video.video_layer._flip = true
	video.geometry = Geometry.Geometry.HALF_EQUIRECT
	video.stereo_sbs = true
	video.media.session_id = 5
	video.local_uri = "file:///dv-profile5.mp4"
	video._layer_blocked_uri = video.local_uri
	video._binding.ticket = _frame(7)
	check(video._frame_picture_wanted(), "A Profile 5 file on MPV's RGBA frames goes to the picture layer")
	check(video._show_frame_picture(origin, []), "The frame is shown on the layer")
	check(host.created == [[VideoLayer.PICTURE_SLOT, 3840, 1920]] and host.copied == [[VideoLayer.PICTURE_SLOT, 47]],
		"One copy of the frame's texture into a frame-sized picture swapchain: %s %s" % [host.created, host.copied])
	var values: PackedFloat32Array = video.video_layer.shown
	check(values.size() == VideoLayer.STRIDE * 2 and int(values[19]) == VideoLayer.PICTURE and int(values[26]) == VideoLayer.PICTURE_SLOT
		and int(values[0]) == 2 and int(values[27]) == VideoLayer.OPAQUE, "Two opaque equirect layers over the picture slot")
	check(Rect2(values[9], values[10], values[11], values[12]) == Rect2(0, 0, 1920, 1920)
		and Rect2(values[VideoLayer.STRIDE + 9], values[VideoLayer.STRIDE + 10], values[VideoLayer.STRIDE + 11], values[VideoLayer.STRIDE + 12]) == Rect2(1920, 0, 1920, 1920),
		"Each eye shows its half of the frame")
	check(values[17] == 1.0, "GL pictures are top-first")
	video._show_frame_picture(origin, [])
	check(host.copied.size() == 1, "The same frame is not copied again on the next display frame")
	video._binding.ticket = _frame(8)
	video._show_frame_picture(origin, [])
	check(host.copied.size() == 2 and host.copied[-1] == [VideoLayer.PICTURE_SLOT, 48] and host.created.size() == 1,
		"A new frame reuses the swapchain")
	# Only the files the decoder surface cannot take, and only plain presentation.
	video._binding.ticket = _frame(9)
	video._binding.ticket.color_target = "external"
	check(not video._frame_picture_wanted(), "Decoder images stay on their own path")
	video._binding.ticket = _frame(9)
	video._layer_blocked_uri = ""
	check(not video._frame_picture_wanted(), "A file the surface can take reopens there instead")
	# AirPlay / DLNA casts never decode into the surface: their RGBA frames go to the picture layer too.
	video.cast_token = 3
	check(video._cast_frame_copy_allowed(false), "A cast on a runtime with layers decodes RGBA frames for the picture layer")
	check(not video._cast_frame_copy_allowed(true), "A layer session keeps its own surface")
	video._cast_frame_copy = true
	check(video._frame_picture_wanted(), "A cast's RGBA frame is shown on the picture layer")
	video.geometry = Geometry.Geometry.FLAT
	video.set_screen_style(Vector2(0.0, 0.05), true)
	check(not video._frame_picture_wanted(), "A feathered movie over passthrough keeps RGBA on the video shader")
	video.set_screen_style(Vector2.ZERO, true)
	check(video._frame_picture_wanted(), "The RGBA layer returns without feather")
	video.geometry = Geometry.Geometry.HALF_EQUIRECT
	video._binding.ticket.color_target = "external"
	check(not video._frame_picture_wanted(), "A cast's decoder image stays in the eye buffers")
	video._binding.ticket = _frame(9)
	video.cast_token = 0
	check(not video._cast_frame_copy_allowed(false) and not video._frame_picture_wanted(), "An ended cast stops using the copy")
	video.cast_token = 3
	var no_layers := video.video_layer
	video.video_layer = VideoLayer.new(null) # QIYU: the layer bind fails, available() is false
	check(not video._cast_frame_copy_allowed(false), "Without layers (QIYU) a cast keeps the decoder image in the eye buffers")
	video.video_layer = no_layers
	video.cast_token = 0; video._cast_frame_copy = false
	video._layer_blocked_uri = video.local_uri
	video.alpha_requested = true
	check(not video._frame_picture_wanted(), "Alpha keeps its eye-buffer shader")
	video.alpha_requested = false
	video.media.session_id = 6
	check(not video._frame_picture_wanted(), "A frame of an earlier session is never shown")
	video.media.session_id = 5
	# A refused swapchain (an XR2 Gen 1 runtime) leaves this file in the eye buffers until the next open.
	host.refuse_create = true
	video._binding.ticket = _frame(10)
	check(not video._show_frame_picture(origin, []) and video._frame_picture_failed and not video._frame_picture_wanted(),
		"A refused swapchain falls back to the eye buffers")
	# Alpha keeps the layer only where the runtime blends layers by the mask; elsewhere the video
	# layer would show uncut, so Alpha goes to the eye buffers.
	host.refuse_create = false
	video._layer_blocked_uri = ""
	video.alpha_requested = true
	video._layer_alpha_allowed = true
	video.video_layer.alpha_blend = false
	check(not video._layer_alpha() and not video._layer_presentation(), "Without the runtime's layer blending Alpha uses the eye buffers")
	video.video_layer.alpha_blend = true
	check(video._layer_alpha() and video._layer_presentation(), "With it Alpha stays on the layer")
	video._layer_alpha_allowed = false
	check(not video._layer_presentation(), "A build that does not allow it keeps the eye buffers")
	# The FPS overlay names why Alpha is in the eye buffers instead of always saying "alpha".
	check(video.layer_block_reason() == "alpha", "A build without layer Alpha says alpha")
	video._layer_alpha_allowed = true
	video.video_layer.alpha_blend = false
	check(video.layer_block_reason() == "blend", "A runtime without layer blending says blend")
	video.video_layer.alpha_blend = true
	video._layer_blocked_uri = video.local_uri
	check(video.layer_block_reason() == "decoder", "Otherwise the real blocker is named: %s" % video.layer_block_reason())
	video._layer_blocked_uri = ""
	video.alpha_requested = false
	video.free()
	# A software decoder on the layer surface never produces a frame: the session reports it at once
	# and the file reopens on MPV's RGBA frames instead of waiting for the output timeout.
	var reopen := Reopen.new()
	origin.add_child(reopen)
	reopen.set_process(false)
	reopen.platform = Host.new()
	reopen.video_layer = Layers.new(null)
	reopen.local_uri = "file:///hi10p.mp4"
	reopen.media.begin(3)
	reopen._layer_requested = true
	reopen._on_state(3, JSON.stringify({"state": "playing", "layer_compatible": false,
		"source_start_ms": 60000,
		"details": {"position_seconds": "2.0", "duration_seconds": "20"}}))
	reopen._update_layer()
	check(reopen.opens.size() == 1 and reopen.opens[0].eye_buffer and reopen._layer_blocked_uri == reopen.local_uri,
		"A layer session incompatible before its first frame reopens on the RGBA frames: %s" % [reopen.opens])
	reopen._update_layer()
	check(reopen.opens.size() == 1, "The reopened session is not reopened again")
	check(reopen.opens[0].position == 60000, "Fallback before the first frame retains the requested resume position")
	reopen.free()
	# MPV can reject a decoded MV-HEVC pair and report failed between two Godot frames.
	# The bridge queues state + error together; waiting for _update_layer loses the retry.
	for native_state in ["failed", "ready"]:
		var spatial := Reopen.new()
		origin.add_child(spatial); spatial.set_process(false)
		spatial.platform = Host.new(); spatial.video_layer = Layers.new(null)
		spatial.local_uri = "file:///iPhone16Pro_SVD_0041.mov"
		spatial.media.begin(11); spatial._layer_requested = true
		spatial.requested_play = false
		var errors: Array = []
		spatial.playback_failed.connect(func(): errors.append(true))
		spatial._on_state(11, JSON.stringify({"state": native_state, "layer_active": true,
			"layer_compatible": false, "layer_software_fallback": true, "source_start_ms": 4200,
			"details": {"position_seconds": "0", "duration_seconds": "5"}}))
		spatial._on_error(11, JSON.stringify({"session_id": 11, "code": "MPV_FRAME_PIPELINE_FAILED", "mpv_code": -16}))
		check(spatial.opens.size() == 1 and spatial.opens[0].eye_buffer and spatial.opens[0].position == 4200,
			"Same-tick %s/error retries decoded spatial frames on RGBA at the requested position" % native_state)
		check(spatial.media.error.is_empty() and errors.is_empty() and not spatial.requested_play,
			"The retired Surface error cannot fail the replacement or change pause intent")
		spatial._update_layer()
		spatial._on_state(11, JSON.stringify({"state": "failed", "layer_active": true, "layer_compatible": false}))
		check(spatial.opens.size() == 1, "A late old-session report cannot retry the replacement")
		var replacement := spatial.media.session_id
		spatial._on_state(replacement, JSON.stringify({"state": "failed", "layer_active": false, "layer_compatible": true}))
		spatial._on_error(replacement, JSON.stringify({"session_id": replacement, "code": "MPV_FRAME_PIPELINE_FAILED", "mpv_code": -16}))
		check(spatial.opens.size() == 1 and not spatial.media.error.is_empty() and errors.size() == 1,
			"An actual RGBA playback failure is surfaced without an unbounded retry")
		spatial.free()
	var network := Reopen.new()
	origin.add_child(network); network.set_process(false)
	network.platform = Host.new(); network.video_layer = Layers.new(null)
	network.local_uri = "https://media.example.test/movie.mp4"; network.media.begin(5); network._layer_requested = true
	network._on_state(5, JSON.stringify({"state": "opening", "network_interleave_suspect": true}))
	network._update_layer()
	check(network.opens.is_empty(), "Suspicious seeks alone cannot reopen a normal source")
	network._on_state(5, JSON.stringify({"state": "opening", "network_interleave_retry": true, "network_interleave_restart_ms": 125000}))
	network._update_layer()
	check(network.opens.size() == 1 and network.opens[0].position == 125000 and not network.opens[0].eye_buffer and network.opens[0].read_compat,
		"Confirmed network compatibility reopens at the actual position while keeping the hardware layer")
	network._update_layer()
	check(network.opens.size() == 1, "Consumed compatibility retry cannot reopen the replacement again")
	network.free()
	# Closing a temporary effect must not run the deferred layer/network retry on the old file.
	for retry in ["layer", "network"]:
		var closing := Reopen.new()
		origin.add_child(closing); closing.set_process(false)
		closing.platform = Host.new(); closing.video_layer = Layers.new(null)
		closing.local_uri = "https://media.example.test/closing.mp4"
		closing.stereo_sbs = false; closing.media.begin(8); closing.media.state = "playing"
		closing.media.frame_counter = 4
		if retry == "layer":
			closing._layer_return_uri = closing.local_uri
			check(closing._layer_wanted(), "Layer return is eligible before closing the old source")
		else: closing.media.playback["network_interleave_retry"] = true
		closing.close_video()
		check(closing.opens.is_empty(), "Close cancels the old %s reopen before updating layers" % retry)
		closing.free()
	origin.free()
	print("Frame picture layer checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
