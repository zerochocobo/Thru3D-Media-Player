extends SceneTree
const Feedback := preload("res://scripts/seek_feedback.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Overlay := preload("res://scripts/seek_overlay.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
var failures: Array[String] = []
var checks := 0

class InputMain extends "res://scripts/main.gd":
	func _update_menu_pointer(_hand: String, _activate: bool = false) -> bool: return false

class CountMenu extends "res://scripts/modern_ui/player.gd":
	var value_refreshes := 0
	func refresh_values() -> void:
		value_refreshes += 1
		super.refresh_values()

class BindingProbe extends "res://scripts/pair_texture_binding.gd":
	func bind(target: ShaderMaterial, pair: Dictionary) -> bool:
		material = target; ticket = pair.duplicate(true); return true

class DelayedLamp extends "res://scripts/passthrough_relight.gd":
	signal copied(image: Image)
	func _layer_image(_video: Node, _pair: Dictionary, _probe := false) -> Image:
		return await copied

class Host extends RefCounted:
	var revisions: Array = []
	var forwards: Array = []
	var pair := {}
	var revision_id := 0
	var acknowledge := true
	var playing: Array = []
	func revise_mpv_video(id: int, _stereo: bool, _alpha: bool, _profile: String, target: int, _depth: bool, _tb: bool, exact: bool, forward_keyframe: bool = false) -> int:
		revisions.append([id, target, exact]); forwards.append(forward_keyframe); return revision_id
	func set_mpv_playing(_id: int, value: bool) -> void: playing.append(value)
	func set_mpv_audio(_id: int, _volume: float, _muted: bool, _track: int) -> void: pass
	func close_mpv_video(_id: int) -> void: pass
	func claim_mpv_pair(_id: int, _token: int) -> String: return JSON.stringify(pair)
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return acknowledge
	func detach_mpv_pair(_id: int, _token: int) -> bool: return true

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

func tick(main: Node3D, left: Vector2, right: Vector2, seconds: float = 0.05) -> void:
	main._update_seek_feedback(seconds)
	main._process_sticks(left, right, seconds)
	main.seek_overlay.refresh()

func reset(main: Node3D, host: RefCounted, position: int = 30000, duration: int = 300000) -> void:
	main.seek_feedback.clear(); main.controller_bindings.restore_all()
	main.stick_controls.suspend(); main.video.control.reject()
	main.video._pending_revision.clear(); main.video._waiting_first = false
	main.video.picker_error = ""; main.video.local_uri = "https://fixture/movie.mp4"
	main.video.media.begin(7); main.video.media.state = "playing"
	main.video.media.playback = {"details": {"seekable": "yes"}}
	main.video.control.observe(position, duration); main.video.requested_play = true
	main.video.geometry = 0; main.video._layer_session = true; main.video.seek_mode = "speed"
	main.video._binding.ticket.clear(); host.revisions.clear(); host.forwards.clear(); host.revision_id = 0; host.acknowledge = true
	main.video_menu._reset_navigation(); main.video_menu.dismiss()
	main.display.preview = true; main.photo_active = false
	tick(main, Vector2.ZERO, Vector2.ZERO)

func present(main: Node3D, host: RefCounted, actual_ms: int) -> void:
	main.video.control.take_pending(); main.video._pending_revision.clear()
	host.pair = {"session_id": main.video.media.session_id, "logical_session_id": 7, "generation": 2,
		"format_revision": 1, "effect_revision": 1, "model_generation": 1,
		"frame_id": 70, "pts_us": actual_ms * 1000, "source_epoch": 2, "slot_token": 10,
		"width": 1920, "height": 1080, "alpha_requested": false, "inference_ran": false, "source_pts_verified": true}
	main.video._pending_pair = host.pair
	main.video._present_pending()

func external_step(main: Node3D, source: String, direction: int, pressed: bool) -> void:
	var event: InputEvent
	match source:
		"key":
			event = InputEventKey.new()
			event.keycode = KEY_RIGHT if direction > 0 else KEY_LEFT
			event.pressed = pressed
		"dpad":
			event = InputEventJoypadButton.new()
			event.button_index = JOY_BUTTON_DPAD_RIGHT if direction > 0 else JOY_BUTTON_DPAD_LEFT
			event.pressed = pressed
		_:
			event = InputEventJoypadMotion.new()
			event.axis = JOY_AXIS_RIGHT_X
			event.axis_value = direction if pressed else 0
	main._apply_external(main.external_input.feed(event))
	tick(main, Vector2.ZERO, main._stick(main.right_controller))

func check_external_seek(main: Node3D, host: RefCounted) -> void:
	# Desktop preview and the Debug stick probe both bypass XR tracking checks.
	var origin := XROrigin3D.new(); root.add_child(origin)
	var controller := XRController3D.new(); controller.tracker = "right_hand"; controller.pose = "aim"
	origin.add_child(controller); main.right_controller = controller
	var tracker := XRControllerTracker.new(); tracker.type = XRServer.TRACKER_CONTROLLER; tracker.name = "right_hand"
	XRServer.add_tracker(tracker)
	tracker.set_pose("aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	await process_frame
	main.display.session_state = "session_focussed"
	main.hand_pointers.right_hand = main.HandPointer.new()
	main.hand_pointers.right_hand.source = "hand"
	for source in ["key", "dpad", "axis"]:
		for direction in [1, -1]:
			for waits in [false, true]: # Alpha waits for the release; HDR conversion and software decode do not.
				reset(main, host); main.display.preview = false
				main.video._layer_session = false; main.video.alpha_requested = waits
				external_step(main, source, direction, true)
				check(main.seek_feedback.phase == "preview" and host.revisions.is_empty() == waits, "%s starts a seek with optical hands, deferred %s" % [source, waits])
				external_step(main, source, direction, false)
				check(host.revisions == [[7, 30000 + direction * 10000, false]] and host.forwards == [direction > 0],
					"%s commits one 10 s step in direction %d, deferred %s" % [source, direction, waits])
				main.video.alpha_requested = false
	main.hand_pointers.erase("right_hand")
	reset(main, host); main.display.preview = false; main.video._layer_session = false; main.video.alpha_requested = true
	tracker.set_input("primary", Vector2.RIGHT)
	tick(main, Vector2.ZERO, main._stick(controller))
	check(main.seek_feedback.phase == "preview", "A tracked VR stick starts a preview")
	tracker.invalidate_pose("aim"); tracker.set_input("primary", Vector2.ZERO)
	await process_frame
	tick(main, Vector2.ZERO, main._stick(controller))
	check(main.seek_feedback.phase.is_empty() and host.revisions.is_empty(), "Lost VR tracking cannot act as a release")
	for cancel in ["none", "focus", "reset"]:
		reset(main, host); main.display.preview = false; main.video._layer_session = false
		main.display.session_state = "session_focussed"
		for frame in 10: external_step(main, "axis", 1, true)
		check(main.seek_feedback.target_ms == 50000 and host.revisions.is_empty(), "An external stick can hold without XR tracking")
		if cancel == "focus": main.display.session_state = "session_visible"
		if cancel == "reset": main._release_external()
		external_step(main, "axis", 1, false)
		check(host.revisions == ([[7, 50000, false]] if cancel == "none" else []), "Only a deliberate external release submits the hold: " + cancel)
	main.video.alpha_requested = false
	XRServer.remove_tracker(tracker); origin.free(); main.right_controller = null
	main.display.preview = true

func check_seek_light(main: Node3D, host: RefCounted, video: Node3D) -> void:
	var lamp := DelayedLamp.new()
	root.add_child(lamp)
	lamp.set_enabled(true)
	lamp.debug_parts.sample = false
	var red := Image.create_empty(32, 18, false, Image.FORMAT_RGBA8)
	red.fill(Color.RED)
	for direction in [Vector2.RIGHT, Vector2.LEFT]:
		reset(main, host)
		present(main, host, 30000)
		video._binding.layer = true
		lamp.update(.5, video, true, 0.)
		lamp._accept(red, "layer")
		lamp.update(.5, video, true, 0.)
		var before := lamp._bar.duplicate()
		var tint := lamp.scale
		var samples := lamp.samples
		lamp._sample(video)
		check(lamp._busy, "Layer readback in flight when the stick moves")
		host.revision_id = 8
		tick(main, Vector2.ZERO, direction)
		tick(main, Vector2.ZERO, Vector2.ZERO)
		lamp.copied.emit(red)
		check(not lamp._busy and lamp.samples == samples, "Reject the previous decoder's copy even before the next lighting update")
		lamp.update(2., video, true, 0.)
		check(video.media.last_pair.is_empty() and video._layer_seek_hold and lamp._visibility == 1.0 \
			and lamp._bar == before and lamp.scale == tint, "Stick seek holds halo and room colour %s" % direction)
		present(main, host, 30000 + int(direction.x) * 10000)
		video._binding.layer = true
		lamp.update(.01, video, true, 0.)
		check(lamp._visibility == 1.0 and lamp._has_frame and lamp._next_ms == 0, "First presented picture keeps the halo until resampled")
		video._binding.layer = false
		video._layer_seek_hold = false
	lamp.free()

func check_bookmarks_while_seeking(main: Node3D, host: RefCounted, menu: Node3D, video: Node3D) -> void:
	reset(main, host, 60000, 2400000)
	var Store := preload("res://scripts/bookmark_store.gd")
	var directory := ProjectSettings.globalize_path("res://../../build/output/seek-feedback/bookmarks-" + str(Time.get_ticks_usec()))
	video.bookmark_store = Store.new(directory)
	video._bookmark_metadata = {"basename": "movie.mp4", "size": 5000}; video._bookmark_resolve()
	video.media.generation = 3; video.panel.visible = true
	video._binding.ticket = {"session_id": 7, "generation": 3, "pts_us": 60000000, "slot_token": 9, "source_pts_verified": true}
	var old: Dictionary = video.bookmark_store.add(video.local_uri, "movie.mp4", 5000, 30000)
	var scope: String = video.bookmark_scope()
	menu.toggle()
	check(menu._state.bookmark_ready, "Confirmed playback frame permits adding a bookmark")
	var revision: int = video.bookmark_store.revision
	main._begin_stick_seek("left_hand", "stick_right", 240000)
	menu.refresh_values()
	check(main.seek_feedback.phase == "preview" and menu._elapsed.text == "05:00" and video.control.observed_position_ms == 60000, "Four-minute preview moves the UI clock while the displayed frame remains at one minute")
	check(not menu._state.bookmark_ready, "Four-minute seek preview disables bookmark creation before the decoder seek exists")
	check(not menu._buttons.filter(func(item): return item.target == menu.BookmarkMenu.ADD)[0].enabled, "Preview disables the real add control")
	main._on_bookmark_request("add", "", scope)
	check(video.bookmark_store.revision == revision and video.bookmark_store.list_markers(video._bookmark_media_id).size() == 1, "Stale add request during preview cannot save the original frame behind the target clock")
	main.seek_feedback.poll(Vector2.ZERO, 0.05)
	main.seek_feedback.sequence = video.control.sequence + 1
	video.seek_absolute(main.seek_feedback.target_ms)
	menu.refresh_values(); main._on_bookmark_request("add", "", scope)
	check(not menu._state.bookmark_ready and video.bookmark_store.revision == revision, "Waiting for the actual seek frame still prevents adding")
	present(main, host, 299000)
	check(main.seek_feedback.phase == "done" and menu._state.bookmark_ready, "Acknowledged seek landing re-enables add while its feedback fades")
	main._on_bookmark_request("add", "", scope)
	var markers: Array = video.bookmark_store.list_markers(video._bookmark_media_id)
	check(markers.size() == 2 and markers[0].id == old.id and markers[1].position_ms == 299000, "After seeking, bookmark uses the confirmed source time rather than the old frame or predicted target")
	var groups: Array = menu._buttons.filter(func(item): return menu.bookmarks.targets.get(item.target, {}).get("kind") == "group")
	check(groups.size() == 2 and groups.all(func(item): return menu.bookmarks.targets[item.target].ids.size() == 1), "Bookmarks four minutes apart in a forty-minute movie stay in separate timeline positions")
	if groups.size() == 2:
		check(is_equal_approx(groups[1].node.position.x, -menu.BAR_SEEK / 2 + menu.BAR_SEEK * 299000.0 / 2400000), "Post-seek marker is placed at its own confirmed timestamp")
	menu.dismiss()

func run() -> void:
	var host := Host.new()
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video.platform = host; video._binding = BindingProbe.new(); video._remember_file = false
	var main := InputMain.new(); main.video = video
	main.settings_path = "user://seek_visibility_%d.cfg" % Time.get_ticks_usec()
	video.changed.connect(main._on_video_changed)
	video.seek_presented.connect(main._on_stick_seek_presented)
	if "modern" in OS.get_cmdline_user_args(): main.ui_prefs.layout = "modern"
	var menu := CountMenu.new(); menu.ui_prefs = main.ui_prefs; menu.state_provider = main._menu_state
	root.add_child(menu); menu.set_process(false); main.player_menu = menu; main.video_menu = menu
	var camera := XRCamera3D.new(); root.add_child(camera); main.xr_camera = camera
	var overlay := Overlay.new(); overlay.source = main._seek_overlay_sample
	camera.add_child(overlay); overlay.set_process(false); main.seek_overlay = overlay
	await check_external_seek(main, host)
	check_seek_light(main, host, video)
	check_bookmarks_while_seeking(main, host, menu, video)
	reset(main, host)
	tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(overlay.visible, "Missing visibility setting preserves the existing progress HUD")
	main._on_setting_changed("stick_seek_overlay", false)
	check(not overlay.visible and main.seek_feedback.phase == "preview" and main.seek_feedback.target_ms == 40000, "Turning off HUD immediately hides it without cancelling the seek preview")
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(saved.get_value("ui", "stick_seek_overlay", true) == false, "Progress visibility persists across config reload")
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(not overlay.visible and host.revisions.size() == 1 and host.revisions[0][1] == 40000, "Hidden HUD still submits the same seek on release")
	main._on_setting_changed("stick_seek_overlay", true)
	check(overlay.visible, "Turning HUD back on restores current feedback")
	reset(main, host); main._on_setting_changed("stick_seek_overlay", false); main._show_player_menu()
	tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(menu._elapsed.text == "00:40" and not overlay.visible, "Hiding passive HUD preserves visible transport timeline feedback")
	main._on_setting_changed("stick_seek_overlay", true)
	for geometry in [0, 1, 2, 3]:
		for hand in ["left_hand", "right_hand"]:
			for direction in [-1, 1]:
				reset(main, host); video.geometry = geometry
				var left := Vector2(direction, 0) if hand == "left_hand" else Vector2.ZERO
				var right := Vector2(direction, 0) if hand == "right_hand" else Vector2.ZERO
				tick(main, left, right)
				var step: int = 10000 * direction
				check(host.revisions.size() == 1 and host.revisions[0][1] == 30000 + step and main.seek_feedback.target_ms == 30000 + step,
					"A short push jumps the shared default step at once: %s/%s/%s" % [geometry, hand, direction])
				check(host.forwards == [direction > 0], "Only a push forward asks for the keyframe after the target: %s/%s/%s" % [geometry, hand, direction])
				check(overlay.visible and overlay.clock.text.contains(Feedback.time(30000 + step)) and not menu.visible, "Hidden transport has passive progress feedback")
				tick(main, Vector2.ZERO, Vector2.ZERO)
				check(host.revisions.size() == 1 and main.seek_feedback.phase == "waiting", "Releasing a tap waits for its frame without a second request")
				tick(main, Vector2.ZERO, Vector2.ZERO)
				check(host.revisions.size() == 1 and overlay.visible, "Waiting never resubmits or disappears before a frame")
	# Exercise both default and saved/remapped paths with the same non-default preference.
	for seconds in [1, 2, 3, 7, 30]:
		main._on_setting_changed(main.SeekStep.KEY, seconds)
		for mapped in [false, true]:
			for hand in ["left_hand", "right_hand"]:
				for direction in [-1, 1]:
					reset(main, host, 100000)
					var id: String = ("back" if direction < 0 else "forward") + ("20" if hand == "left_hand" else "10")
					var input: String = "stick_left" if direction < 0 else "stick_right"
					if mapped: check(main.controller_bindings.assign(id, Bindings.bind(hand, input), false, true).ok, "Saved seek binding remains valid")
					var left := Vector2(direction, 0) if hand == "left_hand" else Vector2.ZERO
					var right := Vector2(direction, 0) if hand == "right_hand" else Vector2.ZERO
					tick(main, left, right)
					check(main.seek_feedback.target_ms == 100000 + direction * seconds * 1000 and host.revisions.size() == 1, "Both input paths jump the configured step on either hand")
					for frame in 9: tick(main, left, right)
					check(main.seek_feedback.target_ms == 100000 + direction * seconds * 2000, "Holding repeats the configured step")
					tick(main, Vector2.ZERO, Vector2.ZERO)
					check(host.revisions.size() == 2 and host.revisions[1][1] == 100000 + direction * seconds * 2000, "Release submits the accumulated configured target once")
					check(host.revisions.all(func(item): return item[2] == (seconds < 3)), "Only a step under 3 s lands precisely in speed mode: %d" % seconds)
		for id in ["back10", "back20", "forward10", "forward20"]:
			reset(main, host, 100000)
			main._execute_shortcut(id)
			check(host.revisions.size() == 1 and host.revisions[0][1] == 100000 + seconds * 1000 * (-1 if id.begins_with("back") else 1), "Button-mapped legacy seek IDs also use the global step")
	main._on_setting_changed(main.SeekStep.KEY, main.SeekStep.DEFAULT)
	reset(main, host)
	tick(main, Vector2.ZERO, Vector2(1, 0))
	for frame in 19: tick(main, Vector2.ZERO, Vector2(1, 0))
	check(main.seek_feedback.target_ms == 70000 and host.revisions.size() == 1, "One second hold adds the initial step and three stable repeats; a remote source decodes only the first")
	video.control.observe(35000, 300000)
	check(main.seek_feedback.origin_ms == 30000 and main.seek_feedback.snapshot().delta_ms == 40000, "Continuing playback cannot drift the preview origin")
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 2 and video.control.target_ms == 70000, "Long hold commits its final target once")
	main._on_stick_seek_presented(video.control.sequence - 1, 1000)
	check(main.seek_feedback.phase == "waiting", "An old request cannot complete the current preview")
	host.acknowledge = false; present(main, host, 68000)
	check(main.seek_feedback.phase == "waiting", "A frame rejected by the presentation bridge cannot confirm a seek")
	host.acknowledge = true; present(main, host, 68000)
	check(main.seek_feedback.phase == "done" and main.seek_feedback.target_ms == 68000 and video.control.observed_position_ms == 68000, "Acknowledged first source frame confirms actual keyframe time")
	main._update_seek_feedback(0.125)
	check(overlay.visible and is_equal_approx(float(main.seek_feedback.snapshot().alpha), 0.5), "Confirmed frame fades rather than vanishing immediately")
	main._update_seek_feedback(0.13)
	check(not overlay.visible and main.seek_feedback.snapshot().is_empty(), "Successful seek completely removes passive HUD")
	reset(main, host); video.requested_play = false
	tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	present(main, host, 39000)
	check(not video.requested_play and overlay.visible, "Paused seeking stays paused and retains the short-readability window")
	main._update_seek_feedback(0.1)
	check(is_equal_approx(float(main.seek_feedback.snapshot().alpha), 1.0), "Fast completion remains legible for the minimum display time")
	main._update_seek_feedback(1.0)
	check(not overlay.visible, "Short seek eventually fades")
	reset(main, host); host.revision_id = 8
	tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(video.media.session_id == 8 and main.seek_feedback.phase == "waiting", "Decoder replacement session retains the owning seek request")
	present(main, host, 39000)
	check(main.seek_feedback.phase == "done", "New-session first frame confirms the same seek")
	reset(main, host)
	tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	var old_request: int = video.control.sequence
	tick(main, Vector2.ZERO, Vector2(1, 0))
	video.media.begin(8); main._update_seek_feedback(0)
	check(main.seek_feedback.phase == "preview" and main.seek_feedback.target_ms == 50000, "Earlier decoder replacement cannot cancel a newer unsubmitted gesture")
	main._on_stick_seek_presented(old_request, 39000)
	check(main.seek_feedback.phase == "preview" and not main.seek_feedback.landed, "Older presented frame cannot complete a newer preview")
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(video.control.target_ms == 50000 and video.control.sequence == old_request + 1, "New gesture commits independently of earlier decoder replacement")
	reset(main, host)
	tick(main, Vector2.ZERO, Vector2(1, 0), 5.0)
	check(main.seek_feedback.target_ms == 40000 and host.revisions.size() == 1, "One stalled frame cannot accumulate an uncontrolled jump")
	for boundary in [[5000, -1, 0], [295000, 1, 299999]]:
		reset(main, host, boundary[0])
		for frame in 30: tick(main, Vector2(boundary[1], 0), Vector2.ZERO)
		check(main.seek_feedback.target_ms == boundary[2] and main.seek_feedback.snapshot().delta_ms == boundary[2] - boundary[0], "Clamped limits and displayed offset use actual bounds")
		check(host.revisions.size() == 1, "Holding at a boundary cannot repeatedly seek")
	reset(main, host, 0)
	tick(main, Vector2(-1, 0), Vector2.ZERO); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.is_empty() and not overlay.visible, "A zero-change boundary release does not rebuffer")
	reset(main, host); main._show_player_menu()
	tick(main, Vector2.ZERO, Vector2(1, 0))
	check(not overlay.visible and menu._elapsed.text == "00:40" and menu._seek_origin.visible and menu._status.text.contains("+00:10"), "Visible transport reuses timeline, original marker and concise offset")
	check(menu._duration.text == "05:00" and host.revisions.size() == 1, "Transport retains total duration while the first jump decodes")
	var refreshes := menu.value_refreshes
	tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2(1, 0))
	check(menu.value_refreshes == refreshes, "Unchanged held target does not repaint the transport every XR frame")
	menu.dismiss(); overlay.refresh()
	check(overlay.visible, "Dismissing transport transfers the same preview to passive HUD")
	main._show_player_menu(); overlay.refresh()
	check(not overlay.visible, "Opening transport removes duplicate HUD")
	for capture in ["_seek_hand", "_volume_hand", "_depth_hand", "_adjust_hand"]:
		reset(main, host); main._show_player_menu(); tick(main, Vector2.ZERO, Vector2(1, 0))
		menu.set(capture, "left_hand"); tick(main, Vector2.ZERO, Vector2(1, 0)); menu.set(capture, "")
		tick(main, Vector2.ZERO, Vector2.ZERO)
		check(main.seek_feedback.phase.is_empty() and host.revisions.size() == 1, "Pointer capture ends the gesture at its first jump: " + capture)
	for popup in ["_subtitle_open", "_mode_open"]:
		reset(main, host); main._show_player_menu(); tick(main, Vector2.ZERO, Vector2(1, 0))
		menu.set(popup, true); tick(main, Vector2.ZERO, Vector2(1, 0)); menu.set(popup, false)
		tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
		check(host.revisions.size() == 1 and main.seek_feedback.phase.is_empty(), "Popup ends the gesture at its first jump and still requires recenter: " + popup)
	reset(main, host); tick(main, Vector2.ZERO, Vector2(1, 0))
	main.display.preview = false; main.display.session_state = "session_visible"
	tick(main, Vector2.ZERO, Vector2(1, 0)); main.display.preview = true
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 1 and main.seek_feedback.phase.is_empty(), "Focus loss ends the gesture without a further request")
	reset(main, host); tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2(NAN, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 1 and main.seek_feedback.phase.is_empty(), "Invalid axes cannot submit a further target")
	reset(main, host); tick(main, Vector2(1, 0), Vector2(-1, 0))
	check(main.seek_feedback.owner == "left_hand" and main.seek_feedback.target_ms == 40000, "Two simultaneous hands deterministically keep the first preview owner")
	tick(main, Vector2.ZERO, Vector2(-1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 1 and host.revisions[0][1] == 40000, "Other-hand release cannot send a second jump")
	for input in ["stick_right", "stick_up"]:
		reset(main, host)
		check(main.controller_bindings.assign("forward10", Bindings.bind("left_hand", input), false, true).ok, "Custom seek axis can be assigned")
		var stick := Vector2.RIGHT if input == "stick_right" else Vector2(0, 1)
		for frame in 10: tick(main, stick, Vector2.ZERO)
		check(main.seek_feedback.target_ms == 50000 and host.revisions.size() == 1, "Remapped seeks share repeat semantics: " + input)
		tick(main, Vector2.ZERO, Vector2.ZERO)
		check(host.revisions.size() == 2 and host.revisions[1][1] == 50000, "Custom seek axis submits its final target on release")
	for cleanup in ["closed", "failed", "source", "external_seek", "photo"]:
		reset(main, host); tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
		match cleanup:
			"closed", "failed": video.media.state = cleanup
			"source": video.local_uri = "https://fixture/other.mp4"
			"external_seek": video.control.seek_absolute(5000)
			"photo": main.photo_active = true
		main._update_seek_feedback(0)
		check(main.seek_feedback.phase.is_empty() and not overlay.visible, "Obsolete feedback clears on " + cleanup)
	check(Feedback.multiplier(0.4) == 1 and Feedback.multiplier(1.9) == 1 and Feedback.multiplier(2.15) == 3 and Feedback.multiplier(4.15) == 6, "Held repeats grow in stages")
	reset(main, host, 30000, 3000000)
	for frame in 51: tick(main, Vector2.ZERO, Vector2(1, 0))
	check(main.seek_feedback.target_ms == 30000 + 14 * 10000 and host.revisions.size() == 1, "Two and a half seconds of hold covers seven single and two triple repeats")
	# A local file scrubs: each landed frame releases the next keyframe request.
	reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = true; host.revision_id = 8; host.playing.clear()
	video.disc.before_open(null, video.local_uri, false)
	check(video.scrub_live(), "An ordinary opened file is not mistaken for a disc")
	tick(main, Vector2.ZERO, Vector2(1, 0))
	check(host.revisions.size() == 1 and host.revisions[0][1] == 40000, "Local push jumps at once")
	for frame in 9: tick(main, Vector2.ZERO, Vector2(1, 0))
	check(main.seek_feedback.target_ms == 50000 and host.revisions.size() == 1, "A frame still owed holds back the next scrub request")
	present(main, host, 39500)
	check(main.seek_feedback.phase == "preview" and main.seek_feedback.landed and host.playing.back() == false, "A scrub frame lands still while the stick is held")
	tick(main, Vector2.ZERO, Vector2(1, 0), 0.01)
	check(host.revisions.size() == 2 and host.revisions[1][1] == 50000 and host.revisions[1][2] == false, "The landed frame releases the newest target as a keyframe request")
	for frame in 10: tick(main, Vector2.ZERO, Vector2(1, 0))
	check(main.seek_feedback.target_ms == 70000 and host.revisions.size() == 2, "Targets passed over while decoding are never requested")
	present(main, host, 49000)
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 3 and host.revisions[2][1] == 70000 and main.seek_feedback.phase == "waiting", "Release commits the final target")
	present(main, host, 69000)
	check(main.seek_feedback.phase == "done" and main.seek_feedback.target_ms == 69000 and host.playing.back() == true, "The final frame resumes playback")
	reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = true; host.revision_id = 8; host.playing.clear()
	tick(main, Vector2.ZERO, Vector2(1, 0)); present(main, host, 39000)
	check(host.playing.back() == false, "A tap's frame waits for the stick")
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 1 and main.seek_feedback.phase == "done" and host.playing.back() == true, "Releasing onto a landed frame resumes without another request")
	reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = true; host.revision_id = 8; video.seek_mode = "exact"
	tick(main, Vector2.ZERO, Vector2(1, 0))
	check(host.revisions[0][2] == false, "A local push shows a keyframe first even in precise mode")
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 2 and host.revisions[1] == [8, 40000, true] and main.seek_feedback.phase == "waiting", "Releasing a precise tap refines its target")
	present(main, host, 40000)
	check(main.seek_feedback.phase == "done", "The refined frame completes the tap")
	reset(main, host); host.revision_id = 8; video.seek_mode = "exact"
	tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 1 and host.revisions[0][2] == true and host.forwards == [false], "A remote precise tap stays one precise request")
	reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = true; host.revision_id = 8; video.seek_mode = "exact"
	tick(main, Vector2.ZERO, Vector2(1, 0))
	present(main, host, 38000)
	for frame in 9: tick(main, Vector2.ZERO, Vector2(1, 0))
	check(host.revisions.size() == 2 and host.revisions[1][2] == false and host.forwards == [true, true], "Held steps scrub by keyframe, forward of each target")
	present(main, host, 48000); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 3 and host.revisions[2] == [8, 50000, true], "Precise mode refines the same target on release")
	for blocker in ["narration", "listening", "disc", "iso", "eye_buffer"]:
		reset(main, host); video.local_uri = "file:///fixture/movie.iso" if blocker == "iso" else "file:///fixture/movie.mp4"; host.revision_id = 8
		video._layer_session = blocker != "eye_buffer"
		match blocker:
			"narration": video.narration.enabled = true
			"listening": video.listening.enabled = true
			"disc": video.disc.uri = video.local_uri; video.disc.playing = 0
		# Fragile or costly seeks keep the single request on release; a disc only loses the scrub.
		var deferred: bool = blocker in ["narration", "listening"]
		tick(main, Vector2.ZERO, Vector2(1, 0))
		check(host.revisions.size() == (0 if deferred else 1), "The push " + ("waits" if deferred else "jumps") + " with " + blocker)
		if not deferred: present(main, host, 39000)
		for frame in 12: tick(main, Vector2.ZERO, Vector2(1, 0))
		check(main.seek_feedback.target_ms > 40000 and host.revisions.size() == (0 if deferred else 1) and (deferred or host.playing.back() == false),
			"A held stick does not scrub with " + blocker)
		tick(main, Vector2.ZERO, Vector2.ZERO)
		check(host.revisions.size() == (1 if deferred else 2) and host.revisions.back()[1] == main.seek_feedback.target_ms, "Release seeks once with " + blocker)
		video.narration.enabled = false; video.listening.enabled = false; video.disc.reset()
	reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = true
	check(video.scrub_live(), "Plain layer playback of a local file scrubs")
	for effect in ["alpha_requested", "depth_requested"]:
		video.set(effect, true)
		check(not video.scrub_live(), "A held stick does not scrub with " + effect)
		video.set(effect, false)
	# HDR to SDR, software decoding, picture-in-picture (the eye buffers) and 2D to 3D jump on the push as well.
	for effect in ["", "depth_requested", "alpha_requested"]:
		reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = false; host.revision_id = 8
		if not effect.is_empty(): video.set(effect, true)
		var push: bool = effect != "alpha_requested"
		check(video.scrub_push() == push and not video.scrub_live(), "Push without live steps off the layer: " + effect)
		tick(main, Vector2.ZERO, Vector2(1, 0))
		check(host.revisions.size() == (1 if push else 0), "The push " + ("jumps" if push else "waits") + " in the eye buffers: " + effect)
		if push: present(main, host, 39000)
		tick(main, Vector2.ZERO, Vector2.ZERO)
		check(host.revisions.size() == 1 and host.revisions[0][1] == 40000, "A tap stays one seek in the eye buffers: " + effect)
		if not effect.is_empty(): video.set(effect, false)
	reset(main, host); video.cast_token = 5
	check(not video.scrub_push(), "A cast source keeps its one seek on release")
	video.cast_token = 0
	reset(main, host); video.local_uri = "file:///fixture/movie.mp4"; video._layer_session = true; host.revision_id = 8; host.playing.clear()
	tick(main, Vector2.ZERO, Vector2(1, 0)); present(main, host, 39000)
	main.stick_controls.suspend(); main._update_seek_feedback(0)
	check(main.seek_feedback.phase.is_empty() and host.playing.back() == true, "A cancelled hold cannot leave playback paused")
	reset(main, host)
	video.media.playback.details.seekable = "no"
	tick(main, Vector2.ZERO, Vector2(1, 0)); tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.is_empty() and not overlay.visible, "Non-seekable streams do not show a fake seek bar")
	check(Overlay.placement({}) == Vector3(0, -0.28, -1.2), "Immersive HUD occupies lower current view")
	for anchor in [Vector3(0, -0.6, -2), Vector3(10, -20, -2), Vector3(0, 0, 2), Vector3(INF, 0, -1)]:
		var placed := Overlay.placement({"flat_anchor": anchor})
		check(placed.is_finite() and placed.y >= -0.40001 and placed.y <= -0.19999 and absf(placed.x) <= 0.22001, "Flat/oversized/off-view screen feedback stays visible")
	check(Feedback.time(3723000) == "1:02:03" and Feedback.offset(-70000) == "−01:10", "Hour counters and signed minute-second offsets are concise")
	var library := preload("res://scripts/library_menu.gd").new(); root.add_child(library); library.set_process(false)
	main.recent_menu = library; library.section = library.Section.MEDIA_SERVER
	var browser: RefCounted = library.server_browser
	browser.server = {"id": "stills", "provider": "emby"}; browser.view = "picture"
	browser.detail = {"id": "film", "title": "Stills", "images": [{"id": "film", "image_type": "Backdrop", "image_index": 0}, {"id": "film", "image_type": "Backdrop", "image_index": 1}]}
	library.visible = true; library.refresh(); reset(main, host)
	tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(main.seek_feedback.phase == "preview" and browser.gallery.selected_image == 0, "Active video seek takes priority over still navigation")
	tick(main, Vector2.ZERO, Vector2.ZERO)
	check(host.revisions.size() == 1 and host.revisions[0][1] == 40000, "Still viewer submits the original playback seek on release")
	reset(main, host); video.media.state = "paused"; video.requested_play = false
	tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(main.seek_feedback.phase == "preview" and browser.gallery.selected_image == 0, "Pausing a video does not change the stick's owner")
	reset(main, host)
	main.controller_bindings.assign("forward10", Bindings.bind("left_hand", "stick_right"), false, true)
	tick(main, Vector2.RIGHT, Vector2.ZERO)
	check(main.seek_feedback.phase == "preview" and browser.gallery.selected_image == 0, "Custom playback seek also wins over still navigation")
	main.seek_feedback.clear(); main.controller_bindings.restore_all(); main.stick_controls.suspend()
	video.media.state = "closed"; video.local_uri = ""
	tick(main, Vector2.ZERO, Vector2.ZERO); browser.gallery.stick_at = 0
	tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(browser.gallery.selected_image == 1 and main.seek_feedback.phase.is_empty(), "Without a video session the right stick switches stills")
	browser.gallery.stick_at = 0; tick(main, Vector2.LEFT, Vector2.ZERO)
	check(browser.gallery.selected_image == 0, "Without a video session the left stick also switches stills")
	reset(main, host); library._drag = {"hand": "right_hand"}
	tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(main.seek_feedback.phase.is_empty() and browser.gallery.selected_image == 0, "Pointer capture blocks both competing actions")
	library._drag.clear(); browser.view = "detail"; browser.capabilities = {"artwork": true}; library.refresh()
	tick(main, Vector2.ZERO, Vector2.ZERO); tick(main, Vector2.ZERO, Vector2.RIGHT)
	check(main.seek_feedback.phase.is_empty(), "Ordinary media-library pages retain playback shortcut isolation")
	main.recent_menu = null; library.free()
	video.changed.disconnect(main._on_video_changed); video.seek_presented.disconnect(main._on_stick_seek_presented)
	video._binding.ticket.clear(); video.platform = null
	DirAccess.remove_absolute(main.settings_path)
	camera.free(); menu.free(); main.free(); video.free()
	for failure in failures: push_error(failure)
	print("Seek feedback checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
