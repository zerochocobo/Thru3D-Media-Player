extends Node3D
## The white dot under a panel while the eyes point (PICO Space Pro's own way to move a window):
## look at it, pinch, and the hand's movement carries the panel as a grip does on a controller.
## The player (main.gd) says which menu it belongs to and starts the move; this places the dot
## under everything the menu draws, and tells when the eyes are on it.
## Below the lowest thing the menu draws, in the menu's own metres.
const GAP := 0.08
## The dot's radius per metre from the viewer (0.9 degrees across).
const SIZE := 0.008
## Idle it is PICO's own handle: a see-through white disc with a solid white centre. Looked at or
## held, the whole disc is solid and a little larger.
const DISC_ALPHA := 0.35
const CORE_SCALE := 0.42
const ON_SCALE := 1.2
## Keep neighbouring actions clear of the whole retention area, including their gaze snap.
const HOVER_DEGREES := 1.3
const KEEP_DEGREES := 2.2

## Optional actions around a stationary handle. A look only reveals them. The host
## retains the usual ray/pinch dispatch and hides the entire row at zero opacity.
class QuickActions:
	const ENTER_MS := 200
	const LEAVE_MS := 800
	const FADE_MS := 100
	var _entered := -1
	var _opened := -1
	var _last_near := -1

	func reset() -> void:
		_entered = -1; _opened = -1; _last_near = -1

	func update(now: int, degrees: float, over_actions: bool) -> float:
		var near := degrees <= (HOVER_DEGREES if _entered < 0 else KEEP_DEGREES)
		if _opened < 0:
			if not near:
				_entered = -1
				return 0.0
			if _entered < 0: _entered = now
			if now - _entered < ENTER_MS: return 0.0
			_opened = _entered + ENTER_MS
		if near or over_actions: _last_near = now
		elif now - _last_near >= LEAVE_MS:
			reset()
			return 0.0
		return clampf(float(now - _opened) / FADE_MS, 0.1, 1.0)

var menu: Node3D
## The dot's place in the menu's space; kept while the eyes are on it or a move holds it.
var local := Vector3.ZERO
## Hands whose ray is on it. The eyes give both hands one ray, and either may pinch.
var hover := {}
var held := false
var _dot: MeshInstance3D
var _core: MeshInstance3D

func _init() -> void:
	var mesh := SphereMesh.new(); mesh.radius = 1.0; mesh.height = 2.0
	mesh.radial_segments = 20; mesh.rings = 10
	_dot = MeshInstance3D.new(); _dot.mesh = mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = true
	material.render_priority = 118
	_dot.material_override = material
	_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_dot)
	_core = MeshInstance3D.new(); _core.mesh = mesh
	_core.scale = Vector3.ONE * CORE_SCALE
	var solid := material.duplicate() as StandardMaterial3D
	solid.albedo_color = Color.WHITE
	solid.render_priority = material.render_priority + 1
	_core.material_override = solid
	_core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dot.add_child(_core)
	visible = false

## Under the middle of the menu's panel, clear of every button and bar it draws; null for a menu
## with no panel of its own.
static func rest_point(target: Node3D) -> Variant:
	if target.has_method("move_dot_point"): return target.move_dot_point()
	var backdrop: Variant = target.get("_backdrop")
	if not is_instance_valid(backdrop) or not (backdrop is MeshInstance3D) or not backdrop.is_visible_in_tree() or backdrop.mesh == null: return null
	var inverse := target.global_transform.affine_inverse()
	var items: Array = [{"node": backdrop, "rect": Rect2(-backdrop.mesh.size / 2, backdrop.mesh.size)}]
	for list in ["_buttons", "_ray_blockers"]:
		var more: Variant = target.get(list)
		if more is Array: items.append_array(more)
	var low := INF
	for item in items:
		var node: Variant = item.get("node")
		if not is_instance_valid(node) or not (node is Node3D) or not node.is_visible_in_tree(): continue
		var frame: Transform3D = inverse * node.global_transform
		var half: Vector2 = item.rect.size / 2
		for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
			low = minf(low, (frame * Vector3(corner.x * half.x, corner.y * half.y, 0)).y)
	if not is_finite(low): return null
	var centre: Vector3 = inverse * backdrop.global_position
	return Vector3(centre.x, low - GAP, centre.z)

## `target` null hides it. `rays`: hand -> the ray the eyes give that hand, or null.
func place(target: Node3D, rays: Dictionary, eye: Vector3, moving: bool) -> void:
	if target != menu: hover = {}; menu = target
	held = moving and menu != null
	if menu == null or not is_instance_valid(menu):
		menu = null; hover = {}; visible = false; return
	if hover.is_empty() and not held:
		var point: Variant = rest_point(menu)
		if point == null: visible = false; return
		local = point
	var world := menu.to_global(local)
	if not held:
		var kept := hover
		hover = {}
		for hand in rays:
			if rays[hand] != null and degrees_from(rays[hand]) <= (KEEP_DEGREES if kept.has(hand) else HOVER_DEGREES): hover[hand] = true
	visible = true
	global_position = world
	var on := held or not hover.is_empty()
	scale = Vector3.ONE * maxf(world.distance_to(eye), 0.3) * SIZE * (ON_SCALE if on else 1.0)
	(_dot.material_override as StandardMaterial3D).albedo_color = Color(1, 1, 1, 1.0 if on else DISC_ALPHA)

## How far off the dot a ray passes; INF with no dot.
func degrees_from(ray: Array) -> float:
	if menu == null or not is_instance_valid(menu): return INF
	var offset: Vector3 = menu.to_global(local) - ray[0]
	return rad_to_deg(offset.angle_to(ray[1])) if offset.length_squared() > 0.0001 else INF

func hovered(hand: String) -> bool: return visible and not held and hover.has(hand)
