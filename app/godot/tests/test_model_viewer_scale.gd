extends SceneTree
## The model viewer's scale slider and hand button, pressed with rays on the menu: a drag resizes
## the model where it stands and redraws no button, the reset, what the floor and the near side do,
## and the hand button's second press putting the model back as it was.
const Viewer := preload("res://scripts/model_viewer/model_viewer.gd")
const Bar := preload("res://scripts/model_viewer/model_viewer_bar.gd")
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
var checks := 0
var failures: Array[String] = []
var viewer: Node3D
var bar: Node3D
var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failures.append(label)
	print("FAILED: ", label)

func _model(path: String, size: Vector3) -> Dictionary:
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	box.mesh.size = size
	box.mesh.material = StandardMaterial3D.new()
	var scene := Node3D.new()
	scene.add_child(box)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, path.get_file() + " exports")
	scene.free()
	return {"uri": path, "title": path.get_file(), "bytes": FileAccess.get_size(path)}

func _open(row: Dictionary) -> bool:
	viewer.open(row, [row], "library")
	var deadline := Time.get_ticks_msec() + 5000
	while viewer.item().is_empty() and Time.get_ticks_msec() < deadline: await process_frame
	await process_frame
	return not viewer.item().is_empty()

func _ray(node: Node3D, point: Vector3 = Vector3.ZERO) -> Array[Vector3]:
	var direction := -bar.global_basis.z.normalized()
	return [node.to_global(point) - direction, direction]

## Along the slider: 0 its smallest end, 1 its largest.
func _rail(fraction: float) -> Array[Vector3]:
	var slider := _slider()
	return _ray(slider.node, Vector3(float(slider.left) + float(slider.width) * fraction, 0, 0))

func _slider() -> Dictionary:
	return bar._choices.sliders[bar._scale_target]

func _button(target: int) -> Dictionary:
	for button in bar._buttons:
		if button.target == target: return button
	return {}

## On: the accent face, which the lock beside it, off, does not have.
func _lit() -> bool:
	return _button(Bar.HAND).base_color != _button(Bar.LOCK).base_color

func _click(target: int) -> bool:
	var button := _button(target)
	if button.is_empty() or not button.enabled: return false
	var ray := _ray(button.node)
	var used: bool = bar.press_pointer("right_hand", ray[0], ray[1], true)
	bar.release_pointer("right_hand", ray[0], ray[1], true)
	return used

func _model_node() -> Node3D:
	return viewer.item().node

func _size() -> float:
	return _model_node().global_basis.get_scale().x

func _base() -> float:
	return viewer._base(viewer.item())

## How far in front of the eyes the model's near side is, on the level.
func _near() -> float:
	return -_model_node().global_position.z - viewer._half_extents(_model_node().global_basis, viewer.item().extent).z

func _drag(from: float, to: float, steps: int = 6) -> void:
	var ray := _rail(from)
	bar.press_pointer("right_hand", ray[0], ray[1], true)
	for step in steps + 1:
		ray = _rail(lerpf(from, to, float(step) / steps))
		bar.update_pointer("right_hand", ray[0], ray[1], true)
		await process_frame

func _drop(at: float) -> void:
	var ray := _rail(at)
	bar.release_pointer("right_hand", ray[0], ray[1], true)
	await process_frame

