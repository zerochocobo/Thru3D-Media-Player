extends SceneTree
const Visuals := preload("res://scripts/input_visuals.gd")
var failures: Array[String] = []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var origin := XROrigin3D.new()
	root.add_child(origin)
	var visuals := Visuals.new()
	visuals.use_runtime_models = false
	origin.add_child(visuals)
	var controllers := []
	var trackers := []
	for side in ["left", "right"]:
		var controller := XRControllerTracker.new()
		controller.name = side + "_hand"
		controller.set_pose("grip", Transform3D(Basis.IDENTITY, Vector3(0.2, 1.3, -0.4)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		controller.set_pose("aim", Transform3D(Basis.IDENTITY, Vector3(0.2, 1.3, -0.6)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		XRServer.add_tracker(controller)
		controllers.append(controller)
		var tracker := XRHandTracker.new()
		tracker.name = "/user/hand_tracker/" + side
		tracker.hand = XRPositionalTracker.TRACKER_HAND_LEFT if side == "left" else XRPositionalTracker.TRACKER_HAND_RIGHT
		tracker.has_tracking_data = false
		XRServer.add_tracker(tracker)
		trackers.append(tracker)
	await process_frame
	visuals.update_visibility(true)
	for hand in visuals.hands:
		var entry: Dictionary = visuals.hands[hand]
		check(entry.controller_gate.visible and not entry.hand_gate.visible, hand + " shows controller only")
		check(entry.grip.pose == "grip", "Model uses grip rather than ray aim")
		check(visuals._has_mesh(entry.fallback), "Runtime-free controller has geometry")
		var skeleton := visuals._find_skeleton(entry.hand_fallback)
		check(skeleton != null and skeleton.get_bone_count() >= 26, "Fallback hand is fully rigged")
		check(skeleton.get_child(skeleton.get_child_count() - 1) is XRHandModifier3D, "Fallback hand has tracked skeleton modifier")
		check(visuals._has_mesh(entry.hand_fallback), "Fallback hand has skinned geometry")
	# Space Pro keeps grip tracking when its optical hand leaves the camera.
	for profile in ["ext/hand_interaction_ext", "microsoft/hand_interaction"]:
		controllers[1].set_tracker_profile("/interaction_profiles/" + profile)
		visuals.update_visibility(true)
		var state: Dictionary = visuals.snapshot().right_hand
		check(state.grip.tracked and not state.hand_visible and not state.controller_visible and state.controller_hidden_reason == "hand_profile", "Lost hand never becomes a controller: " + profile)
		check(visuals.hands.left_hand.controller_gate.visible, "Hand profile suppresses only its own grip")
	controllers[1].set_tracker_profile("/interaction_profiles/bytedance/pico4_controller")
	visuals.update_visibility(true)
	check(visuals.hands.right_hand.controller_gate.visible, "Switching back to a physical profile restores the controller")
	# Space Pro with one controller on: the other hand is reported as a tracked controller as well.
	check(visuals.model_ready() == {"left_hand": false, "right_hand": false}, "No runtime models without a runtime")
	var presence := preload("res://scripts/controller_presence.gd").new()
	presence.pico = true; presence.space_pro = true; visuals.presence = presence
	controllers[0].set_tracker_profile("/interaction_profiles/bytedance/pico4s_controller")
	visuals.update_visibility(true)
	check(visuals.hands.left_hand.controller_gate.visible, "Both controllers show until the runtime tells them apart")
	presence.note_models({"left_hand": false, "right_hand": true}, 1.0)
	visuals.update_visibility(true, {"left_hand": 1.0, "right_hand": 1.0})
	check(not visuals.hands.left_hand.controller_gate.visible and visuals.hands.right_hand.controller_gate.visible, "A controller that is not there is not drawn")
	check(visuals.snapshot().left_hand.controller_hidden_reason == "controller_absent" and visuals.snapshot().left_hand.grip.finite, "Diagnostic names the absent controller")
	trackers[0].has_tracking_data = true
	trackers[0].hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	visuals.update_visibility(true)
	check(visuals.hands.left_hand.hand_gate.visible, "The bare hand on that side is still drawn")
	trackers[0].has_tracking_data = false
	presence.touch("left_hand")
	visuals.update_visibility(true)
	check(visuals.hands.left_hand.controller_gate.visible, "A controller that is used is drawn again")
	visuals.presence = null
	controllers[0].set_tracker_profile("")
	controllers[1].set_tracker_profile("")
	# Optical tracking wins even while emulated controller poses remain valid.
	trackers[1].has_tracking_data = true
	trackers[1].hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	visuals.update_visibility(true)
	check(visuals.hands.right_hand.hand_gate.visible and not visuals.hands.right_hand.controller_gate.visible, "Optical hand suppresses controller duplicate")
	check(visuals.hands.left_hand.controller_gate.visible, "Other hand ownership is independent")
	visuals.update_visibility(true, {}, true, {"right_hand": true})
	check(not visuals.hands.right_hand.hand_gate.visible and not visuals.hands.right_hand.controller_gate.visible, "Hand lock hides optical mesh without exposing the emulated controller")
	check(visuals.hands.left_hand.controller_gate.visible, "Hand lock leaves the physical controller visible")
	check(trackers[1].has_tracking_data, "Hand lock preserves tracking for recovery")
	visuals.update_visibility(true)
	check(visuals.hands.right_hand.hand_gate.visible, "Default call restores original unlocked visual behavior")
	visuals.update_visibility(true, {}, true, {}, false)
	check(not visuals.hands.right_hand.hand_gate.visible and not visuals.hands.right_hand.controller_gate.visible, "Hidden hand models do not expose the emulated controller")
	check(visuals.hands.left_hand.controller_gate.visible, "Hidden hand models leave physical controllers visible")
	check(trackers[1].has_tracking_data, "Hidden hand models preserve tracking for pointing")
	# Watching with nothing interactive hides everything; an open book still draws the optical hands
	# (they turn its pages) but not the controller beside them (the book draws its wand there).
	visuals.update_visibility(true, {}, false)
	check(not visuals.hands.right_hand.hand_gate.visible and not visuals.hands.left_hand.controller_gate.visible, "Nothing is drawn while only watching")
	visuals.update_visibility(true, {}, false, {}, true, {}, true)
	check(visuals.hands.right_hand.hand_gate.visible and not visuals.hands.left_hand.controller_gate.visible, "While reading, tracked hands are drawn and controllers are not")
	visuals.update_visibility(true, {}, false, {}, false, {}, true)
	check(not visuals.hands.right_hand.hand_gate.visible, "Hand models turned off stay off while reading")
	visuals.update_visibility(true)
	var hand_material: ShaderMaterial = visuals._material
	check(hand_material.render_priority > 25 and hand_material.render_priority < 28, "Hand models draw after menu holes and before the wrist watch")
	check("depth_draw_always" in hand_material.shader.code and "ALPHA=1.0" in hand_material.shader.code, "Ordered hand pass stays solid and keeps writing depth")
	# The bundled hand: a depth pass after every menu hole, then the translucent colour pass.
	var hand_depth: ShaderMaterial = visuals._hand_material
	var hand_colour := hand_depth.next_pass as ShaderMaterial
	check(hand_depth.render_priority >= 25 and hand_depth.render_priority < hand_colour.render_priority and hand_colour.render_priority == visuals.MODEL_PRIORITY, "Translucent hand lays down depth after the menu holes and before its colour")
	check("depth_draw_always" in hand_depth.shader.code and "ALPHA = 0.0" in hand_depth.shader.code, "Depth pass leaves the picture alone")
	for hand in visuals.hands:
		for mesh: MeshInstance3D in visuals.hands[hand].hand_fallback.find_children("*", "MeshInstance3D", true, false):
			check(mesh.material_override == hand_depth, hand + " bundled hand is translucent")
			var colours: PackedColorArray = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
			var fades := Array(colours).map(func(c: Color) -> float: return c.r)
			check(not fades.is_empty() and fades.min() < 0.01 and fades.max() > 0.99, hand + " mesh carries its wrist fade")
		for mesh: MeshInstance3D in visuals.hands[hand].fallback.find_children("*", "MeshInstance3D", true, false):
			check(mesh.material_override != hand_depth, hand + " generic controller stays solid")
	var runtime_model := MeshInstance3D.new(); runtime_model.mesh = BoxMesh.new()
	var runtime_source := StandardMaterial3D.new(); runtime_source.albedo_color = Color(0.3, 0.4, 0.5)
	runtime_source.vertex_color_use_as_albedo = true
	runtime_model.mesh.surface_set_material(0, runtime_source)
	var pico_surface := MeshInstance3D.new(); pico_surface.mesh = BoxMesh.new()
	var pico_material := ShaderMaterial.new(); pico_material.shader = visuals.PicoModel.MATERIAL_SHADER
	pico_surface.set_surface_override_material(0, pico_material); runtime_model.add_child(pico_surface)
	visuals._prepare_meshes(runtime_model, false)
	var runtime_material := runtime_model.get_active_material(0) as ShaderMaterial
	check(runtime_material != null and runtime_material.render_priority == visuals.MODEL_PRIORITY, "Runtime controller model draws in the hands' ordered slot")
	check(runtime_material != null and runtime_material.get_shader_parameter("albedo") == runtime_source.albedo_color and runtime_material.get_shader_parameter("vertex_color") == true and runtime_material.get_shader_parameter("studio_light") == false, "Runtime controller keeps its flat source colours")
	check(pico_surface.get_active_material(0).render_priority == visuals.MODEL_PRIORITY, "PICO controller model draws in the hands' ordered slot")
	var controller_code: String = visuals.PicoModel.MATERIAL_SHADER.code
	check("depth_draw_always" in controller_code and "ALPHA = 1.0" in controller_code, "Ordered controller pass stays solid and keeps writing depth")
	runtime_model.free()
	check(visuals.snapshot().right_hand.controller_hidden_reason == "optical_hand", "Diagnostic explains hand ownership")
	visuals.update_visibility(true, {"left_hand": 1.0, "right_hand": 1.0}, false)
	check(not visuals.hands.left_hand.controller_gate.visible and not visuals.hands.right_hand.hand_gate.visible, "Hidden panels suppress both controller and optical-hand models without disabling tracking")
	check(trackers[1].has_tracking_data and controllers[0].get_pose("grip").has_tracking_data, "Presentation visibility leaves both tracking sources active")
	check(visuals.snapshot().left_hand.controller_hidden_reason == "interaction_hidden", "Diagnostic distinguishes closed panels from missing models")
	visuals.update_visibility(true, {"left_hand": 1.0, "right_hand": 1.0}, true)
	check(visuals.hands.left_hand.controller_gate.visible and visuals.hands.right_hand.hand_gate.visible, "Opening a panel restores the currently tracked input models together")
	visuals.update_visibility(false)
	check(not visuals.hands.left_hand.controller_gate.visible and not visuals.hands.right_hand.hand_gate.visible, "Lost focus hides both input sources")
	check(visuals.snapshot().left_hand.controller_hidden_reason == "not_focused_or_head_untracked", "Diagnostic explains focus/head gate")
	visuals.update_visibility(true, {"left_hand": 0.0, "right_hand": 1.0})
	check(not visuals.hands.left_hand.controller_gate.visible, "An idle controller model hides independently")
	check(visuals.snapshot().left_hand.controller_hidden_reason == "feedback_hidden", "Diagnostic explains feedback gate")
	trackers[1].has_tracking_data = false
	controllers[1].invalidate_pose("grip")
	visuals.update_visibility(true)
	check(not visuals.hands.right_hand.hand_gate.visible and not visuals.hands.right_hand.controller_gate.visible, "Tracking loss hides stale geometry")
	check(visuals.snapshot().right_hand.controller_hidden_reason == "grip_untracked" and visuals.snapshot().right_hand.aim.tracked, "Diagnostic distinguishes missing grip from working aim")
	trackers[0].has_tracking_data = true
	trackers[0].hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	visuals.update_visibility(true)
	check(visuals.hands.left_hand.controller_gate.visible and not visuals.hands.left_hand.hand_gate.visible, "Controller-inferred joints do not replace controller model")
	# Runtime assets replace fallback only after actual mesh geometry is present.
	var runtime := Node3D.new()
	visuals.hands.left_hand.grip.add_child(runtime)
	visuals.hands.left_hand.ext = runtime
	visuals.update_visibility(true)
	check(visuals.hands.left_hand.fallback.visible, "Empty runtime scene retains fallback")
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	runtime.add_child(mesh)
	visuals.update_visibility(true)
	check(not visuals.hands.left_hand.fallback.visible and runtime.visible, "Loaded runtime geometry replaces fallback")
	runtime.remove_child(mesh)
	mesh.free()
	visuals.update_visibility(true)
	check(visuals.hands.left_hand.fallback.visible, "Runtime removal restores fallback")
	for tracker in controllers + trackers: XRServer.remove_tracker(tracker)
	origin.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Input visuals: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
