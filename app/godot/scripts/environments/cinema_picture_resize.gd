extends RefCounted
## A fixed hall picture scales inside its envelope, including its curved corners
## and the size slider's downward centre bias. Pointer capture stays in main.
const Border := preload("res://scripts/environments/cinema_screen_border.gd")
const MIN_RADIUS := 24.0

static func begin(surface: Node3D, corner: int, ray: Array, size: float, drop: float, arc: float = -1.0, free := false, rise := 0.) -> Dictionary:
	return begin_panel(surface.panel.global_transform, surface._flat.size, corner, ray, size, drop,
		surface.screen_curve if arc < 0.0 else arc, surface.screen_corner(corner) if free else null, rise)

## Projected pages and desktops use the same fixed plane and curved-edge solver as film.
static func begin_panel(plane: Transform3D, dimensions: Vector2, corner: int, ray: Array, size: float,
		drop: float, arc: float, free_corner: Variant = null, rise := 0.) -> Dictionary:
	plane.origin -= plane.basis.y * dimensions.y * drop
	var inverse := plane.affine_inverse()
	var origin: Vector3 = inverse * ray[0]
	var point: Variant = _plane_point(origin, inverse.basis * ray[1])
	if point == null: return {}
	var capture := {"plane": plane, "dimensions": dimensions / size, "corner": corner,
		"arc": arc, "drop": drop, "size": size, "free": free_corner is Vector3}
	# With no minimum radius the whole arc scales uniformly, including a rotated film.
	if free_corner is Vector3:
		capture["unit_corner"] = free_corner / size
		# A free picture may stand on its foot, [rise] below the centre: the centre climbs as it grows.
		capture["lift"] = inverse.basis * Vector3.UP * rise / size
	var projected: Variant = _project_corner(capture, size, origin)
	if projected == null or projected.length_squared() < 0.0001: return {}
	var axis: Vector2 = projected.normalized()
	if rise > 0.: axis = Vector2(capture.unit_corner.x + capture.lift.x, capture.unit_corner.y + capture.lift.y).normalized()
	capture["axis"] = axis
	# Allow the existing corner hit tolerance without snapping on the first frame.
	capture["offset"] = (projected - point).dot(axis)
	return capture

static func size_at(capture: Dictionary, ray: Array, minimum: float, maximum := 1.) -> float:
	var inverse: Transform3D = capture.plane.affine_inverse()
	var origin: Vector3 = inverse * ray[0]
	var point: Variant = _plane_point(origin, inverse.basis * ray[1])
	if point == null: return float(capture.size)
	var axis: Vector2 = capture.axis
	var target: float = point.dot(axis) + float(capture.offset)
	var low := minimum
	var high := maximum
	var first: Variant = _project_corner(capture, low, origin)
	var last: Variant = _project_corner(capture, high, origin)
	if first == null or (last == null and not capture.free): return float(capture.size)
	var from: float = first.dot(axis)
	# At a fixed arc the corner scales along a straight line. If the largest
	# corner passes behind the hand, its projection goes to infinity first.
	var to: float = last.dot(axis) if last != null else (INF if from >= 0. else -INF)
	var increasing := to > from
	if increasing:
		if target <= from: return minimum
		if target >= to: return maximum
	else:
		if target >= from: return minimum
		if target <= to: return maximum
	# Only while a corner is held; 16 steps resolve far below one screen pixel.
	for _step in 16:
		var middle := (low + high) * 0.5
		var projected: Variant = _project_corner(capture, middle, origin)
		if projected == null:
			if not capture.free: return float(capture.size)
			high = middle
			continue
		if (projected.dot(axis) < target) == increasing: low = middle
		else: high = middle
	return clampf((low + high) * 0.5, minimum, maximum)

static func _project_corner(capture: Dictionary, size: float, origin: Vector3) -> Variant:
	if capture.free: return _plane_point(origin, capture.unit_corner * size + capture.lift * (size - float(capture.size)) - origin)
	var dimensions: Vector2 = capture.dimensions * size
	var side := 1.0 if int(capture.corner) % 2 == 1 else -1.0
	var height := dimensions.y * (0.5 if int(capture.corner) < 2 else -0.5)
	# Match the production fixed-angle resize, including the hall's old tightest radius.
	var radius: float = maxf(MIN_RADIUS, dimensions.x / deg_to_rad(float(capture.arc))) if capture.arc > 0.0 else 0.0
	var corner := Border.at(radius, side * dimensions.x * 0.5 / radius, height) if radius > 0 else Vector3(side * dimensions.x * 0.5, height, 0)
	corner.y += dimensions.y * float(capture.drop)
	return _plane_point(origin, corner - origin)

static func _plane_point(origin: Vector3, direction: Vector3) -> Variant:
	if not origin.is_finite() or not direction.is_finite() or absf(direction.z) < 0.00001: return null
	var distance := -origin.z / direction.z
	if distance <= 0: return null
	var point := origin + direction * distance
	return Vector2(point.x, point.y)
