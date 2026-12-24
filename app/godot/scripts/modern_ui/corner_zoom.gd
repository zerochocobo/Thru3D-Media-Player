extends Node3D
## The main menu's four corners: a line shows along the rounded corner a ray comes near, and held
## there the whole menu grows or shrinks about its middle, in its own shape, as a PICO window does
## (2026-12-24). main.gd says which menu it is and owns the hold; this finds the corner, measures the
## pull and draws. Everything here is in the menu's own metres, so the lines scale with it.
## Drawn in the menus' own HD layers (menu_composition.gd, as a companion): in the eye buffer beside a
## menu twice as dense, line and figure read as blurred (user, 2026-12-24). A corner takes a layer
## only while it shows, and a change paints that layer alone.
signal composition_changed
signal composition_layout_changed
signal composition_nodes_changed(nodes: Array)
const SHADER := preload("res://shaders/corner_handle.gdshader")
const UiTheme := preload("res://scripts/ui_theme.gd")
const SIDES := [Vector2(-1, 1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, -1)]
## From the panel's edge to the line, and the line's looks at rest and under a ray.
const GAP := 0.024
const REST := {"width": 0.007, "run": 0.012, "strength": 0.85}
const LIT := {"width": 0.012, "run": 0.042, "strength": 1.0}
const QUAD := 0.34
## What a corner's layer holds, about the arc's centre: the line and the figure with room around them,
## so the layer is about twice as dense as the display. Closer in, thin strokes would shimmer.
const CAPTURED := 0.7
## The figure's plate, outward from the middle of the line.
const PLATE := Vector2(0.150, 0.068)
const PLATE_OUT := Vector2(0.100, 0.056)
const FIGURE_SIZE := 26
## The figure keeps step with a hand, not with every frame.
const FIGURE_SECONDS := 0.08
const PRIORITY := 40
## How far off a corner a ray shows its line, takes it and lets go of it. Taking it is 3.6 degrees
## across, over PICO's 56 dp for a target of the eyes.
const NEAR_DEGREES := 7.0
const HOVER_DEGREES := 1.8
const KEEP_DEGREES := 2.6
## Per second towards the shown state.
const EASE := 14.0
## A pull that ends this near the size it was made for lands on it.
const WHOLE := 0.02

var menu: Node3D
## Hand -> the corner its ray is on.
var hover := {}
var held := -1
## Over scenery the menu is drawn above, its corners are too (menu_composition.gd reads it).
var scene_overlay := false
var _corners: Array[Node3D] = []
var _lines: Array[MeshInstance3D] = []
var _shown: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _lit: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _plate: MeshInstance3D
var _figure: Label3D
var _size := 1.0
var _figure_wait := 0.0
var _looks := []
var _start := 1.0
var _from := 0.0
var _limits := Vector2.ONE

func _init() -> void:
	# After every menu has moved for the frame, before the layers are placed (100).
	process_priority = 99
	set_meta("menu_capture_priority", 1); set_meta("menu_capture_tight", true)
	for side in SIDES:
		# A layer each: one over two corners would spread its pixels across the whole menu.
		var corner := Node3D.new()
		corner.set_meta("menu_capture_region", "corner_zoom_%d" % _corners.size())
		corner.set_meta("menu_capture_shown_only", true)
		corner.visible = false
		add_child(corner); _corners.append(corner)
		var line := MeshInstance3D.new()
		line.mesh = QuadMesh.new(); line.mesh.size = Vector2(QUAD, QUAD)
		var material := ShaderMaterial.new()
		material.shader = SHADER; material.render_priority = PRIORITY
		material.set_shader_parameter("surface_size", QUAD)
		material.set_shader_parameter("side", side)
		line.material_override = material
		line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		line.set_meta("menu_capture_bounds", AABB(Vector3(-CAPTURED, -CAPTURED, 0) * 0.5, Vector3(CAPTURED, CAPTURED, 0)))
		corner.add_child(line); _lines.append(line)
	visible = false

func composition_root() -> Node3D: return self

func _process(_delta: float) -> void:
	if visible and is_instance_valid(menu): global_transform = menu.global_transform

static func _board(target: Node3D) -> MeshInstance3D:
	var board: Variant = target.get("_backdrop") if is_instance_valid(target) else null
	return board if is_instance_valid(board) and board is MeshInstance3D and board.mesh is QuadMesh and board.is_visible_in_tree() else null

static func _radius(board: MeshInstance3D) -> float:
	var radius: Variant = board.material_override.get_shader_parameter("corner_radius") if board.material_override is ShaderMaterial else null
	return radius if radius is float else 0.03

## The middle of a corner's line, in the menu's space.
static func point(target: Node3D, corner: int) -> Vector3:
	var board := _board(target)
	if board == null: return Vector3.ZERO
	var radius := _radius(board)
	var out: Vector2 = SIDES[corner] * (Vector2(board.mesh.size) * 0.5 - Vector2.ONE * (radius - (radius + GAP) * sqrt(0.5)))
	return board.position + Vector3(out.x, out.y, 0)

## The corner nearest a ray and how many degrees off it is: [corner, degrees].
static func nearest(target: Node3D, ray: Array) -> Array:
	var best := [-1, INF]
	if _board(target) == null: return best
	for corner in SIDES.size():
		var offset: Vector3 = target.to_global(point(target, corner)) - ray[0]
		var degrees := rad_to_deg(offset.angle_to(ray[1])) if offset.length_squared() > 0.0001 else INF
		if degrees < best[1]: best = [corner, degrees]
	return best

## The corner a press along this ray takes, or -1.
func corner_at(target: Node3D, ray: Array) -> int:
	var found := nearest(target, ray)
	return found[0] if found[1] <= HOVER_DEGREES else -1

