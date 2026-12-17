extends Node3D
## In-scene tool. The palette and the brush have separate input routes. A press
## keeps its original owner until release, including when it leaves the panel.
const DoodlePanel := preload("res://scripts/toolbox/doodle_panel.gd")
const ShaderWarmup := preload("res://scripts/shader_warmup.gd")
const HandPointer := preload("res://scripts/hand_pointer.gd")
const TRIGGER_ON := .12
const TRIGGER_OFF := .06
const PRESSURE_SECONDS := .025
const ROLE_DELAY := .4
const HANDS := ["left_hand", "right_hand"]
const DISCARD := "Could not save draft. Close again to discard changes."
var panel := DoodlePanel.new()
var grab := preload("res://scripts/toolbox/doodle_grab.gd").new()
var guides := preload("res://scripts/toolbox/doodle_guides.gd").new()
var canvas := preload("res://scripts/toolbox/doodle_canvas.gd").new()
var store := preload("res://scripts/toolbox/doodle_store.gd").new()
var space: RefCounted
var output: RefCounted
var app: Node
var active := false
var music_open := false
var sample_source: Callable
var head_provider: Callable
var wrist := "left_hand"
var pen := "right_hand"
var _preferred_pen := "right_hand"
var _solo := ""
var _parked := ""
var _pending_solo := ""
var _pending_seconds := 0.
var _stick_toggle := false
var picking := false
var _home := Transform3D.IDENTITY
var _stick_latched := true
var _from_scene := false
var _restore_eyes := false
var _tips := {}
var _draft := {}
var _music := {}
var _status := ""
var _owner := ""
var _source := ""
var _gesture := ""
var _last := Vector3.ZERO
var _last_frame := Transform3D.IDENTITY
var _menus := {}
var _dirty := false
var _center := Vector3.ZERO
var _was_ready := false
var _could_place := false
var _could_move := false
var _saving_failed := false
var _stick_edit := false
var _brush_samples: Node3D
var _brushes_ready := false
var _interruptions := {}
var _trigger_armed := false
var _pressure := -1.0

func setup(player: Node) -> void:
	app = player
	head_provider = app._head_pose
	space = preload("res://scripts/toolbox/doodle_space.gd").new(app)
	output = preload("res://scripts/toolbox/doodle_output.gd").new(app, store)
	output.finished.connect(_finished)
	add_child(canvas)
	add_child(guides)
	add_child(panel)
	panel.action.connect(_action)
	panel.dismiss()
	for hand in HANDS:
		var tip := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radial_segments = 12
		sphere.rings = 6
		tip.mesh = sphere
		tip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		tip.material_override = mat
		add_child(tip)
		_tips[hand] = tip
		tip.hide()
	hide()

func begin(from_scene: bool) -> void:
	_from_scene = from_scene
	_interruptions.clear()
	_pressure = -1.0
	space.reset()
	space.sync()
	canvas.reset()
	grab.clear()
	guides.hide()
	_preferred_pen = "left_hand" if app.settings.get_value("drawing","left_handed",false) else "right_hand"
	_parked = ""
	_set_roles("")
	picking = false
	canvas.mirror = false
	canvas.straight = false
	canvas.brush = "round"
	canvas.diameter = DoodlePanel.DIAMETERS[1]
	canvas.color = DoodlePanel.COLORS[0]
	output.changed()
	_dirty = false
	_stick_edit = false
	_status = ""
	_music = app.background_audio.snapshot()
	_draft = store.read()
	if _draft.has("error"):
		_status = _draft.error
		_draft = {}
	active = true
	_restore_eyes = app.gaze_pinch.choose(false, false)
	if _restore_eyes: _reset_aim()
	show()
	canvas.hide()
	# GL compiles on the first draw in the eye buffer. Even with a disk
	# cache, draw once per player lifetime before accepting the first stroke.
	if not _brushes_ready and ShaderWarmup.instance != null:
		_brush_samples = canvas.brush_samples()
		add_child(_brush_samples)
		_brush_samples.global_transform = app.xr_camera.global_transform.translated_local(Vector3(0, 0, -.6))
		ShaderWarmup.cover(_brush_samples, "doodle", true)
		return
	_open_panel()

