extends SceneTree
## YVR's sphere layer for 180 and 360 video: off until the viewer asks, back in the eye buffers
## by itself when the runtime refuses the frames, and never anywhere but on YVR.
const Video := preload("res://scripts/mpv_video_display.gd")
const Trial := preload("res://scripts/yvr_vr_layer.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const MAP := "xr/openxr/default_action_map"
const REFUSED := "OpenXR: failed to end frame! [XR_ERROR_VALIDATION_FAILURE]"
var checks := 0
var failures: Array[String] = []

class Layers extends "res://scripts/video_layer.gd":
	var shown := PackedFloat32Array()
	func update_session() -> void: pass
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func _apply(count: int, values: PackedFloat32Array, _orders := PackedInt32Array()) -> bool:
		shown = values
		return count > 0

class Host extends RefCounted:
	var layers: Array[bool] = []
	var positions: Array[int] = []
	var session := 0
	var surface_layers := -1
	func set_video_surface_layers(count: int) -> void: surface_layers = count
	func set_mpv_rgba_frames(_enabled: bool) -> void: pass
	func close_mpv_video(_id: int) -> void: pass
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func mpv_supported() -> bool: return true
	func set_mpv_video_layer(enabled: bool) -> void: layers.append(enabled)
	func open_mpv_video(_uri: String, at: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool, _tb: bool, _exact: bool) -> int:
		positions.append(at); session += 1
		return session
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text); push_error(text)

