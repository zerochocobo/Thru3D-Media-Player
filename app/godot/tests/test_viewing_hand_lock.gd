extends SceneTree
const Main := preload("res://scripts/main.gd")
const Lock := preload("res://scripts/viewing_hand_lock.gd")
const Gesture := preload("res://scripts/hand_lock_gesture.gd")
const GazeUnlock := preload("res://scripts/hand_lock_gaze.gd")
const GazePinch := preload("res://scripts/gaze_pinch.gd")
const Watch := preload("res://scripts/wrist_watch_logic.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Hand := preload("res://scripts/hand_pointer.gd")
const Library := preload("res://scripts/library_menu.gd")
const BrowserFixture := preload("res://tests/test_web_browser_panel.gd")
var checks := 0
var failures: Array[String] = []

class Harness extends Main:
	var focus := true
	var force_action_route := false
	var polled_sticks := []
	var test_menu: Node3D
	func _input_focused() -> bool: return focus
	func _head_tracked() -> bool: return true
	func _active_menu() -> Node3D: return test_menu if test_menu else (player_menu if player_menu and player_menu.visible else null)
	func _vr_passthrough_active() -> bool: return false
	func _controller_allowed(hand: String) -> bool: return force_action_route or super(hand)
	func _media_move_anchor(_viewer: Node3D, _ray: Variant) -> Variant: return null
	func _process_stick_input(left: Vector2, right: Vector2, _delta: float) -> String:
		polled_sticks = [left, right]; return ""

class Pip extends RefCounted:
	var cancels := 0
	var movement := {"capture": {}}
	func cancel_pointer(_hand: String) -> void: cancels += 1
	func active() -> bool: return false
	func release(_hand: String, _ray: Variant = null) -> bool: return false

class Cinema extends RefCounted:
	func active(_viewer: Node) -> bool: return false
	func show_guide(_viewer: Node, _head: Variant, _shown: bool) -> void: pass

class Beach extends Node3D:
	var discarded := false
	var ends := 0
	func end_screen_preview(commit: bool) -> bool: discarded = not commit; return false
	func show_screen_marks(_marks: Dictionary) -> void: pass
	func set_scene_highlight(_body: bool, _control: bool) -> void: pass
	func end_drag() -> void: ends += 1
	func release_firework(_hand: String) -> void: pass

class Viewer extends Node3D:
	var local_uri := "content://test/hand-lock"
	var media := {"state": "playing", "session_id": 1}
	var geometry := 1
	var pip := Pip.new()
	var disc := {"menu_session": false}
	var cinema := Cinema.new()
	var plays := 0
	var seeks := 0
	func corner_at(_origin: Vector3, _direction: Vector3) -> int: return -1
	func set_corner_hover(_corner: int) -> void: pass
	func toggle_play() -> void: plays += 1
	func seek_absolute(_position: int) -> void: seeks += 1

## Godot leaves a new tracker's joint flags uninitialised; random ones read as a tracked pinch point.
static func hand_tracker() -> XRHandTracker:
	var tracker := XRHandTracker.new()
	for joint in XRHandTracker.HAND_JOINT_MAX: tracker.set_hand_joint_flags(joint, 0)
	return tracker

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

func sample(g: RefCounted, down: bool = false, hand: String = "right_hand") -> Dictionary:
	var point := Vector3(0.2 if hand == "right_hand" else -0.2, 0.04, -0.35)
	var target: Vector3 = g.target.origin if g.shown else Vector3(0.16, 0.03, -0.58)
	return {"hand": hand, "tracked": true, "point": point, "ray": [point, (target - point).normalized()], "down": down}

func advance(g: RefCounted, down: bool, frames: int, hand: String = "right_hand") -> bool:
	var unlocked := false
	for i in frames: unlocked = g.update(sample(g, down, hand), Transform3D.IDENTITY, 1.0, 0.02) or unlocked
	return unlocked

## Same synthetic joint geometry as test_hand_pointer.gd, using the production pivot.
func joint_frame(main: Node, tracker: XRHandTracker, target: Vector3, ratio: float, count: int) -> void:
	var head: Transform3D = main.xr_camera.global_transform
	var knuckle := head.origin.lerp(target, 0.3)
	for i in 12:
		var pivot := Hand.ray_pivot("right_hand", head, knuckle, 1)
		knuckle = pivot + (target - pivot).normalized() * 0.4
	var center := knuckle - Vector3(0, 0, 0.07)
	var index := center + Vector3(0.035 * ratio, 0, 0)
	var points := [center - Vector3(0.035 * ratio, 0, 0), index, knuckle, knuckle.lerp(index, 0.36), knuckle.lerp(index, 0.7)]
	for i in Hand.JOINTS.size():
		tracker.set_hand_joint_flags(Hand.JOINTS[i], Hand.POSITION_FLAGS)
		tracker.set_hand_joint_transform(Hand.JOINTS[i], Transform3D(Basis.IDENTITY, points[i]))
	for i in count: main._update_hand_input(0.02)

func gesture_cases() -> void:
	var g := Gesture.new()
	advance(g, true, 100)
	check(g.shown and not g.armed and g.progress == 0, "Pre-existing held pinch cannot arm or unlock")
	advance(g, false, 1)
	check(g.armed, "Target-visible open sample arms recovery")
	advance(g, true, 55)
	check(g.complete and g.progress == 1, "New held pinch completes but still waits for release")
	check(advance(g, false, 1) and not g.shown, "Valid release completes recovery and hides target")
	check(not advance(g, false, 1), "Completion cannot repeat")
	g.reset(); advance(g, false, 10)
	check(not g.shown, "Quick pass cannot show target")
	g.reset()
	var mouth := {"hand": "right_hand", "tracked": true, "point": Vector3(0, -0.16, -0.30), "ray": [Vector3.ZERO, Vector3.FORWARD], "down": false}
	for i in 80: g.update(mouth, Transform3D.IDENTITY, 1, 0.02)
	check(not g.shown, "Stable mouth-region hand still cannot show target")
	for point in [Vector3(0.01, 0, -0.1), Vector3(0.6, 0, -0.4), Vector3(0, 0, 0.2)]:
		check(not Gesture.eligible(point, Transform3D.IDENTITY, 1), "Near head / out of field / behind head rejected")
	var reclined := Transform3D(Basis(Vector3.RIGHT, PI / 3), Vector3(2, 1, 3))
	check(Gesture.eligible(reclined * Vector3(0.2, 0.04, -0.35), reclined, 1), "Eligibility works when reclined")
	check(Gesture.eligible(Vector3(0.4, 0.08, -0.7), Transform3D.IDENTITY, 2), "Eligibility respects XR world scale")
	for fault in ["tracked", "blocked", "off_target", "switch_hand"]:
		g.reset(); advance(g, false, 25); advance(g, true, 55)
		var s := sample(g, true)
		if fault == "tracked": s.tracked = false
		elif fault == "blocked": s.blocked = true
		elif fault == "off_target": s.ray[1] = Vector3.RIGHT
		else: s.hand = "left_hand"
		check(not g.update(s, Transform3D.IDENTITY, 1, 0.02) and not g.complete, "Cancel completed hold on " + fault)
		check(not advance(g, false, 1), "Failure is never interpreted as successful release: " + fault)
	g.reset(); advance(g, false, 25, "left_hand"); advance(g, true, 55, "left_hand")
	check(advance(g, false, 1, "left_hand"), "Left hand can recover independently")
	check(Lock.classify(true, false, false, true, false, true) == Lock.Source.BARE, "Optical hands gate native action profiles")
	check(Lock.classify(false, true, false, true, true, true) == Lock.Source.CONTROLLER, "Controller skeleton through hand profile remains controller")
	check(Lock.classify(false, false, false, true, true, true) == Lock.Source.UNKNOWN, "No optical data is not proof of a controller")
	check(Lock.classify(false, false, false, true, true, false) == Lock.Source.CONTROLLER, "Hand interaction profile alone never identifies a bare hand")
	check(Lock.classify(false, false, true, false, false, true) == Lock.Source.BARE, "Dedicated native hand aim survives missing joints")
	check(Lock.classify(false, false, false, false, true, true) == Lock.Source.CONTROLLER, "Positive controller route replaces stale hand state")

func wrist_cases() -> void:
	var w := Watch.new()
	# Exercise the existing near-touch detector with a fixed expanded disc.
	w.phase = Watch.Phase.EXPANDED; w.tip_valid = true
	w.media = {"has_video": true, "hand_lock_available": true, "hand_locked": false}
	var point := Watch.button_position("hand_lock")
	var events: Array[Dictionary] = []
	w.tip_local = Vector3(point.x, point.y, 0.045); w._update_expanded(0.02, events)
	w.tip_local.z = 0.005; w._update_expanded(0.02, events)
	for i in 55: w._update_expanded(0.02, events)
	check(events.size() == 1 and events[0] == {"op": "hand_lock", "locked": true}, "Wrist long press locks once")
	w.media.hand_locked = true
	for i in 100: w._update_expanded(0.02, events)
	check(events.size() == 1, "Same prolonged touch never unlocks after locking")
	w.tip_local.z = 0.045; w._update_expanded(0.02, events); w._update_expanded(0.02, events)
	w.tip_local.z = 0.005; w._update_expanded(0.02, events)
	for i in 55: w._update_expanded(0.02, events)
	check(events.size() == 1 and w.hand_lock_progress == 1, "Wrist unlock waits for lift")
	w.tip_local.z = 0.045; w._update_expanded(0.02, events)
	check(events.size() == 2 and not events[1].locked, "Wrist lift unlocks exactly once")
	check(w._target(Watch.button_position("play")).is_empty(), "Locked watch has no play target")
	check(w._target(Watch.arc_point(0.5)).is_empty(), "Locked watch has no seek target")
	w._update_expanded(0.02, events); w.tip_local.z = 0.005; w._update_expanded(0.02, events)
	for i in 55: w._update_expanded(0.02, events)
	w.tip_valid = false; w._update_expanded(0.02, events)
	check(events.size() == 2 and w.hand_lock_progress == 0, "Lost finger cannot commit wrist unlock")

func cancellation_cases() -> void:
	var commits := []
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	menu.adjustment_committed.connect(func(): commits.append("adjust"))
	menu.depth_strength_committed.connect(func(): commits.append("depth"))
	menu._adjust_hand = "right_hand"; menu._adjust_target = 1; menu._depth_hand = "right_hand"
	menu._seek_hand = "right_hand"; menu._seek_preview = 8000
	menu.cancel_for_hand_lock("left_hand")
	check(menu._adjust_hand == "right_hand", "Other hand cancellation leaves current controller capture untouched")
	menu.cancel_for_hand_lock("right_hand")
	check(commits.is_empty() and menu._adjust_hand.is_empty() and menu._depth_hand.is_empty() and menu._seek_hand.is_empty(), "Lock cancels sliders/seek without final commit")
	menu.free()
	var scene := preload("res://scripts/environments/private_beach_interaction.gd").new()
	var beach := Beach.new(); scene.beach = beach
	scene.screen_committed.connect(func(_parameters): commits.append("screen"))
	scene.hours_committed.connect(func(_hours): commits.append("hours"))
	scene._scene_hand = "right_hand"; scene._scene_kind = "screen_move"
	scene._capture_hand = "right_hand"; scene._capture = {"kind": "floor"}
	scene.cancel_for_hand_lock("right_hand")
	check(beach.discarded and scene._capture.is_empty() and scene._scene_hand.is_empty() and commits.is_empty(), "Lock discards pending beach screen and teleport commits")
	scene._scene_hand = "right_hand"; scene._scene_kind = "drag"
	scene.cancel_for_hand_lock("right_hand")
	check(beach.ends == 1 and commits.is_empty(), "Lock stops celestial dragging without hours commit")
	scene.free(); beach.free()

func integration_cases() -> void:
	var main := Harness.new()
	var viewer := Viewer.new(); main.video = viewer
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	main.player_menu = menu; main.video_menu = menu
	menu.state_provider = func(): return {"has_video": true, "title": "Lock test", "duration_ms": 10000, "position_ms": 1000, "hand_lock_available": true, "hand_locked": main.hand_lock.locked, "watch_available": true, "watch_enabled": false}
	menu.action_requested.connect(main._on_menu_action)
	menu.toggle(); menu.position = Vector3(0, 1.6, -1)
	main.xr_origin = XROrigin3D.new(); root.add_child(main.xr_origin)
	main.xr_camera = XRCamera3D.new(); main.xr_origin.add_child(main.xr_camera); main.xr_camera.position.y = 1.6
	main.hand_pointers["right_hand"] = preload("res://scripts/hand_pointer.gd").new()
	main.hand_pointers["left_hand"] = preload("res://scripts/hand_pointer.gd").new()
	var optical := hand_tracker(); optical.name = "/user/hand_tracker/right"
	optical.has_tracking_data = true; optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(optical)
	var aim := XRControllerTracker.new(); aim.name = "/user/fbhandaim/right"
	aim.set_input("index_pinch", false); XRServer.add_tracker(aim)
	var button: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.HAND_LOCK)[0]
	var origin: Vector3 = button.node.global_position + Vector3(0, 0, 0.5)
	aim.set_pose("default", Transform3D(Basis.IDENTITY, origin), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 3: main._update_hand_input(0.02)
	check(not main.hand_lock.locked and main._ray("right_hand") != null, "Default input remains available")
	aim.set_input("index_pinch", true)
	for i in 25: main._update_hand_input(0.02)
	check(not main.hand_lock.locked and not main.hand_lock.panel_capture.is_empty(), "Panel pinch is held without immediate toggle")
	aim.set_input("index_pinch", false); main._update_hand_input(0.02)
	check(not main.hand_lock.locked, "Short panel pinch cannot lock")
	main._update_hand_input(0.02)
	aim.set_input("index_pinch", true)
	for i in 60: main._update_hand_input(0.02)
	check(main.hand_lock.locked and not menu.visible, "Production sampler long pinch locks and dismisses controls")
	check(main._ray("right_hand") == null and viewer.pip.cancels > 0, "Lock hides business ray and cancels PiP capture")
	main._apply_watch_action({"op": "play"}); main._apply_watch_action({"op": "seek", "position_ms": 8000})
	check(viewer.plays == 0 and viewer.seeks == 0, "Independent watch path cannot play or seek while locked")
	check(not main._cinema_pointer_press("right_hand") and not main._pip_pointer_press("trigger_click", "right_hand"), "Movement and PiP entry points reject locked hand")
	check(not main._beach_prop_press("right_hand"), "Direct beach entry rejects locked hand")
	main.force_action_route = true
	main._on_controller_button("ax_button", "right_hand")
	check(main.controller_bindings.down.right_hand.is_empty(), "Native action callback cannot bypass lock into controller bindings")
	main.force_action_route = false
	main._process_sticks(Vector2.UP, Vector2.UP, 0.02)
	check(main.polled_sticks == [Vector2.UP, Vector2.ZERO], "Synthetic stick on locked hand is suppressed without stopping the other controller")
	main._on_pointer_button("menu_button", "right_hand")
	check(not menu.visible, "Menu action cannot reopen locked controls")
	main.settings.set_value("watch", "enabled", false)
	main.wrist_watch = preload("res://scripts/wrist_watch.gd").new(); root.add_child(main.wrist_watch)
	main._update_wrist_watch(0.02)
	check(not main.wrist_watch.visible, "Hidden watch stays hidden under lock")
	# The hand that just locked is still raised in front; it must not be offered an unlock target.
	aim.set_input("index_pinch", false)
	for i in 40: main._update_hand_input(0.02)
	check(main.hand_lock.locked and not main.hand_lock.recovery.shown, "Locking hand cannot raise a recovery target before leaving")
	aim.set_pose("default", Transform3D(Basis.IDENTITY, Vector3(0.1, 1.0, -0.3)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	main._update_hand_input(0.02)
	check(main.hand_lock.locked and not main.hand_lock.recovery.shown, "Lowering the hand stays locked")
	# Full single-hand recovery through production sampling; no valid joint stream is required for Meta aim.
	var p := Vector3(0.2, 1.64, -0.35)
	var target := Vector3(0.16, 1.63, -0.58)
	var pose := Transform3D(Basis.looking_at((target - p).normalized()), p)
	aim.set_pose("default", pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	aim.set_input("index_pinch", false)
	for i in 30: main._update_hand_input(0.02)
	check(main.hand_lock.recovery.shown and main.hand_lock.recovery.armed, "Hidden watch does not disable independent recovery")
	aim.set_input("index_pinch", true)
	for i in 55: main._update_hand_input(0.02)
	check(main.hand_lock.locked and main.hand_lock.recovery.complete, "Production recovery waits for release")
	aim.set_input("index_pinch", false); main._update_hand_input(0.02)
	check(not main.hand_lock.locked and not menu.visible and not main._video_control_tap.size(), "Release recovers without clicking through or opening controls")
	check(not main.settings.get_value("watch", "enabled") and not main.wrist_watch.visible, "Recovery preserves hidden watch preference")
	main.hand_lock.set_locked(true)
	var left := hand_tracker(); left.name = "/user/hand_tracker/left"
	left.has_tracking_data = true; left.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(left)
	main.hand_pointers.left_hand.ray = [Vector3(-0.2, 1.64, -0.35), Vector3.FORWARD]
	var raw := {"left_hand": {"tracked": true, "sample_valid": true, "down": false, "position": Vector3(-0.2, 1.64, -0.35)}}
	main.settings.set_value("watch", "enabled", true); main.wrist_watch.visible = true
	main.hand_lock.recovery.reset()
	for i in 30: main.hand_lock.filter(raw, 0.02)
	check(not main.hand_lock.recovery.shown, "Visible wrist suppresses the left independent target")
	main.wrist_watch.visible = false
	for i in 30: main.hand_lock.filter(raw, 0.02)
	check(main.hand_lock.recovery.shown and main.hand_lock.recovery.hand == "left_hand", "Left independent target returns when wrist is hidden")
	main.hand_lock.recovery.reset(); main.wrist_watch.visible = true
	raw = {"right_hand": {"tracked": true, "sample_valid": true, "down": false, "position": p}}
	for i in 30: main.hand_lock.filter(raw, 0.02)
	check(main.hand_lock.recovery.shown and main.hand_lock.recovery.hand == "right_hand", "Visible wrist leaves right independent recovery available")
	raw.right_hand.sample_valid = false
	main.hand_lock.filter(raw, 0.02)
	check(not main.hand_lock.recovery.shown, "Debounced stale ray cannot continue a recovery candidate")
	main.wrist_watch.visible = false; XRServer.remove_tracker(left)
	main.photo_active = true
	check(not main.hand_lock.effective(), "Photo context is not locked")
	main.photo_active = false
	var library := Node3D.new(); main.test_menu = library
	check(not main.hand_lock.effective(), "Library/browser primary context leaves PiP input available")
	main.test_menu = null; library.free()
	check(main.hand_lock.effective(), "Returning to viewing reapplies session choice")
	main.focus = false; main.hand_lock.sync_context(); main.focus = true
	check(main.hand_lock.locked and not main.hand_lock.recovery.shown, "Focus loss cancels candidate but retains lock")
	viewer.media.state = "paused"
	check(main.hand_lock.effective(), "Paused viewing remains locked")
	viewer.media.state = "buffering"
	check(main.hand_lock.effective(), "Buffering remains locked")
	optical.has_tracking_data = false
	check(main.hand_lock.blocked("right_hand"), "Native hand provider still gated without optical data")
	XRServer.remove_tracker(aim)
	optical.has_tracking_data = true
	main.hand_lock.cancel_candidates(); main.hand_pointers.right_hand = Hand.new()
	joint_frame(main, optical, target, 0.8, 35)
	check(main.hand_pointers.right_hand.provider == "joints" and main.hand_lock.recovery.shown and main.hand_lock.recovery.armed, "Joint-only production sampler can aim and arm recovery")
	joint_frame(main, optical, target, 0.1, 60)
	check(main.hand_lock.locked and main.hand_lock.recovery.complete, "Joint pinch counts hold without clicking content")
	joint_frame(main, optical, target, 0.8, 4)
	check(not main.hand_lock.locked and not menu.visible, "Joint release unlocks without opening controls")
	main.hand_lock.set_locked(true)
	var controller := XRControllerTracker.new(); controller.name = "right_hand"
	controller.set_tracker_profile("/interaction_profiles/ext/hand_interaction_ext")
	controller.set_pose("aim", pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(controller)
	optical.has_tracking_data = true; optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	check(main.hand_lock.source("right_hand") == Lock.Source.CONTROLLER and not main.hand_lock.blocked("right_hand"), "Positive physical controller via hand profile remains usable")
	main._process_sticks(Vector2.ZERO, Vector2.UP, 0.02)
	check(main.polled_sticks == [Vector2.ZERO, Vector2.UP], "Physical controller movement passes while session remains locked")
	menu.visible = true; menu._activate(Menu.HAND_LOCK)
	check(not main.hand_lock.locked and menu.visible, "Controller click unlocks without hiding the control bar")
	menu.section = 1; menu.refresh()
	main._apply_watch_action({"op": "hand_lock", "locked": true})
	check(main.hand_lock.locked and not menu.visible, "Wrist lock closes controls left on a settings page")
	main.hand_lock.set_locked(false)
	check(not main.settings.has_section_key("hand_lock", "locked"), "No persistent lock preference is written")
	var fresh := Harness.new(); check(not fresh.hand_lock.locked, "New app instance starts unlocked"); fresh.free()
	XRServer.remove_tracker(optical); XRServer.remove_tracker(controller)
	main.wrist_watch.free(); main.xr_origin.free(); menu.free(); viewer.free(); main.free()

## The browser footer's lock: hidden-frame placement, bare-hand hold, recovery and its own scope.
func browser_cases() -> void:
	var library := Library.new(); root.add_child(library)
	var platform := BrowserFixture.Platform.new(); library.attach_platform(platform); library.toggle()
	library._activate(Library.NAV_BASE + Library.Section.WEB); library.set_process(false)
	var browser: RefCounted = library.web_browser; browser.open("https://example.com/page"); browser.tick()
	var page: Node3D = browser.windows[1]; page.set_process(false)
	var footer: Node3D = page.effect_controls
	var main := Harness.new(); var viewer := Viewer.new(); main.video = viewer
	main.recent_menu = library; main.test_menu = page
	main.xr_origin = XROrigin3D.new(); root.add_child(main.xr_origin)
	main.xr_camera = XRCamera3D.new(); main.xr_origin.add_child(main.xr_camera); main.xr_camera.position.y = 1.6
	for side in ["left_hand", "right_hand"]: main.hand_pointers[side] = Hand.new()
	main.hand_lock.connect_browser()
	var optical := hand_tracker(); optical.name = "/user/hand_tracker/right"
	optical.has_tracking_data = true; optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(optical)
	var aim := XRControllerTracker.new(); aim.name = "/user/fbhandaim/right"
	aim.set_input("index_pinch", false); XRServer.add_tracker(aim)
	var has_lock := func(): return footer._buttons.any(func(b): return b.target == footer.HAND_LOCK)
	footer.sync(1000); footer.visible = true
	check(not page.chrome_hidden() and has_lock.call(), "The lock is in the bar with the browser frame shown")
	var shown_lock: Dictionary = footer._buttons.filter(func(b): return b.target == footer.HAND_LOCK)[0]
	var shown_frame: Dictionary = footer._buttons.filter(func(b): return b.target == footer.CHROME)[0]
	check(shown_lock.rect.end.x < shown_frame.rect.position.x and footer.reveal_bounds().encloses(shown_lock.rect.grow(-0.001)), "left of the frame button, inside what keeps the bar awake")
	aim.set_pose("default", Transform3D(footer.global_basis.orthonormalized(), shown_lock.node.global_position + footer.global_basis.z.normalized() * 0.4), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 3: main._update_hand_input(0.02)
	aim.set_input("index_pinch", true)
	for i in 60: main._update_hand_input(0.02)
	check(main.hand_lock.effective() and browser.hand_locked and not page.chrome_hidden(), "A held pinch locks the browser with its frame shown")
	aim.set_input("index_pinch", false)
	for i in 3: main._update_hand_input(0.02)
	var frame_events: int = platform.pointers.size()
	var frame_layout: Dictionary = page.page_layout()
	aim.set_pose("default", Transform3D(frame_layout.pose.basis.orthonormalized(), frame_layout.pose * Vector3(0, 0, 0.8)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for down in [true, false]:
		aim.set_input("index_pinch", down)
		for i in 3: main._update_hand_input(0.02)
	check(platform.pointers.size() == frame_events, "and the page under the frame takes no pinch")
	footer.sync(1000); footer._activate(footer.HAND_LOCK)
	check(not main.hand_lock.locked and not browser.hand_locked, "A controller click unlocks it there")
	for i in 3: main._update_hand_input(0.02)
	footer._activate(footer.CHROME); footer.sync(1000); footer.visible = true
	check(page.chrome_hidden() and has_lock.call(), "Hiding the frame keeps the hand lock")
	var button: Dictionary = footer._buttons.filter(func(b): return b.target == footer.HAND_LOCK)[0]
	var frame: Dictionary = footer._buttons.filter(func(b): return b.target == footer.CHROME)[0]
	check(button.rect.end.x < frame.rect.position.x and is_equal_approx(button.rect.get_center().y, frame.rect.get_center().y), "The lock sits left of the frame button")
	check(footer.reveal_bounds().encloses(button.rect.grow(-0.001)), "Pointing at the lock keeps the footer awake")
	var place := Transform3D(footer.global_basis.orthonormalized(), button.node.global_position + footer.global_basis.z.normalized() * 0.4)
	aim.set_pose("default", place, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 3: main._update_hand_input(0.02)
	page.picture_settings = true
	aim.set_input("index_pinch", true)
	for i in 25: main._update_hand_input(0.02)
	check(not main.hand_lock.locked and footer.hand_lock_ring.visible, "Holding the browser lock fills its ring first")
	aim.set_input("index_pinch", false); main._update_hand_input(0.02)
	check(not main.hand_lock.locked and not footer.hand_lock_ring.visible, "A short pinch does not lock the browser")
	main._update_hand_input(0.02); aim.set_input("index_pinch", true)
	for i in 60: main._update_hand_input(0.02)
	check(main.hand_lock.effective() and browser.hand_locked and not page.picture_settings, "A held pinch locks the browser and closes its popup")
	var events: int = platform.pointers.size()
	aim.set_input("index_pinch", false)
	for i in 3: main._update_hand_input(0.02)
	var layout: Dictionary = page.page_layout()
	aim.set_pose("default", Transform3D(layout.pose.basis.orthonormalized(), layout.pose * Vector3(0, 0, 0.8)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for down in [true, false]:
		aim.set_input("index_pinch", down)
		for i in 3: main._update_hand_input(0.02)
	check(main._ray("right_hand") == null and platform.pointers.size() == events, "A locked hand has no ray and cannot click the page")
	check(not main.hand_lock.blocked("left_hand"), "An absent hand or controller is not locked")
	footer.sync(2000)
	footer._activate(footer.CHROME); footer.sync(2000)
	check(has_lock.call() and main.hand_lock.effective(), "Showing the frame keeps the page locked and the lock in reach of a controller")
	footer._activate(footer.HAND_LOCK)
	check(not main.hand_lock.locked and not browser.hand_locked, "A controller click unlocks the browser")
	footer._activate(footer.CHROME); footer.sync(2100); footer._activate(footer.HAND_LOCK)
	check(main.hand_lock.effective(), "A controller click locks the browser")
	aim.set_pose("default", Transform3D(Basis.IDENTITY, Vector3(0.1, 1.0, -0.3)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 3: main._update_hand_input(0.02)
	var p := Vector3(0.2, 1.64, -0.35)
	aim.set_pose("default", Transform3D(Basis.looking_at((Vector3(0.16, 1.63, -0.58) - p).normalized()), p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 30: main._update_hand_input(0.02)
	check(main.hand_lock.recovery.shown and main.hand_lock.recovery.armed, "A raised hand gets the unlock target in the browser")
	aim.set_input("index_pinch", true)
	for i in 55: main._update_hand_input(0.02)
	aim.set_input("index_pinch", false); main._update_hand_input(0.02)
	check(not main.hand_lock.locked and not browser.hand_locked and platform.pointers.size() == events, "The held pinch unlocks the browser without clicking the page")
	aim.set_pose("default", Transform3D(layout.pose.basis.orthonormalized(), layout.pose * Vector3(0, 0, 0.8)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for down in [false, true, false]:
		aim.set_input("index_pinch", down)
		for i in 3: main._update_hand_input(0.02)
	check(platform.pointers.size() > events, "The same pinch clicks the page once unlocked")
	browser.cinema_provider = func(): return {"position":[0,3,-12],"width":10.0,"height":5.625}
	page.set_mode("cinema"); page.refresh()
	page._cinema_hide_at = 0; page._process(0); footer.sync()
	check(page.chrome_hidden() and has_lock.call(), "The idle cinema page offers a lock alongside the restore button")
	footer._activate(footer.HAND_LOCK); footer._activate(footer.CHROME); footer.sync()
	check(main.hand_lock.effective() and has_lock.call() and page.toolbar_shown, "Reopening the near toolbar cannot clear or strand the lock")
	footer._activate(footer.HAND_LOCK)
	check(not browser.hand_locked, "A controller can unlock the projected webpage")
	# Each view keeps its own lock.
	main.test_menu = null; library.visible = false
	main.hand_lock.set_locked(true)
	check(main.hand_lock.effective(), "Watching a video locks as before")
	library.visible = true; main.test_menu = page
	check(not main.hand_lock.effective() and not browser.hand_locked, "A video's lock leaves the browser usable")
	main.hand_lock.set_locked(true); main.test_menu = library
	check(not main.hand_lock.effective(), "A menu over the browser stays usable")
	main.test_menu = page; check(main.hand_lock.effective(), "Back on the page the lock holds")
	browser.close(); main.test_menu = null; main.hand_lock.sync_context()
	check(not browser.hand_locked and main.hand_lock.locks.keys() == ["video"], "Closing the browser forgets its lock only")
	XRServer.remove_tracker(optical); XRServer.remove_tracker(aim)
	main.recent_menu = null; main.xr_origin.free(); viewer.free(); main.free(); library.free(); platform.free()

## The eyes' unlock mark by itself.
func gaze_mark_cases() -> void:
	var g := GazeUnlock.new()
	var ahead := [Vector3.ZERO, Vector3.FORWARD]
	var run := func(ray: Variant, down: bool, frames: int) -> bool:
		var done := false
		for i in frames: done = g.update(ray, {"right_hand": down}, Transform3D.IDENTITY, 1.0, 0.02) or done
		return done
	run.call(ahead, true, 5); run.call(ahead, false, 150)
	check(not g.shown, "One short pinch while locked stays silent")
	run.call(ahead, true, 5); run.call(ahead, false, 10); run.call(ahead, true, 2)
	check(g.shown, "Two pinches bring up the mark")
	var mark := [Vector3.ZERO, g.target.origin.normalized()]
	check(Vector3.FORWARD.angle_to(mark[1]) > GazeUnlock.APART, "The mark comes up away from the eyes")
	var right := g.target
	var yaw := rad_to_deg(atan2(right.origin.x, -right.origin.z))
	var down := rad_to_deg(asin(-right.origin.normalized().y))
	check(yaw >= 25.0 and yaw <= 30.0 and down >= 18.0 and down <= 22.0, "The mark sits below and to the right, clear of centred subtitles")
	check(right.basis.z.is_equal_approx(-right.origin.normalized()), "The ring faces the viewer at its new angle")
	g.offer(mark, Transform3D(Basis(Vector3.UP, 0.3), Vector3.ZERO), 1.0)
	check(g.target.is_equal_approx(right), "A raised hand cannot move a visible mark as the viewer turns towards it")
	check(not run.call(mark, true, 100) and g.progress == 0.0, "The pinch that brought it up cannot unlock")
	run.call(mark, false, 5); run.call(mark, true, 20)
	check(g.holding and g.progress > 0.0, "A new pinch on the mark fills the ring")
	run.call(ahead, true, 5)
	check(g.holding, "A blink keeps the hold")
	run.call(ahead, true, 20)
	check(not g.holding and not run.call(mark, true, 100), "Looking away loses it, and the same pinch cannot resume")
	run.call(mark, false, 5)
	check(not run.call(mark, true, 40) and run.call(mark, true, 15) and not g.shown, "A second on the mark unlocks")
	g.reset(); run.call(ahead, true, 30)
	check(g.shown, "One held pinch brings up the mark too")
	run.call(ahead, false, 210)
	check(not g.shown, "An unused mark goes away")
	var head := Transform3D(Basis.from_euler(Vector3(0.9, -0.5, 0.2)), Vector3(1, 1.6, 2))
	var scale := 1.5
	g.offer([head.origin, head.basis * mark[1]], head, scale)
	var left := head.affine_inverse() * g.target.origin / scale
	check(left.is_equal_approx(Vector3(-right.origin.x, right.origin.y, right.origin.z)), "Looking at the usual spot puts the mark at the lower left, even reclined")
	g.update([head.origin, (g.target.origin - head.origin).normalized()], {"left_hand": false}, head, scale, 0.02)
	check(g.hit, "The alternate mark accepts gaze at its visible centre")
	var edge := g.target * Vector3(0.049 * scale, 0, 0)
	var ray := [head.origin, (edge - head.origin).normalized()]
	g.update(ray, {"left_hand": false}, head, scale, 0.02)
	var indicator := Lock.Indicator.new(); root.add_child(indicator)
	indicator.sync(g, ray, scale, true)
	check(g.hit and indicator.cursor.visible, "The smaller artwork keeps the original five-centimetre aiming radius")
	var small := indicator.icon.global_basis.x.length()
	check(is_equal_approx(small, scale * 0.8) and is_equal_approx(indicator.ring.global_basis.x.length(), small), "Gaze scales down both icon and ring")
	indicator.sync(g, ray, scale)
	check(is_equal_approx(indicator.icon.global_basis.x.length(), scale) and is_equal_approx(indicator.ring.global_basis.x.length(), scale), "Switching back to hand pointing restores the full-size mark")
	indicator.free()

## Space Pro: the eyes aim, the runtime's click pinches, the hands lie in the lap.
func gaze_cases() -> void:
	var library := Library.new(); root.add_child(library)
	var platform := BrowserFixture.Platform.new(); library.attach_platform(platform); library.toggle()
	library._activate(Library.NAV_BASE + Library.Section.WEB); library.set_process(false)
	var browser: RefCounted = library.web_browser; browser.open("https://example.com/page"); browser.tick()
	var page: Node3D = browser.windows[1]; page.set_process(false)
	var footer: Node3D = page.effect_controls
	var main := Harness.new(); var viewer := Viewer.new(); main.video = viewer
	main.recent_menu = library; main.test_menu = page
	main.xr_origin = XROrigin3D.new(); root.add_child(main.xr_origin)
	main.xr_camera = XRCamera3D.new(); main.xr_origin.add_child(main.xr_camera); main.xr_camera.position.y = 1.6
	for side in ["left_hand", "right_hand"]: main.hand_pointers[side] = Hand.new()
	main.hand_lock.connect_browser()
	var indicator := Lock.Indicator.new(); root.add_child(indicator); main.hand_lock.indicator = indicator
	main.gaze_pinch.state = GazePinch.ON; main.gaze_pinch.system_pinch = true
	main.gaze_pinch._minute = GazePinch._fresh_minute()
	var eyes := XRPositionalTracker.new(); eyes.name = GazePinch.TRACKER; eyes.type = XRServer.TRACKER_HEAD
	XRServer.add_tracker(eyes)
	var click := XRControllerTracker.new(); click.name = "right_hand"
	click.set_tracker_profile("/interaction_profiles/ext/hand_interaction_ext")
	click.set_pose("aim", Transform3D(Basis.IDENTITY, Vector3(0.1, 0.8, -0.2)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	click.set_input("trigger_click", false); XRServer.add_tracker(click)
	var look := func(target: Vector3, down: bool, frames: int) -> void:
		var head: Vector3 = main.xr_camera.global_position
		eyes.set_pose("default", Transform3D(Basis.looking_at((target - head).normalized()), head), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		click.set_input("trigger_click", down)
		for i in frames: main._update_hand_input(0.02)
	footer.sync(1000); footer._activate(footer.CHROME); footer.sync(1000); footer.visible = true
	# Focus free region from the lap: pinch on one corner, look at the other, let go.
	var box := func(target: Vector3, down: bool, frames: int) -> void:
		for i in frames:
			look.call(target, down, 1); main._update_menu_pointer("right_hand"); footer.visible = true
	var region: Vector3 = footer._buttons.filter(func(b): return b.target == footer.FOCUS)[0].node.global_position
	box.call(region, false, 5); box.call(region, true, 3); box.call(region, false, 3)
	check(page.selecting, "The eyes and a pinch ask for a focus box")
	var corner: Vector3 = page.page_world_point(Vector2(0.3, 0.3))
	box.call(corner, false, 5); box.call(corner, true, 5); box.call(page.page_world_point(Vector2(0.7, 0.7)), true, 10)
	check(page.selection.has_area() and page.selection.end.x > 0.6, "The box follows the eyes while the pinch is held")
	box.call(page.page_world_point(Vector2(0.7, 0.7)), false, 3)
	check(page.is_focused() and not page.selecting, "Letting go focuses the region with both hands in the lap")
	browser.focus_regions.erase(page.focus_tab()); page.refresh(); footer.sync(1000); footer.visible = true
	box.call(page.page_layout().pose.origin, false, 3)
	var button: Vector3 = footer._buttons.filter(func(b): return b.target == footer.HAND_LOCK)[0].node.global_position
	var layout: Dictionary = page.page_layout()
	var middle: Vector3 = layout.pose.origin
	look.call(middle, false, 5)
	check(main.gaze_pinch.drives("right_hand") and main.hand_lock.source("right_hand") == Lock.Source.UNKNOWN, "A hand without joints is no controller once the eyes point")
	look.call(button, true, 3); look.call(button, false, 5)
	check(not main.hand_lock.locked, "One click on the lock does nothing")
	# The pinch stays closed and its ray frozen on the button, but the eyes have moved on.
	look.call(button, true, 10); look.call(middle, true, 100)
	check(not main.hand_lock.locked and main.hand_lock.panel_capture.is_empty(), "A glance at the lock cannot lock however long the click lasts")
	look.call(middle, false, 5)
	var joints := hand_tracker(); joints.name = "/user/hand_tracker/right"
	joints.has_tracking_data = true; joints.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(joints)
	var fingers := func(ratio: float) -> void:
		var knuckle := Vector3(0.15, 0.8, -0.3); var tip := knuckle + Vector3(0, 0, -0.09)
		var points := [tip + Vector3(0.09 * ratio, 0, 0), tip, knuckle, knuckle.lerp(tip, 0.36), knuckle.lerp(tip, 0.7)]
		for i in Hand.JOINTS.size():
			joints.set_hand_joint_flags(Hand.JOINTS[i], Hand.POSITION_FLAGS)
			joints.set_hand_joint_transform(Hand.JOINTS[i], Transform3D(Basis.IDENTITY, points[i]))
	fingers.call(0.8); look.call(button, false, 5); look.call(button, true, 100)
	check(not main.hand_lock.locked, "A click from a flat hand cannot lock")
	look.call(button, false, 5); fingers.call(0.1); look.call(button, true, 60)
	check(main.hand_lock.effective() and main.hand_lock.gaze_recovery.shown, "A held pinch under steady eyes locks and shows the way back")
	main._update_hand_input(0.02)
	check(indicator.visible and not indicator.line.visible and not indicator.cursor.visible, "The mark shows without a beam from the eyes")
	var mark: Vector3 = main.hand_lock.gaze_recovery.target.origin
	var events: int = platform.pointers.size()
	look.call(mark, true, 100)
	check(main.hand_lock.locked, "The pinch that locked cannot unlock")
	look.call(middle, false, 250)
	check(main.hand_lock.locked and not main.hand_lock.gaze_recovery.shown, "Left alone the mark goes and the lock stays")
	# Hands in the lap, and no joints: two pinches, look at the mark, hold.
	XRServer.remove_tracker(joints)
	for down in [true, false, true, false]: look.call(middle, down, 8)
	check(main.hand_lock.gaze_recovery.shown and platform.pointers.size() == events, "Two pinches from the lap bring up the mark and reach no page")
	mark = main.hand_lock.gaze_recovery.target.origin
	look.call(mark, false, 25); look.call(mark, true, 60)
	check(not main.hand_lock.locked and not browser.hand_locked, "Looking at the mark and holding unlocks without a controller")
	check(not indicator.visible, "The mark goes once unlocked")
	look.call(middle, true, 10)
	check(platform.pointers.size() == events, "The unlocking pinch does not run on into the page")
	click.set_tracker_profile("/interaction_profiles/bytedance/pico4_controller")
	check(main.hand_lock.source("right_hand") == Lock.Source.CONTROLLER, "A real controller is still one")
	browser.close()
	XRServer.remove_tracker(eyes); XRServer.remove_tracker(click)
	indicator.free(); main.recent_menu = null; main.xr_origin.free(); viewer.free(); main.free(); library.free(); platform.free()

class PointingHarness extends Harness:
	var last := {}
	func _input_feedback_visible() -> bool: return true
	func _dispatch_hand_input(inputs: Dictionary, _delta: float = 1.0 / 72.0) -> void: last = inputs

## Read the actual menu beam independently of the ray used for picking.
func check_pico_beam(main: PointingHarness, menu: Node3D, hand: String, midpoint: Vector3) -> Vector3:
	var ray: Array = main._device_ray(hand)
	menu.update_pointer(hand, ray[0], ray[1], true)
	var line: MeshInstance3D = menu._pointer(hand).line
	var mark: MeshInstance3D = main.hand_marks[hand]
	var start := line.to_global(line.material_override.get_shader_parameter("ray_start"))
	check(line.visible and mark.visible and mark.global_position.is_equal_approx(midpoint)
		and start.is_equal_approx(midpoint), hand + " beam and marker meet between the tips")
	check(not ray[0].is_equal_approx(midpoint), hand + " picking stays independent of the tips")
	return line.to_global(line.material_override.get_shader_parameter("ray_end"))

## At this spacing the two shoulder rays are parallel. Keep both index
## knuckles still and turn each wrist independently.
func pico_wrist_cases() -> void:
	# Test the time constant separately from the joint ray's distance-based filter.
	for pair in [[0.5, 0.035], [3.0, 0.0235], [6.0, 0.012]]:
		var yaw := deg_to_rad(pair[0])
		var response := Hand.new()._steer_joints([Vector3.ZERO, Vector3.FORWARD], yaw, 0.014, false)
		var expected := yaw * (1.0 - exp(-0.014 / pair[1]))
		check(is_equal_approx(Vector3.FORWARD.signed_angle_to(response[1], Vector3.UP), expected),
			"Wrist smoothing uses %.1f ms for a %.1f degree error" % [pair[1] * 1000, pair[0]])
	var main := PointingHarness.new()
	main.video = Viewer.new()
	main.xr_origin = XROrigin3D.new(); root.add_child(main.xr_origin)
	main.xr_camera = XRCamera3D.new(); main.xr_origin.add_child(main.xr_camera); main.xr_camera.position.y = 1.6
	var right := hand_tracker(); var left := hand_tracker()
	var wrist := XRHandTracker.HAND_JOINT_WRIST
	var middle := XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL
	for tracker in [right, left]:
		var side := 1 if tracker == right else -1
		tracker.name = "/user/hand_tracker/right" if side == 1 else "/user/hand_tracker/left"
		tracker.has_tracking_data = true; tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
		var base := Vector3(0.0857143 * side, 1.32, -0.4)
		var palm := base + Vector3.RIGHT * 0.018 * side
		var axis := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(30 * side))
		var points := [base + Vector3(-0.05,0,-0.07), base + Vector3(0,0,-0.07), base,
			base + Vector3(0,0,-0.025), base + Vector3(0,0,-0.05), palm, palm - axis * 0.09]
		var joints := Hand.JOINTS + [middle, wrist]
		for i in joints.size():
			tracker.set_hand_joint_flags(joints[i], Hand.POSITION_FLAGS)
			tracker.set_hand_joint_transform(joints[i], Transform3D(Basis.IDENTITY, points[i]))
		XRServer.add_tracker(tracker)
		var hand := "right_hand" if side == 1 else "left_hand"
		main.hand_pointers[hand] = Hand.new()
		var mark := MeshInstance3D.new(); main.xr_origin.add_child(mark); main.hand_marks[hand] = mark
	var pointer: RefCounted = main.hand_pointers.right_hand
	var menu := Main.RayMenuScript.new(); root.add_child(menu); menu.show()
	var midpoint: Vector3 = Hand.pinch_position(right, Transform3D.IDENTITY, 1)
	var left_midpoint: Vector3 = Hand.pinch_position(left, Transform3D.IDENTITY, 1)
	var advance_frames := func(n: int) -> void:
		for i in n: main._update_hand_input(0.014)
	advance_frames.call(3)
	var original: Array = pointer.ray
	check(absf(original[1].x) < 0.001 and Main.PointerRay.hand_starts.is_empty(), "No wrist or beam correction on other platforms")
	main._pico_wrist_aim = true
	advance_frames.call(2)
	check(pointer.ray[1].x < -0.39 and main.hand_pointers.left_hand.ray[1].x > 0.39, "Both wrists turn at least 23 degrees in 28 ms")
	advance_frames.call(30)
	var turned: Array = pointer.ray
	menu.position = turned[0] + turned[1] * 1.2
	menu._button(1, "", Vector2.ZERO, Vector2(0.08, 0.08))
	check_pico_beam(main, menu, "right_hand", midpoint)
	check(menu._hover.right_hand == 1, "The joint ray hits the menu button")
	check_pico_beam(main, menu, "left_hand", left_midpoint)
	main.mouse_pointer.press(main.xr_camera.global_transform); advance_frames.call(1)
	check(Main.PointerRay.hand_starts.is_empty() and not main.hand_marks.right_hand.visible and not main.hand_marks.left_hand.visible,
		"An active mouse hides both hand markers even while joints are tracked")
	main.mouse_pointer.release()
	main.display.preview = false; main._external_used_ms = Time.get_ticks_msec(); advance_frames.call(1)
	check(Main.PointerRay.hand_starts.is_empty() and not main.hand_marks.right_hand.visible and not main.hand_marks.left_hand.visible,
		"Head pointing leaves no hand markers")
	main._external_used_ms = -Main.HEAD_POINTER_IDLE_MS; advance_frames.call(1)
	check_pico_beam(main, menu, "right_hand", midpoint)
	check(turned[0] == original[0] and absf(turned[1].y - original[1].y) < 0.001, "Palm steering preserves beam origin and pitch")
	var rotated := Basis(Vector3.UP, 0.9)
	for tracker: XRHandTracker in [right, left]:
		var side := 1 if tracker == right else -1
		check(is_equal_approx(Hand.wrist_yaw(tracker, rotated, rotated * original[1]), deg_to_rad(27 * side)), "30 degree wrist turn contributes 27 degrees in a rotated XR origin")
		var old := tracker.get_hand_joint_transform(wrist)
		var pose := tracker.get_hand_joint_transform(middle)
		pose.origin += Vector3.BACK.rotated(Vector3.UP, deg_to_rad(60 * side)) * 0.09
		tracker.set_hand_joint_transform(wrist, pose)
		check(is_equal_approx(Hand.wrist_yaw(tracker, Basis.IDENTITY, original[1]), deg_to_rad(45 * side)), "Wrist correction stops at 45 degrees on either side")
		tracker.set_hand_joint_transform(wrist, old)
	right.set_hand_joint_flags(Hand.JOINTS[0], 0); advance_frames.call(2)
	check_pico_beam(main, menu, "right_hand", midpoint)
	right.set_hand_joint_flags(Hand.JOINTS[0], Hand.JOINT_FLAGS); advance_frames.call(1)
	check_pico_beam(main, menu, "right_hand", midpoint)
	check(main.last.right_hand.position == null, "Inferred tips draw the beam without supplying gesture positions")
	right.set_hand_joint_flags(Hand.JOINTS[0], Hand.POSITION_FLAGS)
	left.set_hand_joint_flags(wrist, 0)
	advance_frames.call(12)
	check(main.hand_pointers.left_hand.ray[1].x > 0.39, "Brief wrist loss holds the correction")
	advance_frames.call(35)
	check(absf(main.hand_pointers.left_hand.ray[1].x) < 0.01 and pointer.ray[1].distance_to(turned[1]) < 0.002, "Losing one wrist restores just its shoulder ray")
	right.set_hand_joint_flags(Hand.JOINTS[0], 0); advance_frames.call(18)
	check(pointer.ray == null and not main.hand_marks.right_hand.visible and not Main.PointerRay.hand_starts.has(original[0]),
		"A 252 ms joint gap removes the beam override and marker")
	# Reacquire at a fixed yaw so no residual turn is settling during the pinch.
	right.set_hand_joint_flags(Hand.JOINTS[0], Hand.POSITION_FLAGS); advance_frames.call(2)
	var endpoint := check_pico_beam(main, menu, "right_hand", midpoint)
	var tip := right.get_hand_joint_transform(Hand.JOINTS[1])
	right.set_hand_joint_transform(Hand.JOINTS[0], tip)
	advance_frames.call(2)
	check(main.last.right_hand.pressed and pointer.down, "Wrist steering keeps joint pinch recognition")
	var pressed_end := check_pico_beam(main, menu, "right_hand", tip.origin)
	check(menu._hover.right_hand == 1 and pressed_end.is_equal_approx(endpoint) and pointer.ray[0] == original[0],
		"Pinching moves only the visible start, keeping the button and endpoint")
	right.set_hand_joint_flags(middle, 0); advance_frames.call(25)
	check(pointer.down and pointer.ray[1].distance_to(turned[1]) < 0.002, "Missing palm axis cannot pull a drag sideways")
	right.set_hand_joint_flags(middle, Hand.POSITION_FLAGS); advance_frames.call(2)
	check(pointer.down and pointer.ray[1].distance_to(turned[1]) < 0.002, "The tracked palm resumes the same drag")
	right.set_hand_joint_flags(middle, 0)
	tip.origin.x -= 0.05; right.set_hand_joint_transform(Hand.JOINTS[0], tip)
	advance_frames.call(2)
	check(main.last.right_hand.released and pointer.ray[1].distance_to(turned[1]) < 0.002, "Releasing without a palm axis keeps the target")
	right.set_hand_joint_flags(middle, Hand.POSITION_FLAGS)
	var action := XRControllerTracker.new(); action.name = "right_hand"
	action.set_tracker_profile(Hand.HAND_PROFILES[0]); action.set_input("trigger_click", false)
	action.set_pose("aim", Transform3D(Basis.IDENTITY, original[0]), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(action); advance_frames.call(1)
	check(pointer.provider == "hand_profile" and pointer.ray[1] == Vector3.FORWARD, "A runtime hand aim never receives a wrist correction")
	check_pico_beam(main, menu, "right_hand", midpoint)
	right.has_tracking_data = false; advance_frames.call(1)
	check(pointer.ray[1] == Vector3.FORWARD and not main.hand_marks.right_hand.visible and not Main.PointerRay.hand_starts.has(original[0]),
		"An action-only native aim keeps tracking without a stale fingertip")
	right.has_tracking_data = true
	main.gaze_pinch.state = GazePinch.ON; main.gaze_pinch.system_pinch = true
	main.gaze_pinch._minute = GazePinch._fresh_minute()
	main._switch_gaze_pinch(false, false); advance_frames.call(2)
	check(pointer.space_aim == "native" and pointer.ray[1] == Vector3.FORWARD, "Paused gaze keeps native aim unmodified")
	check_pico_beam(main, menu, "right_hand", midpoint)
	action.invalidate_pose("aim"); advance_frames.call(4)
	check(pointer.provider == "hand_profile" and pointer.ray[1].x < -0.39, "System clicks with a smoothed joint ray still get wrist steering")
	check_pico_beam(main, menu, "right_hand", midpoint)
	main._switch_gaze_pinch(true, false)
	check(Main.PointerRay.hand_starts.is_empty() and not main.hand_marks.right_hand.visible and not pointer.has_beam_tip(),
		"Switching to gaze immediately removes hand feedback")
	main._switch_gaze_pinch(false, false); advance_frames.call(1)
	main._sync_controller_takeover()
	check(Main.PointerRay.hand_starts.is_empty() and not main.hand_marks.right_hand.visible and not main.hand_marks.left_hand.visible,
		"A controller takeover between frames removes both hands' feedback")
	XRServer.remove_tracker(action); XRServer.remove_tracker(left); XRServer.remove_tracker(right)
	main.xr_origin.free(); main.video.free(); main.free(); menu.free()

## Compare identical joints before and after switching to Space Pro hand pointing.
## Read the menu's actual beam endpoints, independently of the ray used to pick.
func space_hand_cases() -> void:
	var main := PointingHarness.new()
	main.video = Viewer.new()
	main.xr_origin = XROrigin3D.new(); root.add_child(main.xr_origin)
	main.xr_camera = XRCamera3D.new(); main.xr_origin.add_child(main.xr_camera); main.xr_camera.position.y = 1.6
	var menu := Main.RayMenuScript.new(); root.add_child(menu); menu.show()
	var optical := hand_tracker(); optical.name = "/user/hand_tracker/right"
	optical.has_tracking_data = true; optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(optical)
	for side in ["left_hand", "right_hand"]: main.hand_pointers[side] = Hand.new()
	var pointer: RefCounted = main.hand_pointers.right_hand
	var mark := MeshInstance3D.new(); main.xr_origin.add_child(mark); main.hand_marks.right_hand = mark
	var target := Vector3(0.3, 1.45, -1.5)
	joint_frame(main, optical, target, 0.8, 3)
	var original: Array = main._device_ray("right_hand")
	var point: Vector3 = Hand.pinch_position(optical, Transform3D.IDENTITY, 1)
	var line: MeshInstance3D = menu._pointer("right_hand").line
	var beam := func() -> Vector3:
		menu.update_move_pointer("right_hand", pointer.ray[0], target, true)
		return line.to_global(line.material_override.get_shader_parameter("ray_start"))
	check(mark.visible and mark.global_position.is_equal_approx(point) and not point.is_equal_approx(original[0]), "Ordinary joint marker is between the tips")
	check(beam.call().is_equal_approx(original[0]), "Other headsets keep the original knuckle beam")
	var end: Vector3 = line.material_override.get_shader_parameter("ray_end")
	var click := XRControllerTracker.new(); click.name = "right_hand"
	click.set_tracker_profile(Hand.HAND_PROFILES[0]); click.set_input("trigger_click", false)
	click.set_pose("aim", main.xr_camera.global_transform, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(click)
	main.gaze_pinch.state = GazePinch.ON; main.gaze_pinch.space_pro = true
	main.gaze_pinch.system_pinch = true; main.gaze_pinch._minute = GazePinch._fresh_minute()
	main._switch_gaze_pinch(false, false)
	main._update_hand_input(0.02)
	check(pointer.provider == "hand_profile" and pointer.space_aim == "near_head" and pointer.ray[0].is_equal_approx(original[0])
		and pointer.ray[1].is_equal_approx(original[1]), "An aim from the head keeps the joint hit ray and PICO click")
	check(mark.visible and mark.global_position.is_equal_approx(point) and beam.call().is_equal_approx(point), "Beam and marker meet between the tips")
	check(line.material_override.get_shader_parameter("ray_end") == end, "Moving the visible start never moves the endpoint")
	click.set_input("trigger_click", true); main._update_hand_input(0.02)
	check(main.last.right_hand.pressed and pointer.down, "PICO can press immediately even with the fingers apart")
	optical.set_hand_joint_flags(Hand.JOINTS[0], 0)
	main._update_hand_input(0.02)
	check(pointer.down and not main.last.right_hand.cancelled and not main.last.right_hand.sample_valid, "A missing thumb does not cancel a drag or count for the lock")
	check(beam.call().is_equal_approx(point) and mark.global_position.is_equal_approx(point), "Brief loss does not snap the beam to the knuckle")
	var knuckle := optical.get_hand_joint_transform(Hand.JOINTS[2])
	knuckle.origin.x += 0.025
	optical.set_hand_joint_transform(Hand.JOINTS[2], knuckle)
	main._update_hand_input(0.02)
	check(pointer.down and pointer.ray[0].x > original[0].x and beam.call().is_equal_approx(mark.global_position), "Drag and marker follow the tracked knuckle during occlusion")
	click.set_input("trigger_click", false); main._update_hand_input(0.02)
	check(main.last.right_hand.released and not pointer.down, "System release is immediate even during occlusion")
	joint_frame(main, optical, target, 0.1, 2)
	check(not pointer.down, "Closed fingers do not override PICO")
	click.set_input("trigger_click", true); main._update_hand_input(0.02)
	optical.set_hand_joint_flags(Hand.JOINTS[1], 0)
	for i in 12: main._update_hand_input(0.02)
	check(pointer.down, "A 240 ms gap keeps capture")
	main._update_hand_input(0.02)
	check(main.last.right_hand.cancelled and pointer.ray == null and not mark.visible, "A longer gap cancels instead of clicking")
	joint_frame(main, optical, target, 0.1, 1)
	check(not pointer.down and not main.last.right_hand.pressed, "No phantom click on reacquisition")
	click.set_input("trigger_click", false); main._update_hand_input(0.02)
	click.set_input("trigger_click", true); main._update_hand_input(0.02)
	optical.set_hand_joint_flags(Hand.JOINTS[2], 0); main._update_hand_input(0.02)
	check(main.last.right_hand.cancelled and pointer.ray == null, "An untracked knuckle cannot keep a system drag alive")
	click.set_input("trigger_click", false)
	joint_frame(main, optical, target, 0.8, 1)
	var inward := Transform3D(Basis(Vector3.UP, deg_to_rad(30)), original[0] + Vector3.FORWARD * 0.02)
	click.set_pose("aim", inward, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	main._update_hand_input(0.02)
	check(pointer.space_aim == "native" and pointer.ray[0].is_equal_approx(inward.origin)
		and pointer.ray[1].is_equal_approx(-inward.basis.z), "A turn of the right wrist aims left without moving the knuckle")
	check(beam.call().is_equal_approx(point) and mark.global_position.is_equal_approx(point), "Native aim still draws from the pinch")
	var left := hand_tracker(); left.name = "/user/hand_tracker/left"
	left.has_tracking_data = true; left.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	for joint in Hand.JOINTS:
		var pose := optical.get_hand_joint_transform(joint); pose.origin.x *= -1
		left.set_hand_joint_transform(joint, pose); left.set_hand_joint_flags(joint, Hand.POSITION_FLAGS)
	var left_action := XRControllerTracker.new(); left_action.name = "left_hand"
	left_action.set_tracker_profile(Hand.HAND_PROFILES[0]); left_action.set_input("trigger_click", false)
	var mirrored := Transform3D(inward.basis.inverse(), inward.origin * Vector3(-1,1,1))
	left_action.set_pose("aim", mirrored, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(left); XRServer.add_tracker(left_action)
	main._update_hand_input(0.02)
	check(main._ray("left_hand")[1].x > 0.49 and main._ray("right_hand")[1].x < -0.49, "Two hand aims can cross")
	XRServer.remove_tracker(left_action); XRServer.remove_tracker(left)
	click.set_input("trigger_click", true); main._update_hand_input(0.02)
	check(main.last.right_hand.pressed and pointer.down, "Native aim keeps the system click")
	click.invalidate_pose("aim"); main._update_hand_input(0.02)
	check(pointer.space_aim == "held" and pointer.down and pointer.ray[1].is_equal_approx(-inward.basis.z), "Brief loss never jumps to joint aim during a drag")
	click.set_input("trigger_click", false); main._update_hand_input(0.02)
	check(main.last.right_hand.released and pointer.ray[0].is_equal_approx(inward.origin), "Release uses the last native aim")
	main._update_hand_input(0.02)
	check(pointer.space_aim == "unavailable" and pointer.ray[0].is_equal_approx(original[0]), "Idle hand falls back when aim disappears")
	click.set_input("trigger_click", true); main._update_hand_input(0.02)
	click.set_pose("aim", inward, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	click.set_input("trigger_click", false); main._update_hand_input(0.02)
	check(main.last.right_hand.released and pointer.ray[0].is_equal_approx(original[0]), "Native recovery cannot move a pending release")
	click.set_input("trigger_click", true); main._update_hand_input(0.02)
	click.invalidate_pose("aim")
	for i in 13: main._update_hand_input(0.02)
	check(main.last.right_hand.cancelled and pointer.ray == null, "Sustained native aim loss cancels the drag")
	click.set_pose("aim", inward, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	main._update_hand_input(0.02)
	check(not pointer.down and not main.last.right_hand.pressed, "Reacquiring native aim cannot click while pinched")
	main._switch_gaze_pinch(true, false)
	check(beam.call().is_equal_approx(inward.origin), "Returning to gaze immediately clears the hand beam override")
	var eyes := XRPositionalTracker.new(); eyes.name = GazePinch.TRACKER; eyes.type = XRServer.TRACKER_HEAD
	eyes.set_pose("default", main.xr_camera.global_transform, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(eyes); click.set_input("trigger_click", false); main._update_hand_input(0.02)
	main._ray("right_hand"); main._aim_menu(menu, "right_hand")
	beam.call()
	check(main.gaze_pinch.drives("right_hand") and pointer.space_aim.is_empty() and pointer.ray[0] == main.xr_camera.global_position and not line.visible, "Gaze still points from the eyes without a beam")
	XRServer.remove_tracker(eyes); XRServer.remove_tracker(click); XRServer.remove_tracker(optical)
	main._update_hand_input(0.02)
	main.xr_origin.free(); main.video.free(); main.free(); menu.free()

func _run() -> void:
	gesture_cases(); wrist_cases(); cancellation_cases(); integration_cases(); browser_cases()
	gaze_mark_cases(); gaze_cases(); space_hand_cases(); pico_wrist_cases()
	for failure in failures: push_error(failure)
	print("Viewing hand lock: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
