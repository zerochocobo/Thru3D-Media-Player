extends SceneTree
const Hand := preload("res://scripts/hand_pointer.gd")
const Main := preload("res://scripts/main.gd")
const Library := preload("res://scripts/library_menu.gd")
const Player := preload("res://scripts/player_menu.gd")
var checks := 0
var failures: Array[String] = []
var picks := 0
var seeks: Array[int] = []

class Catalog extends RefCounted:
	func list_recent() -> Array[Dictionary]:
		var entries: Array[Dictionary] = []
		for i in 40: entries.append({"uri": "content://hand/%d" % i, "title": "Video %d" % i, "position_ms": 0})
		return entries

class Cinema extends RefCounted:
	func active(_viewer: Node) -> bool: return false

class Passthrough extends RefCounted:
	func active() -> bool: return false

class Viewer extends Node3D:
	var local_uri := "content://hand/video"
	var media := {"state": "playing", "session_id": 1}
	var disc := preload("res://scripts/disc_titles.gd").new()
	var cinema := Cinema.new()
	var vr_passthrough := Passthrough.new()
	var geometry := 1
	var centered_with_head := false
	var view_camera: XRCamera3D
	var turned := Vector2.ZERO
	var panel := Node3D.new()
	func _init() -> void: panel.visible = false; add_child(panel)
	func corner_at(_origin: Vector3, _direction: Vector3) -> int: return -1
	func set_corner_hover(_corner: int) -> void: pass
	func manual_portrait_pose() -> void: pass
	func turn_view(yaw: float, pitch: float) -> void: turned += Vector2(yaw, pitch)

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func sample(ratio: float) -> Dictionary:
	return {"source": "hand", "ray": [Vector3(0, 1.2, -0.4), Vector3.FORWARD], "ratio": ratio}

func settle(pointer: RefCounted, value: Dictionary) -> Dictionary:
	var result := {"pressed": false, "released": false, "cancelled": false}
	for i in 6:
		var event: Dictionary = pointer.update(value, 1.0 / 72)
		for key in result: result[key] = result[key] or event[key]
	return result

## Long enough open after a release that the next pinch is not a flicker of the last one.
func rest(pointer: RefCounted) -> void:
	for i in int(Hand.REPRESS_SECONDS * 72) + 2: pointer.update(sample(0.8), 1.0 / 72)

func make_tracker() -> XRHandTracker:
	var tracker := XRHandTracker.new()
	tracker.name = "/user/hand_tracker/right"
	tracker.has_tracking_data = true
	tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	tracker.set_hand_joint_flags(XRHandTracker.HAND_JOINT_WRIST, 0)
	tracker.set_hand_joint_flags(XRHandTracker.HAND_JOINT_PALM, 0)
	for joint in Hand.JOINTS: tracker.set_hand_joint_flags(joint, Hand.POSITION_FLAGS)
	move_hand(tracker, Vector3(0.17, 1.42, -0.4), 2.0 / 7)
	return tracker

## Tips close around `center`; the index knuckle stays 7cm behind it whatever the ratio.
func move_hand(tracker: XRHandTracker, center: Vector3, ratio: float) -> void:
	var index := center + Vector3(0.035 * ratio, 0, 0)
	var knuckle := center + Vector3(0, 0, 0.07)
	var points := [center - Vector3(0.035 * ratio, 0, 0), index, knuckle, knuckle.lerp(index, 0.36), knuckle.lerp(index, 0.7)]
	for i in Hand.JOINTS.size(): tracker.set_hand_joint_transform(Hand.JOINTS[i], Transform3D(Basis.IDENTITY, points[i]))

## Pinch centre whose knuckle ray (MRTK3 dynamic pivot) passes through `target`.
func aim_center(head: Transform3D, target: Vector3) -> Vector3:
	var knuckle := head.origin.lerp(target, 0.3)
	for i in 12:
		var pivot := Hand.ray_pivot("right_hand", head, knuckle, 1)
		knuckle = pivot + (target - pivot).normalized() * 0.4
	return knuckle - Vector3(0, 0, 0.07)

func frames(main: Node3D, tracker: XRHandTracker, center: Vector3, ratio: float) -> void:
	move_hand(tracker, center, ratio)
	# An open hand rests past Hand.REPRESS_SECONDS, as between two real taps.
	for frame in (24 if ratio > Hand.RELEASE_RATIO else 8):
		main._update_hand_input(1.0 / 72)
		main._update_menu_pointer("right_hand")
		main._update_grab()

