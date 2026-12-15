extends Node3D
## Moving through an imported scene, with the gestures of the built-in scenes' free movement:
## aim an arc and land where it meets a floor, turn in steps. Flying has no landing: the stick
## carries the viewer along the line of sight. The scene slides around the viewer instead of the rig
## moving through it, so the player's screen, menus and tracking space are left alone.
## The arc tests imported triangles or a scan's reconstructed ground and obstacles.
const FIXED := "fixed"
const I18n := preload("res://scripts/i18n.gd")
const RayMenu := preload("res://scripts/ray_menu.gd")
const WALK := "walk"
const FLY := "fly"
const MODES := [FIXED, WALK, FLY]
const DEADZONE := 0.18
const SNAP_ANGLE := PI / 6.0
## The arc, ring and colours of the built-in scenes' teleport pointer.
const ARC_SPEED := 8.5
const ARC_STEPS := 40
const ARC_STEP_SECONDS := 0.075
const VALID := Color(0.35, 0.95, 0.68)
const INVALID := Color(1, 0.18, 0.12)
const MARKER_LIFT := 0.025
## A landing needs a surface no steeper than this, room to stand, and nothing through the body.
const MAX_SLOPE_COSINE := 0.7
const HEADROOM := 1.8
const BODY := 0.22
const BODY_HEIGHT := 0.9
## Meshes past this size are left out of the test rather than held twice in memory.
const MAX_SHAPE_INDICES := 3000000

var mode := FIXED
var fly_speed := 3.0
## How far the scene reaches corner to corner, in its own units.
var _extent := 60.0
## True once the scene's geometry can be tested; landings wait for it.
var prepared := false
## A release can be handled without finding a valid landing.
var landed := false
var _scene: Node3D
var _home := Transform3D.IDENTITY
var _shapes: Array[Dictionary] = []
var _task := -1
var _generation := 0
var _turn_latched := false
var _fly_gesture := ""
var _capture_hand := ""
var _visuals := {}
var _moved_to := WALK
var _flight_only := false
var _ground: RefCounted
## A scan has its own movement choice for this visit, separate from mesh preferences.
var _scan_move := WALK

func attach(scene: Node3D, bounds: AABB, gaussian: bool = false, ground: RefCounted = null) -> void:
	detach()
	_scene = scene
	_home = scene.transform
	_extent = bounds.size.length()
	_fit_fly_speed()
	if gaussian:
		_ground = ground
		prepared = _ground != null
		_flight_only = not prepared
		set_mode(WALK if prepared else FLY)

func detach() -> void:
	suspend()
	_generation += 1
	_scene = null
	_shapes = []
	_ground = null
	_scan_move = WALK
	prepared = false
	landed = false
	_flight_only = false
	mode = FIXED

func set_mode(value: String) -> void:
	suspend()
	mode = value if value in MODES else FIXED
	if _flight_only:
		# Without reconstructed ground, the billboards alone cannot support a landing.
		if mode == WALK: mode = FLY
		return
	if mode != FIXED:
		if _ground: _scan_move = mode
		else: _moved_to = mode
		if _scene and not prepared: _prepare()

## The moving mode last used, for returning to movement without naming one.
func resume_mode() -> String:
	if _ground: return _scan_move
	return FLY if _flight_only else _moved_to

func moving() -> bool:
	return _scene != null and mode != FIXED

## Back to where the scene put the viewer.
func home() -> void:
	suspend()
	if _scene: _scene.transform = _home

## The scene was resized: the place to come back to keeps `entry` (scene space) where it was.
func resize_home(entry: Vector3, factor: float) -> void:
	var kept := _home * entry
	_home = Transform3D(Basis.from_scale(Vector3.ONE * factor), kept - kept * factor) * _home
	_fit_fly_speed()

## Flying crosses the scene as it is shown in about the same time, whatever size it is shown at.
func _fit_fly_speed() -> void:
	var shown := _scene.global_basis.get_scale().x if _scene != null and _scene.is_inside_tree() else 1.0
	fly_speed = clampf(_extent * shown / 20.0, clampf(2.0 * shown, 0.3, 2.0), 12.0)

