extends SceneTree
## PICO enterprise mixed interaction reports an optical hand while it holds a controller.
const Presence := preload("res://scripts/controller_presence.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

## Space Pro with only the right controller on: both hands carry the controller profile
## and a fully tracked pose, and only the right one has a runtime model.
func check_absent(left: XRControllerTracker, right: XRControllerTracker) -> void:
	for tracker: XRControllerTracker in [left, right]:
		tracker.profile = "/interaction_profiles/bytedance/pico4s_controller"
		tracker.set_input("trigger", 0.0); tracker.set_input("primary", Vector2.ZERO)
		tracker.set_pose("aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var one := {"left_hand": false, "right_hand": true}
	var none := {"left_hand": false, "right_hand": false}
	var presence := Presence.new()
	presence.pico = true; presence.space_pro = true
	for i in 20: presence.note_models(none, 0.1)
	check(not presence.absent("left_hand") and not presence.absent("right_hand"), "No runtime models at all says nothing about either controller")
	for i in 9: presence.note_models(one, 0.1)
	check(not presence.absent("left_hand"), "A model that loads a moment later is waited for")
	presence.note_models(one, 0.2)
	check(presence.absent("left_hand") and not presence.absent("right_hand"), "The hand without a model has no controller")
	presence.update("left_hand", 0.1)
	left.set_pose("aim", Transform3D(Basis(), Vector3(0.5, 0, 0)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	presence.update("left_hand", 0.1)
	check(not presence.engaged("left_hand") and not presence.controllers_only(), "A pose that drifts with the head does not count as a controller in use")
	check(not presence.blocks_hand_route("left_hand"), "The bare hand on that side keeps its gestures")
	left.profile = "/interaction_profiles/ext/hand_interaction_ext"
	presence.note_models(one, 0.1)
	check(not presence.absent("left_hand"), "A tracked hand is not an absent controller")
	left.profile = right.profile
	presence.note_models(none, 0.1)
	check(presence.absent("left_hand"), "Back from hand tracking the verdict holds without a flash")
	presence.note_models({"left_hand": true, "right_hand": true}, 0.1)
	check(not presence.absent("left_hand"), "Switching the second controller on brings it back at once")
	for i in 12: presence.note_models(one, 0.1)
	check(presence.absent("left_hand"), "Switching it off again takes it away")
	presence.touch("left_hand")
	check(not presence.absent("left_hand") and presence.engaged("left_hand"), "A button press proves a controller the runtime has no model for")
	for i in 20: presence.note_models(one, 0.1)
	check(not presence.absent("left_hand"), "It stays believed after the press")
	left.profile = "/interaction_profiles/ext/hand_interaction_ext"; presence.note_models(one, 0.1)
	left.profile = right.profile
	for i in 12: presence.note_models(one, 0.1)
	check(presence.absent("left_hand"), "One press does not keep a missing controller for the whole session")
	presence = Presence.new(); presence.pico = true; presence.space_pro = true
	for i in 12: presence.note_models(one, 0.1)
	left.set_input("primary", Vector2(0.8, 0)); presence.note_models(one, 0.1)
	check(not presence.absent("left_hand"), "Pushing the stick proves it too")
	left.set_input("primary", Vector2.ZERO)
	for pico in [true, false]:
		presence = Presence.new(); presence.pico = pico
		for i in 50: presence.note_models(one, 0.1)
		check(not presence.absent("left_hand") and not presence.absent("right_hand"), "Every other headset is left alone: pico %s" % pico)

func _initialize() -> void:
	var tracker := XRControllerTracker.new()
	tracker.type = XRServer.TRACKER_CONTROLLER
	tracker.name = "left_hand"
	tracker.profile = "/interaction_profiles/bytedance/pico4_controller"
	XRServer.add_tracker(tracker)
	var presence := Presence.new()
	var at := func(origin: Vector3, basis := Basis()) -> void:
		tracker.set_pose("aim", Transform3D(basis, origin), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var step := func(frames: int) -> void:
		for i in frames: presence.update("left_hand", 0.1)

	at.call(Vector3(0, 1, 0)); step.call(40)
	check(not presence.engaged("left_hand"), "A tracked controller lying still leaves the hand to gestures")
	at.call(Vector3(0, 1.0005, 0)); step.call(1)
	check(not presence.engaged("left_hand"), "Tracking jitter does not engage")
	at.call(Vector3(0.03, 1, 0)); step.call(1)
	check(presence.engaged("left_hand"), "Picking the controller up engages it")
	step.call(25)
	check(presence.engaged("left_hand"), "A held controller stays engaged inside the idle window")
	step.call(10)
	check(not presence.engaged("left_hand"), "A controller set down hands the hand back after the idle window")
	at.call(Vector3(0.03, 1, 0), Basis(Vector3.UP, deg_to_rad(6))); step.call(1)
	check(presence.engaged("left_hand"), "Turning the controller engages it")
	step.call(40)
	tracker.set_input("trigger", 0.6); step.call(1)
	check(presence.engaged("left_hand"), "Pulling the trigger engages a still controller")
	tracker.set_input("trigger", 0.0); step.call(40)
	presence.touch("left_hand")
	check(presence.engaged("left_hand"), "A button press engages before the frame update")
	tracker.profile = "/interaction_profiles/ext/hand_interaction_ext"; step.call(1)
	check(not presence.engaged("left_hand"), "A hand interaction profile is never a controller")
	presence.touch("left_hand")
	check(not presence.engaged("left_hand"), "Buttons routed through a hand profile do not engage")
	tracker.profile = "/interaction_profiles/khr/simple_controller"; at.call(Vector3(0.2, 1, 0)); step.call(1)
	at.call(Vector3(0.4, 1, 0)); step.call(1)
	check(not presence.engaged("left_hand"), "The simple profile may carry a hand and does not engage")
	tracker.profile = "/interaction_profiles/bytedance/pico4_controller"; step.call(1)
	at.call(Vector3(0.6, 1, 0)); step.call(1)
	check(presence.engaged("left_hand"), "Back on the controller profile, movement engages")

	var joints := XRHandTracker.new()
	joints.name = "/user/hand_tracker/left"
	joints.hand = XRPositionalTracker.TRACKER_HAND_LEFT
	XRServer.add_tracker(joints)
	var palm_at := func(origin: Vector3, flags: int = XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID) -> void:
		joints.has_tracking_data = true
		joints.set_hand_joint_transform(XRHandTracker.HAND_JOINT_PALM, Transform3D(Basis(), origin))
		joints.set_hand_joint_flags(XRHandTracker.HAND_JOINT_PALM, flags)
	tracker.set_pose("grip", Transform3D(Basis(), Vector3(0.6, 0.95, 0.05)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	palm_at.call(Vector3(0.62, 0.96, 0.07)); step.call(80)
	check(presence.engaged("left_hand"), "A palm at the grip keeps a still controller engaged")
	palm_at.call(Vector3(0.62, 0.96, 0.4)); step.call(1)
	check(presence.engaged("left_hand"), "A hand leaving the controller still gets the idle window")
	step.call(40)
	check(not presence.engaged("left_hand"), "A hand away from a still controller returns to gestures")
	palm_at.call(Vector3(0.62, 0.96, 0.07), 0); step.call(1)
	check(not presence.engaged("left_hand"), "A palm without a valid position does not hold")
	palm_at.call(Vector3(0.62, 0.96, 0.07)); joints.has_tracking_data = false; step.call(1)
	check(not presence.engaged("left_hand"), "An untracked hand does not hold")
	tracker.invalidate_pose("grip"); palm_at.call(Vector3(0.6, 1, 0.08)); step.call(1)
	check(presence.engaged("left_hand"), "Without a grip pose the aim pose locates the controller")
	palm_at.call(Vector3(0.62, 0.96, 0.07))
	tracker.profile = "/interaction_profiles/khr/simple_controller"; step.call(1)
	check(not presence.engaged("left_hand"), "A palm on a simple profile does not hold")
	tracker.profile = "/interaction_profiles/bytedance/pico4_controller"
	tracker.invalidate_pose("aim"); step.call(1)
	check(not presence.engaged("left_hand"), "A lost controller pose releases at once")
	XRServer.remove_tracker(joints)
	at.call(Vector3(0.5, 1, 0))
	presence.touch("left_hand")
	presence.pico = false
	check(presence.suppresses_gestures("left_hand") and not presence.suppresses_gestures("right_hand"), "Other platforms arbitrate each hand separately")
	presence.pico = true
	var right := XRControllerTracker.new()
	right.name = "right_hand"
	right.profile = tracker.profile
	right.set_pose("aim", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(right)
	presence.touch("right_hand")
	step.call(40)
	check(not presence.engaged("left_hand") and presence.suppresses_gestures("left_hand"), "The last active controller keeps both hands suppressed")
	check(not presence.blocks_hand_route("left_hand") and not presence.blocks_hand_route("right_hand"), "Both real controllers can still deliver input")
	right.invalidate_pose("aim")
	presence.update("right_hand", 0.1)
	check(not presence.controllers_only(), "Losing the last controller pose returns both hands immediately")
	check_absent(tracker, right)
	XRServer.remove_tracker(right)
	XRServer.remove_tracker(tracker)
	print("controller presence checks: %d, failures: %d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if failures.size() > 0 else 0)