func _open_panel() -> void:
	for hand in HANDS:
		app.hand_pointers[hand].allow_quick_pinch = _quick_stroke.bind(hand)
	_set_roles(_single_controller())
	panel.open(_state())
	panel.tick(head_provider.call(), 0, _wrist_pose(wrist))

func _discard_samples() -> void:
	if _brush_samples:
		_brush_samples.hide()
		_brush_samples.queue_free()
		_brush_samples = null

func _other(hand: String) -> String:
	return "right_hand" if hand == "left_hand" else "left_hand"

func _controller_tracked(hand: String) -> bool:
	if app.hand_lock.blocked(hand): return false
	if sample_source.is_valid(): return sample_source.call(hand).get("source") == "controller"
	return not app._hand_ray(hand) and app._controller_ray(hand) != null and app._controller_allowed(hand)

## Only an actual controller takes the temporary pen. A tracked bare hand can
## still provide its usual pen or wrist in mixed input, even with its arm down.
func _single_controller() -> String:
	var left := _controller_tracked("left_hand")
	var right := _controller_tracked("right_hand")
	if not _parked.is_empty():
		if left and right and not app.controller_presence.engaged(_parked): return _other(_parked)
		_parked = ""
	if left and right: return ""
	if not left and not right:
		# Losing both poses momentarily says nothing about handedness.
		return "" if app._hand_ray("left_hand") or app._hand_ray("right_hand") else _solo
	var only := "left_hand" if left else "right_hand"
	var other := _other(only)
	if sample_source.is_valid():
		if sample_source.call(other).get("source") == "hand": return ""
	elif app._hand_ray(other) and not app.hand_lock.blocked(other):
		if other == _preferred_pen:
			if app._prop_touch(other, true) != null: return ""
		elif app._prop_hand_pose(other) != null: return ""
	return only

func _set_roles(solo: String) -> void:
	_solo = solo
	_pending_solo = solo
	_pending_seconds = 0.
	pen = _preferred_pen if solo.is_empty() else solo
	wrist = _other(pen)
	var tracker: XRPositionalTracker = app._hand_action_tracker(pen)
	_stick_toggle = not solo.is_empty() and tracker != null and tracker.get_tracker_profile() not in ["", HandPointer.SIMPLE_PROFILE]
	_stick_latched = true
	_trigger_armed = false

func _update_roles(delta: float) -> void:
	var next := _single_controller()
	if next != _pending_solo:
		_pending_solo = next
		_pending_seconds = 0.
	if next == _solo: return
	_pending_seconds += minf(delta, .05)
	if _pending_seconds < ROLE_DELAY or grab.active() or not _owner.is_empty(): return
	# Never transfer a captured press to a different panel or start a stroke
	# from the trigger that selected a tool. A missing device may never release.
	if _menus.has(pen) and app._ray(pen) == null: cancel(pen)
	if not _menus.is_empty(): return
	_set_roles(next)
	panel.sync(_state())

func toggle_palette(hand: String) -> void:
	if not active or music_open or _brush_samples or not _tracked(): return
	if grab.active() or not _owner.is_empty() or not _menus.is_empty() or app._trigger_held(hand): return
	var head: Variant = head_provider.call()
	if head == null: return
	if _solo.is_empty():
		# A controller on a desk may continue reporting valid poses. Only an
		# explicit stick press parks it. Motion or input brings it back.
		var other := _other(hand)
		if not _controller_tracked(hand) or not _controller_tracked(other) or app.controller_presence.engaged(other): return
		_parked = other
		_set_roles(hand)
		panel.sync(_state())
	if hand == _solo: panel.toggle_floating(head)

