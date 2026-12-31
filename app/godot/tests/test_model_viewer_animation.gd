extends SceneTree
## The normal GLB viewer, including the ray-operated clip picker and timeline. An optional
## user argument is a second, externally sourced GLB with at least two named skeletal clips.
const Viewer := preload("res://scripts/model_viewer/model_viewer.gd")
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Bar := preload("res://scripts/model_viewer/model_viewer_bar.gd")
const Decor := preload("res://scripts/scene_import/scene_decor.gd")
const DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
const SceneryMenu := preload("res://scripts/scenery_menu.gd")
const BackgroundLibrary := preload("res://scripts/background_library.gd")
var _checks := 0
var _failed := 0
var _bar: Node3D

class DecorHost extends Node:
	var settings := ConfigFile.new()
	var background := {"choice": "dark"}
	var scenery: Variant = null
	var scenery_menu: Variant = null
	var scene_import: Variant = null
	var model_viewer: Variant = null
	var display: Variant = null
	var low_end_gpu := false
	var xr_origin := Node3D.new()
	var xr_camera := Node3D.new()

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failed += 1
		print("FAILED: ", message)

func _export(path: String, rigged: bool, animated: bool = true) -> bool:
	var model := Node3D.new()
	var part := MeshInstance3D.new()
	part.name = "Model"
	model.add_child(part)
	if rigged:
		var rig := Skeleton3D.new()
		rig.name = "Rig"
		model.add_child(rig)
		rig.add_bone("Root")
		rig.add_bone("Joint")
		rig.set_bone_parent(1, 0)
		rig.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0)))
		rig.reset_bone_poses()

		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		for point: Vector3 in [Vector3(-0.2, 0, 0), Vector3(0.2, 0, 0), Vector3(0, 0.5, 0),
				Vector3(-0.2, 0.5, 0), Vector3(0.2, 0.5, 0), Vector3(0, 1, 0)]:
			surface.set_bones(PackedInt32Array([1 if point.y > 0.5 else 0, 0, 0, 0]))
			surface.set_weights(PackedFloat32Array([1, 0, 0, 0]))
			surface.add_vertex(point)
		surface.generate_normals()
		part.mesh = surface.commit()
		part.skin = rig.create_skin_from_rest_transforms()
		part.skeleton = NodePath("../Rig")
	if rigged and animated:
		var player := AnimationPlayer.new()
		model.add_child(player)
		var library := AnimationLibrary.new()
		var bend := _clip("Rig:Joint", Vector3.FORWARD, 1.0)
		var shift := _clip("Rig:Root", Vector3.RIGHT, 2.0)
		_add_rotation(bend, "Model", Vector3.UP)
		library.add_animation(&"Bend", bend)
		library.add_animation(&"Shift", shift)
		library.add_animation(&"Object only", _clip("Model", Vector3.UP, 3.0))
		player.add_animation_library(&"", library)
	else:
		part.mesh = BoxMesh.new()
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var good := document.append_from_scene(model, state) == OK and document.write_to_filesystem(state, path) == OK
	model.free()
	return good

func _clip(path: String, axis: Vector3, seconds: float) -> Animation:
	var clip := Animation.new()
	clip.length = seconds
	_add_rotation(clip, path, axis)
	return clip

func _add_rotation(clip: Animation, path: String, axis: Vector3) -> void:
	var track := clip.add_track(Animation.TYPE_ROTATION_3D)
	clip.track_set_path(track, NodePath(path))
	clip.rotation_track_insert_key(track, 0.0, Quaternion.IDENTITY)
	clip.rotation_track_insert_key(track, clip.length, Quaternion(axis, PI / 2))

func _row(path: String) -> Dictionary:
	return {"uri": path, "title": path.get_file(), "bytes": FileAccess.get_size(path)}

func _loaded(viewer: Node3D) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while viewer.item().is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	return not viewer.item().is_empty()

func _position(target: int) -> Vector3:
	for button in _bar._buttons:
		if button.target == target: return _bar.to_local(button.node.global_position)
	return Vector3.INF

func _ray(point: Vector3) -> Array[Vector3]:
	var world := _bar.to_global(point)
	var direction := -_bar.global_basis.z.normalized()
	return [world - direction, direction]

func _click(target: int) -> bool:
	var at := _position(target)
	if not at.is_finite(): return false
	var ray := _ray(at)
	var used: bool = _bar.press_pointer("right_hand", ray[0], ray[1], true)
	_bar.release_pointer("right_hand", ray[0], ray[1], true)
	return used

func _picker(key: String) -> int:
	for target in _bar._choices.targets:
		if str(_bar._choices.targets[target].get("key", "")) == key: return target
	return -1

func _timeline(fraction: float) -> Array[Vector3]:
	return _slider_ray(_bar._seek_target, fraction)

