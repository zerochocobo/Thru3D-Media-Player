extends SceneTree
## The model viewer (scripts/model_viewer/model_viewer.gd) without a headset: opening a file copies
## it in as recently viewed, the size it opens at, where it stands, the scale and hand size, previous and
## next, straightening (and remembering the face it stands on), turning it with a press in empty
## space, the sticks, keeping it in My items, trimming what was only viewed, and B stepping out.
const Viewer := preload("res://scripts/model_viewer/model_viewer.gd")
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/model-viewer-test")
var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
var rays := {}

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED: ", label)

func _model(path: String, size: Vector3) -> int:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = StandardMaterial3D.new()
	var box := MeshInstance3D.new()
	box.mesh = mesh
	var scene := Node3D.new()
	scene.add_child(box)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, "Fixture %s exports" % path.get_file())
	scene.free()
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_length() if file else -1

func _until(viewer: Node3D, test: Callable, frames: int = 600) -> bool:
	for frame in frames:
		if test.call(): return true
		await process_frame
	return test.call()

func _scale(viewer: Node3D, scale: float) -> void:
	viewer.command("scale", {"source_uri": viewer.current, "value": Viewer.Bar.scale_value(scale)})

func _row(path: String, bytes: int) -> Dictionary:
	return {"uri": path, "title": path.get_file(), "bytes": bytes}

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	for name in ["library"]:
		var old := output.path_join(name)
		if DirAccess.dir_exists_absolute(old): OS.move_to_trash(old)
	# Sizes the opening choice turns on: a chair stands at actual size, a building at a tenth, a coin in the hand.
	_check(Viewer.initial_size(0.9) == "real", "A chair opens at actual size")
	_check(Viewer.initial_size(18.0) == "10", "An 18 m building opens at one tenth")
	_check(Viewer.initial_size(25.0) == "100", "A 25 m one does not fit two metres at a tenth: one hundredth")
	_check(Viewer.initial_size(150.0) == "100", "A 150 m tower opens at one hundredth")
	_check(Viewer.initial_size(400.0) == "hand", "Past what a hundredth brings down, it opens in the hand")
	_check(Viewer.initial_size(0.03) == "hand", "A coin opens in the hand")
	var chair := output.path_join("chair.glb")
	var building := output.path_join("building.glb")
	var chair_bytes := _model(chair, Vector3(0.5, 0.9, 0.45))
	var building_bytes := _model(building, Vector3(18, 10, 12))

	var library: Node = Library.new()
	library.directory = output.path_join("library")
	root.add_child(library)
	library.load_catalog()
	var viewer: Node3D = Viewer.new()
	root.add_child(viewer)
	viewer.setup(null, library, null)
	viewer.props.cache_dir = output.path_join("cache")
	viewer.head_provider = func() -> Variant: return head
	viewer.floor_provider = func() -> Variant: return 0.0
	viewer.ray_provider = func(hand: String) -> Variant: return rays.get(hand)
	var closed_to := [""]
	viewer.closed.connect(func(origin: String) -> void: closed_to[0] = origin)
	var folder := [_row(chair, chair_bytes), _row(building, building_bytes)]

	viewer.open(folder[0], folder, "library")
	_check(viewer.active and viewer.bar.visible, "Opening shows the viewer and its menu")
	_check(await _until(viewer, func() -> bool: return not viewer.item().is_empty()), "The chair is copied in and read")
	var id: String = viewer.current
	_check(library.items.has(id) and not library.items[id].kept, "A file opened in the viewer is not put in My items")
	_check(library.rows().is_empty(), "My items stays empty")
	_check(library.recent().size() == 1 and str(library.recent()[0].id) == id, "It leads recently viewed")
	_check(viewer.scale_mode == "real", "The chair is shown at actual size")
	var node: Node3D = viewer.item().node
	await process_frame
	var measured: Dictionary = viewer.space.measured()
	_check(absf(float(measured.get("base", 9.0))) < 0.01, "It stands on the floor")
	_check(node.global_position.z < -1.0 and absf(node.global_position.x) < 0.01, "It stands ahead of the viewer, past arm's length")
	_check(is_equal_approx(node.global_basis.get_scale().x, 1.0), "Actual size is scale 1")
	# The floor moves (a recenter, the room shown): a model standing on it goes with it.
	var level := [0.3]
	viewer.floor_provider = func() -> Variant: return level[0]
	await process_frame
	await process_frame
	_check(absf(float(viewer.space.measured().base) - 0.3) < 0.005, "When the floor moves, the model standing on it moves with it")
	level[0] = 0.0
	await process_frame
	await process_frame
	_check(absf(float(viewer.space.measured().base)) < 0.005, "And back")
	var state: Dictionary = viewer.snapshot()
	_check(state.size.size() == 3 and absf(float(state.size[1]) - 0.9) < 0.01, "The menu writes its real height")
	_check(state.has_next and state.has_previous, "Previous and next walk the folder")

	var stood_at := node.global_transform
	viewer.command("hand", true)
	_check(absf(viewer.props.size_of(viewer.item()) - Viewer.HAND_SIZE) < 0.005, "Hand size makes its longest side 30 cm")
	_check(node.global_position.distance_to(head.origin + Vector3(0, -Viewer.HAND_DROP, -Viewer.HAND_AHEAD)) < 0.01, "Hand size floats within reach, under the eyes")
	_check(float(viewer.snapshot().scale) < 1.0, "A chair at hand size is shown smaller than it is")
	viewer.command("hand", false)
	_check(node.global_transform.is_equal_approx(stood_at) and viewer.scale_mode == "real", "Pressed again it goes back where it stood, at the size it was")

	# Turned over in the hand, then straightened: it stands on the face nearest the upright, on the floor.
	node.global_basis = Basis(Vector3.FORWARD, deg_to_rad(80.0)) * Basis(Vector3.UP, 0.4)
	node.global_position.y = 1.2
	viewer.command("straighten", null)
	var settled: Basis = node.global_basis.orthonormalized()
	var standing := Viewer.nearest_up(settled)
	var axis := Vector3.ZERO
	axis[int(standing[0])] = float(standing[1])
	_check((settled * axis).dot(Vector3.UP) > 0.999, "Straightening puts an axis exactly upright")
	_check(int(standing[0]) == 0, "The chair lies on its side, the side nearest the upright")
	await process_frame
	_check(absf(float(viewer.space.measured().base)) < 0.01, "And sets it down on the floor")
	_check(library.items[id].get("up", []) == standing, "The face it stands on is remembered for it")

	# A press in empty space that swings turns it about the upright; one that does not is a tap.
	var before: Basis = node.global_basis
	rays["right_hand"] = [head.origin, Vector3(0, 0, -1)]
	_check(viewer.press_space("right_hand"), "A press in empty space is the viewer's")
	rays["right_hand"] = [head.origin, Basis(Vector3.UP, deg_to_rad(10.0)) * Vector3(0, 0, -1)]
	await process_frame
	await process_frame
	_check(not node.global_basis.is_equal_approx(before), "Swinging the ray turns the model")
	_check((node.global_basis.orthonormalized() * axis).dot(Vector3.UP) > 0.999, "Turning keeps it upright")
	_check(not viewer.release_space("right_hand"), "A swing is not a tap")
	_check(viewer.press_space("right_hand") and viewer.release_space("right_hand"), "A press without a swing is a tap")

	# A bare hand shakes: it has to swing further, turns the model less, and starts without a jump.
	rays["right_hand"] = [head.origin, Vector3(0, 0, -1)]
	viewer.press_space("right_hand", true)
	before = node.global_basis
	var swing_to := func(degrees: float) -> void:
		rays["right_hand"] = [head.origin, Basis(Vector3.UP, deg_to_rad(degrees)) * Vector3(0, 0, -1)]
		viewer._spin()
	swing_to.call(4.0)
	_check(node.global_basis.is_equal_approx(before) and not viewer._spins.right_hand.moved, "A bare hand's 4 degrees turn nothing")
	swing_to.call(6.0)
	_check(absf(rad_to_deg(before.get_rotation_quaternion().angle_to(node.global_basis.get_rotation_quaternion())) - 1.5) < 0.05, "Past five it turns from there, one and a half times")
	swing_to.call(5.0)
	_check(node.global_basis.is_equal_approx(before), "And back")
	_check(not viewer.release_space("right_hand"), "That was no tap")

	# Two bare hands: they move and resize it, keeping it upright and on the floor.
	var wrists := {"right_hand": Vector3(0.2, 1.2, -0.3), "left_hand": Vector3(-0.2, 1.2, -0.3)}
	viewer.props.pose_source = func(hand: String) -> Variant: return Transform3D(Basis.IDENTITY, wrists[hand])
	viewer.props.ray_source = func(_hand: String) -> Variant: return null
	rays["left_hand"] = [head.origin, Vector3(0, 0, -1)]
	viewer.press_space("right_hand", true)
	viewer.press_space("left_hand", true)
	_check(viewer.props.holding() and viewer.spinning("left_hand") and viewer.spinning("right_hand"), "A second bare hand pinching takes the model with the first")
	before = node.global_basis
	var stood := node.global_position
	wrists.right_hand += Vector3(0.015, 0.03, 0)
	wrists.left_hand += Vector3(0.005, 0.03, 0)
	viewer.props.follow()
	_check(node.global_basis.is_equal_approx(before) and node.global_position.is_equal_approx(stood), "Shaking hands leave it where it is")
	wrists.right_hand = Vector3(0.4, 1.2, -0.3)
	wrists.left_hand = Vector3(-0.4, 1.2, -0.3)
	viewer.props.follow()
	viewer._process(0.0)
	var grown: float = 2.0 / viewer.props.STRETCH_SLACK
	_check(absf(node.global_basis.get_scale().x - grown) < 0.001 and (node.global_basis.orthonormalized() * axis).dot(Vector3.UP) > 0.999, "Spread, they make it larger")
	_check(absf(float(viewer.space.measured().base)) < 0.005 and Vector2(node.global_position.x - stood.x, node.global_position.z - stood.z).length() < 0.001, "Where it stands, still on the floor")
	for side in wrists: wrists[side] += Vector3(0.23, 0, 0)
	viewer.props.follow()
	_check(absf(node.global_position.x - stood.x - 0.2 * viewer.props.SLIDE_GAIN) < 0.001, "Moved together, they slide it")
	_check(not viewer.release_space("left_hand") and not viewer.props.holding(), "One letting go lets go of it")
	before = node.global_basis
	swing_to.call(40.0)
	_check(node.global_basis.is_equal_approx(before) and not viewer.release_space("right_hand"), "What is left of the other pinch neither turns it nor taps")
	viewer.press_space("right_hand", true)
	viewer.press_space("left_hand", true)
	viewer.cancel_space("right_hand")
	_check(not viewer.props.holding(), "Losing a hand lets go as well")
	viewer.release_space("left_hand")

	# Locked: hands, grips and sticks leave it alone, a tap still calls the menu, its buttons still work.
	viewer.props.pose_source = func(_hand: String) -> Variant: return Transform3D(Basis.IDENTITY, node.global_position)
	_check(viewer.props.press("right_hand"), "Fixture: a grip on it takes it")
	viewer.bar._activate(Viewer.Bar.LOCK)
	_check(viewer.locked and viewer.snapshot().locked and not viewer.props.holding(), "Locking it lets go of it")
	_check(not viewer.props.press("right_hand") and not viewer.props.press("left_hand", true, true), "Locked, neither a grip nor a hand takes it")
	before = node.global_basis
	stood = node.global_position
	rays["right_hand"] = [head.origin, Vector3(0, 0, -1)]
	viewer.press_space("right_hand", true)
	viewer.press_space("left_hand", true)
	_check(not viewer.props.holding(), "Nor do two")
	swing_to.call(30.0)
	_check(node.global_basis.is_equal_approx(before) and not viewer.release_space("right_hand"), "A swing turns nothing and is not a tap")
	viewer.release_space("left_hand")
	_check(viewer.press_space("right_hand", true) and viewer.release_space("right_hand"), "A tap is still a tap")
	viewer.toggle_menu()
	viewer.sticks(Vector2(1, 1), Vector2.ZERO, 0.1)
	viewer.toggle_menu()
	_check(node.global_basis.is_equal_approx(before) and node.global_position.is_equal_approx(stood), "The sticks leave it alone")
	_scale(viewer, 0.5)
	_check(is_equal_approx(node.global_basis.get_scale().x, 0.5), "The scale slider still works")
	_scale(viewer, 1.0)
	viewer.bar.refresh()
	viewer.bar._activate(Viewer.Bar.LOCK)
	_check(not viewer.locked and viewer.props.press("right_hand"), "Unlocked, it can be taken again")
	viewer.props.drop_all()
	viewer.props.pose_source = Callable()
	viewer.props.ray_source = Callable()

	# Sticks: with the menu open they are not the viewer's; closed, sideways turns it and forward sends it off.
	_check(not viewer.sticks(Vector2(1, 0), Vector2.ZERO, 0.1), "With the menu open the sticks are left alone")
	viewer.toggle_menu()
	_check(not viewer.bar.visible, "A tap hides the menu")
	before = node.global_basis
	var away := Vector2(node.global_position.x, node.global_position.z).length()
	_check(viewer.sticks(Vector2(1, 0), Vector2.ZERO, 0.1) and not node.global_basis.is_equal_approx(before), "With it closed, sideways turns the model")
	viewer.sticks(Vector2.ZERO, Vector2(0, 1), 0.2)
	_check(Vector2(node.global_position.x, node.global_position.z).length() > away, "Forward sends it further off")

	viewer.command("display", "clay")
	var parts: Array = node.find_children("*", "MeshInstance3D", true, false)
	_check(not parts.is_empty() and parts.all(func(part: MeshInstance3D) -> bool: return part.material_override != null), "Clay covers every surface")
	viewer.command("display", "texture")
	_check(parts.all(func(part: MeshInstance3D) -> bool: return part.material_override == null), "And comes off again")

	# Next: the building, a tenth of its size, standing on the floor. Looked for with the head
	# turned off the play area's axes: the floor's lines turn with it, square to the building.
	var turned := Transform3D(Basis(Vector3.UP, deg_to_rad(35.0)), head.origin)
	viewer.head_provider = func() -> Variant: return turned
	viewer.command("lock", true)
	viewer.command("next", null)
	_check(viewer.locked and not viewer.props.active, "The lock stays on from one model to the next")
	viewer.command("lock", false)
	_check(await _until(viewer, func() -> bool: return not viewer.item().is_empty() and viewer.current != id), "Next opens the building")
	var tower: String = viewer.current
	var straight_on: Vector3 = -turned.basis.z
	_check(viewer.space.facing.dot(straight_on) > 0.999, "The floor's lines run straight ahead of the viewer, not along the play area's axes")
	var standing_at: Vector3 = (viewer.item().node as Node3D).global_position
	_check(Vector2(viewer.space.anchor.x - standing_at.x, viewer.space.anchor.z - standing_at.z).length() < 0.01, "They cross under the model")
	var grid: ShaderMaterial = viewer.space.floor_grid.mesh.material
	_check((grid.get_shader_parameter("ahead") as Vector3).dot(straight_on) > 0.999, "The floor draws them that way")
	var pinned: Vector3 = viewer.space.anchor
	viewer.sticks(Vector2.ZERO, Vector2(0, 1), 0.2)
	_check(viewer.space.anchor == pinned, "Pushing the model off slides it over the lines; they stay on the floor")
	_check(viewer.scale_mode == "10", "The building opens at one tenth")
	await process_frame
	_check(absf(float(viewer.space.measured().base)) < 0.005, "A scaled-down model also stands on the floor")
	_scale(viewer, 10.0)
	await process_frame
	await process_frame
	var building_node: Node3D = viewer.item().node
	_check(is_equal_approx(viewer.props.size_of(viewer.item()), Viewer.MAX_PREVIEW_SIZE)
		and absf(float(viewer.space.measured().base)) < 0.005, "The slider's end frames a large building and leaves it on the floor")
	var reach: Vector2 = viewer.snapshot().scale_range
	_check(is_equal_approx(reach.x, 0.01) and is_equal_approx(reach.y * 18.0, Viewer.MAX_PREVIEW_SIZE), "The slider ends where the preview does")
	_check(is_equal_approx(viewer.snapshot().scale_reset, 0.1), "Too long for actual size, its reset is the size it opened at")
	var to_building := building_node.global_position - head.origin
	viewer.props.pose_source = func(_hand): return Transform3D(Basis.IDENTITY, head.origin)
	viewer.props.ray_source = func(_hand): return [head.origin, to_building.normalized()]
	_check(to_building.length() < viewer.props.RAY_REACH and viewer.props.press("right_hand"), "A ray can grab the enlarged model")
	viewer.command("hand", true)
	_check(not viewer.props.holding() and is_equal_approx(viewer.props.size_of(viewer.item()), Viewer.HAND_SIZE), "Hand size releases the old grip and fits the enlarged model to the hand")
	viewer.props.pose_source = Callable()
	viewer.props.ray_source = Callable()
	_check(library.recent().size() == 2 and str(library.recent()[0].id) == tower, "It leads recently viewed now")
	viewer.command("keep", null)
	_check(library.items[tower].kept and library.rows().size() == 1, "Add to My items keeps it, without copying it again")
	_check(viewer.snapshot().kept, "The menu shows it kept")
	viewer.command("previous", null)
	_check(await _until(viewer, func() -> bool: return not viewer.item().is_empty() and viewer.current == id), "Previous goes back to the chair")
	var upright: Basis = (viewer.item().node as Node3D).global_basis.orthonormalized()
	_check((upright * axis).dot(Vector3.UP) > 0.999, "The chair opens again on the face it was stood on")
	_check(viewer.snapshot().shelf.recent.size() == 2 and viewer.snapshot().shelf.items.size() == 1 and viewer.snapshot().shelf.folder.size() == 2, "The shelf lists recent, kept and folder models")

	# Only what is merely viewed counts towards the limits; the oldest of those goes first.
	for index in 12:
		var fake := "%064x" % (index + 1)
		library.items[fake] = {"title": "m%d" % index, "name": "m%d.glb" % index, "file": fake + ".glb", "bytes": 1000, "added": 0, "kind": "model", "kept": false, "seen": 100 + index}
	var gone: Array = library.trim(id)
	var viewed: Array = library.items.keys().filter(func(key: String) -> bool: return not library.items[key].kept)
	_check(viewed.size() == Library.MAX_VIEWED and viewed.has(id), "Past ten viewed, the oldest go and the one on show stays")
	_check(gone.has("%064x" % 1) and not gone.has("%064x" % 12), "The one seen longest ago went first")
	_check(library.items.has(tower), "Kept models are never trimmed")
	library.items["%064x" % 99] = {"title": "huge", "name": "huge.glb", "file": "%064x.glb" % 99, "bytes": 1100 * 1024 * 1024, "added": 0, "kind": "model", "kept": false, "seen": 1}
	library.trim(id)
	_check(not library.items.has("%064x" % 99), "Past a gigabyte of viewed models, the oldest goes")

	# B: the shelf, then the menu, then the viewer, back to where it was opened from.
	viewer.toggle_menu()
	viewer.bar.view = "shelf"
	viewer.back()
	_check(viewer.bar.visible and viewer.bar.view == "bar", "B closes the shelf first")
	viewer.back()
	_check(not viewer.bar.visible and viewer.active, "Then the menu")
	viewer.command("lock", true)
	viewer.back()
	_check(not viewer.locked, "Closing the viewer lets the lock go")
	_check(not viewer.active and viewer.props.items.is_empty() and closed_to[0] == "library", "Then the viewer, back to the file browser")
	# The same file picked for My items later is kept, not copied again.
	var before_count: int = library.items.size()
	library.add(chair, chair.get_file(), chair_bytes, true)
	_check(library.items.size() == before_count and library.items[id].kept, "Picking a viewed file for decorating keeps the copy already there")

	print("Model viewer: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)