func _wrist_pose(hand: String) -> Variant:
	if not _solo.is_empty(): return null
	if app.hand_lock.blocked(hand) or not _tracked(): return null
	if sample_source.is_valid(): return sample_source.call(hand).get("pose")
	if app._hand_ray(hand): return app._prop_hand_pose(hand)
	if not app._controller_allowed(hand): return null
	var pose: Variant = app.scene_props.grip_pose(hand) if app.scene_props else null
	if pose == null and app._controller_ray(hand) != null:
		pose = app._move_pose(hand)
	return pose if pose is Transform3D and pose.is_finite() else null

## Drop the entering pinch, its cached eye ray and any hover. A hand must
## open before it can start a line after switching to joint tracking.
func _reset_aim() -> void:
	app.RayMenuScript.eye_rays.clear()
	for hand in HANDS:
		app.hand_pointers[hand].update({}, 0)
		app._head_rays[hand] = false
	app._refresh_session_controls()

func _state() -> Dictionary:
	_was_ready = space.ready
	_could_place = space.can_place()
	_could_move = space.can_move()
	_saving_failed = store.failed
	var message := _status
	if message.is_empty():
		if store.failed: message = "Draft could not be saved"
		elif not space.ready: message = "Waiting for scene"
		elif canvas.near_limit() and not canvas.limit_reached(): message = "Drawing is nearly full"
	return {"brush":canvas.brush, "color":canvas.color, "diameter":canvas.diameter,
		"wrist":wrist, "floating":not _solo.is_empty(), "stick_toggle":_stick_toggle,
		"straight":canvas.straight, "mirror":canvas.mirror, "picking":picking,
		"scale":snappedf(space.world().basis.get_scale().x / XRServer.world_scale, .01),
		"undo":canvas.can_undo(), "redo":canvas.can_redo(), "empty":canvas.is_empty(),
		"triangles":canvas.triangles(), "limit":canvas.limit_reached(), "draft":not _draft.is_empty(),
		"can_place":_could_place, "can_move":_could_move, "adjusting":space.adjusting,
		"moving":space.moving, "flying":space.fly(), "busy":output.busy, "music":_music, "status":message}

func refresh_music() -> void:
	if not active or music_open: return
	_music = app.background_audio.snapshot()
	panel.sync(_state())

func _save_draft() -> void:
	if not _dirty: return
	_dirty = false
	if canvas.is_empty():
		store.save({"empty":true})
	else:
		store.save({"data":canvas.snapshot(), "place":space.key, "local":space.local,
			"brush":canvas.brush, "color":canvas.color, "diameter":canvas.diameter})

func _resume() -> void:
	if _draft.is_empty(): return
	var head: Variant = head_provider.call()
	if head == null or space.sync().is_empty() or not space.ready:
		panel.open(_state())
		return
	var last := _draft
	_draft = {}
	if not canvas.restore(last.data):
		_status = "Could not open draft"
		return
	if last.get("color") in DoodlePanel.COLORS: canvas.color = last.color
	if last.get("brush") in DoodlePanel.BRUSHES: canvas.brush = last.brush
	if last.get("diameter") in DoodlePanel.DIAMETERS: canvas.diameter = last.diameter
	_measure()
	if last.place == space.key: space.local = last.local
	else: space.bring(head, _center)
	_home = space.local
	canvas.global_transform = space.world()
	canvas.show()

func _measure() -> void:
	var box: AABB = canvas.bounds()
	_center = box.get_center()
	guides.set_bounds(box)

func _edited() -> void:
	output.changed()
	_measure()
	if canvas.is_empty():
		space.adjusting = false
		picking = false
	_dirty = true
	_save_draft()
	panel.sync(_state())

