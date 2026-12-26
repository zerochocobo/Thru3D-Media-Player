extends SceneTree

const Video := preload("res://scripts/mpv_video_display.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Transition := preload("res://scripts/video_mode_transition.gd")
var checks := 0
var failures: Array[String] = []
var gl := false

class ProbeBinding extends "res://scripts/pair_texture_binding.gd":
	func bind(target: ShaderMaterial, pair: Dictionary) -> bool:
		material = target
		ticket = pair.duplicate(true)
		layer = pair.get("color_target", "") == "layer"
		warped = int(pair.get("warp_texture_id", 0)) > 0
		return true

class Host extends RefCounted:
	var snapshots: Array = []
	var freezes: Array = []
	var cancelled: Array = []
	var released: Array = []
	var closed: Array = []
	var revisions: Array = []
	var seek_targets: Array = []
	var plays: Array = []
	var status := "pending"
	var reject_capture := false
	var reject_ack := false
	var claim := {}
	var size := Vector2i.ZERO
	var shade := Color(0.8, 0.2, 0.1)
	func set_mpv_playing(id: int, play: bool) -> void: plays.append([id, play])
	func request_mpv_layer_snapshot(id: int, w: int, h: int) -> int:
		snapshots.append([id, w, h]); size = Vector2i(w, h)
		return 0 if reject_capture else snapshots.size()
	func get_mpv_layer_thumbnail_state(_id: int) -> String: return status
	func take_mpv_layer_thumbnail(_id: int) -> PackedByteArray:
		var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		image.fill(shade)
		return image.get_data()
	func cancel_mpv_layer_snapshot(id: int) -> void: cancelled.append(id)
	func freeze_mpv_pair(id: int, token: int, request: int) -> bool:
		freezes.append([id, token, request]); return not reject_capture
	func release_mpv_frozen_frame(id: int) -> void: released.append(id)
	func retain_mpv_frozen_frame(_id: int) -> bool: return true
	func close_mpv_video(id: int) -> void: closed.append(id)
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func claim_mpv_pair(_id: int, _token: int) -> String: return JSON.stringify(claim)
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return not reject_ack
	func revise_mpv_video(id: int, _stereo: bool, _alpha: bool, _profile: String, at: int, depth: bool, _tb: bool, exact: bool, forward_keyframe: bool = false) -> int:
		if at >= 0: seek_targets.append([id, at, exact])
		revisions.append([id, depth]); return id + 1

class Player extends "res://scripts/mpv_video_display.gd":
	var opens: Array = []
	var next_id := 20
	var reject_open := false
	func _ready() -> void:
		super._ready()
		set_process(false)
	func open_local(uri: String, _title: String, start_ms: int = 0, _restore_mode: bool = true,
			_alpha: bool = false, _basename: String = "", _metadata: Dictionary = {}) -> bool:
		opens.append({"uri": uri, "at": start_ms, "layer": not _eye_buffer_only,
			"held": mode_transition.overlay != null and mode_transition.overlay.visible})
		close_video()
		local_uri = uri
		next_id += 1
		media.begin(-1 if reject_open else next_id)
		_layer_requested = not _eye_buffer_only
		_waiting_first = not reject_open
		return not reject_open

class MissingCopyHost extends Host:
	func has_java_method(method: String) -> bool:
		return method != "request_mpv_layer_snapshot" and has_method(method)

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func player(layer: bool = true, depth: bool = false) -> Player:
	var v := Player.new()
	root.add_child(v)
	v.platform = Host.new()
	v.local_uri = "file:///mode-switch.mp4"
	v.media.begin(7)
	v.media.state = "ready"
	v.media.frame_counter = 3
	v.media.format = {"width": 3840, "height": 2160}
	v._binding = ProbeBinding.new()
	v._binding.bind(v.material, {"session_id": 7, "slot_token": 2, "pts_us": 1500000,
		"width": 3840, "height": 2160, "color_target": "layer" if layer else "texture", "depth_requested": depth,
		"stereo_sbs": false, "alpha_requested": false})
	v.media.last_pair = v._binding.ticket.duplicate(true)
	v._layer_session = layer
	v._layer_requested = layer
	v.depth_requested = depth
	v.auto_depth = depth
	v.depth_enabled = depth
	v.panel.visible = true
	v.requested_play = false
	v.mode_transition.hold_binding = ProbeBinding.new()
	return v

func arm_snapshot(v: Player) -> void:
	v.platform.status = "ready"
	v.mode_transition.poll()
	check(v.mode_transition.stage == "armed", "The complete copied image is bound before teardown")
	if gl:
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	else:
		v.mode_transition.armed_draw = -1 # the dummy renderer has no submitted frames
	v.mode_transition.poll()

func dispose(v: Player) -> void:
	v.close_video()
	v.free()
	if gl: await RenderingServer.frame_post_draw
	else: await process_frame

func offer_sbs_frame(v: Player, id: int, pts_us: int) -> void:
	var pair := {"session_id": id, "logical_session_id": 1, "generation": id, "source_epoch": id + 1,
		"frame_id": id, "slot_token": id, "format_revision": 1, "effect_revision": 1, "pts_us": pts_us,
		"width": 5760, "height": 2880, "stereo_mode": "side_by_side", "stereo_sbs": id > 1,
		"color_target": "texture", "alpha_requested": false, "inference_ran": false}
	v.platform.claim = pair
	v._on_pair(id, JSON.stringify(pair))
	v._present_pending()

func sbs_seek() -> void:
	for outcome in ["playing", "paused", "cancelled"]:
		var v := player(false)
		v._unbind()
		v.media.begin(1)
		v.requested_play = true
		v.auto_depth = true
		v._layout_pending = {}
		v._waiting_first = true
		offer_sbs_frame(v, 1, 0)
		check(v.media.session_id == 2 and v.stereo_sbs and not v.depth_requested and v.opens.is_empty(),
			"Startup SBS recognition revises processing in place without opening another decoder")
		offer_sbs_frame(v, 2, 1500000)
		check(v.platform.plays.back() == [2, true] and not v._waiting_first, "The first SBS frame restores playing")
		v.seek_absolute(72199, "speed")
		v._on_frozen_pair(2, JSON.stringify({"request_id": v._freeze_request, "state": "ready", "pair": {
			"session_id": 2, "slot_token": 2, "pts_us": 1500000, "frozen_frame_id": 710}}))
		check(v.platform.seek_targets == [[2, 72199, false]] and v.media.session_id == 3 and v._is_frozen(),
			"The eye-buffer seek retains an independent frame and the original keyframe request")
		offer_sbs_frame(v, 2, 1600000)
		check(v._waiting_first and v.media.frame_counter == 0 and v.platform.plays.back() == [3, false],
			"A late frame from the previous generation cannot satisfy the paused seek")
		if outcome == "cancelled":
			v.close_video()
			var plays: int = v.platform.plays.size()
			offer_sbs_frame(v, 3, 70186783)
			check(v.media.session_id == 0 and v.platform.closed.has(3) and v.platform.plays.size() == plays,
				"A late recovered frame cannot resume cancelled playback")
		else:
			if outcome == "paused": v.pause_playback()
			offer_sbs_frame(v, 3, 70186783)
			check(not v._waiting_first and not v._is_frozen() and v.control.observed_position_ms == 70186,
				"Only the current generation's frame ends the seek and confirms its actual timestamp")
			check(v.platform.plays.back() == [3, outcome == "playing"], "The recovered frame respects the latest play intent")
		await dispose(v)

## A 2D to 3D switch taken as far as its first 3D frame.
func switched(by_hand: bool, layer := true, sweeping := true, steady := true) -> Player:
	var v := player(layer)
	v.depth_sweep = sweeping
	v.requested_play = true
	v.depth_requested = true; v.auto_depth = true; v._depth_manual = by_hand
	v._request_revision()
	if layer:
		await arm_snapshot(v)
		v._try_revision()
	else:
		v._on_frozen_pair(7, JSON.stringify({"request_id": v.platform.freezes.back()[2], "state": "ready", "pair": {
			"session_id": 7, "slot_token": 2, "pts_us": 1500000, "frozen_frame_id": 720}}))
		if gl:
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
		else: v.mode_transition.armed_draw = -1
		v.mode_transition.poll(); v._try_revision()
	v._binding.bind(v.material, {"session_id": v.media.session_id, "slot_token": 97})
	v.panel.visible = true; v._waiting_first = false
	v.mode_transition.target_ready(v.media.session_id)
	v.mode_transition.finish_frame()
	if steady and not v.mode_transition.sweep.is_empty():
		v.depth_enabled = true
		for draw in 10:
			if v.mode_transition.sweep.moving: break
			v.mode_transition.poll()
	return v

func sweeps() -> void:
	# A flat first frame, then the 3D one, then its layer: the 2D picture stays whole until all have settled.
	var waiting: Player = await switched(true, true, true, false)
	var held: RefCounted = waiting.mode_transition
	var whole := func(change: RefCounted) -> bool: return not change.sweep.is_empty() and not change.sweep.moving \
		and change.sweep.overlay.visible and change.sweep.material.get_shader_parameter("held_sweep") in [null, Vector3(1, 0, 0)]
	waiting.depth_enabled = false; waiting.video_layer_shown = false
	for draw in 20: held.poll()
	check(whole.call(held), "The sweep does not start over a flat frame")
	waiting.depth_enabled = true
	held.poll(); held.poll()
	waiting.video_layer_shown = true
	held.poll(); held.poll()
	check(whole.call(held), "The picture's move onto its layer is covered as well")
	for draw in held.STEADY_DRAWS: held.poll()
	check(held.sweep.moving and held.sweep.material.get_shader_parameter("held_sweep").z < 0.02, "The sweep starts at the left once the 3D picture is steady")
	await dispose(waiting)
	waiting = await switched(true, true, true, false)
	held = waiting.mode_transition
	waiting.depth_enabled = false
	var draws := 0
	while draws < 200 and not held.sweep.is_empty() and not held.sweep.moving: held.poll(); draws += 1
	check(held.sweep.get("moving", false) and draws in range(85, 95), "Without a 3D frame the held picture leaves after a second and a half: %d" % draws)
	await dispose(waiting)

	var v: Player = await switched(true)
	var change: RefCounted = v.mode_transition
	check(not change.active() and v.platform.plays.back() == [v.media.session_id, true], "The 3D video plays from the start of the sweep")
	check(not change.sweep.is_empty() and change.sweep.overlay.visible and change.sweep.overlay.sorting_offset > 0.0, "The viewer's own switch keeps the 2D picture above the 3D one")
	var seen: Array[float] = []
	for step in 200:
		if change.sweep.is_empty(): break
		seen.append(change.sweep.material.get_shader_parameter("held_sweep").z)
		change.poll(5.0 if step == 3 else 1.0 / 60.0)
	check(seen.size() in range(50, 62), "It takes about a second and a stalled frame cannot skip it: %d" % seen.size())
	check(seen[0] > 0.0 and seen.back() > 0.95 and range(1, seen.size()).all(func(i): return seen[i] >= seen[i - 1]), "The sweep only moves forward")
	await dispose(v)

	for by_hand in [false, true]:
		var label := "3D with the sweep-in turned off" if by_hand else "3D that was not switched on by hand"
		v = await switched(by_hand, true, not by_hand, false)
		held = v.mode_transition
		check(not held.active() and v.platform.plays.back() == [v.media.session_id, true] and whole.call(held), label + " plays under the old picture")
		v.depth_enabled = true
		for draw in held.STEADY_DRAWS + 1:
			check(whole.call(held), label + " stays covered until it is steady")
			held.poll()
		check(held.sweep.is_empty() and held.overlay == null, label + " then appears at once, without a sweep")
		await dispose(v)
		v = await switched(by_hand, true, not by_hand, false)
		held = v.mode_transition
		v.depth_enabled = false
		draws = 0
		while draws < 200 and not held.sweep.is_empty(): held.poll(); draws += 1
		check(draws in range(28, 33), label + " is covered for half a second at most: %d" % draws)
		await dispose(v)

	# Going back to 2D: the reopened picture's layer is there before it shows anything.
	v = player(false, true)
	v.requested_play = true
	v.depth_requested = false; v.auto_depth = false
	v._request_revision()
	v._on_frozen_pair(7, JSON.stringify({"request_id": v.platform.freezes.back()[2], "state": "ready", "pair": {
		"session_id": 7, "slot_token": 2, "pts_us": 1500000, "frozen_frame_id": 730}}))
	if gl:
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	else: v.mode_transition.armed_draw = -1
	v.mode_transition.poll(); v._try_revision()
	v._binding.bind(v.material, {"session_id": v.media.session_id, "slot_token": 97, "color_target": "layer"})
	v.panel.visible = true; v._waiting_first = false; v.depth_enabled = false; v.video_layer_shown = true
	v.mode_transition.target_ready(v.media.session_id)
	v.mode_transition.finish_frame()
	held = v.mode_transition
	check(not held.active() and v.platform.plays.back() == [v.media.session_id, true], "The 2D video plays again at once")
	for draw in held.STEADY_DRAWS:
		check(whole.call(held) and v.platform.released.is_empty(), "The 3D picture covers the 2D layer's first draws")
		held.poll()
	check(held.sweep.is_empty(), "The 2D picture takes over without a sweep")
	if gl: await RenderingServer.frame_post_draw
	else: await process_frame
	var back: Host = v.platform
	await dispose(v)
	check(back.released == [730], "The covering frame is released once: %s" % [back.released])
	# Passthrough shows the room at once.
	v = player(false, true)
	v.depth_requested = false; v.auto_depth = false; v.alpha_requested = true
	v._request_revision()
	v._on_frozen_pair(7, JSON.stringify({"request_id": v.platform.freezes.back()[2], "state": "ready", "pair": {
		"session_id": 7, "slot_token": 2, "pts_us": 1500000, "frozen_frame_id": 731}}))
	if gl:
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	else: v.mode_transition.armed_draw = -1
	v.mode_transition.poll(); v._try_revision()
	v._binding.bind(v.material, {"session_id": v.media.session_id, "slot_token": 97})
	v.panel.visible = true; v._waiting_first = false
	v.mode_transition.target_ready(v.media.session_id)
	v.mode_transition.finish_frame()
	check(not v.mode_transition.active() and v.mode_transition.sweep.is_empty(), "No picture is left over the room when passthrough starts")
	await dispose(v)

	# A turned screen still sweeps to the world's right.
	v = await switched(true)
	v.screen_rotation = 90.0
	v.mode_transition.poll()
	var along: Vector3 = v.mode_transition.sweep.material.get_shader_parameter("held_sweep")
	check(Vector2(along.x, along.y).is_equal_approx(Vector2(0, -1)), "A quarter turn sweeps along the picture's height: %s" % along)
	v.depth_requested = false
	v.mode_transition.poll()
	check(v.mode_transition.sweep.is_empty(), "Switching 3D off ends the sweep")
	await dispose(v)

	for ending in ["seek", "close"]:
		v = await switched(true, false)
		check(v.platform.released.is_empty() and not v.mode_transition.sweep.is_empty(), "The frozen frame lives through the sweep")
		var host: Host = v.platform
		if ending == "seek":
			v.media.begin(v.media.session_id + 1)
			v.mode_transition.poll()
		else: v.close_video()
		check(v.mode_transition.sweep.is_empty(), "A %s ends the sweep" % ending)
		await dispose(v)
		check(host.released == [720], "The frozen frame is released once after a %s: %s" % [ending, host.released])

func run() -> void:
	gl = DisplayServer.get_name() != "headless"
	check(Transition.snapshot_size(Vector2i(8192, 4096)) == Vector2i(2048, 1024), "8K snapshots have a bounded independent allocation")
	check(Transition.snapshot_size(Vector2i(1080, 1920)) == Vector2i(1080, 1920), "Portrait buffers keep their aspect without upscaling")
	check(Transition.snapshot_size(Vector2i(128, 64)) == Vector2i(128, 64), "Small frames retain all pixels")
	await sbs_seek()
	var v := player()
	v.black_bars.automatic = true
	v._apply_geometry()
	var margins := Vector4(.06, .10, .06, .10)
	v.black_bars.detected = margins
	v._apply_geometry()
	v.material.set_shader_parameter("sharpness", 0.0) # The headless renderer reports no uniform defaults.
	var cropped := v._flat.size
	v.depth_requested = true; v.auto_depth = true
	v._request_revision()
	check(v.platform.snapshots == [[7, 2048, 1152]] and v.opens.is_empty() and v.panel.visible, "Switching from the Surface keeps its original picture during full-frame capture")
	v._try_revision()
	check(v.platform.snapshots.size() == 1, "Repeated requests do not start more copies")
	v._present_pending()
	check(v._binding.layer, "A queued source frame cannot replace the capture source")
	await arm_snapshot(v)
	check(v.opens.is_empty() and v.mode_transition.stage == "held", "A rendered hold is required before reopening the decoder")
	check(v.mode_transition.hold_material.shader == Binding.plain_variant(Binding.PAIR_SHADER), "The held 2D picture draws with the short shader, not the slow-compiling full one")
	v._try_revision()
	check(v.opens.size() == 1 and v.opens[0].held and not v.opens[0].layer, "The decoder reopens only beneath a visible independent image")
	check(v.mode_transition.overlay.visible and not v.panel.visible and v.mode_transition.stage == "preparing", "Closing the old session cannot hide the held picture")
	check(not v.requested_play, "Reopen preserves the original pause state")
	v.mode_transition.finish_frame()
	check(v.mode_transition.active(), "No image or effect-ready event can end the hold before a bound first frame")
	v._binding.bind(v.material, {"session_id": v.media.session_id, "slot_token": 99, "warp_texture_id": 10})
	v.media.format = {"width": 3840, "height": 2160}
	v._apply_geometry()
	check(v._trim == margins and v._flat.size == cropped, "Reopening into a paused generated pair keeps the verified four-edge crop")
	v.panel.visible = true; v._waiting_first = false
	v.mode_transition.target_ready(v.media.session_id)
	v.mode_transition.finish_frame()
	check(not v.mode_transition.active() and v.platform.plays.back() == [v.media.session_id, false], "A valid first frame commits and restores pause")
	await dispose(v)

	v = player()
	v.requested_play = true
	v.depth_requested = true; v.auto_depth = true; v._request_revision()
	await arm_snapshot(v)
	v._try_revision()
	v.toggle_play(); v.toggle_play()
	check(v.requested_play and not bool(v.platform.plays.back()[1]), "Play intent changes do not start audio while the preserved picture is covering preparation")
	v._binding.bind(v.material, {"session_id": v.media.session_id, "slot_token": 98, "color_target": "layer"})
	v.panel.visible = true; v._waiting_first = false
	v.mode_transition.target_ready(v.media.session_id)
	v.video_layer_shown = false; v.mode_transition.finish_frame()
	check(v.mode_transition.active(), "A Surface frame is not committed before its layer and hole are submitted")
	v.video_layer_shown = true; v.mode_transition.finish_frame()
	check(not v.mode_transition.active() and v.platform.plays.back() == [v.media.session_id, true], "The committed frame restores the latest playing intent")
	await dispose(v)

	await sweeps()

	# A picture that cannot be held costs the smooth change, not the change itself (C6D4P3RB).
	for outcome in ["rejected", "failed", "timeout"]:
		v = player()
		v.platform.reject_capture = outcome == "rejected"
		v.depth_requested = true; v.auto_depth = true
		v._request_revision()
		if outcome == "failed": v.platform.status = "failed:pixel_copy_3"
		if outcome == "timeout": v.mode_transition.deadline = 0
		v.mode_transition.poll()
		check(v.depth_requested and v.picker_error.is_empty() and v.mode_transition.stage == "armed" and not v.mode_transition.overlay.visible,
			"Capture %s keeps the user's choice and shows no internal message" % outcome)
		if gl:
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
		else: v.mode_transition.armed_draw = -1
		v.mode_transition.poll(); v._try_revision()
		check(v.opens.size() == 1 and not v.opens[0].layer and not v.opens[0].held and v.depth_requested, "Capture %s: the switch goes on without a held picture" % outcome)
		await dispose(v)
	v = player(false, true)
	v.depth_requested = false; v.auto_depth = false; v._request_revision()
	v._on_frozen_pair(7, JSON.stringify({"request_id": v.platform.freezes[0][2], "state": "failed", "error": "Freeze refused: held=1 complete=1 previous=1"}))
	check(not v.depth_requested and v.picker_error.is_empty() and v.mode_transition.stage == "armed", "A refused freeze leaves 3D as asked, without its text on the panel")
	if gl:
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	else: v.mode_transition.armed_draw = -1
	v.mode_transition.poll(); v._try_revision()
	check(v.platform.revisions == [[7, false]], "The running decoder is then revised once")
	await dispose(v)
	v = player()
	v.platform = MissingCopyHost.new()
	v.depth_requested = true; v.auto_depth = true; v._request_revision()
	check(v.opens.is_empty() and v.panel.visible and not v.depth_requested and not v.mode_transition.active(), "A missing copy capability cancels the change instead of falling back to a black transition")
	await dispose(v)

	# Leaving AI 3D uses the existing independent GPU freeze, never another decoder.
	v = player(false, true)
	v.depth_requested = false; v.auto_depth = false
	v._request_revision()
	check(v.platform.freezes.size() == 1 and v.platform.revisions.is_empty(), "Disabling 3D freezes its last image before revising")
	var request: int = v.platform.freezes[0][2]
	v._on_frozen_pair(7, JSON.stringify({"request_id": request, "state": "ready", "pair": {
		"session_id": 7, "slot_token": 2, "pts_us": 1500000, "frozen_frame_id": 700, "depth_requested": true}}))
	check(v.mode_transition.overlay.visible and v.platform.revisions.is_empty(), "GPU freeze is visible before processing resources retire")
	if gl:
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	else: v.mode_transition.armed_draw = -1
	v.mode_transition.poll(); v._try_revision()
	check(v.platform.revisions == [[7, false]] and v.mode_transition.stage == "preparing", "The existing decoder revises under the independent frame")
	v.depth_requested = true; v.auto_depth = true
	v._request_revision()
	check(v.platform.revisions.size() == 1, "Rapid toggling waits for the current pending first frame")
	check(v.mode_transition.overlay.visible and v.platform.freezes.size() == 1, "Rapid toggling reuses one preserved image")
	v.seek_absolute(5000)
	check(v.platform.freezes.size() == 1 and v.platform.revisions.size() == 1, "Seek during preparation waits without asking for a second GPU snapshot")
	v.close_video()
	if gl: await RenderingServer.frame_post_draw
	else: await process_frame
	check(v.platform.released == [700], "Closing releases the frozen image exactly once")
	v._on_frozen_pair(7, JSON.stringify({"request_id": request, "state": "ready", "pair": {"frozen_frame_id": 701}}))
	check(v.platform.released == [700, 701], "Late frozen results cannot revive closed playback")
	v.free()
	v = player(false, true)
	v._binding.warped = true
	v._binding.ticket.stereo_sbs = true # Binding labels the generated atlas SBS; the source is still mono.
	v.depth_requested = false; v.auto_depth = false; v._request_revision()
	check(not bool(v.mode_transition.source_mode.stereo) and bool(v.mode_transition.source_mode.depth), "A generated stereo atlas rolls back to mono AI 3D, not a native SBS source")
	request = int(v.platform.freezes.back()[2])
	v.close_video()
	v._on_frozen_pair(7, JSON.stringify({"request_id": request, "state": "ready", "pair": {"frozen_frame_id": 702}}))
	check(v.platform.released == [702], "Cancellation during GPU capture releases the late result")
	v.free()

	# A failure in the replacement gets a single rollback, keeping the snapshot throughout.
	v = player()
	v.depth_requested = true; v.auto_depth = true; v._request_revision()
	await arm_snapshot(v)
	v._try_revision()
	v._on_error(v.media.session_id, JSON.stringify({"code": "MPV_OUTPUT_TIMEOUT"}))
	check(v.mode_transition.overlay.visible and v.mode_transition.rolling_back and not v.depth_requested, "A failed replacement restores the old mode behind the snapshot")
	# The deferred reopen runs after this frame's signal unless a physics step flushed it first.
	await process_frame
	await process_frame
	check(v.opens.size() == 2 and v.opens.back().layer and v.opens.back().held, "Rollback reopens the old route with the picture still visible")
	v._on_error(v.media.session_id, JSON.stringify({"code": "MPV_OUTPUT_TIMEOUT"}))
	check(not v.mode_transition.active() and v.media.state == "failed" and v.opens.size() == 2, "Rollback failure exits with an error rather than freezing indefinitely")
	await dispose(v)

	v = player()
	v.depth_requested = true; v.auto_depth = true; v._request_revision()
	await arm_snapshot(v)
	v.reject_open = true; v._try_revision()
	await process_frame
	await process_frame
	check(v.opens.size() == 2 and not v.mode_transition.active(), "An immediately rejected replacement and rollback also end without an infinite hold")
	await dispose(v)

	v = player()
	v.depth_requested = true; v._request_revision()
	v.close_video()
	check(v.platform.cancelled == [1] and not v.mode_transition.active(), "Exit cancels a pending Surface copy")
	v.platform.status = "ready"; v.mode_transition.poll()
	check(v.opens.is_empty(), "A cancelled Surface callback cannot reopen a video")
	v.free()
	if gl: await pixels()
	for failure in failures: push_error(failure)
	print("Video mode transition: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func pixels() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(96, 96); view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new(); camera.position = Vector3(0, 1.5, 0)
	view.add_child(camera)
	var v := Player.new(); view.add_child(v)
	v.platform = Host.new(); v.local_uri = "file:///pixels.mp4"
	v.media.begin(7); v.media.frame_counter = 1; v.media.state = "ready"
	v._binding.bind(v.material, {"session_id":7,"logical_session_id":7,"generation":1,"frame_id":2,
		"pts_us":1500000,"slot_token":2,"width":128,"height":128,"source_pts_verified":true,"color_target":"layer"})
	v.panel.visible = true; v._layer_session = true
	v.depth_requested = true; v.auto_depth = true
	v._request_revision()
	await arm_snapshot(v)
	v._try_revision()
	for frame in 5:
		await RenderingServer.frame_post_draw
		var sample := view.get_texture().get_image().get_pixel(48,48)
		check(sample.r > 0.6 and sample.g < 0.3 and sample.b < 0.2, "Held source remains visible while the new decoder has no frame: %s" % sample)
	view.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://../../build/output/video-mode-transition/held-surface.png"))
	# Bind a genuine GPU frame through the production PairTextureBinding and presentation path.
	var color := Image.create_empty(32,32,false,Image.FORMAT_RGBA8); color.fill(Color(.1,.8,.2))
	var alpha := Image.create_empty(64,32,false,Image.FORMAT_R8); alpha.fill(Color.WHITE)
	var textures := [ImageTexture.create_from_image(color), ImageTexture.create_from_image(alpha)]
	var id: int = v.media.session_id
	var pair := {"session_id":id,"logical_session_id":id,"generation":1,"frame_id":3,"pts_us":1500000,
		"slot_token":3,"width":32,"height":32,"input_width":32,"input_height":32,"alpha_width":64,"alpha_height":32,
		"format_revision":1,"effect_revision":1,"model_generation":1,"source_pts_verified":true,"immutable_color_frame":true,
		"pair_identity_verified":true,"alpha_fence_ready":true,"alpha_gpu_uploaded":true,"alpha_texture_format":"GL_R8_numeric",
		"color_texture_id":RenderingServer.texture_get_native_handle(textures[0].get_rid()),
		"alpha_texture_id":RenderingServer.texture_get_native_handle(textures[1].get_rid()),
		"alpha_slot_token":3,"alpha_frame_id":3,"alpha_pts_us":1500000,"rotation_degrees":0,
		"model_content_rect":[0,0,1,1],"stereo_sbs":false,"alpha_requested":false,"inference_ran":true,"depth_requested":true,"depth_ran":true}
	v.platform.claim = pair
	v._pending_pair = pair
	v.platform.reject_ack = true
	v._present_pending(); v._update_layer(); v.mode_transition.finish_frame()
	check(v.mode_transition.active(), "Rejected presentation acknowledgement cannot remove the hold")
	await RenderingServer.frame_post_draw
	check(view.get_texture().get_image().get_pixel(48,48).r > .6, "Rejected new frame still shows the old pixels")
	v.platform.reject_ack = false
	v._pending_pair = pair
	v._depth_manual = true
	v._present_pending(); v._update_layer(); v.mode_transition.finish_frame()
	for step in 30 + v.mode_transition.STEADY_DRAWS: v.mode_transition.poll(1.0 / 60.0)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var halfway := view.get_texture().get_image()
	halfway.save_png(ProjectSettings.globalize_path("res://../../build/output/video-mode-transition/sweep-halfway.png"))
	var columns := {"left": 0, "right": 0, "light": 0}
	for x in 96:
		var pixel := halfway.get_pixel(x, 48)
		if pixel.g > .6 and pixel.r < .15: columns.left = maxi(columns.left, x)
		elif pixel.r > .6 and pixel.g < .3 and columns.right == 0: columns.right = x
		elif pixel.g > .4 and pixel.r > .4: columns.light += 1
	check(columns.left > 20 and columns.right > columns.left and columns.right < 76 and columns.light > 0, "Halfway the new picture is left of the light line and the old one right of it: %s" % columns)
	for step in 40: v.mode_transition.poll(1.0 / 60.0)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var shown := view.get_texture().get_image().get_pixel(48,48)
	check(not v.mode_transition.active() and shown.g > .6 and shown.r < .3, "The accepted first frame replaces the hold without an empty submission: %s" % shown)
	view.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://../../build/output/video-mode-transition/accepted-frame.png"))
	# The reverse direction uses a genuine GPU-texture binding for the preserved copy.
	v.depth_enabled = true; v.depth_requested = false; v.auto_depth = false
	v._request_revision()
	var frozen := pair.duplicate(true)
	frozen.frozen_frame_id = 900
	var request: int = v.platform.freezes.back()[2]
	v._on_frozen_pair(id, JSON.stringify({"request_id": request, "state": "ready", "pair": frozen}))
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	v.mode_transition.poll()
	v._reopen_at(-1, true)
	check(v.opens.back().layer and v.opens.back().held, "Returning to the Surface prepares it under the independent GPU frame")
	for frame in 5:
		await RenderingServer.frame_post_draw
		var kept := view.get_texture().get_image().get_pixel(48,48)
		check(kept.g > .6 and kept.r < .3, "The GPU copy remains visible after its old source is closed: %s" % kept)
	view.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://../../build/output/video-mode-transition/held-gpu-frame.png"))
	var host: Host = v.platform
	v.close_video(); v.free()
	await RenderingServer.frame_post_draw
	check(host.released == [900], "Deferred GPU cleanup releases exactly once after the player is destroyed")
	view.free()
