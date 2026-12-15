extends SceneTree
## Feed the real OpenXR adapters in main with synthetic joint and controller
## trackers. No test pose provider, camera permissions or real device needed.
const Hand := preload("res://scripts/hand_pointer.gd")
const HEAD := Transform3D(Basis.IDENTITY, Vector3(0,1.6,0))
const LEFT := "left_hand"
const RIGHT := "right_hand"
var app: Node
var drawing: Node
var checks := 0
var failed := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error(label)
		failed += 1

func _initialize() -> void:
	run.call_deferred()

func frames(count: int) -> void:
	for i in count:
		app._update_hand_input(.015)
		drawing.tick(.015)

func fingers(tracker: XRHandTracker, p: Vector3, ratio: float, inferred: bool = false) -> void:
	var index := p + Vector3(.035 * ratio,0,0)
	var knuckle := p + Vector3(0,0,.07)
	var points := [p - Vector3(.035 * ratio,0,0), index, knuckle, knuckle.lerp(index,.36),knuckle.lerp(index,.7)]
	for i in Hand.JOINTS.size():
		tracker.set_hand_joint_flags(Hand.JOINTS[i], Hand.JOINT_FLAGS if inferred and i < 2 else Hand.POSITION_FLAGS)
		tracker.set_hand_joint_transform(Hand.JOINTS[i],Transform3D(Basis.IDENTITY,points[i]))

func run() -> void:
	var head := XRPositionalTracker.new()
	head.name = "head"
	head.set_pose("default",HEAD,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var hand := XRHandTracker.new()
	hand.name = "/user/hand_tracker/left"
	hand.has_tracking_data = true
	hand.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	var controller := XRControllerTracker.new()
	controller.name = RIGHT
	controller.type = XRServer.TRACKER_CONTROLLER
	controller.profile = "/interaction_profiles/oculus/touch_controller"
	for tracker in [head,hand,controller]: XRServer.add_tracker(tracker)
	app = load("res://scenes/main.tscn").instantiate()
	root.add_child(app)
	app.set_process(false)
	app.settings.set_value("drawing", "left_handed", true)
	app.settings_path = ProjectSettings.globalize_path("res://../../build/output/drawing/hands-%d.cfg" % Time.get_ticks_usec()).simplify_path()
	app.xr_camera.global_transform = HEAD
	drawing = app.doodle
	drawing.store.directory = ProjectSettings.globalize_path("res://../../build/output/drawing/hands-" + str(Time.get_ticks_usec())).simplify_path()
	var eyes: RefCounted = app.gaze_pinch
	eyes.state = eyes.ON
	eyes._minute = eyes._fresh_minute()
	eyes.space_pro = true
	eyes._gaze_reported = true
	app.background.choice = "dark"
	app._open_toolbox("doodle")
	var start := Vector3(-.26,1.6,-.52)
	fingers(hand,start,.9)
	frames(5)
	check(not eyes.active() and not eyes.owns_hands() and not eyes.drives(LEFT), "Gaze disabled for the tool")
	check(app.hand_pointers[LEFT].provider == "joints" and app.hand_pointers[LEFT].armed, "Hand opened with its own ray")
	fingers(hand,start,.1)
	frames(3)
	check(drawing._owner == LEFT and drawing._source == "hand", "Left pinch began stroke")
	check(drawing.canvas.global_position.is_equal_approx(start), "Ink position comes from finger midpoint")
	fingers(hand,start+Vector3(.07,.04,0),.10,true)
	frames(2)
	check(drawing._owner == LEFT, "An occluded fingertip can still paint with valid tips and a tracked knuckle")
	check(app._prop_touch(LEFT) == null, "Existing prop tools still require tracked fingertips")
	fingers(hand,start+Vector3(.11,.08,0),.10)
	frames(2)
	fingers(hand,start+Vector3(.11,.08,0),.9)
	frames(3)
	var strokes: Array = drawing.canvas.snapshot().strokes
	check(strokes.size() == 1 and strokes[0].points.size() >= 3 and drawing._owner.is_empty(), "Open hand finished the line")
	fingers(hand,start,.1,true)
	hand.set_hand_joint_flags(Hand.JOINTS[2],Hand.JOINT_FLAGS)
	check(drawing._sample(LEFT).is_empty(), "No drawing from estimates alone")
	fingers(hand,start,.1,true)
	hand.set_hand_joint_flags(Hand.JOINTS[0],0)
	check(drawing._sample(LEFT).is_empty(), "A completely missing tip is not a pen")
	hand.has_tracking_data = false
	drawing.panel._activate(drawing.panel.SWAP)
	check(drawing.pen == RIGHT, "Swapping returns the controller to the drawing role")
	var pose := Transform3D(Basis.IDENTITY,Vector3(.25,1.6,-.5))
	controller.set_pose("aim",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	controller.set_pose("grip",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	controller.set_input("trigger_click",false)
	await process_frame
	frames(3)
	controller.set_input("trigger_click",true)
	frames(1)
	check(drawing._owner == RIGHT and drawing._source == "controller", "Controller trigger owns the next stroke")
	check(drawing._tips[RIGHT].visible and drawing._tips[RIGHT].global_position.is_equal_approx(pose.origin + Vector3.FORWARD*.05), "Pen at 5 cm from controller aim")
	pose.origin += Vector3.UP*.09
	controller.set_pose("aim",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	await process_frame
	frames(2)
	controller.invalidate_pose("aim")
	await process_frame
	frames(2)
	check(drawing._owner.is_empty(), "Controller tracking loss ended stroke")
	controller.set_input("trigger_click",false)
	frames(3)
	check(drawing.canvas.snapshot().strokes.size()==2, "Both input methods append to one canvas")
	controller.set_pose("aim",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	controller.set_input("grip_click",false)
	await process_frame
	frames(2)
	controller.set_input("grip_click",true)
	frames(1)
	check(drawing.grab.active(), "Grip press takes the drawing without opening a menu")
	var initial: Transform3D = drawing.space.world()
	controller.invalidate_pose("grip")
	pose.basis = Basis(Vector3.UP, .9)
	controller.set_pose("aim",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	await process_frame
	frames(1)
	check(not drawing.grab.active() and drawing.space.world().is_equal_approx(initial), "Losing grip does not snap to the aim orientation")
	controller.set_input("grip_click",false)
	# Simulate XR losing the release while the app was suspended. Poll only
	# buttons for which cancellation left the controller router latched.
	for key in ["grip_click","trigger_click","ax_button"]:
		controller.set_input(key, false)
		app.controller_bindings.press(RIGHT, key)
	app.controller_bindings.cancel_hand(RIGHT)
	check(app.controller_bindings.blocked[RIGHT].size() == 3, "Controller cancellation captured the held buttons")
	app._tick_doodle(.015)
	check(app.controller_bindings.blocked[RIGHT].is_empty(), "A tracked open controller clears missed releases")
	controller.set_input("trigger_click",true)
	app._tick_doodle(.015)
	check(drawing._owner == RIGHT, "First trigger press works after focus returns")
	controller.set_input("trigger_click",false)
	drawing.panel.request_close()
	check(eyes.active(), "Exit restores eye pointing")
	for tracker in [head,hand,controller]: XRServer.remove_tracker(tracker)
	app.queue_free()
	await process_frame
	print("Drawing tracker integration: %d checks, %d failures" % [checks,failed])
	quit(1 if failed else 0)