func _action(command: String, value: Variant) -> void:
	if not active or output.busy: return
	if not _owner.is_empty() or grab.active(): return
	if command == "close":
		_close(false)
		return
	_status = ""
	if command in ["brush", "color", "move", "adjust", "new", "mirror", "straight"]:
		picking = false
	match command:
		"swap":
			if not _solo.is_empty(): return
			_preferred_pen = wrist
			_set_roles("")
			app.settings.set_value("drawing", "left_handed", pen == "left_hand")
			app.settings.save(app.settings_path)
			panel.clear_pointer_visuals()
		"straight": canvas.straight = not canvas.straight
		"mirror":
			var head: Variant = head_provider.call()
			if head == null: return
			canvas.mirror = not canvas.mirror
			if canvas.mirror: canvas.mirror_plane = guides.set_mirror(head, space.world())
		"pick": picking = not picking and not canvas.is_empty()
		"brush": canvas.brush = value
		"color": canvas.color = value
		"diameter": canvas.diameter = value
		"undo", "redo", "new":
			if command == "new":
				_draft = {}
				space.reset()
				space.sync()
				canvas.reset()
				canvas.mirror = false
				canvas.straight = false
			elif command == "undo": canvas.undo()
			else: canvas.redo()
			_edited()
			return
		"resume": _resume()
		"move":
			if space.moving: space.stop_motion()
			elif not space.start_motion(): _status = "Could not switch to movement"
		"adjust":
			space.stop_motion()
			space.adjusting = not space.adjusting and not canvas.is_empty() and space.ready
			_save_draft()
		"bring", "larger", "smaller", "reset_pose":
			var head: Variant = head_provider.call()
			if not space.adjusting or not space.ready or head == null: return
			if command == "reset_pose": space.local = _home
			elif command == "bring":
				var target: Vector3 = head.origin - head.basis.z * (.6 * XRServer.world_scale)
				space.local.origin = space.frame.affine_inverse() * target - space.local.basis * _center
			else: space.resize(_center, 1.25 if command == "larger" else .8)
			_dirty = true
			_save_draft()
		"music_toggle": app.background_audio.toggle_pause()
		"music":
			suspend()
			music_open = true
			panel.dismiss()
			app._show_music_management(false)
			return
		"save", "place", "export":
			if canvas.is_empty() or (command == "place" and not space.can_place()): return
			_save_draft()
			_status = "Saving…"
			output.start(command, bool(value), canvas, space)
	if active: panel.sync(_state())

func _finished(message: String, placed: bool) -> void:
	if not active: return
	if placed:
		_close(true)
		return
	_status = message
	panel.sync(_state())

func back() -> void:
	if _brush_samples:
		_close(false)
		return
	if grab.active():
		_end_grab()
		return
	if picking and not music_open and not panel.blocked():
		picking = false
		panel.sync(_state())
		return
	if not _owner.is_empty():
		cancel(_owner)
		return
	if not music_open:
		panel.request_close()
	elif app._audio_import_pending:
		if app.recent_menu.audio_import_mode: app.recent_menu._restore_audio_import_context()
		if app._audio_file_dialog: app._audio_file_dialog.hide()
		app._on_audio_import_cancelled()
	else:
		app._close_music_menu()

func return_from_music() -> void:
	music_open = false
	app.recent_menu.dismiss()
	_music = app.background_audio.snapshot()
	panel.open(_state())
	panel.tick(head_provider.call(), 0, _wrist_pose(wrist))

func _close(placed: bool) -> void:
	suspend()
	if not store.flush() and not placed and _status != DISCARD:
		_status = DISCARD
		_dirty = true
		panel.sync(_state())
		panel.show_floating()
		return
	active = false
	_discard_samples()
	if not _interruptions.is_empty(): DiagnosticLog.record("doodle_input", _interruptions)
	for hand in HANDS:
		app.hand_pointers[hand].allow_quick_pinch = Callable()
	if _restore_eyes:
		_restore_eyes = false
		app.gaze_pinch.choose(true, false)
		_reset_aim()
	space.reset()
	panel.dismiss()
	canvas.reset()
	_draft = {}
	hide()
	app.stick_controls.suspend()
	app.immersive_sticks.suspend()
	if placed:
		app.scene_decor.set_decorating(true)
	elif app._cinema_seat_return() and app.room_scene_allows() and app._cinema_request_interaction("move"):
		# Resume at the current spot after stick recentering. Either menu
		# would take the sticks away and hide the return-to-seat control.
		return
	elif _from_scene:
		app.scenery.open()
	else:
		app._show_full_library()

