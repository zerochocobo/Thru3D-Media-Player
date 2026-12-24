extends RefCounted
## Shared by still-image PiP and the pictures standing in a scene. Lengths are
## measured on the picture plane. The crop is in the oriented source, per eye.
const UiTheme := preload("res://scripts/ui_theme.gd")
const CORNER := 3
const EDGES := [0, 1, 2, 3]
const HIT_RADIUS := 0.027
const MIN_SPAN := 0.2
const FULL := Rect2(0, 0, 1, 1)

static func edge_point(index: int, size: Vector2) -> Vector2:
	return [Vector2(0, size.y / 2), Vector2(0, -size.y / 2), Vector2(-size.x / 2, 0), Vector2(size.x / 2, 0)][index]

static func hit(point: Vector2, size: Vector2, edges: Array, image: bool) -> int:
	var handle := -1
	var nearest := HIT_RADIUS
	var corner_distance := point.distance_to(size * Vector2(0.5, -0.5))
	if corner_distance < nearest:
		handle = CORNER
		nearest = corner_distance
	# Small crops can fit several handles inside a hit radius. Prefer the nearest
	# and preserve the middle of a thin picture for moving it.
	for i in edges:
		var distance := point.distance_to(edge_point(i, size))
		if distance >= nearest: continue
		if image and (absf(point.y) < size.y * 0.15 if i < 2 else absf(point.x) < size.x * 0.15): continue
		nearest = distance
		handle = 4 + i
	return handle

static func trim(rect: Rect2, edge: int, travel: float, full: float, max_size: float) -> Rect2:
	var axis := 1 if edge < 2 else 0
	var leading := edge in [0, 2]
	var fixed: float = rect.end[axis] if leading else rect.position[axis]
	var limit: float = fixed if leading else 1.0 - fixed
	# 1 - 0.8f is just below 0.2f when reopening a minimum-width crop.
	var maximum := maxf(MIN_SPAN, minf(limit, max_size / full))
	var span := clampf(rect.size[axis] + travel / full, MIN_SPAN, maximum)
	if is_equal_approx(span, 1.0):
		span = 1.0
		rect.position[axis] = 0.0
	elif leading: rect.position[axis] = maxf(0.0, fixed - span)
	rect.size[axis] = span
	return rect

static func create(menu: Node3D, point: Vector2, mark_size: Vector2) -> Dictionary:
	var node := Node3D.new()
	node.position = Vector3(point.x, point.y, 0)
	menu.add_child(node)
	menu._decorations.append(node)
	var halo: MeshInstance3D = menu._quad(Vector2.ONE * 0.048, Vector3(0, 0, 0.002), menu.PANEL, 4)
	halo.material_override.set_shader_parameter("hovered", true)
	node.add_child(halo)
	var mark: MeshInstance3D = menu._quad(mark_size, Vector3(0, 0, 0.004), menu.ACCENT, 4)
	node.add_child(mark)
	return {"node": node, "halo": halo, "mark": mark}

static func highlight(handle: Dictionary, shown: bool, over: bool, held: bool) -> void:
	var state := (4 if shown else 0) + (2 if held else (1 if over else 0))
	if handle.get("state", -1) == state: return
	handle.state = state
	handle.node.visible = shown
	handle.halo.visible = over or held
	handle.mark.scale = Vector3.ONE * (1.5 if held else (1.25 if over else 1.0))
	handle.mark.material_override.set_shader_parameter("surface_color", UiTheme.color("pip_held") if held else (UiTheme.color("label") if over else UiTheme.color("accent")))
