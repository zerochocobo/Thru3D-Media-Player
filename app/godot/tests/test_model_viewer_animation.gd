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

func _export(path: String, rigged: bool) -> bool:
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
	_check(_export(glb, true) and _export(static_glb, false), "Original weighted rig and box export")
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
	_check(_click(_bar._choices.BASE) and _bar._choices.opened == "animation_clip", "Ray opens clip picker")
	var choice_id := -1
	for target in _bar._choices.targets:
		var entry: Dictionary = _bar._choices.targets[target]
		if entry.get("value") == "clip:Shift": choice_id = target
	_check(_click(choice_id) and viewer.animation.clip == &"Shift", "Ray selects the second clip")
	_check(viewer.animation.position() == 0 and viewer.animation.duration() > 1.9 and neutral.angle_to(rig.get_bone_pose_rotation(joint)) < 0.01,
		"Clip switch clears the pose left on an untracked bone")
	_check(_click(Bar.SIZES) and is_equal_approx(viewer.props.size_of(viewer.item()), Viewer.MAX_PREVIEW_SIZE),
		"The largest preset keeps the full-size rig inside the preview limit")
	_click(Bar.SIZES + 1)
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
	_click(_bar._choices.BASE)
	for target in _bar._choices.targets:
		if _bar._choices.targets[target].get("value") == "random": choice_id = target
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

	viewer.command("next", null)
	_check(await _loaded(viewer) and viewer.animation.snapshot().is_empty() and _bar._seek_target < 0 and _bar._speed_target < 0,
		"Static GLB shows no transport or speed controls")
	viewer.command("previous", null)
	_check(await _loaded(viewer) and viewer.item().cached and viewer.animation.snapshot().clips == state.clips, "Reopen restores animated cache")
	_check(is_equal_approx(viewer.animation.player.speed_scale, 1.0), "The reopened model starts at normal speed")
	at = _timeline(0.4)
	_bar.press_pointer("right_hand", at[0], at[1], true)
	viewer.close()
	_check(viewer.animation.player == null and not _bar.has_pointer_capture(), "Close releases playback and input")

	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		viewer.open(_row(args[0]))
		_check(await _loaded(viewer), "External GLB opens by the same route")
		var external := viewer.animation.snapshot()
		_check(external.get("clips", []).size() >= 2, "External GLB keeps multiple skeletal clips")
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

func _finish() -> void:
	print("Model animation: %d checks, %d failures" % [_checks, _failed])
	quit(1 if _failed else 0)