func _exit_tree() -> void:
	if active:
		if _gesture == "draw":
			canvas.end_stroke()
			_dirty = true
		_save_draft()
		active = false
	store.flush()
	if output: output.poll(true)

## The menu ray can come from the hand, a mouse or a controller. Ink always
## needs a separately tracked midpoint or a physical controller pose.
func _sample(hand: String) -> Dictionary:
	if app.hand_lock.blocked(hand): return {}
	if sample_source.is_valid(): return sample_source.call(hand)
	var bare: bool = app.hand_pointers[hand].source == "hand"
	if bare:
		var point: Variant = app._prop_touch(hand, true)
		if not point is Vector3 or not point.is_finite(): return {}
		var wrist: Variant = app._prop_hand_pose(hand)
		var basis: Basis = wrist.basis.orthonormalized() if wrist is Transform3D else Basis.IDENTITY
		return {"source":"hand", "pose":Transform3D(basis, point)}
	if app._controller_ray(hand) == null: return {}
	var pose: Variant = app._move_pose(hand)
	if not pose is Transform3D or not pose.is_finite(): return {}
	pose.basis = pose.basis.orthonormalized()
	pose.origin -= pose.basis.z * (.05 * XRServer.world_scale)
	return {"source":"controller", "pose":pose}

func _over(ray: Variant) -> bool:
	return panel.presented() and ray != null and not panel.pointer_hit(ray[0], ray[1]).is_empty()

func _tracked() -> bool:
	return app._input_focused() and not app._background_app_paused

func allows_motion() -> bool:
	return _tracked() and space.moving and not music_open and not panel.blocked() and _menus.is_empty() and space.can_move()

func _can_edit() -> bool:
	return active and not _brush_samples and _tracked() and not music_open and not panel.blocked() and not output.busy \
		and not space.moving and _menus.is_empty() and _owner.is_empty() and space.ready

func _quick_stroke(ray: Array, hand: String) -> bool:
	return hand == pen and _can_edit() and not space.adjusting and not grab.active() and not picking \
		and canvas.brush != "eraser" and not app.hand_lock.blocked(hand) and app._active_menu() == panel and not _over(ray)

func shortcut(hand: String) -> void:
	if _can_edit() and not grab.active() and not space.adjusting:
		if hand == pen and canvas.can_undo(): _action("undo", null)
		elif hand == wrist and canvas.can_redo(): _action("redo", null)

func _brush_size() -> void:
	var stick: Vector2 = app._stick(app.right_controller if pen == "right_hand" else app.left_controller)
	if not stick.is_finite() or stick.length() < .25:
		_stick_latched = false
	elif not _stick_latched and absf(stick.x) > .65 and absf(stick.x) > absf(stick.y):
		_stick_latched = true
		var index := DoodlePanel.DIAMETERS.find(canvas.diameter)
		_action("diameter", DoodlePanel.DIAMETERS[clampi(index + (1 if stick.x > 0 else -1), 0, DoodlePanel.DIAMETERS.size()-1)])

func _hold_pose(hand: String, input: String) -> Variant:
	# Never substitute aim for grip or identity for a lost wrist rotation:
	# changing the frame under a held drawing turns it around the hand.
	if input == "grip":
		if app.hand_lock.blocked(hand) or app._hand_ray(hand) or not app._controller_allowed(hand): return null
		if sample_source.is_valid(): return sample_source.call(hand).get("pose")
		return app.scene_props.grip_pose(hand) if app.scene_props else null
	if input == "hand" and not sample_source.is_valid() and app._prop_hand_pose(hand) == null: return null
	var sample := _sample(hand)
	return sample.pose if sample.get("source") == input else null