func _slider_ray(target: int, fraction: float) -> Array[Vector3]:
	var slider: Dictionary = _bar._choices.sliders[target]
	var pos := Vector3(float(slider.left) + slider.width * fraction, 0, 0)
	return _ray(_bar.to_local(slider.node.to_global(pos)))

func _run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/checks/model-animation-%s" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var glb := directory.path_join("rig.glb")
	var static_glb := directory.path_join("box.glb")
	var pose_glb := directory.path_join("pose-only.glb")
	_check(_export(glb, true) and _export(static_glb, false) and _export(pose_glb, true, false), "Original weighted rigs and box export")
	if not FileAccess.file_exists(glb):
		_finish()
		return
	var library := Library.new()
	library.directory = directory.path_join("library")
	root.add_child(library)
	library.load_catalog()
	var viewer := Viewer.new()
	root.add_child(viewer)
	viewer.setup(null, library, null)
	viewer.props.cache_dir = directory.path_join("cache")
	_bar = viewer.bar

	var old := Loader.new().load_scene(glb, "prop-high", {"cache_dir": viewer.props.cache_dir})
	_check(old.has("root"), "Old static prop cache populates")
	if old.has("root"):
		_check(old.root.find_children("*", "AnimationPlayer", true, false).is_empty(), "Props strip animation")
		old.root.free()

	var folder := [_row(glb), _row(static_glb)]
	viewer.open(folder[0], folder)
	_check(await _loaded(viewer), "GLB opens through the viewer")
	if viewer.animation.player == null:
		_check(false, "The viewer kept the imported animation player")
		_finish()
		return
	_check(not viewer.item().cached, "An old static cache cannot satisfy the viewer request")
	var state := viewer.animation.snapshot()
	_check(state.clips == PackedStringArray(["Bend", "Shift"]), "Scene-only tracks and clips are stripped")
	_check(state.clip == &"Bend" and not state.playing and state.position == 0, "Opens on the first clip, paused at the start")
	var bend: Animation = viewer.animation.player.get_animation(&"Bend")
	_check(bend.get_track_count() == 1, "Bone rotation survives alongside filtered object rotation")
	var rig: Skeleton3D = viewer.item().node.find_children("*", "Skeleton3D", true, false)[0]
	var joint := rig.find_bone("Joint")
	var neutral := rig.get_bone_pose_rotation(joint)
	var at := _timeline(0.25)
	_check(_bar.press_pointer("right_hand", at[0], at[1], true) and _bar.has_pointer_capture(), "Ray presses timeline")
	var other := _timeline(0.9)
	_bar.update_pointer("left_hand", other[0], other[1], true)
	_check(absf(viewer.animation.position() - 0.25) < 0.02, "Other ray cannot seek")
	at = _timeline(0.75)
	_bar.update_pointer("right_hand", at[0], at[1], true)
	_check(absf(viewer.animation.position() - 0.75) < 0.02 and neutral.angle_to(rig.get_bone_pose_rotation(joint)) > 0.8,
		"Dragging previews the pose immediately")
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_check(not _bar.has_pointer_capture() and not viewer.animation.playing(), "Releasing while paused keeps the pose")
	_check(_click(Bar.ANIMATION_PLAY) and viewer.animation.playing(), "Play button resumes from the scrubbed point")
	await create_timer(0.05).timeout
	_check(viewer.animation.position() > 0.75, "Play advances the clip")
	at = _timeline(0.5)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_check(not viewer.animation.player.is_playing(), "Playback stops during drag")
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_check(viewer.animation.player.is_playing(), "Release resumes a playing clip")
	_check(_click(Bar.ANIMATION_PLAY) and not viewer.animation.playing(), "The same button pauses")
	_check(_click(Bar.ANIMATION_RESET) and viewer.animation.position() == 0, "Reset returns to first frame and pauses")
	at = _timeline(0.85)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_check(_click(_picker("animation_clip")) and _bar._choices.opened == "animation_clip", "Ray opens clip picker")
	var choice_id := -1
	for target in _bar._choices.targets:
		var entry: Dictionary = _bar._choices.targets[target]
		if str(entry.get("value", "")) == "clip:Shift": choice_id = target
	_check(_click(choice_id) and viewer.animation.clip == &"Shift", "Ray selects the second clip")
	_check(viewer.animation.position() == 0 and viewer.animation.duration() > 1.9 and neutral.angle_to(rig.get_bone_pose_rotation(joint)) < 0.01,
		"Clip switch clears the pose left on an untracked bone")
	at = _slider_ray(_bar._scale_target, 1.0)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_bar.release_pointer("right_hand", at[0], at[1], true)
	var largest: float = viewer.props.size_of(viewer.item())
	_check(largest <= Viewer.MAX_PREVIEW_SIZE + 0.001 and largest > Viewer.MAX_PREVIEW_SIZE * Bar.scale_at(-1.0),
		"The end of the scale slider keeps the full-size rig inside the preview limit")
	_check(_click(_bar._choices.sliders[_bar._scale_target].reset.target) and is_equal_approx(viewer.item().node.global_basis.get_scale().x, 1.0),
		"Its reset returns the rig to actual size")
	at = _timeline(1.0)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_check(is_equal_approx(viewer.animation.position(), viewer.animation.duration()), "Timeline reaches the last frame")
	_check(_click(Bar.ANIMATION_PLAY) and viewer.animation.position() < 0.1, "Play at the last frame starts over")
	viewer.animation.player.seek(viewer.animation.duration() - 0.01, true)
	viewer.animation.player.advance(0.02)
	_check(viewer.animation.playing() and viewer.animation.position() < 0.3 and viewer.animation.clip == &"Shift",
		"A named clip automatically loops at the end")
	_click(Bar.ANIMATION_PLAY)
	_click(_picker("animation_clip"))
	for target in _bar._choices.targets:
		if str(_bar._choices.targets[target].get("value", "")) == "random": choice_id = target
	_check(_click(choice_id) and viewer.animation.random and viewer.animation.clip != &"Shift",
		"Random selects a different clip and waits to play")
	var previous_clip := viewer.animation.clip
	_click(Bar.ANIMATION_PLAY)
	viewer.animation.player.seek(viewer.animation.duration() - 0.01, true)
	viewer.animation.player.advance(0.02)
	await process_frame
	await process_frame
	_check(viewer.animation.playing() and viewer.animation.random and viewer.animation.clip != previous_clip,
		"Random picks another clip after playback reaches the end")
	_check(is_equal_approx(float(_bar._choices.sliders[_bar._seek_target].span.y), viewer.animation.duration()),
		"The seek rail follows the random clip's duration")
	_click(Bar.ANIMATION_RESET)
	_check(viewer.animation.random and viewer.animation.position() == 0 and not viewer.animation.playing(),
		"Reset pauses at the current random clip's first frame")
	_speed_cases(viewer)
	await _joint_cases(viewer, rig)

	viewer.command("next", null)
	_check(await _loaded(viewer) and viewer.animation.snapshot().is_empty() and _bar._seek_target < 0 and _bar._speed_target < 0,
		"Static GLB shows no transport or speed controls")
	_check(not viewer.joints.available() and not _position(Bar.JOINT_EDIT).is_finite(), "A static box has no joint edit entry")
	viewer.command("previous", null)
	_check(await _loaded(viewer) and viewer.item().cached and viewer.animation.snapshot().clips == state.clips, "Reopen restores animated cache")
	_check(is_equal_approx(viewer.animation.player.speed_scale, 1.0), "The reopened model starts at normal speed")
	at = _timeline(0.4)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	viewer.close()
	_check(viewer.animation.player == null and not _bar.has_pointer_capture(), "Close releases playback and input")
	viewer.open(_row(pose_glb))
	_check(await _loaded(viewer) and viewer.animation.player == null and viewer.joints.available()
		and _click(Bar.JOINT_EDIT) and viewer.joints.editing, "A skinned GLB without clips can also enter joint editing")
	viewer.command("joint_select", 0)
	viewer.command("joint_rotate_z", {"source_uri": 0, "value": 19.0})
	var static_rig: Skeleton3D = viewer.item().node.find_children("*", "Skeleton3D", true, false)[0]
	var static_turn := static_rig.get_bone_pose_rotation(0)
	viewer.command("pose_save", "Pose without animation")
	viewer.close()
	viewer.open(_row(pose_glb))
	_check(await _loaded(viewer) and viewer.animation.player == null, "Reopen a rig without a clip")
	viewer.command("joint_edit", null)
	viewer.command("pose_pick", "Pose without animation")
	static_rig = viewer.item().node.find_children("*", "Skeleton3D", true, false)[0]
	_check(static_rig.get_bone_pose_rotation(0).is_equal_approx(static_turn) and not static_turn.is_equal_approx(Quaternion.IDENTITY),
		"A saved static skeleton pose is restored without an animation player")
	viewer.close()

	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		viewer.open(_row(args[0]))
		_check(await _loaded(viewer), "External GLB opens by the same route")
		var external := viewer.animation.snapshot()
		_check(external.get("clips", []).size() >= 2, "External GLB keeps multiple skeletal clips")
		_check(viewer.joints.available() and _position(Bar.JOINT_EDIT).is_finite(), "External GLB exposes joint editing")
		if external.get("clips", []).size() >= 2:
			print("External GLB clips: ", external.clips)
			var external_rig: Skeleton3D = viewer.item().node.find_children("*", "Skeleton3D", true, false)[0]
			var bones := PackedFloat32Array()
			for index in external_rig.get_bone_count():
				var rotation := external_rig.get_bone_pose_rotation(index)
				bones.append_array([rotation.x, rotation.y, rotation.z, rotation.w])
			at = _timeline(0.55)
			_bar.press_pointer("right_hand", at[0], at[1], true)
			_bar.release_pointer("right_hand", at[0], at[1], true)
			var moved := false
			for index in external_rig.get_bone_count():
				var prior := Quaternion(bones[4 * index], bones[4 * index + 1], bones[4 * index + 2], bones[4 * index + 3])
				if prior.angle_to(external_rig.get_bone_pose_rotation(index)) > 0.02: moved = true
			_check(moved, "Scrubbing the external sample changes its actual skeletal pose")
			viewer.animation.select_random()
			viewer.animation.set_playing(true)
			var switched := true
			for iteration in 6:
				var last := viewer.animation.clip
				viewer.animation.player.seek(viewer.animation.duration() - 0.01, true)
				viewer.animation.player.advance(0.02)
				switched = switched and viewer.animation.playing() and viewer.animation.clip != last
			_check(switched, "Random completes six loops on the external sample without repeating an action")
		viewer.close()

	var animated_key := Cache.key(glb, Cache.viewer_tier("prop-high"))
	_check(Cache.has(animated_key, viewer.props.cache_dir), "Animated cache key was written")
	var id := library.find("rig.glb", FileAccess.get_size(glb))
	_check(library.remove([id], viewer.props.cache_dir) and not Cache.has(animated_key, viewer.props.cache_dir),
		"Removing the saved model also removes the animated cache")
	viewer.queue_free()
	library.queue_free()
	await process_frame
	await _decor_cases(directory, glb)
	await _named_pose_cases(directory, glb)
	_finish()

