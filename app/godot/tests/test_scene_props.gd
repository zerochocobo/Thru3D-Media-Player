extends SceneTree
## Held models (prototype): arrival, budget, one-hand hold, two-hand resize, ray pick, stick push.
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
var checks: Array[Dictionary] = []
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/scene-props")
var poses := {}
var rays := {}

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks.append({"label": label, "passed": ok})
	if not ok: failures.append(label)

func _model(path: String, size: Vector3, at: Vector3, subdivide: int = 0) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.subdivide_width = subdivide
	mesh.subdivide_height = subdivide
	mesh.subdivide_depth = subdivide
	mesh.material = StandardMaterial3D.new()
	var box := MeshInstance3D.new()
	box.mesh = mesh
	box.position = at
	var scene := Node3D.new()
	scene.add_child(box)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, "Fixture %s exports" % path.get_file())
	scene.free()

func _props() -> Node3D:
	var props: Node3D = Props.new()
	props.cache_dir = output.path_join("cache")
	props.pose_source = func(hand: String) -> Variant: return poses.get(hand)
	props.ray_source = func(hand: String) -> Variant: return rays.get(hand)
	root.add_child(props)
	props.setup(null)
	props.active = true
	return props

func _near(a: Vector3, b: Vector3, slack: float = 0.002) -> bool:
	return a.distance_to(b) <= slack