## Where the viewer is now becomes the place to come back to.
func mark_home(shift: Vector3 = Vector3.ZERO) -> void:
	if _scene: _home = _scene.transform.translated(shift)

func _prepare() -> void:
	if _task >= 0 or prepared or _scene == null or _flight_only: return
	# Only meshes and transforms cross to the worker; the tree stays with the main thread.
	var jobs: Array[Dictionary] = []
	for node in _scene.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh == null or not (node as MeshInstance3D).visible: continue
		var indices := 0
		for surface in mesh.get_surface_count():
			var length: int = mesh.surface_get_array_index_len(surface)
			indices += length if length > 0 else mesh.surface_get_array_len(surface)
		if indices <= 0 or indices > MAX_SHAPE_INDICES: continue
		var to_scene := _scene.global_transform.affine_inverse() * (node as Node3D).global_transform
		jobs.append({"mesh": mesh, "to_scene": to_scene, "to_mesh": to_scene.affine_inverse(), "bounds": to_scene * mesh.get_aabb()})
	var generation := _generation
	_task = WorkerThreadPool.add_task(func() -> void:
		var built: Array[Dictionary] = []
		for job in jobs:
			var shape: TriangleMesh = (job.mesh as Mesh).generate_triangle_mesh()
			if shape != null: built.append({"shape": shape, "to_scene": job.to_scene, "to_mesh": job.to_mesh, "bounds": job.bounds})
		_prepared.call_deferred(built, generation))

func _prepared(built: Array[Dictionary], generation: int) -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if generation == _generation:
		_shapes = built
		prepared = true
	elif mode != FIXED and _scene: _prepare()

func _exit_tree() -> void:
	if _task >= 0: WorkerThreadPool.wait_for_task_completion(_task)

## The nearest thing the segment a→b (scene space) runs into: {position, normal}, or empty.
func _segment(a: Vector3, b: Vector3) -> Dictionary:
	var span := AABB(a, Vector3.ZERO).expand(b).grow(0.01)
	var nearest := INF
	var result := {}
	for entry in _shapes:
		if not (entry.bounds as AABB).intersects(span): continue
		var hit: Dictionary = (entry.shape as TriangleMesh).intersect_segment(entry.to_mesh * a, entry.to_mesh * b)
		if hit.is_empty(): continue
		var position: Vector3 = (entry.to_scene as Transform3D) * (hit.position as Vector3)
		var distance := a.distance_squared_to(position)
		if distance < nearest:
			nearest = distance
			# The reported normal faces the ray: hit from above, a floor's points up.
			result = {"position": position, "normal": ((entry.to_scene as Transform3D).basis * (hit.normal as Vector3)).normalized()}
	return result

## Whether a viewer can stand at `point` (scene space): head room above, nothing through the body.
func _standable(point: Vector3, metre: float) -> bool:
	if _ground: return _ground.standable(point, metre)
	if not _segment(point + Vector3.UP * 0.3 * metre, point + Vector3.UP * HEADROOM * metre).is_empty(): return false
	var chest := point + Vector3.UP * BODY_HEIGHT * metre
	for side in [Vector3(BODY * metre, 0, 0), Vector3(0, 0, BODY * metre)]:
		if not _segment(chest - side, chest + side).is_empty(): return false
	return true