## `target` null fades them out. `taken`: a ray that is on one of the menu's own controls.
func place(target: Node3D, rays: Dictionary, taken: Callable, delta: float) -> void:
	if target != null: menu = target
	if not is_instance_valid(menu) or _board(menu) == null:
		_clear(); return
	var kept := hover
	hover = {}
	var near := {}
	if target != null and held < 0:
		for hand in rays:
			var found := nearest(menu, rays[hand])
			if found[1] > NEAR_DEGREES or taken.call(menu, rays[hand]): continue
			near[found[0]] = true
			if found[1] <= (KEEP_DEGREES if kept.get(hand, -1) == found[0] else HOVER_DEGREES): hover[hand] = found[0]
	var step := 1.0 - exp(-EASE * maxf(delta, 0.0))
	for corner in SIDES.size():
		var on: bool = held == corner or (held < 0 and hover.values().has(corner))
		_shown[corner] = _towards(_shown[corner], 1.0 if on or near.has(corner) else 0.0, step)
		_lit[corner] = _towards(_lit[corner], 1.0 if on else 0.0, step)
	global_transform = menu.global_transform
	_figure_wait -= delta
	if held >= 0 and _figure_wait <= 0.0: _name(_size)
	_draw()

static func _towards(value: float, goal: float, step: float) -> float:
	var next := lerpf(value, goal, step)
	return goal if absf(goal - next) < 0.01 else next

func _clear() -> void:
	menu = null; hover = {}; held = -1; visible = false
	_shown.fill(0.0); _lit.fill(0.0); _looks = []
	for corner in _corners: corner.visible = false
	_drop_figure()

func _draw() -> void:
	var board := _board(menu)
	var radius := _radius(board)
	if held < 0: _drop_figure()
	var over: bool = menu.get("scene_overlay") == true
	var regroup := over != scene_overlay
	scene_overlay = over
	var looks := []
	for corner in SIDES.size():
		var place := _corners[corner]
		regroup = regroup or place.visible != (_shown[corner] > 0.0)
		place.visible = _shown[corner] > 0.0
		if not place.visible: looks.append(0); continue
		var out: Vector2 = SIDES[corner] * (Vector2(board.mesh.size) * 0.5 - Vector2.ONE * radius)
		place.position = board.position + Vector3(out.x, out.y, 0)
		var look := {"radius": radius + GAP}
		for key in REST: look[key] = lerpf(REST[key], LIT[key], _lit[corner]) * (_shown[corner] if key == "strength" else 1.0)
		var material: ShaderMaterial = _lines[corner].material_override
		for key in look: material.set_shader_parameter(key, look[key])
		looks.append([place.position, look, figure() if held == corner else ""])
	visible = _shown.any(func(value): return value > 0.0)
	if regroup: composition_layout_changed.emit()
	elif looks != _looks:
		composition_nodes_changed.emit(range(SIDES.size()).filter(func(i): return i < _looks.size() and looks[i] != _looks[i]).map(func(i): return _corners[i]))
	_looks = looks

## The figure stands on a plate in the menu's own colours: it is read over the page, a film or the room.
func _raise_figure() -> void:
	_drop_figure()
	_plate = menu._quad(PLATE, Vector3.ZERO, UiTheme.color("tooltip"), PRIORITY + 1)
	_plate.material_override.set_shader_parameter("corner_radius", PLATE.y * 0.5)
	_plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var side: Vector2 = SIDES[held]
	var along := (_radius(_board(menu)) + GAP) * sqrt(0.5)
	_plate.position = Vector3(side.x * (along + PLATE_OUT.x), side.y * (along + PLATE_OUT.y), 0.001)
	_figure = menu._label("", Vector3(0, 0, 0.001), FIGURE_SIZE, _plate)
	_figure.font = menu.ui_bold_font()
	_figure.render_priority = PRIORITY + 2
	_corners[held].add_child(_plate)
	composition_layout_changed.emit()

func _drop_figure() -> void:
	if _plate == null: return
	_plate.free(); _plate = null; _figure = null
	composition_layout_changed.emit()

func shown(corner: int) -> float: return _shown[corner]
func lit(corner: int) -> float: return _lit[corner]
func figure() -> String: return _figure.text if _figure != null else ""

func hold(target: Node3D, corner: int, ray: Array, size: float, limits: Vector2) -> bool:
	menu = target; held = corner; _start = size; _limits = limits
	_from = _along(ray)
	if not is_finite(_from) or _from < 0.05: held = -1; return false
	_raise_figure(); _name(size)
	return true

## The size the held corner is pulled to, or NAN while the ray misses the menu's plane.
func pull(ray: Array) -> float:
	if held < 0 or _board(menu) == null: return NAN
	var along := _along(ray)
	if not is_finite(along): return NAN
	var size := clampf(_start * along / _from, _limits.x, _limits.y)
	if absf(size - 1.0) < WHOLE: size = 1.0
	_size = size
	return size

func release() -> void: held = -1

func _name(size: float) -> void:
	_size = size; _figure_wait = FIGURE_SECONDS
	_figure.text = "%d%%" % roundi(size * 100.0)

## How far out along the corner's diagonal the ray meets the menu's plane, in the room's metres.
func _along(ray: Array) -> float:
	var centre: Vector3 = menu.to_global(menu.panel_centre())
	var normal: Vector3 = menu.global_basis.z.normalized()
	var facing: float = normal.dot(ray[1])
	if absf(facing) < 0.05: return NAN
	var distance: float = normal.dot(centre - ray[0]) / facing
	if distance <= 0.0: return NAN
	return (ray[0] + ray[1] * distance - centre).dot((menu.to_global(point(menu, held)) - centre).normalized())