func settled_seeks() -> void:
	const HOUR := 3_600_000
	var trail := func(value: Callable, until: int = 1000) -> Array[Vector2i]:
		var result: Array[Vector2i] = []
		for t in range(maxi(0, until - 378), until + 1, 14): result.append(Vector2i(t, int(value.call(t))))
		return result
	var still: Array[Vector2i] = trail.call(func(t): return 600_000 + (0 if t < 900 else (t - 900) * 400))
	check(Player.settled_seek(still, 1000, still[-1].y, HOUR) == 600_000, "A jerk on letting go falls back to the time rested on")
	var shaky: Array[Vector2i] = trail.call(func(t): return 600_000 + (t / 14 % 3) * 9_000)
	check(absi(Player.settled_seek(shaky, 1000, 0, HOUR) - 609_000) <= 9_000, "A trembling hand still counts as resting")
	var sweep: Array[Vector2i] = trail.call(func(t): return t * 1_000)
	check(Player.settled_seek(sweep, 1000, sweep[-1].y, HOUR) == sweep[-1].y, "Letting go in mid-sweep keeps the last time")
	var tap: Array[Vector2i] = [Vector2i(900, 600_000), Vector2i(960, 640_000)]
	check(Player.settled_seek(tap, 1000, 640_000, HOUR) == 640_000, "A press too short to judge keeps the last time")
	var short_hold: Array[Vector2i] = [Vector2i(800, 600_000), Vector2i(860, 600_000), Vector2i(960, 640_000)]
	check(Player.settled_seek(short_hold, 1000, 640_000, HOUR) == 600_000, "A short hold keeps the time it was pressed on")
	for began in [860, 840, 820]:
		var late: Array[Vector2i] = trail.call(func(t): return 600_000 + maxi(0, t - began) * 700)
		check(Player.settled_seek(late, 1000, late[-1].y, HOUR) == 600_000, "A pinch reported open late still falls back to the time rested on")
	var flick: Array[Vector2i] = [Vector2i(800, 600_000), Vector2i(814, 600_000), Vector2i(828, 640_000), Vector2i(870, 900_000), Vector2i(990, 1_500_000)]
	check(Player.settled_seek(flick, 1000, 1_500_000, HOUR) == 1_500_000, "A quick press and flick goes where it was thrown")
	var moved_on: Array[Vector2i] = trail.call(func(t): return 600_000 + maxi(0, t - 700) * 700)
	check(Player.settled_seek(moved_on, 1000, moved_on[-1].y, HOUR) == moved_on[-1].y, "A rest left 0.3 s ago is not where it was let go")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	check_runtime_input()
	var pointer := Hand.new()
	check(not settle(pointer, sample(0.1)).pressed, "Already pinched on acquisition does not click")
	settle(pointer, sample(0.8))
	check(pointer.armed, "Open hand arms input")
	check(not pointer.update(sample(0.1), 0.014).pressed, "Single-frame pinch noise ignored")
	settle(pointer, sample(0.8))
	check(settle(pointer, sample(0.1)).pressed and pointer.down, "Stable pinch presses")
	check(not settle(pointer, sample(0.1)).pressed, "Held pinch does not repeat")
	check(not settle(pointer, sample(0.28)).released and pointer.down, "Hysteresis ignores threshold jitter")
	check(not pointer.update(sample(0.8), 0.014).released and pointer.down, "Single-frame opening noise does not release")
	check(settle(pointer, sample(0.8)).released and not pointer.down, "Stable opening releases")
	check(not settle(pointer, sample(0.1)).pressed and not pointer.down, "Closing again right after a release is the same flickering pinch")
	check(not settle(pointer, sample(0.1)).pressed and not settle(pointer, sample(0.1)).pressed, "and stays one pinch however long it is held")
	settle(pointer, sample(0.8))
	check(settle(pointer, sample(0.1)).pressed, "Opening again allows the next pinch")
	settle(pointer, sample(0.8))
	rest(pointer)
	check(settle(pointer, sample(0.1)).pressed, "A pinch after the hand stayed open a moment presses at once")
	var lost := pointer.update({"source": "hand"}, 0.014)
	check(not lost.cancelled and not lost.released and pointer.down and pointer.ray != null, "Brief joint dropout holds the pinch")
	check(not settle(pointer, sample(0.1)).released and pointer.down, "Pinch continues after a brief dropout")
	var loss_events := {"released": false, "cancelled": false}
	for frame in 30:
		lost = pointer.update({"source": "hand"}, 0.014)
		for key in loss_events: loss_events[key] = loss_events[key] or lost[key]
	check(loss_events.cancelled and not loss_events.released and pointer.ray == null, "Sustained loss cancels without release activation")
	check(not settle(pointer, sample(0.1)).pressed, "Reacquiring pinched hand requires open")
	settle(pointer, sample(0.8))
	settle(pointer, sample(0.1))
	var switched := pointer.update({"source": "controller", "ray": [Vector3.ZERO, Vector3.FORWARD]}, 0.014)
	check(switched.cancelled and not switched.released and not pointer.down, "Controller takeover cancels pinch")
	check(not settle(pointer, sample(0.1)).pressed, "Controller to hand requires open")
	var other := Hand.new()
	settle(other, sample(0.8))
	check(settle(other, sample(0.1)).pressed and not pointer.down, "Hands have independent state")
	pointer.update(sample(0.8), 0.014)
	var nan_events := {"pressed": false, "released": false, "cancelled": false}
	for frame in 30:
		var nan_event: Dictionary = pointer.update(sample(NAN), 0.014)
		for key in nan_events: nan_events[key] = nan_events[key] or nan_event[key]
	check(nan_events.cancelled and not nan_events.pressed and not nan_events.released and pointer.ray == null, "NaN data cannot click")
	var tracker := make_tracker()
	check(Hand.grip_pose(tracker,Transform3D.IDENTITY,1)==null,"Missing wrist orientation never invents piece rotation")
	var wrist := XRHandTracker.HAND_JOINT_WRIST
	var wrist_flags := Hand.POSITION_FLAGS | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_VALID | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_TRACKED
	tracker.set_hand_joint_flags(wrist,wrist_flags)
	var wrist_pose := Transform3D(Basis(Vector3.BACK,PI*0.5),Vector3(0.2,1.2,-0.4))
	tracker.set_hand_joint_transform(wrist,wrist_pose)
	check((Hand.grip_pose(tracker,Transform3D.IDENTITY,1) as Transform3D).is_equal_approx(wrist_pose),"Optical wrist roll is retained independently of the aim ray")
	var wrist_space := Transform3D(Basis(Vector3.UP,0.4),Vector3(2,0,-1))
	var grip: Transform3D=Hand.grip_pose(tracker,wrist_space,2)
	check(grip.origin.is_equal_approx(wrist_space*(wrist_pose.origin*2)) and grip.basis.is_equal_approx(wrist_space.basis*wrist_pose.basis),"Wrist pose applies recenter and world scale once")
	tracker.set_hand_joint_flags(wrist,wrist_flags & ~XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_TRACKED)
	check(Hand.grip_pose(tracker,Transform3D.IDENTITY,1)==null,"Stale wrist orientation is rejected even while position stays tracked")
	var palm_joint := XRHandTracker.HAND_JOINT_PALM
	var palm_flags := tracker.get_hand_joint_flags(palm_joint); var palm_pose := tracker.get_hand_joint_transform(palm_joint)
	tracker.set_hand_joint_flags(palm_joint,Hand.POSITION_FLAGS)
	tracker.set_hand_joint_transform(palm_joint,Transform3D(Basis.IDENTITY,Vector3(-0.2,1.2,-0.4)))
	check((Hand.palm_position(tracker,wrist_space,2) as Vector3).is_equal_approx(wrist_space*Vector3(-0.4,2.4,-0.8)),"Reference palm position applies space and scale once without requiring wrist orientation")
	tracker.set_hand_joint_flags(palm_joint,XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID)
	check(Hand.palm_position(tracker,Transform3D.IDENTITY,1)==null,"A stale palm position cannot move the reference")
	tracker.set_hand_joint_flags(palm_joint,palm_flags); tracker.set_hand_joint_transform(palm_joint,palm_pose)
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var data := Hand.sample(tracker, "right_hand", head, Transform3D.IDENTITY, 1)
	var tips: float = tracker.get_hand_joint_transform(Hand.JOINTS[0]).origin.distance_to(tracker.get_hand_joint_transform(Hand.JOINTS[1]).origin)
	var knuckle_origin: Vector3 = tracker.get_hand_joint_transform(Hand.JOINTS[2]).origin
	var finger: float = knuckle_origin.distance_to(tracker.get_hand_joint_transform(Hand.JOINTS[1]).origin)
	check(data.has("ray") and is_equal_approx(data.ratio, tips / finger), "Pinch normalized by index finger length")
	check(data.ray[0].is_equal_approx(knuckle_origin), "Joint ray starts at the index knuckle")
	check(data.ray[1].dot(Vector3.FORWARD) > 0.95, "Hand ray points forwards")
	var closed := make_tracker()
	move_hand(closed, Vector3(0.17, 1.42, -0.4), 0.1)
	check(Hand.sample(closed, "right_hand", head, Transform3D.IDENTITY, 1).ray[0].is_equal_approx(knuckle_origin), "Closing the pinch does not move the ray origin")
	var space := Transform3D(Basis(Vector3.UP, 0.6), Vector3(3, 0, -2))
	var transformed := Hand.sample(tracker, "right_hand", space * Transform3D(Basis.IDENTITY, head.origin * 2), space, 2)
	check(transformed.ray[0].is_equal_approx(space * (data.ray[0] * 2)), "World scale and recenter applied once")
	check(is_equal_approx(transformed.ratio, data.ratio), "Pinch threshold independent of world scale")
	tracker.set_hand_joint_flags(Hand.JOINTS[0], XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID)
	check(Hand.sample(tracker, "right_hand", head, Transform3D.IDENTITY, 1).has("ray"), "Occluded but valid fingertip keeps the pinch available")
	tracker.set_hand_joint_flags(Hand.JOINTS[0], 0)
	check(not Hand.sample(tracker, "right_hand", head, Transform3D.IDENTITY, 1).has("ray"), "Invalid fingertip rejected")
	tracker.set_hand_joint_flags(Hand.JOINTS[0], Hand.POSITION_FLAGS)
	tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	check(not Hand.is_optical(tracker), "Controller-inferred skeleton is not bare hand")
	tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNKNOWN
	check(Hand.is_optical(tracker), "Missing data-source extension supported")
	tracker.has_tracking_data = false
	check(not Hand.is_optical(tracker), "Inactive hand never owns input")
	var library := Library.new()
	library.catalog = Catalog.new()
	library.chosen.connect(func(_uri: String, _title: String): picks += 1)
	root.add_child(library)
	library.toggle()
	# Scrolling remains a library-list interaction; Recent now uses page buttons.
	library.section = Library.Section.LOCAL
	library._local_entries = library.catalog.list_recent()
	library.refresh()
	var direction := -library.global_basis.z
	# The storage root pins folder entries (experience content, and in debug builds the
	# local media library) above the files; aim at the first video tile, not tile 0.
	var video := library.rows.find_custom(func(r: Dictionary): return r.has("uri"))
	var row := library.to_global(Vector3(-0.36 + (video % Library.COLS) * Library.GRID_PITCH.x,
		Library.GRID_TOP - Library.TILE_SIZE.y * 0.5 - (video / Library.COLS) * Library.GRID_PITCH.y, 1))
	check(video >= 0 and int(library.ray_hit(row, direction).get("target", -1)) == Library.ROW_BASE + video, "Fixture ray hits the first video tile")
	check(library.press_pointer("right_hand", row, direction, true), "Pinch ray starts list selection")
	library.cancel_pointer("right_hand")
	library.release_pointer("right_hand", row, direction, true)
	check(picks == 0 and library._drag.is_empty() and library._fling == 0, "Cancelled row cannot click or fling")
	library.press_pointer("right_hand", row, direction, true)
	library.press_pointer("left_hand", row, direction, true)
	check(library._drag.hand == "right_hand", "Second hand cannot steal drag")
	library.release_pointer("left_hand", row, direction, true)
	check(picks == 0, "Other hand release does not select")
	library.release_pointer("right_hand", row, direction, true)
	check(picks == 1, "Owner release selects once")
	library.toggle()
	library.press_pointer("right_hand", row, direction, true)
	library.update_pointer("right_hand", row + Vector3.UP * 0.5, direction, true)
	check(library.scroll > 0, "Held pinch scrolls list")
	library.cancel_pointer("right_hand")
	check(picks == 1 and library._fling == 0, "Cancelled scrolling does not select or fling")
	var player := Player.new()
	player.state_provider = func(): return {"has_video": true, "duration_ms": 100000, "position_ms": 20000, "seekable": true}
	player.seek_requested.connect(func(value: int): seeks.append(value))
	root.add_child(player)
	player.toggle()
	var seek_button: Dictionary = player._buttons.filter(func(b): return b.target == Player.SEEK)[0]
	var seek_origin: Vector3 = seek_button.node.global_position + Vector3(0, 0, 1)
	check(player.press_pointer("right_hand", seek_origin, Vector3.FORWARD, true), "Timeline pinch accepted")
	check(seeks.is_empty(), "Timeline press only previews the target")
	player.update_pointer("right_hand", seek_origin + Vector3(0.3, 0, 0), Vector3.FORWARD, true)
	var final_seek := player._seek_preview
	player.release_pointer("right_hand", seek_origin, Vector3.FORWARD, true)
	check(seeks == [final_seek] and final_seek > player._seek_start, "Timeline drag commits only its final destination on release")
	player.press_pointer("right_hand", seek_origin, Vector3.FORWARD, true)
	var before := seeks.size()
	player.update_pointer("right_hand", seek_origin + Vector3(0.3, 0, 0), Vector3.FORWARD, true)
	player.cancel_pointer("right_hand")
	check(seeks.size() == before and player._seek_hand.is_empty(), "Loss cancels pending seek")
	# Opening the pinch swings the ray; the time it rested on is the one that was chosen.
	player.press_pointer("right_hand", seek_origin, Vector3.FORWARD, true)
	for i in 24:
		player.update_pointer("right_hand", seek_origin + Vector3(minf(0.2, i * 0.05), 0, 0), Vector3.FORWARD, true)
		OS.delay_msec(14)
	var rested := player._seek_preview
	for i in 4:
		player.update_pointer("right_hand", seek_origin + Vector3(0.2 + i * 0.01, 0, 0), Vector3.FORWARD, true)
		OS.delay_msec(14)
	check(player._seek_preview != rested, "The opening pinch did move the preview")
	player.release_pointer("right_hand", seek_origin, Vector3.FORWARD, true)
	check(seeks.back() == rested, "Opening the pinch does not move the chosen time: %d vs %d" % [seeks.back(), rested])
	settled_seeks()
	var main := Main.new()
	main.recent_menu = library
	main.player_menu = player
	main.video_menu = player
	main.hand_pointers["right_hand"] = other
	tracker = make_tracker()
	XRServer.add_tracker(tracker)
	check(not main._controller_allowed("right_hand"), "Optical tracker suppresses duplicate controller buttons")
	# Feed real registered trackers through Main's frame sampler and production menu dispatch.
	var head_tracker := XRPositionalTracker.new()
	head_tracker.name = "head"
	head_tracker.type = XRServer.TRACKER_HEAD
	head_tracker.set_pose("default", head, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(head_tracker)
	main.xr_origin = XROrigin3D.new()
	root.add_child(main.xr_origin)
	main.xr_camera = XRCamera3D.new()
	main.xr_origin.add_child(main.xr_camera)
	main.xr_camera.transform = head
	library.cancel_pointer("right_hand")
	library.scroll = 0
	library.refresh()
	if not library.visible: library.toggle()
	var target := row - Vector3(0, 0, 1)
	var center := aim_center(head, target)
	var initial_picks := picks
	for ratio in [0.8, 0.1, 0.8]:
		frames(main, tracker, center, ratio)
	check(picks == initial_picks + 1, "Registered XR hand pinch dispatch selects a library row exactly once")
	var viewer := Viewer.new()
	viewer.view_camera = main.xr_camera
	main.video = viewer
	library.dismiss()
	player.dismiss()
	center = Vector3(0.16, 1.65, -0.4)
	frames(main, tracker, center, 0.8)
	frames(main, tracker, center, 0.1)
	frames(main, tracker, center, 0.8)
	check(player.visible and main._grab.is_empty(), "Pinch tap without menu opens player controls")
	frames(main, tracker, center, 0.1)
	frames(main, tracker, center, 0.8)
	check(not player.visible, "Pinch outside controls hides them")
	frames(main, tracker, center, 0.1)
	frames(main, tracker, center + Vector3(0.12, 0, 0), 0.1)
	frames(main, tracker, center + Vector3(0.12, 0, 0), 0.8)
	check(viewer.turned.length() > 0.01 and not player.visible, "Held pinch moves picture without opening controls on release")
	# The preference filters picture gestures, without suppressing menu input or controllers.
	main.hand_pointers["left_hand"] = Hand.new()
	for preferred in ["right_hand", "left_hand", "both"]:
		main.controller_bindings.pinch_hand = preferred
		for side in ["left_hand", "right_hand"]:
			var side_pointer: RefCounted = main.hand_pointers[side]
			side_pointer.source = "hand"; side_pointer.ray = [Vector3(0, 1.6, 0), Vector3.FORWARD]
			var allowed: bool = preferred == "both" or preferred == side
			main._dispatch_hand_input({side: {"source":"hand", "tracked":true, "pressed":true, "down":true}})
			check((not main._grab.is_empty()) == allowed, "Only selected hand starts picture grab: " + preferred + "/" + side)
			main._dispatch_hand_input({side: {"source":"hand", "tracked":true, "released":true}})
			check(player.visible == allowed, "Only selected hand opens controls: " + preferred + "/" + side)
			player.dismiss()
			var turned_before: Vector2 = viewer.turned
			main._on_pointer_button("trigger_click", side)
			side_pointer.ray[1] = Vector3(-0.25, 0, -1).normalized(); main._update_grab()
			main._on_pointer_release("trigger_click", side)
			check((viewer.turned != turned_before) == allowed and not player.visible, "Only selected hand drags picture without a menu tap: " + preferred + "/" + side)
	main.controller_bindings.pinch_hand = "right_hand"
	library.toggle()
	main.hand_pointers.left_hand.ray = [row, direction]
	var left_picks := picks
	main._on_pointer_button("trigger_click", "left_hand")
	main._on_pointer_release("trigger_click", "left_hand")
	check(picks == left_picks + 1, "Non-selected left hand can still select an open menu row")
	library.dismiss()
	main.hand_pointers.left_hand.source = "controller"
	check(main._picture_pinch_allowed("left_hand"), "Gesture preference leaves physical controller input unchanged")
	main._grab.clear(); main.hand_pointers.erase("left_hand")
	# Follow the actual Vendors tracker contract through Main, even when joint flags
	# cannot support the fallback. No middle finger pose participates in selection.
	var aim := make_aim()
	XRServer.add_tracker(aim)
	for joint in Hand.JOINTS: tracker.set_hand_joint_flags(joint, 0)
	var native_target := row - Vector3(0, 0, 1)
	var native_pose := Transform3D(Basis(Quaternion(Vector3.FORWARD, (native_target - center).normalized())), center)
	aim.set_pose("default", native_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_LOW)
	library.toggle()
	initial_picks = picks
	for pinch in [false, true, false]:
		aim.set_input("index_pinch", pinch)
		for frame in 2:
			main._update_hand_input(1.0 / 72)
			main._update_menu_pointer("right_hand")
	check(picks == initial_picks + 1 and other.provider == "meta_aim", "Official Quest aim and pinch dispatch select once without joint-distance recognition")
	check(not main._controller_allowed("right_hand"), "Official pinch cannot double-dispatch the emulated trigger")
	XRServer.remove_tracker(aim)
	var action_hand := make_action_hand(Hand.HAND_PROFILES[0])
	XRServer.add_tracker(action_hand)
	action_hand.set_pose("aim", native_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	if not library.visible: library.toggle()
	initial_picks = picks
	for pinch in [false, true, false]:
		action_hand.set_input("trigger_click", pinch)
		for frame in 2:
			main._update_hand_input(1.0 / 72)
			main._update_menu_pointer("right_hand")
	check(picks == initial_picks + 1 and other.provider == "hand_profile", "Runtime hand interaction aim/select dispatch also selects exactly once")
	tracker.has_tracking_data = false
	if not library.visible: library.toggle()
	initial_picks = picks
	for pinch in [false, true, false]:
		action_hand.set_input("trigger_click", pinch)
		for frame in 2:
			main._update_hand_input(1.0 / 72)
			main._update_menu_pointer("right_hand")
	check(picks == initial_picks + 1 and other.ray != null, "Tracked runtime aim/select remains usable without skeletal tracking")
	main.gaze_pinch.space_pro = true
	main.gaze_pinch.paused = true
	main._update_hand_input(1.0 / 72)
	check(other.ray == null and main._device_ray("right_hand") == null, "Space Pro with eye pointing off ignores a runtime hand aim without any tracked joints")
	main.gaze_pinch.paused = false
	main.gaze_pinch.space_pro = false
	main._update_hand_input(1.0 / 72)
	check(other.ray != null, "Unpaused runtime hand aim is available again")
	action_hand.invalidate_pose("aim")
	main._update_hand_input(1.0 / 72)
	check(other.ray == null and not main._controller_allowed("right_hand"), "Lost runtime aim cancels input without falling back to an emulated controller")
	XRServer.remove_tracker(action_hand)
	# Exercise physical PICO and core fallback controllers through the actual node signals.
	var controller_node := XRController3D.new()
	controller_node.tracker = "right_hand"
	controller_node.pose = "aim"
	controller_node.button_pressed.connect(main._on_controller_button.bind("right_hand"))
	controller_node.button_released.connect(main._on_controller_release.bind("right_hand"))
	main.xr_origin.add_child(controller_node)
	main.right_controller = controller_node
	for profile in ["/interaction_profiles/bytedance/pico4_controller", "/interaction_profiles/bytedance/pico_neo3_controller",
		"/interaction_profiles/bytedance/pico4s_controller", Hand.SIMPLE_PROFILE]:
		var physical := make_action_hand(profile)
		physical.set_pose("aim", native_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		XRServer.add_tracker(physical)
		await process_frame
		main._update_hand_input(1.0 / 72)
		check(main._controller_allowed("right_hand") and main._ray("right_hand") != null, "Physical controller retains its aim ray: " + profile)
		if not library.visible: library.toggle()
		initial_picks = picks
		physical.set_input("trigger_click", true)
		physical.set_input("trigger_click", false)
		check(picks == initial_picks + 1, "Physical controller trigger selects exactly once: " + profile)
		physical.invalidate_pose("aim")
		main._update_hand_input(1.0 / 72)
		check(main._ray("right_hand") == null, "Lost physical aim hides its ray: " + profile)
		XRServer.remove_tracker(physical)
	main.right_controller = null
	controller_node.free()
	tracker.has_tracking_data = true
	library.dismiss()
	player.dismiss()
	var left_optical := make_tracker()
	left_optical.name = "/user/hand_tracker/left"
	var left_aim := make_aim()
	left_aim.name = "/user/fbhandaim/left"
	XRServer.add_tracker(left_optical)
	XRServer.add_tracker(left_aim)
	main.hand_pointers["left_hand"] = Hand.new()
	main._update_hand_input(1.0 / 72)
	left_aim.set_input("menu_gesture", true)
	left_aim.set_input("menu_pressed", true)
	left_aim.set_input("index_pinch", true)
	main._update_hand_input(1.0 / 72)
	check(not player.visible and main._grab.is_empty(), "Right-hand-only preference blocks left official menu pinch")
	left_aim.set_input("menu_pressed", false); main._update_hand_input(1.0 / 72)
	main.controller_bindings.pinch_hand = "left_hand"
	left_aim.set_input("menu_pressed", true); main._update_hand_input(1.0 / 72)
	check(player.visible and main._grab.is_empty(), "Left official palm menu pinch opens controls without a picture grab")
	main._update_hand_input(1.0 / 72)
	check(player.visible, "Holding left official menu pinch cannot toggle twice")
	left_aim.set_input("menu_pressed", false)
	main._update_hand_input(1.0 / 72)
	left_aim.set_input("menu_pressed", true)
	main._update_hand_input(1.0 / 72)
	check(not player.visible, "Second official menu pinch closes controls")
	XRServer.remove_tracker(left_aim)
	XRServer.remove_tracker(left_optical)
	await check_pico_mixed_input(main, library, native_pose, tracker)
	main.hand_pointers.erase("left_hand")
	main._grab = {"hand": "right_hand", "moved": false}
	other.ray = null
	main._on_pointer_release("trigger_click", "right_hand")
	check(main._grab.is_empty() and not player.visible, "Release arriving after tracking loss cancels instead of opening controls")
	viewer.free()
	XRServer.remove_tracker(head_tracker)
	main.xr_origin.free()
	if not library.visible: library.toggle()
	library.press_pointer("right_hand", row, direction, true)
	main.display.preview = false
	main.display.session_state = "session_visible"
	main._on_input_session_changed()
	check(library._drag.is_empty() and other.ray == null and not main._controller_allowed("right_hand"), "System UI focus loss cancels input")
	XRServer.remove_tracker(tracker)
	main.free()
	library.free()
	player.free()
	for failure in failures: push_error(failure)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://../../build/output/hand-input"))
	FileAccess.open("res://../../build/output/hand-input/verification.json", FileAccess.WRITE).store_string(JSON.stringify({"checks": checks, "failures": failures, "physical_tracking": "not_verified"}, "\t"))
	print("Hand pointer: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

## Issue 12: either controller can take over while the opposite hand is pressing a library row.
func check_pico_mixed_input(main: Node3D, library: Node3D, row_pose: Transform3D, right_joints: XRHandTracker) -> void:
	var left_joints := make_tracker()
	left_joints.name = "/user/hand_tracker/left"
	XRServer.add_tracker(left_joints)
	var previous_pico: bool = main.controller_presence.pico
	main.controller_presence.pico = true
	for side in ["right_hand", "left_hand"]:
		var free_hand := "left_hand" if side == "right_hand" else "right_hand"
		var joints := left_joints if free_hand == "left_hand" else right_joints
		# The runtime hand profile supplies aim/select even with no joint positions.
		joints.has_tracking_data = false
		var gesture := make_action_hand(Hand.HAND_PROFILES[0])
		gesture.name = free_hand
		gesture.set_pose("aim", row_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		XRServer.add_tracker(gesture)
		var physical := make_action_hand("/interaction_profiles/bytedance/pico4_controller")
		physical.name = side
		physical.set_pose("aim", row_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		var node := XRController3D.new()
		node.tracker = side
		node.pose = "aim"
		main.xr_origin.add_child(node)
		main.set("left_controller" if side == "left_hand" else "right_controller", node)
		node.button_pressed.connect(main._on_controller_button.bind(side))
		node.button_released.connect(main._on_controller_release.bind(side))
		XRServer.add_tracker(physical)
		await physics_frame
		await process_frame
		if not library.visible: library.toggle()
		main._update_hand_input(0.02)
		var before := picks
		gesture.set_input("trigger_click", true)
		main._update_hand_input(0.02)
		check(library._drag.get("hand") == free_hand, "Resting controller allows the free hand to press a row: " + side)
		physical.set_input("trigger_click", true)
		main._update_hand_input(0.02)
		physical.set_input("trigger_click", false)
		check(picks == before + 1, "First controller click replaces the hand capture and selects once: " + side)
		if not library.visible: library.toggle()
		joints.has_tracking_data = true
		check(main._hand_tracker(free_hand) == null, "Active controller hides opposite joint data: " + side)
		var outside := Transform3D(Basis.IDENTITY, Vector3(8, 1, 0))
		gesture.set_pose("aim", outside, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		for pinched in [false, true, false, true]:
			gesture.set_input("trigger_click", pinched)
			if pinched: main._on_controller_button("trigger_click", free_hand)
			else: main._on_controller_release("trigger_click", free_hand)
			main._update_hand_input(0.02)
		check(library.visible and main._device_ray(free_hand) == null and not main.hand_pointers[free_hand].down,
			"Opposite hand cannot aim or click in empty space: " + side)
		check(not main._controller_allowed(free_hand) and main._controller_allowed(side), "Only physical actions pass during takeover: " + side)
		joints.has_tracking_data = false
		gesture.set_pose("aim", row_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		for frame in 32: main._update_hand_input(0.1)
		check(main._device_ray(free_hand) != null and library._drag.is_empty(), "A held pinch resumes without selecting after idle: " + side)
		for pinched in [false, true, false]:
			gesture.set_input("trigger_click", pinched)
			main._update_hand_input(0.02)
		check(picks == before + 2, "Open then pinch selects again after the controller rests: " + side)
		main.set("left_controller" if side == "left_hand" else "right_controller", null)
		node.free()
		XRServer.remove_tracker(physical)
		XRServer.remove_tracker(gesture)
		joints.has_tracking_data = true
	await check_pico_release_after_handover(main, library, row_pose)
	await check_absent_controller(main, row_pose)
	main.controller_presence.pico = previous_pico
	XRServer.remove_tracker(left_joints)
	library.dismiss()

## Space Pro reports a controller that is switched off as tracked: it must not aim, hover or act.
func check_absent_controller(main: Node3D, pose: Transform3D) -> void:
	var earlier: RefCounted = main.controller_presence
	main.controller_presence = preload("res://scripts/controller_presence.gd").new()
	main.controller_presence.pico = true
	main.controller_presence.space_pro = true
	# The real node reports which hands have a runtime model; the models themselves are stood in for.
	var visuals: Node3D = preload("res://scripts/input_visuals.gd").new()
	visuals.use_runtime_models = false
	visuals.presence = main.controller_presence
	main.xr_origin.add_child(visuals)
	main.input_visuals = visuals
	var tracked := {}
	for side in ["left", "right"]:
		var joints := XRServer.get_tracker("/user/hand_tracker/" + side) as XRHandTracker
		tracked[joints] = joints.has_tracking_data
		joints.has_tracking_data = false
	var nodes := {}
	var trackers := {}
	for side in ["left_hand", "right_hand"]:
		var tracker := make_action_hand("/interaction_profiles/bytedance/pico4s_controller")
		tracker.name = side
		tracker.set_pose("aim", pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		var node := XRController3D.new()
		node.tracker = side; node.pose = "aim"
		main.xr_origin.add_child(node)
		main.set("left_controller" if side == "left_hand" else "right_controller", node)
		XRServer.add_tracker(tracker)
		nodes[side] = node; trackers[side] = tracker
	await physics_frame
	await process_frame
	main._update_hand_input(0.02)
	check(main._controller_allowed("left_hand") and main._device_ray("left_hand") != null, "Both reported controllers aim before the runtime tells them apart")
	visuals.hands.right_hand["ext_ready"] = true
	for frame in 55: main._update_hand_input(0.02)
	check(not main._controller_allowed("left_hand") and main._device_ray("left_hand") == null and main._move_pose("left_hand") == null, "An absent controller neither aims nor acts")
	check(main._controller_allowed("right_hand") and main._device_ray("right_hand") != null, "The controller that is on works as before")
	trackers.left_hand.set_input("primary", Vector2(0.9, 0))
	main._update_hand_input(0.02)
	check(main._controller_allowed("left_hand") and main._device_ray("left_hand") != null, "Using it brings it back in the same frame")
	for side in nodes:
		main.set("left_controller" if side == "left_hand" else "right_controller", null)
		nodes[side].free()
		XRServer.remove_tracker(trackers[side])
	for joints in tracked: joints.has_tracking_data = tracked[joints]
	main.input_visuals = null
	visuals.free()
	main.controller_presence = earlier

## A button held while the runtime turns that hand into a gesture still ends with its release.
func check_pico_release_after_handover(main: Node3D, library: Node3D, row_pose: Transform3D) -> void:
	var profile := "/interaction_profiles/bytedance/pico4s_controller"
	var tracker := make_action_hand(profile)
	tracker.name = "left_hand"
	tracker.set_pose("aim", row_pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var node := XRController3D.new()
	node.tracker = "left_hand"
	node.pose = "aim"
	main.xr_origin.add_child(node)
	main.left_controller = node
	node.button_pressed.connect(main._on_controller_button.bind("left_hand"))
	node.button_released.connect(main._on_controller_release.bind("left_hand"))
	XRServer.add_tracker(tracker)
	await physics_frame
	await process_frame
	if not library.visible: library.toggle()
	main._update_hand_input(0.02)
	for action in ["grip_click", "trigger_click"]:
		tracker.set_input(action, true)
		check(main.controller_bindings.down.left_hand.has(action), "The controller press is routed: " + action)
		tracker.profile = Hand.HAND_PROFILES[0]
		var seen: Dictionary = main.controller_diagnostics.buttons_seen
		var before := int(seen.get("left_hand/ax_button", 0))
		tracker.set_input("ax_button", true)
		check(int(seen.get("left_hand/ax_button", 0)) == before + 1 and not main.controller_bindings.down.left_hand.has("ax_button"),
			"A blocked gesture press is logged and not routed: " + action)
		tracker.set_input("ax_button", false)
		tracker.set_input(action, false)
		check(main.interface_move.capture.is_empty() and main.controller_bindings.down.left_hand.is_empty(), "Its release ends it after the hand took over: " + action)
		main._update_hand_input(0.02)
		check(main.controller_bindings.blocked.left_hand.is_empty() and main._controller_presses.is_empty() and main._controller_consumed.is_empty(),
			"Nothing is left waiting for a release: " + action)
		tracker.profile = profile
		main._update_hand_input(0.02)
		tracker.set_input(action, true)
		check(main.controller_bindings.down.left_hand.has(action), "The next press works at once: " + action)
		tracker.set_input(action, false)
		if not library.visible: library.toggle()
	main.left_controller = null
	node.free()
	XRServer.remove_tracker(tracker)

func make_aim() -> XRControllerTracker:
	var aim := XRControllerTracker.new()
	aim.name = "/user/fbhandaim/right"
	aim.set_pose("default", Transform3D(Basis.IDENTITY, Vector3(0.2, 1.3, -0.5)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_LOW)
	aim.set_input("index_pinch", false)
	aim.set_input("index_pinch_strength", 0.0)
	return aim

func make_action_hand(profile: String) -> XRControllerTracker:
	var tracker := XRControllerTracker.new()
	tracker.name = "right_hand"
	tracker.set_tracker_profile(profile)
	tracker.set_pose("aim", Transform3D(Basis.IDENTITY, Vector3(0.2, 1.3, -0.5)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	tracker.set_input("trigger_click", false)
	return tracker

func check_runtime_value() -> void:
	var tracker := make_action_hand(Hand.HAND_PROFILES[0])
	tracker.set_input("trigger", 0.0)
	var pointer := Hand.new()
	var step := func(value: float) -> Dictionary:
		tracker.set_input("trigger", value)
		tracker.set_input("trigger_click", value > 0.5)
		return pointer.update(Hand.runtime_sample(tracker, Transform3D.IDENTITY, 1, false), 0.014)
	Hand.runtime_value_pinch = true
	step.call(0.0)
	check(not step.call(0.6).pressed and not pointer.down, "PICO: a runtime value under 0.8 does not press")
	check(step.call(0.85).pressed, "PICO: above 0.8 presses")
	check(not step.call(0.5).released and pointer.down, "PICO: the pinch holds until the value is down to 0.25")
	var flicker := 0
	for value in [0.6, 0.85, 0.4, 0.9, 0.3]: flicker += int(step.call(value).pressed)
	check(flicker == 0 and pointer.down, "PICO: fingers wavering above 0.25 stay one pinch")
	check(step.call(0.2).released, "PICO: at 0.25 or below it releases")
	check(Hand.runtime_pinched(tracker) == false, "A gesture check reads the same value")
	tracker.set_input("trigger", 0.85)
	check(Hand.runtime_pinched(tracker), "and calls 0.85 pinched")
	Hand.runtime_value_pinch = false
	pointer = Hand.new()
	step.call(0.0)
	check(step.call(0.6).pressed, "Other runtimes keep the runtime's own select")
	Hand.runtime_value_pinch = false

func check_runtime_input() -> void:
	check_runtime_value()
	check(ProjectSettings.get_setting("xr/openxr/extensions/meta/hand_tracking_aim", false), "Meta official aim enabled")
	check(ProjectSettings.get_setting("xr/openxr/extensions/hand_interaction_profile", false), "Standard hand interaction enabled")
	var optical := make_tracker()
	var aim := make_aim()
	var pointer := Hand.new()
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	for joint in Hand.JOINTS: optical.set_hand_joint_flags(joint, 0)
	for middle in [Vector3(0.2, 1.7, -0.5), Vector3(0.2, 1.4, -0.65), Vector3(0.2, 1.3, -0.5)]:
		optical.set_hand_joint_transform(XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP, Transform3D(Basis.IDENTITY, middle))
		var data := Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, aim)
		check(data.has("ray") and data.provider == "meta_aim" and not data.pinched, "Official selection independent of middle finger and fallback joint validity")
	var space := Transform3D(Basis(Vector3.UP, 0.6), Vector3(3, 0, -2))
	var data := Hand.runtime_sample(aim, space, 2, true)
	check(data.ray[0].is_equal_approx(space * (aim.get_pose("default").transform.origin * 2)), "Official aim world scale/recenter applied once")
	check(data.ray[1].is_equal_approx(space.basis * Vector3.FORWARD), "Official ray orientation preserved")
	aim.set_input("index_pinch", true)
	check(not pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014).pressed, "Acquiring a pinched runtime hand does not click")
	aim.set_input("index_pinch", false)
	pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	check(pointer.armed, "Runtime unselected state rearms")
	aim.set_input("index_pinch", true)
	check(pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014).pressed, "Runtime select takes effect without an extra 60ms delay")
	check(not pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014).pressed, "Held runtime selection does not repeat")
	aim.set_input("index_pinch", false)
	check(pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014).released, "Runtime unselect releases immediately")
	var moved := aim.get_pose("default").transform
	moved.origin.x += 0.12
	aim.set_pose("default", moved, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_LOW)
	pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	check(pointer.ray[0].is_equal_approx(moved.origin), "Runtime aim is not smoothed a second time")
	aim.set_input("index_pinch", true)
	pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	aim.set_pose("default", moved, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_NONE)
	data = Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, aim)
	var event := pointer.update(data, 0.014)
	check(data.provider == "meta_aim" and not data.has("ray") and event.cancelled and not event.released, "Invalid official pose cancels without switching to joint recognition")
	aim.set_pose("default", moved, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_LOW)
	check(not pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014).pressed, "Official tracking recovery still requires unselect before select")
	aim.set_input("index_pinch", false)
	pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	aim.set_input("index_pinch", true)
	pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	aim.set_input("system_gesture", true)
	event = pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	check(event.cancelled and not event.released and pointer.ray == null, "System palm gesture cancels application selection and drag")
	aim.set_input("system_gesture", false)
	aim.set_input("menu_gesture", true)
	aim.set_input("menu_pressed", true)
	event = pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014)
	check(event.menu and not event.pressed and pointer.ray == null, "Official menu gesture emits menu rather than content selection")
	check(not pointer.update(Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true), 0.014).menu, "Held official menu event does not repeat")
	aim.set_input("menu_gesture", false)
	aim.set_input("menu_pressed", false)
	check(not Hand.runtime_sample(aim, Transform3D.IDENTITY, NAN, true).has("ray"), "Invalid world scale cannot produce runtime ray")
	var nonfinite := moved
	nonfinite.origin.x = NAN
	aim.set_pose("default", nonfinite, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_LOW)
	check(not Hand.runtime_sample(aim, Transform3D.IDENTITY, 1, true).has("ray"), "Nonfinite official aim is rejected")
	for profile in Hand.HAND_PROFILES + [Hand.SIMPLE_PROFILE]:
		var interaction := make_action_hand(profile)
		data = Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, null, interaction)
		check(data.provider == "hand_profile" and data.has("ray"), "Optical hand uses runtime profile: " + profile)
		interaction.set_input("trigger_click", true)
		check(Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, null, interaction).pinched, "Mapped runtime selection overrides joint distances: " + profile)
	var controller := make_action_hand("/interaction_profiles/oculus/touch_controller")
	check(Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, null, controller).provider == "joints", "Physical controller profile cannot provide native hand selection")
	optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	check(Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, aim).is_empty(), "Controller-inferred skeleton cannot use stale runtime hand aim")
	var invalid := make_aim()
	invalid.set_input("index_pinch", 0.0)
	check(not Hand.runtime_sample(invalid, Transform3D.IDENTITY, 1, true).has("ray"), "Missing boolean runtime selection fails closed")
	pointer = Hand.new()
	pointer.update({"source":"hand", "provider":"meta_aim", "ray":[Vector3.ZERO, Vector3.FORWARD], "pinched":false}, 0.014)
	pointer.update({"source":"hand", "provider":"meta_aim", "ray":[Vector3.ZERO, Vector3.FORWARD], "pinched":true}, 0.014)
	event = pointer.update({"source":"hand", "provider":"hand_profile", "ray":[Vector3.ZERO, Vector3.FORWARD], "pinched":true}, 0.014)
	check(event.cancelled and not event.released and not event.pressed and not pointer.down, "Recognizer transition mid-pinch cancels and waits for opening")
	check_runtime_audit(optical, head)
	var action_map := load("res://openxr_action_map.tres") as OpenXRActionMap
	for profile in Hand.HAND_PROFILES:
		var matches := action_map.interaction_profiles.filter(func(p): return p.interaction_profile_path == profile)
		check(matches.size() == 1, "Runtime hand profile declared once: " + profile)
		if matches.is_empty(): continue
		for side in ["left", "right"]:
			var path: String = "/user/hand/" + side + ("/input/pinch_ext/value" if profile == Hand.HAND_PROFILES[0] else "/input/select/value")
			check(matches[0].bindings.any(func(b): return b.action.resource_name == "trigger_click" and b.binding_path == path), "Both runtime hand selects mapped: " + path)