func _speed_cases(viewer: Viewer) -> void:
	var animation := viewer.animation
	_check(is_equal_approx(animation.player.speed_scale, 1.0), "Playback defaults to normal speed")
	var at := _slider_ray(_bar._speed_target, 0.0)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_check(is_equal_approx(animation.player.speed_scale, 0.2), "The speed rail reaches a fifth of normal speed")
	var span: Vector3 = _bar._choices.sliders[_bar._speed_target].span
	at = _slider_ray(_bar._speed_target, inverse_lerp(span.x, span.y, 0.5))
	_bar.update_pointer("right_hand", at[0], at[1], true)
	_check(is_equal_approx(animation.player.speed_scale, 0.5) and animation.position() == 0 and not animation.playing()
		and _bar._choices.sliders[_bar._speed_target].label.text == "0.5×", "Dragging speed previews the factor without seeking or resuming")
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_click(Bar.ANIMATION_PLAY)
	animation.player.advance(0.2)
	_check(is_equal_approx(animation.position(), 0.1), "Half speed advances by half the elapsed time")
	at = _slider_ray(_bar._speed_target, 1.0)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_bar.release_pointer("right_hand", at[0], at[1], true)
	animation.player.advance(0.15)
	_check(is_equal_approx(animation.position(), 0.7) and animation.playing(), "Fourfold speed takes effect while playing")
	var clip := animation.clip
	animation.player.seek(animation.duration() - 0.01, true)
	animation.player.advance(0.02)
	_check(animation.clip != clip and is_equal_approx(animation.player.speed_scale, 4.0), "Random loops carry the selected speed into the next clip")
	var before := animation.position()
	_check(_click(Bar.ANIMATION_SPEED_RESET) and is_equal_approx(animation.player.speed_scale, 1.0)
		and is_equal_approx(animation.position(), before) and animation.playing(), "Speed reset returns to 1× without restarting the action")
	animation.set_speed(0.5)
	_check(_click(Bar.ANIMATION_RESET) and animation.position() == 0 and not animation.playing()
		and is_equal_approx(animation.player.speed_scale, 0.5), "Timeline reset leaves the selected speed alone")

