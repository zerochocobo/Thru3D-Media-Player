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

func _pressure(controller: XRControllerTracker, pose: Transform3D) -> void:
	var before: Array = drawing.canvas.snapshot().strokes
	check(before.all(func(s): return not s.has("widths")), "Hand and digital-only presses keep full width")
	controller.set_input("trigger",0.0)
	frames(2)
	controller.set_input("trigger",.09)
	frames(1)
	check(drawing._owner.is_empty(), "Trigger dead zone")
	controller.set_input("trigger",.13)
	frames(1)
	check(drawing._owner == RIGHT and is_equal_approx(drawing._pressure,.15), "Light pressure starts before click")
	var tip: MeshInstance3D = drawing._tips[RIGHT]
	check(is_equal_approx(tip.global_basis.x.length(),drawing.canvas.diameter*.15*drawing.canvas.global_basis.x.length()), "Live tip shows light pressure")
	for i in 5:
		pose.origin += Vector3.UP*.035
		controller.set_pose("aim",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		await process_frame
		var value: float = [.16,.50,1.0,.32,.10][i]
		controller.set_input("trigger",value)
		if i == 1: controller.set_input("trigger_click",true)
		if i == 3: controller.set_input("trigger_click",false)
		frames(1)
		if i == 1: check(drawing._pressure > .16 and drawing._pressure < .5, "Smooth the initial change")
		if i == 3: check(drawing._owner == RIGHT, "Early digital release cannot cut off the taper")
		frames(9)
		check(is_equal_approx(drawing._pressure,maxf(.15,value)), "Settled pressure " + str(value))
	check(drawing._owner == RIGHT, "A light hold below the start threshold stays down")
	controller.set_input("trigger",.04)
	frames(2)
	var strokes: Array = drawing.canvas.snapshot().strokes
	check(drawing._owner.is_empty() and strokes.size() == before.size()+1, "Analog and click form just one stroke")
	var widths: PackedFloat32Array = strokes.back().get("widths",PackedFloat32Array())
	check(widths.size() == 6 and is_equal_approx(widths[0],.15) and widths[3] > widths[2] and widths[-1] < widths[3], "Saved line grows and tapers")
	controller.set_input("trigger",.18)
	frames(2)
	drawing.suspend()
	frames(2)
	controller.set_input("trigger",.8)
	controller.set_input("trigger_click",true)
	frames(2)
	check(drawing._owner.is_empty(), "Held trigger cannot restart after cancellation")
	controller.set_input("trigger",0.0)
	controller.set_input("trigger_click",false)
	frames(2)
	drawing.panel._activate(drawing.panel.BRUSH+4)
	controller.set_input("trigger",.2)
	frames(2)
	check(drawing._owner.is_empty(), "Light squeeze cannot erase")
	controller.set_input("trigger",0.0)
	frames(1)
	drawing.panel._activate(drawing.panel.BRUSH)
	drawing.panel._activate(drawing.panel.PICK)
	var count: int = drawing.canvas.snapshot().strokes.size()
	controller.set_input("trigger",.85)
	controller.set_input("trigger_click",true)
	frames(2)
	check(not drawing.picking and drawing._owner.is_empty(), "A single squeeze only samples ink")
	controller.set_input("trigger",0.0)
	controller.set_input("trigger_click",false)
	frames(2)
	check(drawing.canvas.snapshot().strokes.size()==count, "Picking leaves no stray dot")
	controller.set_input("trigger",.85)
	controller.set_input("trigger_click",true)
	frames(2)
	check(drawing._owner == RIGHT and is_equal_approx(drawing._pressure,.85), "A fast click and travel in one frame still start a pressure stroke")
	controller.set_input("trigger",0.0)
	controller.set_input("trigger_click",false)
	frames(2)

func _aim(pad: XRControllerTracker, target: int = -1) -> void:
	var pose := HEAD.translated_local(Vector3(.22 if pad.name == RIGHT else -.22, -.23, -.44))
	if target >= 0:
		var found := false
		for b in drawing.panel._buttons:
			if b.target == target:
				pose = pose.looking_at(b.node.global_position, Vector3.UP)
				found = true
				break
		check(found, "Floating control %d is available" % target)
	for channel in ["aim","grip"]:
		pad.set_pose(channel,pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	await process_frame
	frames(2)

func _tap(pad: XRControllerTracker, key: String) -> void:
	pad.set_input(key, true)
	frames(1)
	pad.set_input(key, false)
	frames(2)

func _select(pad: XRControllerTracker, target: int) -> void:
	await _aim(pad, target)
	pad.set_input("trigger", .25)
	frames(2)
	check(drawing._owner.is_empty(), "Light pressure on the palette does not draw")
	_tap(pad, "trigger_click")
	pad.set_input("trigger", 0.)
	frames(2)

func _single_pad(right: XRControllerTracker) -> void:
	var panel: Node = drawing.panel
	drawing.store.directory += "-solo"
	app.settings.set_value("drawing","left_handed",true)
	right.set_input("primary_click", false)
	await _aim(right)
	app._open_toolbox("doodle")
	frames(3)
	check(panel.presented() and drawing.pen == RIGHT and panel._state.floating, "Only right controller takes the pen on entry")
	check(app.settings.get_value("drawing","left_handed",false), "Temporary pen preserves the left-handed preference")
	await _select(right, panel.BRUSH+1)
	check(drawing.canvas.brush == "neon" and drawing.canvas.is_empty(), "A real ray selects neon without stray ink")
	await _aim(right)
	right.set_input("trigger", .3)
	frames(3)
	check(drawing._owner == RIGHT and not panel.composition_visible(), "A pressure stroke tucks away the floating panel")
	_tap(right, "primary_click")
	check(drawing._owner == RIGHT and not panel.presented(), "Stick cannot interrupt a stroke")
	right.set_input("trigger", 0.)
	frames(12)
	check(not panel.presented() and drawing.canvas.snapshot().strokes.size() == 1, "Panel stays clear between strokes")
	_tap(right, "primary_click")
	check(panel.presented(), "Stick recalls the palette")
	await _select(right, panel.HIDE_PALETTE)
	check(not panel.presented() and drawing.canvas.snapshot().strokes.size() == 1, "Hiding from the palette cannot start ink")
	_tap(right, "by_button")
	check(not drawing.active, "B exits while the palette is tucked")

	right.invalidate_pose("aim")
	right.invalidate_pose("grip")
	var left := XRControllerTracker.new()
	left.type = XRServer.TRACKER_CONTROLLER
	left.name = LEFT
	left.profile = right.profile
	XRServer.add_tracker(left)
	for key in ["trigger_click","by_button","primary_click"]: left.set_input(key, false)
	left.set_input("trigger", 0.)
	await _aim(left)
	app.settings.set_value("drawing","left_handed",false)
	app._open_toolbox("doodle")
	frames(3)
	check(drawing.pen == LEFT and panel.presented() and panel._page == "draft", "Only left controller sees the saved draft")
	_tap(left, "primary_click")
	check(panel.presented() and panel.blocked(), "Cannot hide the choice that blocks drawing")
	await _select(left, panel.RESUME)
	check(not panel.blocked() and drawing.canvas.snapshot().strokes.size() == 1, "Left controller resumes the right controller's draft")
	await _select(left, panel.FINISH)
	_tap(left, "primary_click")
	check(panel.presented() and panel._page == "finish", "Finish controls stay accessible")
	_tap(left, "by_button")
	await _aim(left)
	_tap(left, "primary_click")
	check(not panel.presented(), "Stick hides the palette")
	left.set_input("trigger", .4)
	frames(2)
	await _aim(right)
	frames(32)
	check(drawing.pen == LEFT and drawing._owner == LEFT, "Returning controller cannot steal the active pen")
	left.set_input("trigger", 0.)
	frames(15)
	check(drawing.pen == RIGHT and not panel._state.floating and panel.presented(), "Two hands restore the saved pen and wrist")
	check(drawing.canvas.snapshot().strokes.size() == 2, "Role change retains both strokes")
	right.set_input("primary", Vector2(0., .5))
	frames(2)
	_tap(left, "primary_click")
	check(not panel._state.floating, "Stick does not take over from an active second controller")
	right.set_input("primary", Vector2.ZERO)
	app.controller_presence.update(RIGHT, 3.2)
	_tap(left, "primary_click")
	check(drawing.pen == LEFT and panel.presented() and panel._state.floating, "Stick can park an idle but still tracked controller")
	await _aim(left, panel.BRUSH)
	left.set_input("trigger_click", true)
	await _aim(right, panel.BRUSH)
	frames(32)
	check(drawing.pen == LEFT and drawing._menus.has(LEFT), "Picking up the parked controller waits for a captured menu press")
	left.set_input("trigger_click", false)
	frames(2)
	check(drawing.pen == RIGHT and not panel._state.floating and drawing.canvas.snapshot().strokes.size() == 2, "Release restores the wrist without a stray stroke")
	right.invalidate_pose("aim")
	await process_frame
	frames(10)
	check(drawing.pen == RIGHT and not panel._state.floating, "Brief tracking loss does not change roles")
	await _aim(right)
	frames(30)
	check(drawing.pen == RIGHT and not panel._state.floating, "A recovered hand clears the pending change")
	right.invalidate_pose("aim")
	await process_frame
	frames(32)
	check(drawing.pen == LEFT and panel.presented() and panel._state.floating, "A stale grip without aim cannot strand the other hand")
	await _select(left, panel.NEW)
	await _select(left, panel.CONFIRM_NEW)
	check(drawing.canvas.is_empty() and not panel.blocked(), "New drawing and confirmation work with just the left controller")
	_tap(left, "by_button")
	check(not drawing.active and not app.settings.get_value("drawing","left_handed",true), "Y exits without changing the saved preference")
	XRServer.remove_tracker(left)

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
	for i in 300:
		if drawing.panel.visible: break
		await process_frame
		drawing.tick(.015)
	check(drawing.panel.visible, "Brush preparation finished")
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
	# A deliberate second pinch soon after lifting the pen used to be
	# swallowed until the fingers opened for a third time.
	fingers(hand,start,.1)
	frames(3)
	check(drawing._owner == LEFT, "Wide opening allows a quick second stroke")
	fingers(hand,start+Vector3.RIGHT*.06,.1)
	frames(2)
	fingers(hand,start,.35)
	frames(3)
	check(drawing._owner.is_empty() and drawing.canvas.snapshot().strokes.size() == 2, "Quick stroke committed")
	fingers(hand,start,.1)
	frames(20)
	check(drawing._owner.is_empty(), "Small flickering gap still cannot start another stroke")
	if drawing.canvas.snapshot().strokes.size() == 2: drawing._action("undo", null)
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
	for key in ["grip_click","trigger_click","ax_button","primary_click"]:
		controller.set_input(key, false)
		app.controller_bindings.press(RIGHT, key)
	app.controller_bindings.cancel_hand(RIGHT)
	check(app.controller_bindings.blocked[RIGHT].size() == 4, "Controller cancellation captured the held buttons")
	app._tick_doodle(.015)
	check(app.controller_bindings.blocked[RIGHT].is_empty(), "A tracked open controller clears missed releases")
	controller.set_input("trigger_click",true)
	app._tick_doodle(.015)
	check(drawing._owner == RIGHT, "First trigger press works after focus returns")
	controller.set_input("trigger_click",false)
	await _pressure(controller,pose)
	drawing.panel.request_close()
	check(eyes.active(), "Exit restores eye pointing")
	check(not app.hand_pointers[LEFT].allow_quick_pinch.is_valid() and not app.hand_pointers[RIGHT].allow_quick_pinch.is_valid(), "Exit restores normal pinch filtering")
	await _single_pad(controller)
	for tracker in [head,hand,controller]: XRServer.remove_tracker(tracker)
	app.queue_free()
	await process_frame
	print("Drawing tracker integration: %d checks, %d failures" % [checks,failed])
	quit(1 if failed else 0)
