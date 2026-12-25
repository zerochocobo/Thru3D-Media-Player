extends SceneTree
## Bare hands on props: pinch near and far, fist, two hands, letting go, menus first, the curl measure.
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Hands := preload("res://scripts/scene_import/scene_prop_hands.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
var checks: Array[Dictionary] = []
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/scene-prop-hands")
var poses := {}
var rays := {}
var touches := {}
var menu_hands := {}

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks.append({"label": label, "passed": ok})
	if not ok: failures.append(label)

func _near(a: Vector3, b: Vector3, slack: float = 0.003) -> bool:
	return a.distance_to(b) <= slack

func _input(pressed := false, down := false, released := false, tracked := true) -> Dictionary:
	return {"source": "hand", "pressed": pressed, "down": down, "released": released, "cancelled": false, "tracked": tracked}

## A bare hand here: wrist at `at`, pinching fingers at `touch` (or the wrist), ray from `from` towards `towards`.
func _hand(hand: String, at: Vector3, touch: Variant = null, from: Variant = null, towards: Variant = null, turn := Basis.IDENTITY) -> void:
	poses[hand] = Transform3D(turn, at)
	touches[hand] = touch if touch != null else at
	rays[hand] = [from, ((towards as Vector3) - (from as Vector3)).normalized()] if from != null else null

func _step(hands: RefCounted, props: Node3D, inputs: Dictionary, curls: Dictionary = {}) -> Dictionary:
	var left: Dictionary = hands.update(inputs, curls, func(hand: String) -> bool: return menu_hands.has(hand), 1.0 / 72.0)
	props.follow()
	props._point()
	return left

func _model(path: String) -> void:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(2, 1, 1)
	mesh.material = StandardMaterial3D.new()
	var box := MeshInstance3D.new()
	box.mesh = mesh
	var scene := Node3D.new()
	scene.add_child(box)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	_check(document.append_from_scene(scene, state) == OK and document.write_to_filesystem(state, path) == OK, "Fixture exports")
	scene.free()

## A tracker with every joint of an open or closed hand, palm facing down, fingers ahead (-Z).
func _tracker(closed: bool, missing := -1) -> XRHandTracker:
	var tracker := XRHandTracker.new()
	tracker.has_tracking_data = true
	tracker.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	var flags := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID | XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED \
		| XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_VALID | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_TRACKED
	var at := {
		XRHandTracker.HAND_JOINT_WRIST: Vector3(0, 0, 0),
		XRHandTracker.HAND_JOINT_PALM: Vector3(0, 0, -0.045),
		XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL: Vector3(0, 0, -0.09),
	}
	for tip in [XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP, XRHandTracker.HAND_JOINT_RING_FINGER_TIP, XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP]:
		# Open: about 8 cm past the knuckles. Closed: folded back under the palm.
		at[tip] = Vector3(0, -0.025, -0.06) if closed else Vector3(0, 0, -0.17)
	for joint in XRHandTracker.HAND_JOINT_MAX:
		tracker.set_hand_joint_transform(joint, Transform3D(Basis.IDENTITY, at.get(joint, Vector3(0, 0, -0.1))))
		tracker.set_hand_joint_flags(joint, 0 if joint == missing else flags)
	return tracker

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var file := output.path_join("box.glb")
	_model(file)
	var props: Node3D = Props.new()
	props.cache_dir = output.path_join("cache")
	props.pose_source = func(hand: String) -> Variant: return poses.get(hand)
	props.ray_source = func(hand: String) -> Variant: return rays.get(hand)
	props.touch_source = func(hand: String) -> Variant: return touches.get(hand)
	props.bare_source = func(_hand: String) -> bool: return true
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	props.head_source = func() -> Variant: return head
	root.add_child(props)
	props.setup(null)
	props.add(file, Budget.HIGH, head)
	if props.busy: await props.changed
	_check(props.items.size() == 1, "The model arrives (%s)" % props.error)
	if props.items.is_empty(): return _finish()
	var item: Dictionary = props.items[0]
	var node: Node3D = item.node
	var centre := node.global_position
	var hands: RefCounted = Hands.new(props)
	var R := "right_hand"
	var L := "left_hand"

	# --- the curl measure on joint data
	var open_curl: Variant = Hands.curl(_tracker(false))
	var fist_curl: Variant = Hands.curl(_tracker(true))
	_check(open_curl is float and float(open_curl) > Hands.FIST_OPEN, "An open hand reads open (%s)" % str(open_curl))
	_check(fist_curl is float and float(fist_curl) < Hands.FIST_CLOSE, "A fist reads closed (%s)" % str(fist_curl))
	_check(Hands.curl(_tracker(true, XRHandTracker.HAND_JOINT_RING_FINGER_TIP)) == null, "A missing fingertip gives no reading")
	_check(Hands.curl(null) == null, "No tracker gives no reading")

	# --- not decorating: a pinch on the prop is left alone
	props.active = false
	_hand(R, centre + Vector3(0.3, 0, 0), centre)
	var left := _step(hands, props, {R: _input(true, true)})
	_check(left.has(R) and not props.holding(), "Not decorating: the pinch goes on to everything else")
	_step(hands, props, {R: _input(false, false, true)})
	props.active = true

	# --- pinch on the prop: held rigidly, the hand moves it
	_hand(R, centre + Vector3(0.3, 0, 0), centre)
	props._point()
	_check(props._halo.visible and ((props._halo.mesh as BoxMesh).material as StandardMaterial3D).albedo_color == Props.HALO_BARE, "A bare hand touching it lights the box brighter")
	_check(not props._hint.visible, "No stick plate for a bare hand")
	left = _step(hands, props, {R: _input(true, true)})
	_check(props.held_by(R) and not left.has(R) and hands.owned.get(R) == "pinch", "A pinch on it takes it and nothing else sees the pinch")
	_check(props._holds[R].mode == "rigid", "Taken by touch it is held rigidly")
	_check(props._halo.visible and ((props._halo.mesh as BoxMesh).material as StandardMaterial3D).albedo_color == Props.HALO_HELD, "Held by a bare hand the box stays, warm")
	_hand(R, centre + Vector3(0.3, 0.2, -0.1), centre + Vector3(0, 0.2, -0.1))
	left = _step(hands, props, {R: _input(false, true)})
	_check(_near(node.global_position, centre + Vector3(0, 0.2, -0.1)) and not left.has(R), "It moves with the hand; the held pinch stays hidden")
	left = _step(hands, props, {R: _input(false, false, true)})
	_check(not props.holding() and not hands.owned.has(R) and not left.has(R), "Opening the pinch lets go, and the release is not a click")
	centre = node.global_position

	# --- a menu under the ray keeps the pinch
	menu_hands[R] = true
	_hand(R, centre + Vector3(0.3, 0, 0), centre)
	left = _step(hands, props, {R: _input(true, true)})
	_check(left.has(R) and not props.holding(), "With the ray on a menu the pinch clicks the menu")
	_step(hands, props, {R: _input(false, false, true)})
	menu_hands.clear()

	# --- far pinch: the prop rides the ray, reaching moves it out, the wrist turns it
	var from := Vector3(0.2, 1.4, -0.05)
	var wrist := Vector3(0.25, 1.2, -0.25)
	_hand(R, wrist, wrist, from, centre)
	_step(hands, props, {R: _input(true, true)})
	_check(props.held_by(R) and props._holds[R].mode == "reach", "A pinch from afar takes it on the ray")
	_check(_near(node.global_position, centre), "Taking it does not move it")
	var distance := (centre - from).length()
	var swung := from + Basis(Vector3.UP, deg_to_rad(10)) * (centre - from)
	_hand(R, wrist, wrist, from, swung)
	_step(hands, props, {R: _input(false, true)})
	_check(_near(node.global_position, swung), "Swinging the ray carries it round at the same distance")
	var arm := Vector2(wrist.x, wrist.z).length()
	var out := wrist + Vector3(wrist.x, 0, wrist.z).normalized() * 0.1
	_hand(R, out, out, from, centre)
	_step(hands, props, {R: _input(false, true)})
	var gain := maxf(distance, 1.0) * Props.REACH_GAIN
	_check(is_equal_approx(snappedf((node.global_position - from).length(), 0.001), snappedf(distance + 0.1 * gain, 0.001)), "Reaching out 10 cm sends it %.2f m further" % (0.1 * gain))
	_check(is_equal_approx(snappedf(Vector2(out.x, out.z).length() - arm, 0.001), 0.1), "Fixture: the hand reached 10 cm")
	var basis_before: Basis = node.global_basis
	_hand(R, wrist, wrist, from, centre, Basis(Vector3.UP, deg_to_rad(30)))
	_step(hands, props, {R: _input(false, true)})
	_check(_near(node.global_position, centre) and node.global_basis.is_equal_approx(Basis(Vector3.UP, deg_to_rad(30)) * props._holds[R].basis), "Turning the wrist turns it about its own middle, back in place")
	_check(not basis_before.is_equal_approx(node.global_basis), "Fixture: it did turn")
	props.sticks(Vector2.ZERO, Vector2(0, 1), 0.5)
	props.follow()
	_check(_near(node.global_position, centre), "A stick does nothing to a prop held from afar by a bare hand")

	# --- the other hand joins anywhere, even with its ray on a menu, and stretches it
	_hand(R, wrist, wrist, from, centre)
	_step(hands, props, {R: _input(false, true)})
	var size_before: float = props.size_of(item)
	menu_hands[L] = true
	_hand(L, wrist + Vector3(-0.3, 0, 0), wrist + Vector3(-0.3, 0, 0))
	left = _step(hands, props, {R: _input(false, true), L: _input(true, true)})
	_check(props.held_by(L) and props.held_by(R) and left.is_empty(), "The other hand pinching anywhere joins in")
	_hand(L, wrist + Vector3(-0.6, 0, 0), wrist + Vector3(-0.6, 0, 0))
	_step(hands, props, {R: _input(false, true), L: _input(false, true)})
	_check(is_equal_approx(snappedf(props.size_of(item) / size_before, 0.01), 2.0), "Pulling the hands twice as far apart doubles it")
	menu_hands.clear()
	left = _step(hands, props, {R: _input(false, true), L: _input(false, false, true)})
	var after_pair := node.global_position
	_check(props.held_by(R) and not props.held_by(L) and not left.has(L), "Letting go with one hand leaves it in the other")
	_step(hands, props, {R: _input(false, true)})
	_check(_near(node.global_position, after_pair), "The staying hand keeps it where the two left it")
	_step(hands, props, {R: _input(false, false, true)})
	_check(not props.holding(), "And lets go")
	centre = node.global_position

	# --- a fist takes what it touches, not what it points at
	_hand(R, centre + Vector3(0.3, 0, 0), centre)
	var curls := {R: 1.0}
	_step(hands, props, {R: _input()}, curls)
	curls[R] = 0.4
	_step(hands, props, {R: _input()}, curls)
	_check(not props.holding(), "One closed sample is not yet a fist")
	left = _step(hands, props, {R: _input()}, curls)
	_check(props.held_by(R) and hands.owned.get(R) == "fist" and not left.has(R), "A fist on it takes it")
	_step(hands, props, {R: _input(true, true)}, curls)
	_check(props.held_by(R), "A pinch inside the fist does not let go")
	curls[R] = 0.7
	_step(hands, props, {R: _input(false, false, true)}, curls)
	_check(props.held_by(R), "Half open is still holding")
	curls[R] = 1.0
	left = _step(hands, props, {R: _input()}, curls)
	_check(not props.holding() and not left.has(R), "Opening the hand lets go")
	centre = node.global_position
	_hand(R, Vector3(0.25, 1.2, -0.1), Vector3(0.25, 1.2, -0.1), Vector3(0.25, 1.3, 0), centre)
	_check(not props.pick(R).is_empty(), "Fixture: the ray points at it from afar")
	curls[R] = 1.0
	_step(hands, props, {R: _input()}, curls)
	curls[R] = 0.4
	_step(hands, props, {R: _input()}, curls)
	_step(hands, props, {R: _input()}, curls)
	_check(not props.holding(), "A fist pointing from afar takes nothing")
	curls[R] = 1.0
	_step(hands, props, {R: _input()}, curls)

	# --- losing the hand lets go; leaving decorating drops it but the pinch stays swallowed
	_hand(R, centre + Vector3(0.3, 0, 0), centre)
	_step(hands, props, {R: _input(true, true)})
	_check(props.held_by(R), "Taken again")
	left = _step(hands, props, {R: _input(false, false, false, false)})
	_check(not props.holding() and not left.has(R), "Losing sight of the hand lets go")
	_step(hands, props, {R: _input(true, true)})
	props.active = false
	props.drop_all()
	left = _step(hands, props, {R: _input(false, true)})
	_check(not left.has(R), "Dropped by leaving decorating, the still-closed pinch stays swallowed")
	left = _step(hands, props, {R: _input(false, false, true)})
	_check(not left.has(R) and hands.owned.is_empty(), "Its release is swallowed too")
	left = _step(hands, props, {R: _input(true, true)})
	_check(left.has(R), "After that the hand is the menus' again")
	_step(hands, props, {R: _input(false, false, true)})

	# --- the model viewer: only what a hand touches, no box, no resizing by a fist or a shake
	props.active = true
	props.touch_only = true
	props.marks = false
	centre = node.global_position
	_hand(R, wrist, wrist, from, centre)
	left = _step(hands, props, {R: _input(true, true)})
	_check(left.has(R) and not props.holding() and props.hovered(R) == item, "In the viewer a pinch from afar is left for turning it")
	_check(not props._halo.visible and not props._hint.visible, "And pointing at it draws no box over it")
	_step(hands, props, {R: _input(false, false, true)})
	_hand(R, centre + Vector3(0.3, 0, 0), centre)
	_step(hands, props, {R: _input(true, true)}, {L: 1.0})
	_check(props.held_by(R) and not props._halo.visible, "A pinch touching it takes it, with no box")
	var away := centre + Vector3(1.5, 0, 0)
	_hand(L, away, away)
	for sample in 3: _step(hands, props, {R: _input(false, true), L: _input()}, {L: 0.4})
	_check(not props.held_by(L), "The other hand curling into a fist does not join in")
	_step(hands, props, {R: _input(false, true), L: _input()}, {L: 1.0})
	_step(hands, props, {R: _input(false, true), L: _input(true, true)}, {L: 1.0})
	_check(props.held_by(L), "Pinching, it does")
	var steady: float = props.size_of(item)
	_hand(L, away + Vector3(0.06, 0, 0), away + Vector3(0.06, 0, 0))
	_step(hands, props, {R: _input(false, true), L: _input(false, true)}, {L: 1.0})
	_check(is_equal_approx(props.size_of(item), steady), "A spread that only shakes does not resize it")
	_hand(L, away + Vector3(1.2, 0, 0), away + Vector3(1.2, 0, 0))
	_step(hands, props, {R: _input(false, true), L: _input(false, true)}, {L: 1.0})
	_check(absf(props.size_of(item) / steady - 2.0 / Props.STRETCH_SLACK) < 0.01, "Twice as far apart does")
	_step(hands, props, {R: _input(false, false, true), L: _input(false, true)}, {L: 1.0})
	_check(not props.holding(), "The hand touching it gone, the far one does not keep swinging it")
	left = _step(hands, props, {L: _input(false, false, true)}, {L: 1.0})
	_check(not left.has(L), "And its release is no click")
	_finish()

func _finish() -> void:
	var report := {"checks": checks, "failures": failures}
	var out := FileAccess.open(output.path_join("report.json"), FileAccess.WRITE)
	if out: out.store_string(JSON.stringify(report, "\t"))
	for failure in failures: printerr("FAIL: " + failure)
	print("Scene prop hands: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(1 if not failures.is_empty() else 0)