func _joint_cases(viewer: Viewer, rig: Skeleton3D) -> void:
	viewer.animation.select(&"Bend")
	viewer.animation.seek(0.4, true)
	viewer.animation.set_playing(true)
	var paused_at := viewer.animation.position()
	var joint := rig.find_bone("Joint")
	var root_bone := rig.get_bone_parent(joint)
	var joint_before := rig.get_bone_pose_rotation(joint)
	var root_before := rig.get_bone_pose_rotation(root_bone)
	var eye := viewer._head().origin
	var aim := [eye, Vector3.FORWARD]
	viewer.ray_provider = func(_hand): return aim
	_check(viewer.joints.hit(eye, Vector3.FORWARD) < 0 and not viewer.joints.visible, "World joints are inactive in normal viewing")
	_check(_click(Bar.JOINT_EDIT) and viewer.joints.editing and viewer.joints.visible and viewer.props.controller_grips_only,
		"The joint editor reserves prop grabbing for controller grips")
	await process_frame
	await process_frame
	_check(not viewer.animation.playing() and is_equal_approx(viewer.animation.position(), paused_at) and _bar._seek_target < 0,
		"Editing freezes the current animation frame and hides transport controls")
	var joint_point := rig.global_transform * rig.get_bone_global_pose(joint).origin
	aim[1] = (joint_point - eye).normalized()
	_check(viewer.press_space("right_hand") and viewer.joints.selected >= 0 and not viewer.spinning("right_hand")
		and viewer.joint_pointer(aim).is_equal_approx(joint_point), "The world ray selects the joint instead of turning the model")
	if viewer.joints.selected < 0:
		viewer.back()
		return
	viewer.release_space("right_hand")
	var selected := viewer.joints.selected
	_check(rig.get_bone_pose_rotation(joint).is_equal_approx(joint_before), "Tapping only selects the joint")
	var node := viewer.item().node as Node3D
	var model_before := node.global_transform
	viewer.press_space("right_hand")
	var root_point := rig.global_transform * rig.get_bone_global_pose(root_bone).origin
	aim[1] = (root_point - eye).normalized()
	viewer.press_space("left_hand", true)
	viewer._process(0.016)
	var turned := rig.get_bone_pose_rotation(joint)
	_check(viewer.joints.selected == selected and viewer.editing_drag("right_hand") and not viewer.editing_drag("left_hand")
		and turned.angle_to(joint_before) > 0.1, "A trigger swing across another marker turns the original joint; the other hand cannot steal it")
	_check(node.global_transform.is_equal_approx(model_before) and rig.get_bone_pose_rotation(root_bone).is_equal_approx(root_before),
		"The joint turns without rotating the model or its parent")
	var x_angle := roundi(viewer.joints.selected_angles().x)
	var x_label: String = _bar._choices.sliders[_joint_slider("joint_rotate_x")].label.text
	_check(x_angle != 0 and x_label.to_int() == x_angle, "The joint slider follows the dragged rotation on screen")
	viewer.cancel_space("right_hand")
	aim[1] = (joint_point - eye).normalized()
	viewer._process(0.016)
	_check(not viewer.editing_drag() and rig.get_bone_pose_rotation(joint).is_equal_approx(turned), "Cancelling holds the last pose")
	_check(_click(Bar.JOINT_RESET) and rig.get_bone_pose_rotation(joint).is_equal_approx(joint_before), "Reset restores the frame before the drag")
	viewer.press_space("right_hand", true)
	aim[0] = eye + Vector3(0.12, 0, 0)
	viewer._process(0.016)
	turned = rig.get_bone_pose_rotation(joint)
	_check(turned.angle_to(joint_before) > 0.04, "Translating a pinch sideways with constant aim also turns a joint")
	viewer.release_space("right_hand")
	aim[0] = eye
	aim[1] = Vector3.FORWARD.rotated(Vector3.UP, 0.85)
	viewer.press_space("right_hand")
	_check(not viewer.editing_drag(), "A controller trigger in empty editing space does not turn the model")
	viewer.press_space("right_hand", true)
	aim[1] = (aim[1] as Vector3).rotated(Vector3.RIGHT, 0.22)
	viewer._process(0.016)
	_check(not node.global_basis.y.is_equal_approx(model_before.basis.y) and node.global_position.is_equal_approx(model_before.origin)
		and turned.is_equal_approx(rig.get_bone_pose_rotation(joint)), "An empty pinch tilts the model around its centre and keeps the edited pose")
	viewer.release_space("right_hand")
	node.global_basis = Basis(Vector3.FORWARD, 0.6) * model_before.basis.scaled(Vector3.ONE * 0.75)
	viewer._process(0.016)
	var marked := rig.global_transform * rig.get_bone_global_pose(joint)
	aim[1] = (marked.origin - eye).normalized()
	var axis := (aim[1] as Vector3).cross(Vector3.UP).normalized()
	viewer.press_space("right_hand")
	aim[1] = (aim[1] as Vector3).rotated(axis, 0.16)
	viewer._process(0.016)
	var expected := Basis(axis, -0.16 * Viewer.SPIN_GAIN) * marked.basis.orthonormalized()
	var actual := (rig.global_transform * rig.get_bone_global_pose(joint)).basis.orthonormalized()
	_check(actual.get_rotation_quaternion().angle_to(expected.get_rotation_quaternion()) < 0.003,
		"A drag stays aligned with the view after tilting and scaling the model")
	viewer.ray_provider = func(_hand): return null
	viewer._process(0.016)
	_check(not viewer.editing_drag(), "Losing the ray ends the drag before another ray can move the limb")
	viewer.ray_provider = func(_hand): return aim
	node.global_transform = model_before
	viewer._process(0.016)
	_click(Bar.JOINT_RESET)
	var slider := _joint_slider("joint_rotate_x")
	var at := _slider_ray(slider, 0.5)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	at = _slider_ray(slider, 0.75)
	_bar.update_pointer("right_hand", at[0], at[1], true)
	_check(is_equal_approx(rig.get_bone_pose_rotation(joint).angle_to(joint_before), PI / 2), "Dragging X turns the selected bone locally")
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_check(rig.get_bone_pose_rotation(root_bone).is_equal_approx(root_before), "Editing the child leaves its parent rotation unchanged")
	aim[1] = (root_point - eye).normalized()
	viewer.press_space("right_hand")
	viewer.release_space("right_hand")
	at = _slider_ray(_joint_slider("joint_rotate_z"), 0.75)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_bar.release_pointer("right_hand", at[0], at[1], true)
	var moved := rig.global_transform * rig.get_bone_global_pose(joint).origin
	_check(not moved.is_equal_approx(joint_point), "Parent rotation moves its child joint in world space")
	_check(_click(Bar.JOINT_RESET) and rig.get_bone_pose_rotation(root_bone).is_equal_approx(root_before)
		and not rig.get_bone_pose_rotation(joint).is_equal_approx(joint_before), "Reset joint restores just the selected rotation")
	viewer.back()
	_check(not viewer.joints.editing and not viewer.joints.visible and viewer.props.active and not viewer.animation.playing()
		and not rig.get_bone_pose_rotation(joint).is_equal_approx(joint_before), "Back returns to paused viewing with the edited pose")
	_check(_click(Bar.JOINT_EDIT) and _click(Bar.JOINT_RESET_ALL)
		and rig.get_bone_pose_rotation(joint).is_equal_approx(joint_before), "Reset pose restores the whole captured frame after reopening")
	_check(_click(_bar._choices.BASE), "The joint list opens without needing a clear line of sight")
	var root_choice := -1
	for target in _bar._choices.targets:
		if _bar._choices.targets[target].get("value", -1) == root_bone: root_choice = target
	_check(_click(root_choice) and viewer.joint_pointer(aim).is_equal_approx(root_point), "The list can select a joint directly")
	at = _slider_ray(_joint_slider("joint_rotate_y"), 0.75)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	_bar.release_pointer("right_hand", at[0], at[1], true)
	_check(_click(Bar.JOINT_DONE) and _click(Bar.ANIMATION_PLAY) and viewer.animation.playing()
		and rig.get_bone_pose_rotation(root_bone).is_equal_approx(root_before), "Playing again clears manual offsets, including unanimated joints")
	viewer.animation.set_playing(false)

