extends RefCounted
## Session-only adapter. Unlocked input takes the existing paths unchanged.
const Hand := preload("res://scripts/hand_pointer.gd")
const Gesture := preload("res://scripts/hand_lock_gesture.gd")
const GazeUnlock := preload("res://scripts/hand_lock_gaze.gd")
const Indicator := preload("res://scripts/hand_lock_indicator.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const HANDS := ["left_hand", "right_hand"]
enum Source { NONE, BARE, CONTROLLER, UNKNOWN }
var host: Node
## Video, browser and PC sessions each keep their own choice.
var locks := {}
var locked: bool:
	get: return not locks.is_empty()
var recovery := Gesture.new()
## Takes the place of the raised hand's recovery once the eyes point (gaze_pinch.gd).
var gaze_recovery := GazeUnlock.new()
var indicator: Node3D
var panel_capture := {}
var release_guards := {}
var _blocked := {}
## Hands raised when the lock engaged; they must leave the recovery region before offering a target.
var _settling := {}
var _raised := 0.0
var _sources := {}
var _known_bare := {}

func _init(owner: Node) -> void: host = owner

func setup() -> void:
	indicator = Indicator.new(); indicator.name = "HandUnlock"
	host.add_child(indicator)
	if host.menu_composition: host.menu_composition.register_companion(indicator)
	connect_browser()

func connect_browser() -> void:
	var browser := _browser()
	if browser: browser.hand_lock_requested.connect(func(): set_locked(not effective()))

func _browser() -> RefCounted: return host.recent_menu.web_browser if host.recent_menu else null

func context() -> bool:
	if host.photo_active or host.video == null or host.video.local_uri.is_empty(): return false
	if host.puzzle_game and host.puzzle_game.active: return false
	if host.player_menu and host.player_menu.has_expanded_library(): return false
	var menu: Node3D = host._active_menu()
	return menu == null or menu == host.player_menu or menu == host.vr_passthrough_menu

## Which lock the current view answers to. A browser over a loaded video never takes the video's.
func scope() -> String:
	if host.pc_desktop and host.pc_desktop.active: return "pc"
	var browser := _browser()
	if browser and browser.active():
		var menu: Node3D = host._active_menu()
		return "browser" if menu != null and (menu == browser.input_host() or menu == host.vr_passthrough_menu) else ""
	return "video" if context() else ""

func effective() -> bool: return not locks.is_empty() and locks.has(scope())

## Profiles name an action route, not necessarily the physical device behind it.
static func classify(optical: bool, controller_skeleton: bool, meta: bool, hand_profile: bool, physical_pose: bool, previous_hand: bool) -> Source:
	if controller_skeleton: return Source.CONTROLLER
	if optical or meta: return Source.BARE
	if physical_pose and not hand_profile: return Source.CONTROLLER
	if previous_hand: return Source.UNKNOWN
	if physical_pose: return Source.CONTROLLER
	return Source.NONE

func source(hand: String) -> Source:
	if hand not in HANDS: return Source.NONE
	var joints: XRHandTracker = host._hand_tracker(hand)
	var action: XRPositionalTracker = host._hand_action_tracker(hand)
	var controller_skeleton := joints != null and joints.has_tracking_data and joints.hand_tracking_source == XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	var profile_hand := Hand.is_hand_profile(action)
	var physical := action != null and action.has_pose("aim") and action.get_pose("aim").has_tracking_data
	var meta: XRPositionalTracker = host._meta_aim_tracker(hand)
	var meta_active := meta != null and meta.has_pose("default") and meta.get_pose("default").has_tracking_data
	var previous: bool = _known_bare.get(hand, false)
	# A valid controller route wins over an inactive/stale Meta tracker, not over optical hands.
	var kind := classify(Hand.is_optical(joints), controller_skeleton, meta_active and not (physical and not profile_hand), profile_hand, physical, previous)
	# Where the eyes point, a hand the runtime tracks without joints (low in the lap) is still a hand.
	# Taken for a controller it would lock with one click, with no hold.
	if kind == Source.CONTROLLER and profile_hand and not controller_skeleton and host.gaze_pinch.owns_hands(): kind = Source.UNKNOWN
	if kind == Source.BARE: _known_bare[hand] = true
	elif kind == Source.CONTROLLER: _known_bare.erase(hand)
	return kind

func bare(hand: String) -> bool: return source(hand) in [Source.BARE, Source.UNKNOWN]

func blocked(hand: String) -> bool:
	if hand not in HANDS: return false
	if release_guards.has(hand) and source(hand) != Source.CONTROLLER: return true
	return effective() and bare(hand)

func watch_allowed() -> bool:
	return not recovery.holding and not gaze_recovery.holding and panel_capture.is_empty()

func _cancel_input(hand: String) -> void:
	# Opt-in cancellation: existing release/save semantics remain unchanged elsewhere.
	host._cinema_move_hands.erase(hand)
	for key in host._controller_consumed.keys():
		if str(key).begins_with(hand + "/"): host._controller_consumed.erase(key)
	if host.player_menu: host.player_menu.cancel_for_hand_lock(hand)
	if host.cinema_environment and host.cinema_environment.has_method("cancel_for_hand_lock"):
		host.cinema_environment.cancel_for_hand_lock(hand)
	if host._grab.get("hand", "") == hand and not host._grab.has("rotate"):
		host._grab = {}
		if host._viewer(): host._viewer().set_corner_hover(-1)
	host._cancel_pointer(hand)
	if host.pc_desktop and host.pc_desktop.active: host.pc_desktop.cancel_pointer(hand)
	var browser := _browser()
	if browser and browser.active(): browser.input_host().cancel_pointer(hand)

func sync_context() -> void:
	# Remember positively observed hands before a later lock/tracking dropout.
	for hand in HANDS: source(hand)
	# A new connection or browser must start with usable hands.
	if locks.has("pc") and not (host.pc_desktop and host.pc_desktop.active):
		locks.erase("pc")
		cancel_candidates()
	if locks.has("browser") and not (_browser() and _browser().opened):
		locks.erase("browser"); _show_locks()
		cancel_candidates()
	if not locked and release_guards.is_empty() and panel_capture.is_empty(): return
	for hand in HANDS:
		var stopped := blocked(hand)
		if stopped and not _blocked.get(hand, false): _cancel_input(hand)
		_blocked[hand] = stopped
	if not host._input_focused() or scope().is_empty():
		cancel_candidates()

func cancel_candidates() -> void:
	if not panel_capture.is_empty(): release_guards[panel_capture.hand] = true
	recovery.reset(); gaze_recovery.reset(); panel_capture.clear()
	if is_instance_valid(indicator): indicator.visible = false
	_show_progress(0.0)

func _show_progress(value: float) -> void:
	if host.player_menu: host.player_menu.set_hand_lock_progress(value if scope() == "video" else 0.0)
	if host.pc_desktop: host.pc_desktop.set_hand_lock_progress(value if scope() == "pc" else 0.0)
	var browser := _browser()
	if browser:
		for window in browser.windows.values():
			if window.effect_controls: window.effect_controls.set_hand_lock_progress(value if panel_capture.get("window", 0) == window.window_id else 0.0)

func _show_locks() -> void:
	var browser := _browser()
	if browser: browser.hand_locked = locks.has("browser")

func set_locked(value: bool, origin: String = "controller") -> void:
	var where := scope()
	if value:
		if where.is_empty() or locks.has(where): return
		locks[where] = true
	elif where.is_empty():
		if locks.is_empty(): return
		locks.clear()
	elif not locks.erase(where): return
	_show_locks()
	cancel_candidates()
	_settling.clear()
	for hand in HANDS:
		if bare(hand):
			release_guards[hand] = true
			if value: _settling[hand] = true
			_cancel_input(hand)
	# Preserve the current wrist hold until its finger leaves; other changes cancel it.
	if host.wrist_watch and origin != "watch": host.wrist_watch.logic._reset()
	if where == "pc":
		host.pc_desktop.hand_lock_changed(value and origin != "controller")
	elif where == "browser":
		# As below: bare hands could not close an open popup or leave the region selection.
		if value and origin != "controller":
			for window in _browser().windows.values(): window.close_popups()
	elif host.player_menu:
		# Bare hands cannot close the controls once locked, so no submenu may stay open.
		# Locked hands were cancelled above; dismiss() keeps its ordinary close semantics otherwise.
		if value and origin != "controller" and host.player_menu.visible: host.player_menu.dismiss()
		host.player_menu.refresh_values()
		host.player_menu.refresh_hand_lock_icon(locks.has("video"))
	# Locked by hand where the eyes point: the mark shows at once how to undo it.
	if value and origin != "controller" and host.gaze_pinch.owns_hands() and host.xr_camera:
		gaze_recovery.offer(host.gaze_pinch.ray, host.xr_camera.global_transform, XRServer.world_scale)
	Log.record("viewing_hand_lock", {"locked": value, "origin": origin, "scope": where, "gaze": host.gaze_pinch.owns_hands()})

## Where this hand points. A held gaze pinch keeps its ray where it closed; for the lock the eyes
## themselves have to stay.
func _aim(hand: String) -> Variant:
	if host.gaze_pinch.drives(hand): return host.gaze_pinch.ray
	return host.hand_pointers[hand].ray if host.hand_pointers.has(hand) else null

## PICO's click can report a pinch from a hand at rest; the joints, when there are any, show it open.
func _fingers_open(hand: String) -> bool:
	if not host.gaze_pinch.drives(hand): return false
	var ratio := Hand.pinch_ratio(host._hand_tracker(hand))
	return is_finite(ratio) and ratio > host.gaze_pinch.SYSTEM_JOINT_LIMIT

## The browser window whose footer lock this hand's ray is on; 0 for none.
func _page_hit(hand: String) -> int:
	if not host.hand_pointers.has(hand) or scope() != "browser": return 0
	var ray: Variant = _aim(hand)
	var hit: Dictionary = _browser().input_host().ray_hit(ray[0], ray[1]) if ray != null else {}
	if not hit.get("footer", false): return 0
	var id := int(hit.get("window", 0))
	return id if int(hit.target) == _browser().windows[id].effect_controls.HAND_LOCK else 0

func _panel_hit(hand: String) -> bool:
	if host.pc_desktop and host.pc_desktop.active:
		var pc: Node3D = host.pc_desktop
		if not pc.visible or pc.state != "controls": return false
		var aim: Variant = _aim(hand)
		return aim != null and int(pc.ray_hit(aim[0], aim[1]).get("target", -1)) == pc.HAND_LOCK
	if _page_hit(hand) > 0: return true
	if not host.player_menu or not host.player_menu.visible: return false
	var ray: Variant = _aim(hand)
	return ray != null and int(host.player_menu.ray_hit(ray[0], ray[1]).get("target", -1)) == host.player_menu.HAND_LOCK and context()

func press(action: String, hand: String) -> bool:
	if blocked(hand): return true
	if action != "trigger_click" or effective() or not bare(hand) or not _panel_hit(hand): return false
	if panel_capture.is_empty(): panel_capture = {"hand": hand, "elapsed": 0.0, "scope": scope(), "window": _page_hit(hand), "off": 0.0}
	return true

func release(hand: String) -> bool:
	if blocked(hand): return true
	if panel_capture.get("hand", "") != hand: return false
	panel_capture.clear()
	_show_progress(0.0)
	return true

func _sample(hand: String, inputs: Dictionary) -> Dictionary:
	var input: Dictionary = inputs.get(hand, {})
	var pointer: RefCounted = host.hand_pointers.get(hand)
	var ray: Variant = pointer.ray if pointer else null
	var point: Variant = input.get("position")
	if point == null and ray != null: point = ray[0]
	var system := false
	var meta: XRPositionalTracker = host._meta_aim_tracker(hand)
	if meta: system = meta.get_input("system_gesture") == true or meta.get_input("menu_gesture") == true
	return {"hand": hand, "tracked": input.get("tracked", false) and input.get("sample_valid", true) and source(hand) == Source.BARE,
		"point": point, "ray": ray, "down": input.get("down", false), "blocked": system}

## Called with raw, already recognized input before ANY ordinary hand dispatch.
func filter(inputs: Dictionary, delta: float) -> Dictionary:
	if not locked and release_guards.is_empty() and panel_capture.is_empty(): return inputs
	var result := inputs.duplicate()
	var consumed := {}
	for hand in HANDS:
		var kind := source(hand)
		if OS.is_debug_build() and kind != _sources.get(hand, Source.NONE):
			_sources[hand] = kind
			Log.record("hand_lock_source", {"hand": hand, "kind": kind, "locked": locked, "viewing": not scope().is_empty()})
		if release_guards.has(hand):
			var raw: Dictionary = inputs.get(hand, {})
			if kind == Source.CONTROLLER: release_guards.erase(hand)
			else:
				consumed[hand] = true
				if raw.get("tracked", false) and raw.get("sample_valid", true) and not raw.get("down", false): release_guards.erase(hand)
	if not panel_capture.is_empty():
		var hand: String = panel_capture.hand
		var raw: Dictionary = inputs.get(hand, {})
		consumed[hand] = true
		var on: bool = scope() == panel_capture.scope and _panel_hit(hand) and _page_hit(hand) == int(panel_capture.window) and not _fingers_open(hand)
		# The eyes blink and shake: a moment off the button only stops the count.
		panel_capture.off = 0.0 if on else panel_capture.off + clampf(delta, 0.0, 0.05)
		var left: bool = not on and panel_capture.off >= (GazeUnlock.GRACE if host.gaze_pinch.drives(hand) else 0.0)
		if not host._input_focused() or left or not raw.get("tracked", false) or not raw.get("sample_valid", true) or not raw.get("down", false):
			panel_capture.clear()
			release_guards[hand] = true
			_show_progress(0.0)
		elif on:
			panel_capture.elapsed += clampf(delta, 0.0, 0.05)
			_show_progress(minf(1.0, panel_capture.elapsed / Gesture.HOLD))
			if panel_capture.elapsed >= Gesture.HOLD: set_locked(true, "panel")
	if effective() and host._input_focused() and host.xr_camera and host._head_tracked():
		var watch_busy: bool = host.wrist_watch != null and host.wrist_watch.owns_tip()
		var watch_shown: bool = host.wrist_watch != null and host.wrist_watch.visible and host._watch_enabled()
		var head: Transform3D = host.xr_camera.global_transform
		for hand in _settling.keys():
			var rest := _sample(hand, inputs)
			if not (rest.tracked and rest.point is Vector3 and Gesture.eligible(rest.point, head, XRServer.world_scale)):
				_settling.erase(hand)
		var candidate := recovery.hand
		if host.gaze_pinch.owns_hands():
			if _gaze_unlock(inputs, head, watch_busy, watch_shown, delta):
				for hand in inputs: consumed[hand] = true
			return _pass(inputs, result, consumed)
		if watch_busy: recovery.reset(); candidate = ""
		elif candidate.is_empty():
			for hand in ["right_hand", "left_hand"]:
				if (hand == "left_hand" and watch_shown) or _settling.has(hand): continue
				var sample := _sample(hand, inputs)
				if sample.tracked and sample.point is Vector3 and not sample.blocked \
					and Gesture.eligible(sample.point, host.xr_camera.global_transform, XRServer.world_scale):
					candidate = hand; break
		if not candidate.is_empty() and not (candidate == "left_hand" and watch_shown):
			var sample := _sample(candidate, inputs)
			if recovery.update(sample, host.xr_camera.global_transform, XRServer.world_scale, delta):
				set_locked(false, "gesture"); consumed[candidate] = true
			if is_instance_valid(indicator): indicator.sync(recovery, sample.ray, XRServer.world_scale)
		else:
			recovery.reset()
			if is_instance_valid(indicator): indicator.visible = false
	else:
		recovery.reset(); gaze_recovery.reset()
		if is_instance_valid(indicator): indicator.visible = false
	return _pass(inputs, result, consumed)

func _pass(inputs: Dictionary, result: Dictionary, consumed: Dictionary) -> Dictionary:
	for hand in inputs:
		if consumed.has(hand) or blocked(hand): result.erase(hand)
	return result

## The eyes' way back (hand_lock_gaze.gd). A raised hand brings the mark up as well, as it does elsewhere.
func _gaze_unlock(inputs: Dictionary, head: Transform3D, watch_busy: bool, watch_shown: bool, delta: float) -> bool:
	recovery.reset()
	var ray: Variant = host.gaze_pinch.ray
	var scale := XRServer.world_scale
	var unlocked := false
	if watch_busy: gaze_recovery.reset()
	else:
		var pinches := {}
		var raised := false
		for hand in HANDS:
			var input: Dictionary = inputs.get(hand, {})
			# A pinch still held from locking is not a new one.
			if input.get("source", "") != "hand" or not bare(hand) or release_guards.has(hand): continue
			pinches[hand] = input.get("tracked", false) and input.get("down", false) and (gaze_recovery.holding or not _fingers_open(hand))
			var point: Variant = input.get("position")
			if point is Vector3 and not _settling.has(hand) and not (hand == "left_hand" and watch_shown) and Gesture.eligible(point, head, scale): raised = true
		_raised = _raised + clampf(delta, 0.0, 0.05) if raised else 0.0
		if _raised >= Gesture.DWELL: gaze_recovery.offer(ray, head, scale)
		unlocked = gaze_recovery.update(ray, pinches, head, scale, delta)
		if unlocked: set_locked(false, "gaze")
	if is_instance_valid(indicator): indicator.sync(gaze_recovery, ray, scale, true)
	return unlocked