## The arc and its hit are in world space. A steep surface can still show its slope.
func ray_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	if _flight_only or not moving() or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001: return {}
	var to_scene := _scene.global_transform.affine_inverse()
	var to_world := _scene.global_transform
	# The viewer keeps their own size in a scene shown larger or smaller.
	var metre := 1.0 / to_world.basis.get_scale().x
	var points := PackedVector3Array([origin])
	var velocity := direction.normalized() * ARC_SPEED
	var previous := origin
	for step in range(1, ARC_STEPS + 1):
		var t := step * ARC_STEP_SECONDS
		var point := origin + velocity * t + Vector3.DOWN * 4.9 * t * t
		var hit := {}
		if prepared:
			var a := to_scene * previous
			var b := to_scene * point
			hit = _ground.segment(a, b, metre) if _ground else _segment(a, b)
		if not hit.is_empty():
			var normal := (to_world.basis * (hit.normal as Vector3)).normalized()
			var surface := bool(hit.get("surface", true))
			var floor := (hit.normal as Vector3).y >= MAX_SLOPE_COSINE
			if _ground:
				floor = surface and normal.y >= float(_ground.MIN_NORMAL_Y)
			if normal.y < 0.0: normal = -normal
			points.append(to_world * (hit.position as Vector3))
			return {"kind": "floor" if floor else "blocked", "position": to_world * (hit.position as Vector3), "points": points,
				"normal": normal, "slope_degrees": rad_to_deg(acos(clampf(normal.y, 0.0, 1.0))), "surface": surface,
				"valid": floor and _standable(hit.position, metre)}
		points.append(point)
		previous = point
	return {"kind": "miss", "position": previous, "points": points, "valid": false,
		"normal": Vector3.UP, "slope_degrees": 0.0, "surface": false}

func pointer_press(hand: String, origin: Vector3, direction: Vector3, eye: Vector3 = Vector3.ZERO) -> bool:
	if hand.is_empty() or not _capture_hand.is_empty() or mode != WALK: return false
	_capture_hand = hand
	update_pointer(hand, origin, direction, true, eye)
	return true

## Landing: the scene moves so that the chosen point comes under the viewer's feet.
func pointer_release(hand: String, origin: Vector3, direction: Vector3, valid: bool, feet: Vector3) -> bool:
	landed = false
	if hand.is_empty() or _capture_hand != hand: return false
	var target := ray_hit(origin, direction) if valid else {}
	_capture_hand = ""
	hide_pointer(hand)
	landed = bool(target.get("valid", false))
	if landed: _scene.global_position += feet - (target.position as Vector3)
	return true

func cancel_pointer(hand: String) -> void:
	hide_pointer(hand)
	if _capture_hand == hand: _capture_hand = ""

func update_pointer(hand: String, origin: Vector3, direction: Vector3, valid: bool = true, eye: Vector3 = Vector3.ZERO) -> void:
	if not valid or hand.is_empty() or hand != _capture_hand:
		cancel_pointer(hand)
		return
	var hit := ray_hit(origin, direction)
	if hit.is_empty():
		hide_pointer(hand)
		return
	var visual := _visual(hand)
	(visual.material as StandardMaterial3D).albedo_color = VALID if hit.valid else INVALID
	var ring := visual.ring as Node3D
	var up: Vector3 = hit.normal if _ground and hit.surface else Vector3.UP
	ring.global_basis = Basis(Quaternion(Vector3.UP, up))
	ring.global_position = (hit.position as Vector3) + up * MARKER_LIFT
	ring.visible = hit.kind != "miss"
	_ground_hint(visual, hit, eye)
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var points: PackedVector3Array = hit.points
	for index in range(1, points.size()):
		var a := points[index - 1]
		var b := points[index]
		var side := (b - a).cross(eye - (a + b) * 0.5).normalized() * 0.008
		if side.length_squared() < 0.000001: side = Vector3.RIGHT * 0.008
		for vertex in [a - side, a + side, b + side, a - side, b + side, b - side]: mesh.surface_add_vertex(vertex)
	mesh.surface_end()
	(visual.arc as MeshInstance3D).mesh = mesh
	(visual.root as Node3D).visible = true