func audit_frames(pointer: RefCounted, optical: XRHandTracker, head: Transform3D, interaction: XRControllerTracker, ratio: float, count: int) -> Dictionary:
	move_hand(optical, Vector3(0.2, 1.3, -0.5), ratio)
	var data := {}
	for frame in count:
		data = Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, null, interaction, pointer.runtime_trusted)
		pointer.update(data, 1.0 / 72)
	return data

func check_runtime_audit(optical: XRHandTracker, head: Transform3D) -> void:
	for joint in Hand.JOINTS: optical.set_hand_joint_flags(joint, Hand.POSITION_FLAGS)
	optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	var profile: String = Hand.HAND_PROFILES[0]
	# Silent aim while joints are tracked (PICO 5.13.0 pinch-ray defect) falls back to joints.
	var interaction := make_action_hand(profile)
	var pointer := Hand.new()
	audit_frames(pointer, optical, head, interaction, 0.8, 4)
	interaction.set_pose("aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_NONE)
	var data := audit_frames(pointer, optical, head, interaction, 0.8, 20)
	check(data.provider == "hand_profile" and pointer.runtime_trusted, "Brief runtime aim loss does not abandon the hand profile")
	data = audit_frames(pointer, optical, head, interaction, 0.8, 30)
	check(data.provider == "joints" and not pointer.runtime_trusted, "Runtime aim silent while joints track falls back to joints")
	data = audit_frames(pointer, optical, head, interaction, 0.1, 10)
	check(pointer.down, "Joint fallback selects after an open hand")
	# Selection that never reports (zeroed pinch data) is detected from completed joint pinches.
	interaction = make_action_hand(profile)
	pointer = Hand.new()
	audit_frames(pointer, optical, head, interaction, 0.8, 4)
	audit_frames(pointer, optical, head, interaction, 0.1, 10)
	data = audit_frames(pointer, optical, head, interaction, 0.8, 4)
	check(data.provider == "hand_profile" and pointer.runtime_trusted, "One missed runtime pinch is tolerated")
	audit_frames(pointer, optical, head, interaction, 0.1, 10)
	data = audit_frames(pointer, optical, head, interaction, 0.8, 4)
	check(data.provider == "joints" and not pointer.runtime_trusted, "Repeated runtime pinch silence falls back to joints")
	# A runtime that has selected once owns selection; joint noise cannot demote it.
	interaction = make_action_hand(profile)
	pointer = Hand.new()
	audit_frames(pointer, optical, head, interaction, 0.8, 4)
	interaction.set_input("trigger_click", true)
	var pressed := false
	move_hand(optical, Vector3(0.2, 1.3, -0.5), 0.1)
	for frame in 10:
		pressed = pointer.update(Hand.sample(optical, "right_hand", head, Transform3D.IDENTITY, 1, null, interaction, pointer.runtime_trusted), 1.0 / 72).pressed or pressed
	check(pressed, "Working runtime pinch selects")
	interaction.set_input("trigger_click", false)
	for cycle in 3:
		audit_frames(pointer, optical, head, interaction, 0.1, 10)
		audit_frames(pointer, optical, head, interaction, 0.8, 4)
	check(pointer.runtime_trusted and pointer.provider == "hand_profile", "Confirmed runtime selection is not demoted by joint disagreement")
	# Missing joints never demote the profile; it is the only recognizer then.
	interaction = make_action_hand(profile)
	pointer = Hand.new()
	for joint in Hand.JOINTS: optical.set_hand_joint_flags(joint, 0)
	interaction.set_pose("aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_NONE)
	audit_frames(pointer, optical, head, interaction, 0.8, 60)
	check(pointer.runtime_trusted, "Runtime profile is kept when joints cannot audit it")
	for joint in Hand.JOINTS: optical.set_hand_joint_flags(joint, Hand.POSITION_FLAGS)