func _joint_slider(key: String) -> int:
	for target in _bar._choices.sliders:
		if _bar._choices.targets[target].key == key: return target
	return -1

func _wait_decor(decor: Node) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while (decor.library.busy or not decor._queue.is_empty() or decor.props.busy) and Time.get_ticks_msec() < deadline:
		await process_frame
	await process_frame

func _decor_cases(directory: String, glb: String) -> void:
	var host := DecorHost.new()
	root.add_child(host)
	host.add_child(host.xr_origin)
	host.xr_origin.add_child(host.xr_camera)
	host.xr_camera.position.y = 1.6
	var decor := Decor.new()
	decor.library.directory = directory.path_join("decorations")
	decor.props.cache_dir = directory.path_join("decor-cache")
	host.add_child(decor)
	decor.setup(host)
	decor.present(false, false)
	decor.library.add(glb, glb.get_file(), FileAccess.get_size(glb))
	await _wait_decor(decor)
	var id := decor.library.find(glb.get_file(), FileAccess.get_size(glb))
	decor.put(id)
	await _wait_decor(decor)
	var rows: Array = decor.snapshot().animations
	_check(rows.size() == 2 and rows[0].instance != rows[1].instance and rows[0].title != rows[1].title,
		"The decor menu identifies two placed copies of the same animated model")
	if rows.size() != 2:
		host.queue_free()
		return
	_check(rows[0].animation.is_empty() and rows[1].animation.is_empty(), "Newly placed copies default to stationary")
	var menu := SceneryMenu.new()
	var backgrounds := BackgroundLibrary.new()
	host.add_child(backgrounds)
	menu.library = backgrounds
	menu.state_provider = func(_mode): return {"choice": "dark", "scene_decor": decor.snapshot()}
	menu.command.connect(func(operation: String, value: Variant) -> void:
		if operation == "decor_animation": decor.set_animation(value.instance, value.animation))
	host.add_child(menu)
	_bar = menu
	menu.visible = true
	menu.show_decor()
	_check(_click(DecorView.ANIMATION) and menu.decor_animation_instance == rows[1].instance,
		"Animation opens on the last placed copy")
	_check(decor.set_animation(rows[1].instance, {"clip": "Shift"}), "Second copy plays Shift")
	menu.refresh()
	_check(_click(menu.choices.BASE), "Ray opens the placed copy picker")
	for target in menu.choices.targets:
		if menu.choices.targets[target].get("value") == rows[0].instance:
			_click(target)
			break
	_check(menu.decor_animation_instance == rows[0].instance, "The first copy can be configured separately")
	var action_button := -1
	for target in menu.choices.targets:
		if menu.choices.targets[target].get("key") == "decor_animation": action_button = target
	_check(_click(action_button), "Ray opens this copy's action picker")
	for target in menu.choices.targets:
		if menu.choices.targets[target].get("value") == {"clip": "Bend"}:
			_click(target)
			break
	var first: Variant = decor.props.items[0].model_animation
	var second: Variant = decor.props.items[1].model_animation
	decor.set_decorating(false)
	_check(first.clip == &"Bend" and first.playing() and second.clip == &"Shift" and second.playing(),
		"Copies independently keep playing after editing is closed")
	decor.present(true, false)
	_check(not first.playing() and not second.playing(), "Hidden decorations stop advancing")
	var position: float = first.position()
	await create_timer(0.05).timeout
	_check(is_equal_approx(first.position(), position), "The hidden clip holds its pose")
	decor.present(false, false)
	_check(first.playing() and second.playing(), "Decorations resume on return")
	host.background.choice = "belfast"
	decor.present(false, false)
	decor.put(id)
	await _wait_decor(decor)
	rows = decor.snapshot().animations
	_check(rows.size() == 1 and rows[0].animation.is_empty(), "Another scene has its own copy and configuration")
	if not rows.is_empty():
		_check(decor.set_animation(rows[0].instance, {"random": true})
			and decor.props.items[0].model_animation.random and decor.props.items[0].model_animation.playing(),
			"Another scene can autoplay a random clip")
		_check(decor.set_animation(rows[0].instance, {}) and not decor.props.items[0].model_animation.playing()
			and decor.set_animation(rows[0].instance, {"random": true}), "Off stops autoplay and can be changed back")

	var catalog := Library.new()
	catalog.directory = decor.library.directory
	catalog.load_catalog()
	_check(catalog.placed("dark").map(func(row): return row.animation) == [{"clip": "Bend"}, {"clip": "Shift"}]
		and catalog.placed("panorama:belfast").size() == 1
		and catalog.placed("panorama:belfast")[0].animation == {"random": true}, "The saved library retains per-copy and per-scene choices")
	catalog.free()
	host.background.choice = "dark"
	decor.present(false, false)
	await _wait_decor(decor)
	_check(decor.props.items.size() == 2
		and decor.props.items[0].model_animation.clip == &"Bend" and decor.props.items[0].model_animation.playing()
		and decor.props.items[1].model_animation.clip == &"Shift" and decor.props.items[1].model_animation.playing(),
		"Returning to the original scene restarts each copy with its own saved clip")
	host.queue_free()
	await process_frame