## A brief readout while aiming. Only the landing ring tilts, never the horizon.
func _ground_hint(visual: Dictionary, hit: Dictionary, eye: Vector3) -> void:
	var label: Label3D = visual.get("grade")
	if not _ground or hit.kind == "miss":
		if label: label.visible = false
		return
	if not label:
		label = Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 48
		label.outline_size = 12
		label.outline_modulate = Color("08181b")
		label.outline_render_priority = 2
		label.render_priority = 3
		visual.root.add_child(label)
		visual["grade"] = label
	var degrees := roundi(float(hit.slope_degrees))
	var message := I18n.t("No landing")
	if hit.valid:
		message = I18n.t("Level ground") if float(hit.slope_degrees) <= _ground.LEVEL_DEGREES else I18n.t("Slope ≈%d°") % degrees
	elif hit.surface and hit.kind == "blocked":
		message = I18n.t("Too steep ≈%d°") % degrees
	if label.text != message:
		label.font = RayMenu.ui_bold_font()
		label.text = message
	label.visible = true
	label.modulate = Color("acffe1") if hit.valid else Color("ffaca0")
	var distance := clampf(eye.distance_to(hit.position), 1.0, 9.0)
	label.pixel_size = distance * .00054
	# Keep text above the ring even when the viewer looks straight down.
	var camera := get_viewport().get_camera_3d()
	var up := camera.global_basis.y if camera else Vector3.UP
	var screen_up := up.slide(eye.direction_to(hit.position)).normalized()
	label.global_position = hit.position + screen_up * (.245 + distance * .028)

func hide_pointer(hand: String) -> void:
	if _visuals.has(hand): (_visuals[hand].root as Node3D).visible = false

func capture_hand() -> String:
	return _capture_hand

func _visual(hand: String) -> Dictionary:
	if _visuals.has(hand): return _visuals[hand]
	var pointer := Node3D.new()
	pointer.name = "ScenePointer_%s" % hand.validate_node_name()
	pointer.top_level = true
	pointer.visible = false
	add_child(pointer)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = VALID
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var arc := MeshInstance3D.new()
	arc.material_override = material
	arc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pointer.add_child(arc)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.18
	torus.outer_radius = 0.21
	torus.rings = 24
	torus.ring_segments = 6
	ring.mesh = torus
	ring.material_override = material
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pointer.add_child(ring)
	_visuals[hand] = {"root": pointer, "arc": arc, "ring": ring, "material": material}
	return _visuals[hand]

## Drops any aim in progress; the next stick gesture starts clean.
func suspend() -> void:
	_capture_hand = ""
	_turn_latched = false
	_fly_gesture = ""
	for hand in _visuals: hide_pointer(str(hand))

## Walking: turns in steps on `turn.x`, about-face on `turn.y` < 0. Flying: `stick` forward and
## back travels along the line of sight, a sideways flick turns one step.
func poll_sticks(stick: Vector2, turn: Vector2, delta: float, head: Transform3D, feet: Vector3) -> void:
	if not moving() or not stick.is_finite() or not turn.is_finite() or delta <= 0.0: return
	if mode == FLY:
		# One gesture until the stick is back at centre, so a rolling thumb neither turns nor drifts.
		if stick.length() <= DEADZONE: _fly_gesture = ""
		elif _fly_gesture.is_empty():
			if absf(stick.y) >= absf(stick.x): _fly_gesture = "travel"
			elif absf(stick.x) >= 0.65:
				_fly_gesture = "turn"
				_turn(signf(stick.x) * SNAP_ANGLE, feet)
		if _fly_gesture != "travel": return
		var strength := clampf((absf(stick.y) - DEADZONE) / (1.0 - DEADZONE), 0.0, 1.0) * signf(stick.y)
		_scene.global_position -= (-head.basis.z).normalized() * strength * fly_speed * minf(delta, 0.25)
		return
	if absf(turn.x) <= DEADZONE and turn.y >= -DEADZONE: _turn_latched = false
	elif not _turn_latched and (absf(turn.x) >= 0.65 or turn.y <= -0.65):
		_turn_latched = true
		_turn(PI if absf(turn.x) < 0.65 else signf(turn.x) * SNAP_ANGLE, feet)

## Turning the viewer right is the scene turning left about where they stand.
func _turn(angle: float, feet: Vector3) -> void:
	_scene.global_transform = Transform3D(Basis(Vector3.UP, angle), feet) * Transform3D(Basis.IDENTITY, -feet) * _scene.global_transform