## Controller grips can always pick up the work, just like a model.
## In Adjust, triggers and bare pinches also grab, including the palette hand.
func grip(hand: String, input: String = "grip") -> void:
	if not _can_edit() or canvas.is_empty() or app._external_press or head_provider.call() == null: return
	var at: Variant = _hold_pose(hand, input)
	if not at is Transform3D: return
	grab.begin(hand, input, at, space)
	panel.clear_pointer_visuals()

func _end_grab() -> void:
	grab.clear()
	_save_draft()
	panel.sync(_state())

func release_grip(hand: String, button := true) -> void:
	if not grab.held.has(hand): return
	if button != (grab.held[hand].input == "grip"): return
	grab.release(hand, space)
	if not grab.active(): _end_grab()

## Keep only counts. Never write a log on a drawing frame or record poses.
func _interrupted(reason: String) -> void:
	_interruptions[reason] = int(_interruptions.get(reason, 0)) + 1

## The runtime converts trigger/value to trigger_click at its own threshold.
## Only ink uses the earlier analogue edge. Menus, tools and hands keep clicks.
func _travel(hand: String) -> float:
	if sample_source.is_valid(): return -1.0
	var tracker: XRPositionalTracker = app._hand_action_tracker(hand)
	if not tracker or HandPointer.is_hand_profile(tracker, true): return -1.0
	var value: Variant = tracker.get_input("trigger")
	return clampf(value,0,1) if value is float and is_finite(value) else -1.0

func _poll_trigger(sample: Dictionary) -> void:
	var travel := _travel(pen)
	if travel <= TRIGGER_OFF:
		_trigger_armed = travel >= 0.0 and not app._trigger_held(pen)
		return
	if not _trigger_armed or travel < TRIGGER_ON: return
	# A squeeze starting on the palette, in a grab or without tracking
	# cannot become a stroke just by moving away while still squeezing.
	if sample.get("source") == "controller" and not app._trigger_held(pen) and not picking and canvas.brush != "eraser" \
			and _can_edit() and app._active_menu() == panel and not app.controller_bindings.blocked[pen].has("trigger_click"):
		press(pen)
	_trigger_armed = false

func press(hand: String, optical: bool = false) -> void:
	if not active or _brush_samples or not _tracked() or not _owner.is_empty() or _menus.has(hand): return
	var menu: Node3D = app._active_menu()
	if not menu: return
	if music_open or menu != panel:
		_menus[hand] = menu
		app._update_menu_pointer(hand,true)
		return
	if hand == pen and not grab.active() and _over(app._ray(hand)):
		_menus[hand] = menu
		app._update_menu_pointer(hand,true)
		return
	if space.adjusting:
		grip(hand, "hand" if optical else "controller")
		return
	if hand != pen or grab.active(): return
	if not _menus.is_empty() or panel.blocked() or app._external_press or output.busy: return
	var head: Variant = head_provider.call()
	if head == null or space.sync().is_empty() or not space.ready:
		_interrupted("space_unavailable")
		return
	var sample := _sample(hand)
	if sample.is_empty() or optical != (sample.source == "hand"):
		_interrupted("missing_fingers" if optical else "missing_controller")
		return
	var pose: Transform3D = sample.pose
	if space.moving:
		if not space.can_move(): return
		if not space.fly() and not app._cinema_pointer_press(hand): return
		_gesture = "move"
	elif picking:
		var match_ink: Dictionary = canvas.swatch_at(canvas.to_local(pose.origin))
		if match_ink.is_empty(): return
		canvas.brush = match_ink.brush
		canvas.diameter = match_ink.diameter
		if canvas.brush not in ["ribbon","stars"]: canvas.color = match_ink.color
		picking = false
		panel.sync(_state())
		return
	else:
		var travel := _travel(hand) if not optical and canvas.brush != "eraser" else -1.0
		var analog := travel >= TRIGGER_ON
		if analog and not _trigger_armed: return
		var width := maxf(canvas.Ink.MIN_WIDTH, travel) if analog else 1.0
		if canvas.is_empty() and not canvas.can_redo():
			if canvas.brush == "eraser": return
			var axis: Transform3D = space.world() * guides.mirror_pose
			space.start(head, pose.origin)
			_home = space.local
			if canvas.mirror: canvas.mirror_plane = guides.anchor_mirror(axis, space.world())
		canvas.global_transform = space.world()
		canvas.show()
		canvas.star_basis = (canvas.global_basis.inverse() * head.basis).orthonormalized()
		var point := canvas.to_local(pose.origin)
		if canvas.brush == "eraser" and not canvas.can_erase(point): return
		if not canvas.begin_stroke(point, width):
			_interrupted("limit" if canvas.limit_reached() else "invalid_start")
			panel.sync(_state())
			return
		_pressure = width if analog else -1.0
		_trigger_armed = false
		_gesture = "draw"
		panel.tuck_floating()
		_status = ""
	_owner = hand
	_source = sample.source
	_last = pose.origin
	_last_frame = space.frame
	panel.clear_pointer_visuals()