func _run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/checks/model-scale-%s" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var chair := _model(directory.path_join("chair.glb"), Vector3(0.5, 0.9, 0.45))
	var coin := _model(directory.path_join("coin.glb"), Vector3(0.03, 0.03, 0.003))
	var tower := _model(directory.path_join("tower.glb"), Vector3(18, 10, 12))
	var library: Node = Library.new()
	library.directory = directory.path_join("library")
	root.add_child(library)
	library.load_catalog()
	viewer = Viewer.new()
	root.add_child(viewer)
	viewer.setup(null, library, null)
	viewer.props.cache_dir = directory.path_join("cache")
	viewer.head_provider = func() -> Variant: return head
	viewer.floor_provider = func() -> Variant: return 0.0
	bar = viewer.bar
	for value in [0.01, 0.1, 0.3, 1.0, 2.5, 10.0]:
		_check(is_equal_approx(Bar.scale_at(Bar.scale_value(value)), value), "%s goes to the slider and back" % value)
	_check(Bar.scale_value(1.0) == 0.0, "Actual size is the slider's nought")
	if await _open(chair): await _chair()
	else: _check(false, "The chair opens")
	if await _open(coin): await _coin()
	else: _check(false, "The coin opens")
	if await _open(tower): await _tower()
	else: _check(false, "The tower opens")
	print("Model viewer scale: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)

func _chair() -> void:
	var start := _model_node().global_transform
	var near := _near()
	_check(is_equal_approx(_size(), 1.0) and _slider().label.text == "1:1" and not _slider().reset.enabled, "It opens at 1:1 with nothing to reset")
	_check(not _button(Bar.HAND).is_empty() and _button(Bar.HAND).enabled, "The hand button is on the menu")
	# A drag, a frame a step.
	var kept := (_button(Bar.LOCK).node as Node).get_instance_id()
	var before: String = bar._size_readout.text
	await _drag(0.5, 0.25)
	var small := _size()
	_check(small < 0.5 and viewer.scale_mode == Viewer.CHOSEN, "Dragging left makes it smaller while still held")
	_check(_button(Bar.LOCK).node.get_instance_id() == kept, "And redraws no button")
	_check(bar._size_readout.text != before and _slider().label.text == bar._ratio(small), "The measurements and the ratio follow the drag")
	_check(absf(_base()) < 0.005, "It stays on the floor")
	_check(absf(_near() - near) < 0.005, "Its near side keeps its distance")
	await _drag(0.25, 1.0)
	await _drop(1.0)
	_check(absf(viewer.props.size_of(viewer.item()) - Viewer.MAX_PREVIEW_SIZE) < 0.01 and absf(_base()) < 0.005, "The far end is the preview's largest, on the floor")
	_check(_near() > near + 1.0, "That large, it backs off to be seen")
	_check(_slider().label.text == bar._ratio(_size()) and _slider().reset.enabled, "Let go, the ratio stays and the reset lights up")
	_check(_click(_slider().reset.target), "The reset is pressed")
	await process_frame
	await process_frame
	_check(is_equal_approx(_size(), 1.0) and _slider().label.text == "1:1" and not _slider().reset.enabled, "Reset is 1:1 again")
	viewer.command("reset", null)
	_check(_model_node().global_transform.is_equal_approx(start), "Put in front again it stands where it opened")
	# Back over the same drag it is where it began: no step adds to the one before.
	await _drag(0.5, 0.9)
	await _drag(0.9, 0.2)
	_scale(1.0)
	_check(_model_node().global_transform.is_equal_approx(start), "Large, small and back to 1:1 leaves it where it stood")
	# The turntable goes on under a drag.
	viewer.command("turntable", true)
	await _drag(0.5, 0.3)
	_check(_model_node().global_basis.z.normalized().angle_to(start.basis.z) > 0.001, "The turntable keeps turning it")
	await _drop(0.3)
	viewer.command("turntable", false)
	_scale(1.0)
	viewer.command("reset", null)

	# To the hand and back.
	_model_node().global_position += Vector3(0.6, 0, -0.4)
	_model_node().rotate_y(0.7)
	_scale(1.5)
	var stood := _model_node().global_transform
	_check(_click(Bar.HAND), "The hand button is pressed")
	await process_frame
	_check(viewer.scale_mode == "hand" and absf(viewer.props.size_of(viewer.item()) - Viewer.HAND_SIZE) < 0.005, "It comes to the hand")
	_check(_lit(), "And the button is lit")
	_check(_slider().label.text == bar._ratio(_size()), "The slider shows the hand's ratio")
	_check(_click(Bar.HAND), "Pressed again")
	await process_frame
	_check(_model_node().global_transform.is_equal_approx(stood) and not _lit(), "It is back where it stood, as large as it was, the button dark")
	# Taken in one hand and carried about, it still goes back.
	_click(Bar.HAND)
	_model_node().global_position += Vector3(0.1, 0.2, 0)
	_model_node().rotate_x(0.5)
	await process_frame
	_click(Bar.HAND)
	_check(_model_node().global_transform.is_equal_approx(stood), "Moved about in the hand, it still goes back")
	# Resized in the hand it is a size of its own: the button goes dark and has nothing to undo.
	_click(Bar.HAND)
	await process_frame
	var held := _model_node().global_position
	_scale(0.5)
	await process_frame
	_check(not _lit() and viewer._before_hand.is_empty(), "The slider takes it out of hand size")
	_check(Vector2(_model_node().global_position.x - held.x, 0).length() < 0.05 and _base() > -0.005, "And resizes it where it floats, not under the floor")
	_click(Bar.HAND)
	await process_frame
	_model_node().global_basis = _model_node().global_basis.scaled(Vector3.ONE * 1.4)
	await process_frame
	await process_frame
	_check(viewer.scale_mode.is_empty() and not _lit() and viewer._before_hand.is_empty(), "So do two hands")
	_check(_slider().label.text == bar._ratio(_size()), "And the slider follows them")
	viewer.close()

func _coin() -> void:
	_check(viewer.scale_mode == "hand" and _lit(), "A coin opens in the hand, the button lit")
	var ends: Vector2 = viewer.snapshot().scale_range
	_check(is_equal_approx(ends.x, 0.01) and is_equal_approx(ends.y, 10.0), "Its hand size is within the slider")
	_check(_click(Bar.HAND), "The button lets it go")
	await process_frame
	_check(is_equal_approx(_size(), 1.0) and absf(_base()) < 0.005 and not _lit(), "With no place to go back to, it stands on the floor at 1:1")
	viewer.close()

func _tower() -> void:
	_check(is_equal_approx(_size(), 0.1) and not _slider().reset.enabled, "An 18 m tower opens at a tenth, which is its reset")
	await _drag(0.5, 1.0)
	await _drop(1.0)
	_check(absf(viewer.props.size_of(viewer.item()) - Viewer.MAX_PREVIEW_SIZE) < 0.01, "The slider ends at the preview's largest")
	_check(_model_node().global_position.distance_to(head.origin) < viewer.props.RAY_REACH, "Where a ray still reaches it")
	_check(_click(_slider().reset.target), "The reset is pressed")
	await process_frame
	await process_frame
	_check(is_equal_approx(_size(), 0.1) and absf(_base()) < 0.005, "Reset is a tenth again")
	viewer.close()

func _scale(scale: float) -> void:
	viewer.command("scale", {"source_uri": viewer.current, "value": Bar.scale_value(scale)})