func _saved(path: String, key: String) -> Variant:
	var file := ConfigFile.new(); file.load(path)
	return file.get_value("video", key, null)

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	await process_frame
	var path := "user://test_yvr_vr_layer.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var previous: Variant = ProjectSettings.get_setting(MAP)
	var host := Host.new()
	check(not Trial.supported(host), "Nothing is offered on other headsets")
	var elsewhere := Trial.new()
	var asked := ConfigFile.new(); asked.set_value("video", Trial.KEY, Trial.ON)
	elsewhere.configure(asked, path, host)
	check(host.surface_layers == -1 and not elsewhere.on() and elsewhere.watch == null, "and their video Surface is made as before, whatever a settings file holds")
	elsewhere.choose(Trial.ON)
	check(not elsewhere.on() and host.surface_layers == -1 and not FileAccess.file_exists(path), "nor is anything kept there")
	ProjectSettings.set_setting(MAP, "res://addons/quest_player/bin/yvr_input.tres")
	check(Trial.supported(host) and not Trial.supported(RefCounted.new()), "YVR offers it with a plugin that has it")

	var settings := ConfigFile.new()
	var origin := XROrigin3D.new(); root.add_child(origin)
	var video := Video.new(); origin.add_child(video); video.set_process(false)
	video.view_camera = Camera3D.new(); origin.add_child(video.view_camera)
	var layer := Layers.new(null)
	video.platform = host; video.video_layer = layer
	layer._flip = true
	layer.yvr_trial.configure(settings, path, host)
	check(not layer.yvr_trial.on() and host.surface_layers == 0 and layer.immersive_video_eye_buffer, "Off by default: immersive video keeps the eye buffers")
	check(video.open_local("file:///yvr_180_LR.mp4", "yvr_180_LR.mp4") and host.layers == [false], "and opens there")

	var generation := layer.generation
	layer.choose_vr_layer(Trial.ON)
	check(layer.yvr_trial.on() and host.surface_layers == 1 and not layer.immersive_video_eye_buffer, "Turned on, the next Surface has one array layer")
	check(layer.generation == generation + 1, "and a video already on the layer opens again for it")
	check(int(_saved(path, Trial.KEY)) == Trial.ON, "The choice is kept")
	check(video.open_local("file:///yvr_180_LR.mp4", "yvr_180_LR.mp4") and host.layers.back() == true, "VR180 opens on the layer")
	video._layer_session = true; video._layer_generation = layer.generation
	video.media.state = "playing"; video.media.frame_counter = 1; video._waiting_first = false; video._thumb_after_ms = -1
	print(REFUSED) # before the layer is ever shown: nothing to do with it
	video._update_layer()
	check(video.video_layer_shown and layer.shown.size() > 0 and layer.shown[0] == 2.0 and layer.shown[17] == 1.0, "A sphere layer is submitted")
	check(str(_saved(path, Trial.STATE_KEY)) == "trying", "The first frames are marked before they go out")
	for frame in 20: video._update_layer()
	check(video.video_layer_shown and layer.yvr_trial.on(), "Frames without a refusal stay")

	layer.choose_vr_layer(Trial.FLIPPED)
	video._update_layer()
	check(layer.shown[17] == 0.0 and layer.generation == generation + 1, "The flipped choice turns the picture over without opening again")
	video.geometry = Geometry.Geometry.FLAT
	var flat := layer.layer_values(video, origin)
	check(flat[0] == 0.0 and flat[17] == 1.0, "Flat video keeps its orientation")
	video.geometry = Geometry.Geometry.HALF_EQUIRECT
	layer.choose_vr_layer(Trial.ON)

	# The runtime refuses: the engine prints a line for every frame.
	video.media.last_pair = {"pts_us": 12500000}
	var shown := 0
	for frame in 10:
		video._update_layer()
		if video.video_layer_shown: shown += 1
		print(REFUSED)
		if not layer.yvr_trial.on(): break
	check(shown <= Trial.REFUSALS and not layer.yvr_trial.on() and layer.yvr_trial.state == "refused", "Three refused frames end the trial")
	check(not video.video_layer_shown and layer.immersive_video_eye_buffer and host.surface_layers == 0, "The layer is taken away at once")
	video._update_layer()
	check(host.layers.back() == false and host.positions.back() == 12500, "The video goes on in the eye buffers where it was")
	check(int(_saved(path, Trial.KEY)) == Trial.OFF and str(_saved(path, Trial.STATE_KEY)) == "refused", "The refusal is kept")
	var opened := host.layers.size()
	video._waiting_first = false; video.media.state = "playing"; video.media.frame_counter = 1
	for frame in 5: video._update_layer()
	check(host.layers.size() == opened, "and the video does not return to the layer by itself")

	# The runtime takes it.
	layer.choose_vr_layer(Trial.ON)
	check(layer.yvr_trial.state == "", "Asked again, it is tried again")
	for frame in Trial.ACCEPTED_FRAMES: layer.yvr_trial.may_submit()
	check(layer.yvr_trial.state == "accepted" and str(_saved(path, Trial.STATE_KEY)) == "accepted", "Three hundred good frames pass the trial")
	for round in 4:
		print(REFUSED)
		for frame in Trial.ACCEPTED_FRAMES: layer.yvr_trial.may_submit()
	check(layer.yvr_trial.on(), "A stray refusal now and then does not end it")

	# The application ended while the first frames were out.
	var ended := ConfigFile.new()
	ended.set_value("video", Trial.KEY, Trial.ON); ended.set_value("video", Trial.STATE_KEY, "trying")
	var next := Trial.new(); next.configure(ended, path, host)
	check(not next.on() and next.state == "refused" and int(_saved(path, Trial.KEY)) == Trial.OFF, "A run that ended in the trial does not go there again by itself")
	var kept := ConfigFile.new()
	kept.set_value("video", Trial.KEY, Trial.FLIPPED); kept.set_value("video", Trial.STATE_KEY, "accepted")
	var after := Trial.new(); after.configure(kept, path, host)
	check(after.mode == Trial.FLIPPED and host.surface_layers == 1, "A passed choice comes back at the next start")
	after.choose(Trial.OFF); layer.yvr_trial.choose(Trial.OFF)
	ProjectSettings.set_setting(MAP, previous)
	video.view_camera.free(); video.free(); origin.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("YVR_VR_LAYER checks=%d failures=%d" % [checks, failures.size()])
	for text in failures: print("FAILED: ", text)
	quit(0 if failures.is_empty() else 1)