func _continue(sample: Dictionary, delta: float) -> void:
	if _gesture == "move":
		if sample.get("source") != _source or not space.moving: cancel(_owner)
		return
	if sample.get("source") != _source or not space.frame.is_equal_approx(_last_frame):
		_interrupted("tracking_lost" if sample.get("source") != _source else "space_changed")
		cancel(_owner)
		return
	var pose: Transform3D = sample.pose
	if pose.origin.distance_to(_last) > .25 * XRServer.world_scale:
		_interrupted("tracking_jump")
		cancel(_owner)
		return
	_last = pose.origin
	if _gesture == "draw":
		if _pressure >= 0.0:
			var travel := _travel(_owner)
			if travel < 0.0:
				cancel(_owner)
				return
			var target := maxf(canvas.Ink.MIN_WIDTH, travel)
			_pressure = lerpf(_pressure, target, 1.0-exp(-delta/PRESSURE_SECONDS))
			if absf(_pressure-target) < .005 or travel <= TRIGGER_OFF: _pressure = target
			canvas.extend_stroke(canvas.to_local(_last), _pressure)
			if travel <= TRIGGER_OFF: release(_owner)
		else:
			canvas.extend_stroke(canvas.to_local(_last))

func release(hand: String, cancelled: bool = false) -> void:
	release_grip(hand, false)
	if _menus.has(hand):
		var menu: Node3D = _menus[hand]
		_menus.erase(hand)
		if not is_instance_valid(menu): return
		if cancelled or menu != app._active_menu():
			menu.cancel_pointer(hand)
		elif menu.has_method("release_pointer"):
			var ray: Variant = app._ray(hand)
			menu.release_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.ZERO, ray != null)
		return
	if _owner != hand or hand.is_empty(): return
	# trigger_click can release halfway through a taper.
	if not cancelled and _pressure >= 0.0:
		var travel := _travel(hand)
		if travel > TRIGGER_OFF: return
		_trigger_armed = travel >= 0.0 and not app._trigger_held(hand)
	var gesture := _gesture
	_pressure = -1.0
	_owner = ""
	_source = ""
	_gesture = ""
	if gesture == "draw":
		canvas.end_stroke()
		_edited()
	elif gesture == "move":
		if cancelled or _over(app._ray(hand)) or not space.can_move(): space.pause()
		else: app._cinema_pointer_release(hand)

func cancel(hand: String) -> void:
	release_grip(hand)
	release(hand,true)

func suspend() -> void:
	_pending_seconds = 0.
	_trigger_armed = false
	guides.hide()
	for hand in HANDS:
		cancel(hand)
		_tips[hand].hide()
	panel.clear_pointer_visuals()
	panel.tick(null, 0, null, true)
	space.pause()
	_save_draft()

