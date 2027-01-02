extends SceneTree
const Main := preload("res://scripts/main.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func world_ray_visible(main: Node3D, hand: String) -> bool:
	var line: Node3D = main.controller_feedback.hands[hand].nodes.get("line")
	return line != null and line.visible

func update(main: Node3D, delta: float = 0.014) -> void:
	main._update_hand_input(delta)
	main._update_photo_inspect()
	main._update_controller_feedback(delta)
	for hand in Main.ControllerBindings.HANDS: main._update_menu_pointer(hand)

func models_visible(main: Node3D, hand: String, optical: bool) -> bool:
	var entry: Dictionary = main.input_visuals.hands[hand]
	return entry.hand_gate.visible if optical else entry.controller_gate.visible

func nothing_drawn(main: Node3D) -> bool:
	for hand in Main.ControllerBindings.HANDS:
		if models_visible(main, hand, true) or models_visible(main, hand, false) or world_ray_visible(main, hand) or main.hand_marks[hand].visible: return false
	return true

func turn_hand(controller: XRControllerTracker, yaw: float) -> void:
	for key in ["aim", "grip"]:
		var pose: Transform3D = controller.get_pose(key).transform
		controller.set_pose(key, Transform3D(Basis(Vector3.UP, yaw), pose.origin), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)

func run() -> void:
	var main := Main.new(); main.settings_path = "user://photo-input-visibility-%d.cfg" % Time.get_ticks_usec()
	root.add_child(main); main.set_process(false)
	main.photo.set_process(false); main.video.set_process(false)
	main.photo_menu.set_process(false); main.video_menu.set_process(false); main.recent_menu.set_process(false)
	main.recent_menu.dismiss(); main.video_menu.dismiss(); main.photo_menu.dismiss()
	main.photo_active = true; main.player_menu = main.photo_menu
	main.display.preview = false; main.display.session_state = "session_focussed"
	var photo: Node3D = main.photo
	photo.history_enabled = false; photo.auto_depth = false
	photo.local_uri = "file:///visibility.png"
	var image := Image.create(256, 128, false, Image.FORMAT_RGB8); image.fill(Color.WHITE)
	photo._texture = ImageTexture.create_from_image(image); photo._size = Vector2(256, 128)
	photo.material.set_shader_parameter("photo_texture", photo._texture)
	photo._detail_material.set_shader_parameter("photo_texture", photo._texture)
	photo.panel.visible = true
	var head := XRPositionalTracker.new(); head.type = XRServer.TRACKER_HEAD; head.name = "head"
	head.set_pose("default", Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(head)
	var controllers := []
	var trackers := []
	var aims := []
	for side in ["left", "right"]:
		var pose := Transform3D(Basis.IDENTITY, Vector3(-0.2 if side == "left" else 0.2, 1.4, -0.4))
		var controller := XRControllerTracker.new(); controller.name = side + "_hand"
		for key in ["aim", "grip"]: controller.set_pose(key, pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		XRServer.add_tracker(controller); controllers.append(controller)
		var tracker := XRHandTracker.new(); tracker.name = "/user/hand_tracker/" + side
		tracker.hand = XRPositionalTracker.TRACKER_HAND_LEFT if side == "left" else XRPositionalTracker.TRACKER_HAND_RIGHT
		tracker.has_tracking_data = false; tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
		tracker.set_pose("default", pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		XRServer.add_tracker(tracker); trackers.append(tracker)
		var aim := XRControllerTracker.new(); aim.name = "/user/fbhandaim/" + side
		aim.set_pose("default", pose, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		aim.set_input("index_pinch", false)
		XRServer.add_tracker(aim); aims.append(aim)
	await process_frame
	for optical in [false, true]:
		for tracker in trackers: tracker.has_tracking_data = optical
		for projection in [1, 2, 3]:
			# Immersive pictures are watched like immersive video: nothing drawn until the controls or the magnifier.
			photo.set_projection(projection); main._place_screen()
			update(main, 6.0)
			check(photo.geometry != Main.Geometry.Geometry.FLAT and not main._input_feedback_visible(), "Immersive photo hides input visuals without a panel: %s/%d" % [optical, projection])
			for hand in Main.ControllerBindings.HANDS:
				var entry: Dictionary = main.input_visuals.hands[hand]
				check(not entry.hand_gate.visible and not entry.controller_gate.visible and not world_ray_visible(main, hand), "Immersive photo draws no hand, controller or ray: %s/%d/%s" % [optical, projection, hand])
			main.photo_menu.visible = true; main.photo_menu.refresh(); update(main, 0.0)
			check(main._input_feedback_visible() and Main.ControllerBindings.HANDS.all(func(hand): return main.input_visuals.hands[hand].hand_gate.visible if optical else main.input_visuals.hands[hand].controller_gate.visible), "Immersive photo controls bring the hands back: %s/%d" % [optical, projection])
			main.photo_menu.dismiss(); update(main, 0.0)
			check(not main._input_feedback_visible(), "Closing immersive photo controls hides them again: %s/%d" % [optical, projection])
			photo.inspect = true; update(main, 0.0)
			check(main._input_feedback_visible() and Main.ControllerBindings.HANDS.all(func(hand): return main.input_visuals.hands[hand].hand_gate.visible if optical else main.input_visuals.hands[hand].controller_gate.visible), "The magnifier shows the hands on an immersive photo: %s/%d" % [optical, projection])
			photo.inspect = false; update(main, 0.0)
		# A flat picture on its own is watched like a flat film (user, 2027-01-02).
		photo.set_projection(0); main._place_screen(); update(main, 6.0)
		check(main._active_menu() == null and not main._input_feedback_visible() and nothing_drawn(main), "A flat photo draws no hand, controller or ray without a panel: %s" % optical)
		main._update_corner_hover()
		check(not main._corner_buttons_offered("right_hand") and not main._corner_buttons_offered(), "Its corner buttons leave the trigger to the controls: %s" % optical)
		if not optical:
			main._reveal_ray("right_hand"); update(main)
			check(world_ray_visible(main, "right_hand") and not world_ray_visible(main, "left_hand") and main.input_visuals.hands.right_hand.controller_gate.visible,
				"A plain grip shows that hand's ray")
			check(main._corner_buttons_offered("right_hand") and not main._corner_buttons_offered("left_hand"), "and its corner buttons")
			update(main, 9.0); update(main)
			check(nothing_drawn(main) and main._ray_reveal.is_empty(), "Left alone it goes away again")
			main._grip_tap["left_hand"] = false; main._end_grip_tap("left_hand"); update(main)
			check(world_ray_visible(main, "left_hand"), "Releasing the grip is what shows it")
			photo.set_projection(1); update(main)
			check(nothing_drawn(main) and not main._ray_reveal_allowed(), "An immersive picture takes it away")
			photo.set_projection(0); update(main)
			main._begin_grab("right_hand")
			check(not main._grab.is_empty() and nothing_drawn(main), "Pressing alone draws nothing")
			turn_hand(controllers[1], 0.2); main._update_grab(); update(main)
			check(main._grab.get("moved", false) and world_ray_visible(main, "right_hand"), "A drag shows the ray that moves the picture")
			main._grab = {}; turn_hand(controllers[1], 0.0); update(main, 9.0); update(main)
			check(nothing_drawn(main), "and it goes away after the drag")
		photo.queue = [{"uri":"file:///visibility.png"}, {"uri":"file:///second.png"}] as Array[Dictionary]
		for needed in [["tapped sides", func(on): photo.tap_turns = on], ["a comic archive", func(on): photo.archive_mode = on], ["the magnifier", func(on): photo.inspect = on]]:
			needed[1].call(true); update(main, 6.0)
			check(main._input_feedback_visible() and Main.ControllerBindings.HANDS.all(func(hand): return models_visible(main, hand, optical)), "Hands stay for %s: %s" % [needed[0], optical])
			needed[1].call(false); update(main, 0.0)
			check(nothing_drawn(main), "and go with %s: %s" % [needed[0], optical])
		for layout in [1, 2, 3]:
			photo.gallery.mode = layout; update(main, 6.0)
			check(Main.ControllerBindings.HANDS.all(func(hand): return world_ray_visible(main, hand)), "Photo layouts retain stationary rays: %s/%d" % [optical, layout])
			for hand in Main.ControllerBindings.HANDS:
				var feedback: Dictionary = main.controller_feedback.hands[hand]
				check(models_visible(main, hand, optical) and feedback.opacity == 1.0, "Tracked photo model stays visible after idle: %s/%d/%s" % [optical, layout, hand])
				if optical: check(main.hand_marks[hand].visible and main._move_pose(hand) == null, "Optical photo ray needs no controller grip: " + hand)
		photo.gallery.mode = 0
		main.photo_menu.visible = true; main.photo_menu.refresh(); update(main, 6.0)
		check(Main.ControllerBindings.HANDS.all(func(hand): return main.photo_menu._pointers[hand].line.visible and not world_ray_visible(main, hand)), "Photo panel owns visible rays without duplicate world rays")
		main.photo_menu.dismiss(); update(main, 0.0)
		check(nothing_drawn(main), "Dismissing a photo panel hides them with it: %s" % optical)
	# The wall is pointed at: it stands for every interactive layout below.
	photo.gallery.mode = 1; update(main)
	# Switching media must apply video's hidden-panel policy on the same frame.
	main.photo_active = false; main.player_menu = main.video_menu; update(main, 0.0)
	check(not main._input_feedback_visible(), "Video keeps a separate panel-only visibility policy")
	for hand in Main.ControllerBindings.HANDS:
		check(not main.input_visuals.hands[hand].hand_gate.visible and not main.hand_marks[hand].visible and not world_ray_visible(main, hand), "Returning to video hides optical visuals immediately: " + hand)
	main.photo_active = true; main.player_menu = main.photo_menu; update(main, 0.0)
	check(Main.ControllerBindings.HANDS.all(func(hand): return main.input_visuals.hands[hand].hand_gate.visible and world_ray_visible(main, hand)), "Returning to photos needs no pinch or wake")
	main.display.session_state = "session_visible"; update(main)
	check(Main.ControllerBindings.HANDS.all(func(hand): return not main.input_visuals.hands[hand].hand_gate.visible and not main.hand_marks[hand].visible and not world_ray_visible(main, hand)), "System focus loss still hides photo input visuals")
	main.display.session_state = "session_focussed"; update(main)
	check(Main.ControllerBindings.HANDS.all(func(hand): return main.input_visuals.hands[hand].hand_gate.visible and world_ray_visible(main, hand)), "Photo visuals recover immediately with input focus")
	for aim in aims: aim.invalidate_pose("default")
	update(main)
	check(Main.ControllerBindings.HANDS.all(func(hand): return not main.hand_marks[hand].visible and not world_ray_visible(main, hand)), "Missing optical aim never leaves stale rays")
	# PICO's joint-based pointing path has no dedicated runtime aim tracker.
	for aim in aims: XRServer.remove_tracker(aim)
	aims.clear()
	for index in trackers.size():
		var center := Vector3(-0.2 if index == 0 else 0.2, 1.4, -0.4)
		var knuckle := center + Vector3(0.03, 0, 0.07)
		var points := [center - Vector3(0.03, 0, 0), center + Vector3(0.03, 0, 0), knuckle, knuckle.lerp(center + Vector3(0.03, 0, 0), 0.36), knuckle.lerp(center + Vector3(0.03, 0, 0), 0.7)]
		for joint in Main.HandPointer.JOINTS.size():
			trackers[index].set_hand_joint_flags(Main.HandPointer.JOINTS[joint], Main.HandPointer.POSITION_FLAGS)
			trackers[index].set_hand_joint_transform(Main.HandPointer.JOINTS[joint], Transform3D(Basis.IDENTITY, points[joint]))
	update(main, 6.0)
	for hand in Main.ControllerBindings.HANDS:
		check(main.hand_pointers[hand].provider == "joints" and main.hand_marks[hand].visible and world_ray_visible(main, hand), "Joint-based photo pointing stays visible without runtime aim: " + hand)
	for tracker in trackers: tracker.has_tracking_data = false
	for controller in controllers:
		controller.invalidate_pose("aim"); controller.invalidate_pose("grip")
	update(main)
	check(Main.ControllerBindings.HANDS.all(func(hand): return not main.input_visuals.hands[hand].hand_gate.visible and not main.input_visuals.hands[hand].controller_gate.visible and not world_ray_visible(main, hand)), "Tracking loss still hides stale models and rays")
	for tracker in controllers + trackers + aims + [head]: XRServer.remove_tracker(tracker)
	main.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Photo input visibility: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