func _at(place: Vector3, turn: Basis = Basis.IDENTITY) -> Transform3D:
	return Transform3D(turn, place)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var small := output.path_join("small.glb")
	var heavy := output.path_join("heavy.glb")
	var bundle := output.path_join("fake.unity3d")
	_model(small, Vector3(2, 1, 1), Vector3(5, 3, -7))
	_model(heavy, Vector3.ONE, Vector3.ZERO, 130)
	var file := FileAccess.open(bundle, FileAccess.WRITE)
	file.store_buffer("UnityFS".to_utf8_buffer())
	var padding := PackedByteArray()
	padding.resize(120)
	file.store_buffer(padding)
	file.close()
	var head := Transform3D(Basis(Vector3.UP, 0.4), Vector3(1, 1.6, 2))
	var ahead := -head.basis.z
	var props := _props()

	props.add(small, Budget.HIGH, head)
	if props.busy: await props.changed
	_check(props.error.is_empty() and props.items.size() == 1, "A small model arrives (%s)" % props.error)
	if props.items.is_empty(): return _finish()
	var item: Dictionary = props.items[0]
	var node: Node3D = item.node
	_check(is_equal_approx(props.size_of(item), Props.ARRIVAL_SIZE), "It arrives hand-sized whatever size it was modelled")
	_check(_near(node.global_position, head.origin + ahead * Props.ARRIVAL_AHEAD + Vector3.DOWN * Props.ARRIVAL_DROP), "Its middle, not its file origin, sits ahead of the viewer")
	var box := node.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	_check(_near(box.global_transform * box.get_aabb().get_center(), node.global_position), "The mesh is centred on the holder")
	_check(item.surfaces.size() == 1 and box.layers == 1 and not props._key.visible, "It stands in its own studio light, and the drawings' lamps stay off")
	var shown: Vector4 = item.surfaces[0].get_shader_parameter("level")
	props.set_dim(0.25)
	_check(is_equal_approx((item.surfaces[0].get_shader_parameter("level") as Vector4).z, 0.25) and shown.z == 1.0, "It dims with its scene")
	props.set_dim(1.0)

	props.add(heavy, Budget.LOW, head)
	if props.busy: await props.changed
	_check(props.items.size() == 2 and props.error.is_empty() and int(props.items[1].triangles) > int(Props.LIMITS[Budget.LOW].smooth_triangles) / 2, "A heavy model is let in: frame rate is the viewer's to spend (%s)" % props.error)
	if props.items.size() == 2: props.remove(props.items[1])
	var cramped: Dictionary = (Props.LIMITS[Budget.LOW] as Dictionary).duplicate()
	cramped.triangles = 1000
	props.limit_override = cramped
	props.add(heavy, Budget.LOW, head)
	if props.busy: await props.changed
	_check(props.items.size() == 1 and not props.error.is_empty() and int(props.refused.get("limit", 0)) == 1000, "Past what the headset can hold at all it is turned away whole, with the numbers (%s)" % props.error)
	props.limit_override = {}
	props.add(bundle, Budget.HIGH, head)
	_check(props.items.size() == 1 and props.error.contains("Unity"), "A Unity bundle is not taken as a prop (%s)" % props.error)

	# A picture stands as a flat card, lit by nothing.
	var wide := output.path_join("wide.png")
	var drawn := Image.create(64, 32, false, Image.FORMAT_RGB8)
	drawn.fill(Color.ORANGE)
	drawn.save_png(wide)
	props.add(wide, Budget.HIGH, head, "feed", "image")
	if props.busy: await props.changed
	_check(props.error.is_empty() and props.items.size() == 2 and props.items[1].kind == "image", "A picture arrives (%s)" % props.error)
	if props.items.size() == 2:
		var card: Dictionary = props.items[1]
		_check(is_equal_approx(props.size_of(card), Props.ARRIVAL_PICTURE) and is_equal_approx((card.extent as Vector3).y, 0.5), "It keeps its shape, its long side the arrival size")
		_check(props.layout(func(local: Transform3D) -> Array: return [local.origin.x]).size() == 1, "Only things from the library are part of the saved arrangement")
		props.remove(card)
		_check(props.items.size() == 1 and props.selected.is_empty(), "A thing can be taken away again")

	# Nothing is taken while the viewer is not decorating.
	var stand := node.global_position + Vector3(3, 0, 0)
	poses["right_hand"] = _at(node.global_position)
	props.active = false
	_check(not props.press("right_hand"), "A grip outside decorating takes nothing")
	props.active = true

	# What counts is the box it fills, not a ball round it: a tall thing leaves the air beside it free.
	var shape: Vector3 = item.extent
	item.extent = Vector3(0.1, 2.0, 0.1)
	var beside := node.global_position + Vector3.RIGHT * 0.3
	poses["right_hand"] = _at(beside)
	_check(props.pick("right_hand").is_empty(), "A hand beside a tall thin thing is not touching it")
	rays["right_hand"] = [beside + Vector3.BACK * 2.0, Vector3.FORWARD]
	_check(props.pick("right_hand").is_empty(), "Nor does a ray past it point at it")
	rays["right_hand"] = [beside + Vector3.BACK * 2.0, (node.global_position - beside + Vector3.FORWARD * 2.0).normalized()]
	_check(props.pick("right_hand") == item, "One at it does")
	rays.erase("right_hand")
	var touching: Vector3 = node.global_position + node.global_basis.x.normalized() * props._half(item).x
	poses["right_hand"] = _at(touching + node.global_basis.x.normalized() * 0.07)
	_check(props.pick("right_hand") == item, "7 cm off its side is touching")
	item.extent = shape

	# One hand: out of reach, then by ray.
	poses["right_hand"] = _at(stand)
	_check(not props.press("right_hand"), "A grip away from every prop, with no ray, takes nothing")
	rays["right_hand"] = [stand, Vector3.LEFT]
	props._point()
	_check(props.hovered("right_hand") == item and props._halo.visible, "The prop under a hand's ray is marked before it is taken")
	var pointed: Variant = props.aim("right_hand")
	_check(pointed is Vector3 and props._gap(item, pointed) < 0.06 and (pointed as Vector3).distance_to(node.global_position) > 0.01 and (pointed as Vector3).distance_to(stand) < 3.0, "The hand's ray ends on the near side of it")
	_check(props.aim("left_hand") == null and props.hinted().is_empty(), "A hand on nothing has nowhere to end; with no head to face, no hint shows")
	props.head_source = func() -> Variant: return head
	props._point()
	_check(props.hinted() == item and props._hint.global_position.y > node.global_position.y, "What the stick does shows over the prop pointed at")
	props.active = false
	for frame in 3: props._point()
	_check(props.hovered("right_hand").is_empty() and not props._halo.visible and props.hinted().is_empty(), "Leaving decoration clears the hover, highlight and hint")
	props.active = true
	props._point()
	_check(props.hovered("right_hand") == item and props._halo.visible and props.hinted() == item, "Returning to decoration restores targeting without moving the ray")
	var move_hint: Texture2D = (props._hint.mesh.material as StandardMaterial3D).albedo_texture
	_check(move_hint != null and move_hint.get_width() > 2 * move_hint.get_height(), "as two pictures side by side, and the key that changes them")
	rays["left_hand"] = [stand, Vector3.LEFT]
	poses["left_hand"] = _at(stand)
	rays.erase("right_hand")
	props._point()
	_check(props.hinted() == item and (props._hint.mesh.material as StandardMaterial3D).albedo_texture != move_hint, "The key shown is the one on the hand pointing: X for the left")
	rays.erase("left_hand")
	poses.erase("left_hand")
	rays["right_hand"] = [stand, Vector3.LEFT]
	props._point()
	var felt := []
	props.felt.connect(func(hand: String, strength: float) -> void: felt.append([hand, strength]))
	_check(props.press("right_hand") and props.holding(), "A ray across a prop takes it from afar")
	_check(felt.size() == 1 and felt[0][0] == "right_hand" and props.selected == item and not props._halo.visible, "Taking it is felt in that hand, and it becomes the one the menu acts on")
	var before := node.global_transform
	poses["right_hand"] = _at(stand + Vector3(0, 0.5, 0), Basis(Vector3.UP, PI * 0.5))
	props.follow()
	_check(_near(node.global_position, poses["right_hand"] * Vector3(-3, 0, 0)), "Turning the wrist swings a far prop round the hand")
	_check(is_equal_approx(props.size_of(item), Props.ARRIVAL_SIZE), "Holding does not change its size")
	var far := node.global_position.distance_to(poses["right_hand"].origin)
	for step in 30: props.sticks(Vector2.ZERO, Vector2(0, 1), 1.0 / 72.0)
	props.follow()
	_check(node.global_position.distance_to(poses["right_hand"].origin) > far + 0.5, "The holding hand's stick sends it further away")
	for step in 800: props.sticks(Vector2.ZERO, Vector2(0, -1), 1.0 / 72.0)
	props.follow()
	_check(node.global_position.distance_to(poses["right_hand"].origin) < 0.05, "and brings it right into the hand")
	var facing := node.global_basis.x.normalized()
	for step in 36: props.sticks(Vector2.ZERO, Vector2(1, 0), 1.0 / 72.0)
	props.follow()
	_check(node.global_basis.y.normalized().dot(before.basis.y.normalized()) > 0.999 and facing.dot(node.global_basis.x.normalized()) < 0.5, "Sideways on the stick spins it about the upright")
	# A changes what the stick does.
	props._point()
	_check(props.hinted() == item and _near(props.aim("right_hand"), node.global_position), "Held, it keeps its hint and the ray ends in its middle")
	felt.clear()
	_check(props.switch_sticks() == "shape" and felt.size() == 2, "Switching the stick is felt in both hands")
	props._point()
	_check((props._hint.mesh.material as StandardMaterial3D).albedo_texture != move_hint, "and the hint changes with it")
	var held_at := node.global_position
	var held_before: float = props.size_of(item)
	var upright := node.global_basis.y.normalized()
	for step in 72: props.sticks(Vector2.ZERO, Vector2(1, 0), 1.0 / 72.0)
	props.follow()
	_check(absf(props.size_of(item) - held_before * 2.0) < 0.001 and _near(node.global_position, held_at) and node.global_basis.y.normalized().dot(upright) > 0.999, "Sideways now doubles its size in a second, where it is and as it is turned")
	for step in 72: props.sticks(Vector2.ZERO, Vector2(-1, 0), 1.0 / 72.0)
	for step in 2000: props.sticks(Vector2.ZERO, Vector2(-1, 0), 1.0 / 72.0)
	props.follow()
	_check(absf(props.size_of(item) - Props.SIZE_RANGE.x) < 0.0001, "down to the smallest size and no further")
	props.resize(item, held_before)

	props._holds["right_hand"].offset = (poses["right_hand"] as Transform3D).affine_inverse() * node.global_transform
	for step in 45: props.sticks(Vector2.ZERO, Vector2(0, 1), 1.0 / 72.0)
	props.follow()
	var sight := node.global_position - head.origin
	sight.y = 0.0
	var tipped := node.global_basis.y.normalized()
	_check(absf(tipped.dot(upright) - cos(0.25 * TAU)) < 0.01 and tipped.dot(sight.normalized()) > 0.99 and _near(node.global_position, held_at), "Forward tips its top away from the viewer, in place")
	_check(absf(props.size_of(item) - held_before) < 0.001, "without changing its size")
	_check(props.switch_sticks() == "move", "A again puts the stick back")
	_check(props.release("right_hand") and not props.holding(), "Letting go leaves it there")
	_check(not props.release("right_hand"), "A release with nothing held is not claimed")
	rays.clear()

	# Two hands.
	var centre := node.global_position
	poses["left_hand"] = _at(centre + Vector3(-0.1, 0, 0))
	poses["right_hand"] = _at(centre + Vector3(1.0, 0, 0))
	_check(props.press("left_hand"), "A hand inside a prop takes it by touch")
	_check(props.press("right_hand"), "The second grip joins from anywhere")
	var held_size: float = props.size_of(item)
	poses["right_hand"] = _at(centre + Vector3(2.1, 0, 0))
	props.follow()
	_check(is_equal_approx(props.size_of(item), held_size * 2.0), "Hands twice as far apart make it twice the size")
	_check(_near(node.global_position, centre + Vector3(1.0, 0, 0) + Vector3(-0.45, 0, 0) * 2.0), "and it stays between them in proportion")
	poses["right_hand"] = _at(centre + Vector3(-0.1, 0, -1.1))
	props.follow()
	_check(_near(node.global_position, centre + Vector3(-0.1, 0, -0.55) + Vector3(0, 0, 0.45), 0.01) and is_equal_approx(props.size_of(item), held_size), "Swinging one hand round the other turns it with them")
	poses["right_hand"] = _at(centre + Vector3(5000, 0, 0))
	props.follow()
	_check(props.size_of(item) <= Props.SIZE_RANGE.y + 0.001, "It cannot be stretched past the largest size")
	poses["right_hand"] = _at(centre + Vector3(-0.08, 0, 0))
	props.follow()
	_check(props.size_of(item) >= Props.SIZE_RANGE.x - 0.0001, "nor squeezed past the smallest")
	var left_at := node.global_transform
	_check(props.release("right_hand") and props.holding(), "One hand letting go leaves it with the other")
	props.follow()
	_check(_near(node.global_position, left_at.origin), "and it does not jump when that happens")
	poses["left_hand"] = _at(poses["left_hand"].origin + Vector3(0, 0.3, 0))
	props.follow()
	_check(_near(node.global_position, left_at.origin + Vector3(0, 0.3, 0)), "The remaining hand carries it on")
	props.release("left_hand")
	props.resize(item, 1.0)
	_check(is_equal_approx(props.size_of(item), 1.0), "A size can be set outright")

	# Cached second copy, the count limit, and clearing.
	var moved := [0]
	props.arranged.connect(func() -> void: moved[0] += 1)
	props.add(small, Budget.HIGH, head, "abc", "model", Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.5), Vector3(1, 2, 3)))
	if props.busy: await props.changed
	_check(props.items.size() == 2 and _near((props.items[1].node as Node3D).position, Vector3(1, 2, 3)) and moved[0] == 0, "A thing read back for a place stands where it was left, and is not saved again")
	_check(props.layout(func(local: Transform3D) -> Array: return [local.origin.x, local.basis.get_scale().x]) == [{"item": "abc", "at": [1.0, 0.5]}], "The arrangement names the thing and where it stands")
	props.remove(props.items[1])
	_check(moved[0] == 1, "Taking a thing away is a change to save")
	props.add(small, Budget.HIGH, head)
	if props.busy: await props.changed
	_check(props.items.size() == 2 and props.items[1].cached, "A second copy comes from the cache")
	while props.items.size() < int(Props.LIMITS[Budget.HIGH].count) and props.error.is_empty():
		props.add(small, Budget.HIGH, head)
		if props.busy: await props.changed
	props.add(small, Budget.HIGH, head)
	_check(props.items.size() == int(Props.LIMITS[Budget.HIGH].count) and props.error.contains("Too many models"), "No more props than the count allows")
	props.clear()
	_check(props.items.is_empty() and props.triangles() == 0 and not props.holding(), "Clearing takes them all away")
	_finish()

func _finish() -> void:
	for failure in failures: push_error(failure)
	print("Scene props: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)