func _tip(hand: String, sample: Dictionary) -> void:
	var tip: MeshInstance3D = _tips[hand]
	tip.visible = not sample.is_empty()
	if sample.is_empty(): return
	var point: Vector3 = sample.pose.origin
	var size := canvas.diameter * (XRServer.world_scale if canvas.is_empty() else canvas.global_basis.get_scale().x)
	if _pressure >= 0.0: size *= _pressure
	var tint := canvas.color
	match canvas.brush:
		"stars": tint = Color("ffca42")
		"ribbon": tint = Color.WHITE
		"eraser":
			tint = Color("ff5078") if canvas.can_erase(canvas.to_local(point)) else Color.WHITE
			size = maxf(.012 * XRServer.world_scale, size)
	if picking:
		var ink: Dictionary = canvas.swatch_at(canvas.to_local(point))
		tint = ink.get("color", Color("8593a8"))
		size = (.018 if not ink.is_empty() else .009) * XRServer.world_scale
	tip.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * size), point)
	tip.material_override.albedo_color = tint
	if app.hand_marks.has(hand): app.hand_marks[hand].hide()

func _music_tick(delta: float) -> void:
	for hand in HANDS:
		_tips[hand].hide()
		app._update_menu_pointer(hand)
	var menu: Node3D = app._active_menu()
	if menu and menu.has_method("stick_scroll"):
		var left: Vector2 = app._stick(app.left_controller)
		var right: Vector2 = app._stick(app.right_controller)
		menu.stick_scroll(left.y if absf(left.y) > absf(right.y) else right.y, delta)

func tick(delta: float) -> void:
	if _brush_samples:
		if ShaderWarmup.covering(_brush_samples): return
		_discard_samples()
		_brushes_ready = true
		_open_panel()
	store.poll()
	var current: String = space.sync()
	if not space.ready:
		output.invalidate_place()
		if _was_ready: suspend()
		if not current.is_empty(): _status = "Scene changed. Your draft is safe."
	elif _status == "Scene changed. Your draft is safe.": _status = ""
	output.poll()
	if not active: return
	var head: Variant = head_provider.call() if _tracked() else null
	if head == null:
		suspend()
		return
	canvas.visible = space.ready
	if space.ready: canvas.global_transform = space.world()
	if music_open:
		_music_tick(delta)
		return
	if grab.active():
		var before: Transform3D = space.local
		grab.follow(space, _hold_pose)
		if not before.is_equal_approx(space.local): _dirty = true
		if not grab.active(): _end_grab()
	_update_roles(delta)
	var busy := grab.active() or not _owner.is_empty()
	panel.tick(head, delta, _wrist_pose(wrist), busy)
	if _was_ready != space.ready or _could_place != space.can_place() or _could_move != space.can_move() or _saving_failed != store.failed:
		panel.sync(_state())
	var hover := not busy and _over(app._ray(pen))
	if panel.presented() and (hover or _menus.has(pen)):
		app._update_menu_pointer(pen)
	else:
		panel.update_pointer(pen, Vector3.ZERO, Vector3.ZERO, false)
	var ink: bool = space.ready and not panel.blocked() and not space.moving and not space.adjusting and not grab.active() and _menus.is_empty()
	var sample := _sample(pen) if pen == _owner or (ink and not hover) else {}
	if pen == _owner: _continue(sample, delta)
	else: _poll_trigger(sample)
	_tips[wrist].hide()
	_tip(pen, sample if ink else {})
	if ink and not hover and _owner.is_empty() and not picking:
		_brush_size()
	else: _stick_latched = true
	if space.moving:
		if hover and _owner.is_empty(): space.pause()
		else: space.move(delta, _gesture == "move")
		if not space.moving: panel.sync(_state())
	elif space.adjusting and space.ready:
		var holding: String = grab.held.keys()[0] if grab.active() else ""
		var changing: bool = _menus.is_empty() and grab.held.size() < 2 and space.sticks(holding,head,_center,delta)
		if changing: _dirty = true
		elif _stick_edit:
			_save_draft()
			panel.sync(_state())
		_stick_edit = changing
	if space.ready: canvas.global_transform = space.world()
	guides.visible = space.ready and not space.moving and not panel.blocked() and not picking \
		and (space.adjusting or grab.active() or canvas.mirror)
	if guides.visible: guides.update_guides(canvas, _tips[pen], space.adjusting or grab.active())