func _named_pose_cases(directory: String, glb: String) -> void:
	var host := DecorHost.new()
	root.add_child(host)
	host.add_child(host.xr_origin)
	host.xr_origin.add_child(host.xr_camera)
	var decor := Decor.new()
	host.add_child(decor)
	decor.library.directory = directory.path_join("poses-library")
	decor.props.cache_dir = directory.path_join("poses-cache")
	decor.setup(host)
	decor.present(false, false)
	var viewer := Viewer.new()
	host.model_viewer = viewer
	host.add_child(viewer)
	viewer.setup(host, decor.library, decor)
	viewer.open(_row(glb))
	_check(await _loaded(viewer), "Rig opens for saving poses through the catalogue")
	if viewer.item().is_empty(): return
	_bar = viewer.bar
	var id := viewer.current
	var rig: Skeleton3D = viewer.item().node.find_children("*", "Skeleton3D", true, false)[0]
	var bone := rig.find_bone("Root")
	var animated := rig.find_bone("Joint")
	viewer.command("animation_clip", "clip:Bend")
	viewer.command("animation_seek", {"source_uri": id, "value": 0.65})
	var frame := rig.get_bone_pose_rotation(animated)
	_click(Bar.JOINT_EDIT)
	viewer.command("joint_select", bone)
	viewer.command("joint_rotate_x", {"source_uri": bone, "value": 34.0})
	var sit := rig.get_bone_pose_rotation(bone)
	_check(_click(Bar.POSE_SAVE) and viewer.bar.view == "pose_name" and _click(Bar.POSE_NAME), "Save pose opens a name field on the ray menu")
	viewer.bar.editor.set_text("pose_name", "坐姿")
	_check(_click(Bar.POSE_CONFIRM) and not viewer.joints.editing and decor.library.items[id].get("poses", {}).has("坐姿")
		and decor.library.items[id].kept, "A named pose keeps the model in My items")
	if not decor.library.items[id].get("poses", {}).has("坐姿"):
		host.queue_free()
		return
	_click(Bar.JOINT_EDIT)
	viewer.command("joint_select", bone)
	viewer.command("joint_rotate_x", {"source_uri": bone, "value": -26.0})
	var wave := rig.get_bone_pose_rotation(bone)
	viewer.command("pose_save", "招手")
	_click(Bar.JOINT_EDIT)
	viewer.command("pose_pick", "坐姿")
	viewer.command("joint_select", bone)
	viewer.command("joint_rotate_x", {"source_uri": bone, "value": 50.0})
	_check(_click(Bar.POSE_CANCEL) and not viewer.joints.editing and rig.get_bone_pose_rotation(bone).is_equal_approx(wave),
		"Cancel undoes both loading a different preset and changing a joint")
	viewer.close()
	decor.library.load_catalog()
	var menu := SceneryMenu.new()
	var backgrounds := BackgroundLibrary.new()
	host.add_child(backgrounds)
	menu.library = backgrounds
	menu.state_provider = func(_mode): return {"choice": "dark", "scene_decor": decor.snapshot()}
	menu.command.connect(func(op: String, v: Variant):
		if op == "decor_put": decor.put(v.id, v.pose))
	host.add_child(menu)
	_bar = menu
	menu.visible = true
	menu.show_decor()
	_check(_click(menu.CARD) and menu.modal == "decor_pose", "A decoration card offers that model's named poses")
	_check(_click(menu.choices.BASE), "Ray opens placement pose picker")
	for target in menu.choices.targets:
		if str(menu.choices.targets[target].get("value", "")) == "坐姿":
			_click(target)
			break
	_check(menu.place_pose == "坐姿" and _click(DecorView.PLACE_POSE), "Ray places the chosen pose")
	decor.put(id, "招手")
	await _wait_decor(decor)
	if decor.props.items.size() != 2:
		_check(false, "Two posed copies arrive")
		host.queue_free()
		return
	viewer.open({"id": id})
	_check(await _loaded(viewer), "Saved model reopens from My items")
	_bar = viewer.bar
	viewer.command("joint_edit", null)
	var pose_target := -1
	for target in viewer.bar._choices.targets:
		if viewer.bar._choices.targets[target].get("key") == "pose_pick": pose_target = target
	_check(_click(pose_target), "Ray opens saved poses in the joint editor")
	for target in viewer.bar._choices.targets:
		if str(viewer.bar._choices.targets[target].get("value", "")) == "坐姿":
			_click(target)
			break
	rig = viewer.item().node.find_children("*", "Skeleton3D", true, false)[0]
	_check(rig.get_bone_pose_rotation(bone).is_equal_approx(sit) and rig.get_bone_pose_rotation(animated).is_equal_approx(frame),
		"A saved pose includes the frozen animation frame as well as manual edits")
	var old_ref: String = decor.library.items[id].poses["坐姿"]
	viewer.command("joint_select", bone)
	viewer.command("joint_rotate_y", {"source_uri": bone, "value": 61.0})
	var revised := rig.get_bone_pose_rotation(bone)
	viewer.command("pose_save", "坐姿")
	_check(old_ref != decor.library.items[id].poses["坐姿"] and decor.library.items[id].poses.size() == 2, "Updating a name points it to a new revision")
	viewer.close()
	var offset := Vector3(0.3, 0.5, -1.5)
	decor.props.items[1].node.position = offset
	decor.props.arranged.emit()
	host.background.choice = "belfast"
	decor.present(false, false)
	decor.library.load_catalog()
	host.background.choice = "dark"
	decor.present(false, false)
	await _wait_decor(decor)
	decor.put(id, "坐姿")
	await _wait_decor(decor)
	_check(decor.props.items.size() == 3 and decor.props.items[1].node.position.is_equal_approx(offset), "Separate placements survive a scene and catalogue reload")
	for i in mini(3, decor.props.items.size()):
		var item: Dictionary = decor.props.items[i]
		rig = item.node.find_children("*", "Skeleton3D", true, false)[0]
		_check(rig.get_bone_pose_rotation(bone).is_equal_approx([sit, wave, revised][i]) and rig.get_bone_pose_rotation(animated).is_equal_approx(frame)
			and not item.model_animation.playing(), "Placement %d holds its own saved frame and joint angles" % i)
	host.queue_free()
	await process_frame

func _finish() -> void:
	print("Model animation: %d checks, %d failures" % [_checks, _failed])
	quit(1 if _failed else 0)
