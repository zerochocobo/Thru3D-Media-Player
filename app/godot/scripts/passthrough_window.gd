extends RefCounted
## Window passthrough: the room shows only through a window the viewer draws on the picture.
## The window belongs to the video's panel (panel-local), so it stays put while the head turns:
## on a flat screen it is a rectangle on the screen's plane (metres, x right, y up); on a sphere
## it is a yaw/pitch range (radians, yaw to the right of the panel's -Z, pitch up).
## The eye buffers are cleared over it (hole), and a compositor mask beneath a video layer removes
## the video there (VideoLayer.window_mask), leaving the camera underneath every layer.
const Geometry := preload("res://scripts/video_geometry.gd")
const HOLE_SHADER := preload("res://shaders/passthrough_window_hole.gdshader")
## Smallest window: 15 x 10 degrees as seen from the viewer.
const MIN_ANGLE := Vector2(0.2618, 0.1745)
## Edge softness, a fraction of the window's shorter side.
const FEATHER := 0.06
## The eye-buffer hole lies just inside the video sphere, in front of everything drawn on it.
const SPHERE_HOLE := 0.97
const PITCH_LIMIT := 1.5
const SPHERE_MASK := Vector2i(1024, 512)
const PLANE_MASK_WIDTH := 512
## Guide lines and the viewfinder, as angles seen from the eye (radians): about 0.25 and 2 degrees.
const GUIDE_WIDTH := 0.0045
const GUIDE_CURSOR := 0.035

var stage := "" # "", "drawing", "shown"
var kind := "" # "plane", "sphere" (a VR picture) or "free" (no picture: a sphere round the viewer)
var rect := Rect2()
var saved := {} # kind -> Rect2, kept across openings (and in the settings by main)
var surface: Node3D
var uri := ""
var draw_hand := ""
var revision := 0
var _previous := Rect2()
var _anchor := Vector2.ZERO
var _hole: MeshInstance3D
var _hole_material: ShaderMaterial
var _guide: MeshInstance3D
var _guide_mesh: ImmediateMesh
var _guide_material: StandardMaterial3D
var _mask_cache := {}

func on() -> bool: return not stage.is_empty()
func drawing() -> bool: return stage == "drawing"
func shown() -> bool: return stage == "shown"

static func kind_of(target: Node3D) -> String:
	if target.get("window_kind") != null: return str(target.window_kind)
	return "plane" if target.geometry == Geometry.Geometry.FLAT else "sphere"

## Without a picture (library, scene menu, photos...) the window lies on a sphere round the viewer,
## placed where the head was when the button was pressed; it stays put while the head turns.
class FreeView extends Node3D:
	const SPHERE_RADIUS := 50.0
	var window_kind := "free"
	var local_uri := ""
	var geometry := -1
	var panel: Node3D
	func _init() -> void:
		name = "PassthroughWindowView"
		panel = self
	func has_active_presentation() -> bool: return true
	## Centred on the head, turned only by its heading.
	func place(head: Transform3D) -> void:
		var forward := -head.basis.z
		forward.y = 0.0
		if forward.length_squared() < 0.0001: forward = Vector3.FORWARD
		global_transform = Transform3D(Basis.looking_at(forward.normalized(), Vector3.UP), head.origin)

func has_saved(target: Node3D) -> bool:
	var known: Variant = saved.get(kind_of(target))
	return known is Rect2 and known.has_area()

## Shows the saved window of this picture's kind, or starts drawing one ([redraw] always draws).
func begin(target: Node3D, redraw: bool) -> void:
	_clear_nodes()
	surface = target; uri = str(target.local_uri); kind = kind_of(target)
	var known: Variant = saved.get(kind)
	_previous = known if known is Rect2 and known.has_area() else Rect2()
	draw_hand = ""
	if not redraw and _previous.has_area():
		rect = _previous; stage = "shown"
	else:
		rect = Rect2(); stage = "drawing"
	_sync_hole()
	revision += 1

func end() -> void:
	if not on(): return
	stage = ""; draw_hand = ""; rect = Rect2()
	_clear_nodes()
	surface = null
	revision += 1

## B while drawing: back to the window shown before, or no window at all. True while one shows.
func cancel_draw() -> bool:
	if not drawing(): return shown()
	if _previous.has_area():
		rect = _previous; stage = "shown"; draw_hand = ""
		_sync_hole(); revision += 1
		return true
	end()
	return false

## The picture the window belongs to is gone or changed shape.
func valid_for(target: Node3D) -> bool:
	return on() and target != null and is_instance_valid(surface) and target == surface and str(target.local_uri) == uri \
		and kind_of(target) == kind and target.has_active_presentation() \
		and (not target.has_method("chroma_active") or not target.chroma_active())

## Where a world ray meets the window's surface, in window coordinates; null when it misses.
func hit(origin: Vector3, direction: Vector3) -> Variant:
	if not is_instance_valid(surface) or surface.panel == null: return null
	var inverse: Transform3D = surface.panel.global_transform.affine_inverse()
	var start: Vector3 = inverse * origin
	var delta: Vector3 = inverse.basis * direction
	if kind == "plane":
		if absf(delta.z) < 0.000001: return null
		var along := -start.z / delta.z
		if along <= 0.0: return null
		var point := start + delta * along
		return Vector2(point.x, point.y)
	return sphere_hit(start, delta, float(surface.SPHERE_RADIUS))

static func sphere_hit(start: Vector3, delta: Vector3, radius: float) -> Variant:
	if delta.length_squared() < 0.000001: return null
	var d := delta.normalized()
	var b := start.dot(d)
	var discriminant := b * b - start.length_squared() + radius * radius
	if discriminant < 0.0: return null
	var direction := (start + d * (-b + sqrt(discriminant))).normalized()
	return Vector2(atan2(direction.x, -direction.z), asin(clampf(direction.y, -1.0, 1.0)))

func press(hand: String, origin: Vector3, direction: Vector3) -> bool:
	if not drawing() or not draw_hand.is_empty(): return false
	var point: Variant = hit(origin, direction)
	if point == null: return false
	draw_hand = hand; _anchor = point
	rect = Rect2(_anchor, Vector2.ZERO)
	_sync_hole(); revision += 1
	return true

func drag(origin: Vector3, direction: Vector3) -> void:
	if not drawing() or draw_hand.is_empty(): return
	var point: Variant = hit(origin, direction)
	if point == null: return
	var next := span(_anchor, point, kind)
	if next == rect: return
	rect = next
	_sync_hole(); revision += 1

## The rectangle between two corners; across the back of a sphere the shorter way round.
static func span(a: Vector2, b: Vector2, window_kind: String) -> Rect2:
	if window_kind != "plane":
		b.x = a.x + wrapf(b.x - a.x, -PI, PI)
		a.y = clampf(a.y, -PITCH_LIMIT, PITCH_LIMIT); b.y = clampf(b.y, -PITCH_LIMIT, PITCH_LIMIT)
	return Rect2(Vector2(minf(a.x, b.x), minf(a.y, b.y)), (a - b).abs())

## Releasing the drawing hand's trigger sets the window. [head]: the viewer, for the smallest size.
func release(hand: String, head: Variant) -> bool:
	if not drawing() or hand != draw_hand: return false
	rect = at_least(rect, minimum(head), kind != "plane")
	stage = "shown"; draw_hand = ""
	saved[kind] = rect
	_sync_hole(); revision += 1
	return true

## The smallest window in window coordinates: MIN_ANGLE as seen from the viewer.
func minimum(head: Variant) -> Vector2:
	if kind != "plane": return MIN_ANGLE
	var panel: Node3D = surface.panel
	var distance := 2.0
	if head is Transform3D: distance = maxf(0.3, (head as Transform3D).origin.distance_to(panel.global_position))
	var scale := maxf(0.0001, panel.global_transform.basis.get_scale().x)
	return Vector2(2.0 * distance * tan(MIN_ANGLE.x * 0.5), 2.0 * distance * tan(MIN_ANGLE.y * 0.5)) / scale

## Grown about its centre to at least [size]; on a sphere kept clear of the poles.
static func at_least(window: Rect2, size: Vector2, sphere := false) -> Rect2:
	var grown := window.size.max(size)
	var result := Rect2(window.get_center() - grown * 0.5, grown)
	if sphere:
		result.size.y = minf(result.size.y, PITCH_LIMIT * 2.0)
		result.position.y = clampf(result.position.y, -PITCH_LIMIT, PITCH_LIMIT - result.size.y)
	return result

func feather() -> float:
	return FEATHER * minf(rect.size.x, rect.size.y)

## 0 outside the window, 1 inside, a smooth ramp [feather_size] wide inside its edge. [local] is
## measured from the window's corner, in the same units as [size].
static func inside(local: Vector2, size: Vector2, feather_size: Vector2) -> float:
	var edge := Vector2(minf(local.x, size.x - local.x), minf(local.y, size.y - local.y))
	edge = Vector2(edge.x / maxf(feather_size.x, 0.000001), edge.y / maxf(feather_size.y, 0.000001))
	return smoothstep(0.0, 1.0, clampf(minf(edge.x, edge.y), 0.0, 1.0))

# --- Compositor mask ------------------------------------------------------------------------

## What the mask layer covers, in window coordinates: the flat screen, or the whole sphere.
func mask_extent() -> Vector2:
	if kind == "plane": return surface._flat.size
	return Vector2(TAU, PI)

func mask_size() -> Vector2i:
	if kind != "plane": return SPHERE_MASK
	var extent := mask_extent()
	return Vector2i(PLANE_MASK_WIDTH, clampi(roundi(PLANE_MASK_WIDTH * extent.y / maxf(extent.x, 0.001)), 32, 1024))

## The window in mask texture coordinates (s right, t down from the top), and its feather.
func mask_window() -> Dictionary:
	var extent := mask_extent()
	var window := Rect2(Vector2(rect.position.x / extent.x + 0.5, 0.5 - rect.end.y / extent.y), rect.size / extent)
	var soft := Vector2(feather(), feather()) / extent
	return {"rect": window, "feather": soft, "wrap": kind != "plane"}

## Premultiplied white: 1 keeps the video, 0 shows the camera. Only the feathered band is computed
## per texel; the rest is filled.
static func mask_image(size: Vector2i, window: Rect2, soft: Vector2, wrap: bool) -> Image:
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(1, 1, 1, 1))
	if not window.has_area(): return image
	var shifts := [0.0, -1.0, 1.0] if wrap else [0.0]
	for shift in shifts:
		var placed := Rect2(window.position + Vector2(shift, 0.0), window.size)
		var px := Rect2i(Vector2i(floori(placed.position.x * size.x), floori(placed.position.y * size.y)),
			Vector2i.ZERO)
		px.end = Vector2i(ceili(placed.end.x * size.x), ceili(placed.end.y * size.y))
		px = px.intersection(Rect2i(Vector2i.ZERO, size))
		if not px.has_area(): continue
		var core := Rect2i(Vector2i(ceili((placed.position.x + soft.x) * size.x), ceili((placed.position.y + soft.y) * size.y)), Vector2i.ZERO)
		core.end = Vector2i(floori((placed.end.x - soft.x) * size.x), floori((placed.end.y - soft.y) * size.y))
		core = core.intersection(px)
		if core.has_area(): image.fill_rect(core, Color(0, 0, 0, 0))
		for y in range(px.position.y, px.end.y):
			var in_core_row := core.has_area() and y >= core.position.y and y < core.end.y
			for x in range(px.position.x, px.end.x):
				if in_core_row and x >= core.position.x and x < core.end.x: continue
				var st := Vector2((x + 0.5) / size.x, (y + 0.5) / size.y)
				var m := 1.0 - inside(st - placed.position, placed.size, soft)
				var current := image.get_pixel(x, y).a
				m = minf(m, current)
				image.set_pixel(x, y, Color(m, m, m, m))
	return image

## The mask for the current window, rebuilt only when it changed.
func mask() -> Dictionary:
	if _mask_cache.get("revision", -1) == revision and _mask_cache.get("kind", "") == kind: return _mask_cache
	var size := mask_size()
	var window := mask_window()
	_mask_cache = {"revision": revision, "kind": kind, "size": size,
		"image": mask_image(size, window.rect, window.feather, window.wrap)}
	return _mask_cache

# --- Eye-buffer hole and drawing guide ------------------------------------------------------

func _clear_nodes() -> void:
	if is_instance_valid(_hole): _hole.queue_free()
	if is_instance_valid(_guide): _guide.queue_free()
	_hole = null; _guide = null; _guide_mesh = null

func _sync_hole() -> void:
	if not is_instance_valid(surface) or surface.panel == null: return
	if not is_instance_valid(_hole):
		_hole = MeshInstance3D.new()
		_hole.name = "PassthroughWindowHole"
		_hole.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_hole_material = ShaderMaterial.new()
		# Without a picture the window cuts through whatever scenery stands nearer than its sphere.
		_hole_material.shader = HOLE_SHADER if kind != "free" else _through_shader()
		# After the picture, the scenery and the backdrop; menus and hands are drawn over it.
		_hole_material.render_priority = 100
		_hole.material_override = _hole_material
		surface.panel.add_child(_hole)
	_hole.visible = rect.has_area()
	if not rect.has_area(): return
	var soft := feather()
	_hole_material.set_shader_parameter("feather_uv", Vector2(soft, soft) / rect.size)
	if kind == "plane":
		var quad := QuadMesh.new()
		quad.size = rect.size
		_hole.mesh = quad
		_hole.position = Vector3(rect.get_center().x, rect.get_center().y, 0.002)
	else:
		_hole.mesh = sphere_patch(rect, float(surface.SPHERE_RADIUS) * SPHERE_HOLE)
		_hole.position = Vector3.ZERO
	_hole.custom_aabb = AABB(Vector3.ONE * -1000.0, Vector3.ONE * 2000.0)

static var _through: Shader
static func _through_shader() -> Shader:
	if _through == null:
		_through = Shader.new()
		_through.code = HOLE_SHADER.code.replace("depth_draw_never", "depth_draw_never, depth_test_disabled")
	return _through

## The yaw/pitch window as a patch of the sphere, seen from inside; UV across the window.
static func sphere_patch(window: Rect2, radius: float) -> ArrayMesh:
	var columns := maxi(2, ceili(window.size.x / 0.05))
	var rows := maxi(2, ceili(window.size.y / 0.05))
	var points := PackedVector3Array(); var uvs := PackedVector2Array(); var indices := PackedInt32Array()
	for row in rows + 1:
		var v := float(row) / rows
		var pitch := window.end.y - v * window.size.y
		for column in columns + 1:
			var u := float(column) / columns
			var yaw := window.position.x + u * window.size.x
			points.append(Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)) * radius)
			uvs.append(Vector2(u, v))
	for row in rows:
		for column in columns:
			var a := row * (columns + 1) + column
			var b := a + 1; var c := a + columns + 1; var d := c + 1
			indices.append_array([a, b, c, b, d, c])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points; arrays[Mesh.ARRAY_TEX_UV] = uvs; arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## While drawing: a ray from each hand, a viewfinder where it points, and the window's outline.
## Lines are ribbons a fixed angle wide as seen from [eye]; one-pixel lines vanish in the headset.
## [rays]: hand -> [origin, direction] or null. [parent]: a world node the guide hangs from.
func draw_guide(parent: Node3D, rays: Dictionary, eye: Vector3 = Vector3.INF) -> void:
	if not drawing() or not is_instance_valid(surface):
		if is_instance_valid(_guide): _guide.visible = false
		return
	if not is_instance_valid(_guide):
		_guide = MeshInstance3D.new()
		_guide.name = "PassthroughWindowGuide"
		_guide_mesh = ImmediateMesh.new()
		_guide.mesh = _guide_mesh
		_guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_guide_material = StandardMaterial3D.new()
		_guide_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_guide_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_guide_material.no_depth_test = true
		_guide_material.albedo_color = Color(0.55, 0.85, 1.0)
		_guide_material.render_priority = 110
		_guide.material_override = _guide_material
		_guide.custom_aabb = AABB(Vector3.ONE * -1000.0, Vector3.ONE * 2000.0)
		parent.add_child(_guide)
	_guide.global_transform = Transform3D.IDENTITY
	_guide.visible = true
	_guide_mesh.clear_surfaces()
	_guide_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := guide_segments(rays, eye)
	for segment in segments: _ribbon(segment[0], segment[1], eye)
	if segments.is_empty():
		for i in 3: _guide_mesh.surface_add_vertex(Vector3.ZERO)
	_guide_mesh.surface_end()

## The guide's straight pieces in world space: rays, viewfinders (before the press) and the outline.
func guide_segments(rays: Dictionary, eye: Vector3 = Vector3.INF) -> Array:
	var segments := []
	for hand in rays:
		var ray: Variant = rays[hand]
		if ray == null: continue
		if not draw_hand.is_empty() and hand != draw_hand: continue
		var point: Variant = hit(ray[0], ray[1])
		if point == null: continue
		segments.append([ray[0], world_point(point)])
		if draw_hand.is_empty(): segments.append_array(_viewfinder(point, eye))
	if rect.has_area(): segments.append_array(_outline(rect))
	return segments

## Four corner brackets around [point], about 4 by 3 degrees: "drag a frame here".
func _viewfinder(point: Vector2, eye: Vector3) -> Array:
	var half := Vector2(GUIDE_CURSOR, GUIDE_CURSOR * 0.75)
	if kind == "plane":
		var distance := maxf(0.3, eye.distance_to(world_point(point))) if eye.is_finite() else 2.0
		half *= distance / maxf(0.0001, surface.panel.global_transform.basis.get_scale().x)
	else:
		half.x /= maxf(cos(point.y), 0.2)
	var arm := 0.45
	var segments := []
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var corner := point + Vector2(half.x * sx, half.y * sy)
			segments.append([world_point(corner), world_point(corner - Vector2(half.x * sx * arm, 0.0))])
			segments.append([world_point(corner), world_point(corner - Vector2(0.0, half.y * sy * arm))])
	return segments

func _outline(window: Rect2) -> Array:
	var segments := []
	var corners := [window.position, Vector2(window.end.x, window.position.y), window.end, Vector2(window.position.x, window.end.y)]
	var steps := 1 if kind == "plane" else 12
	for i in 4:
		var from: Vector2 = corners[i]; var to: Vector2 = corners[(i + 1) % 4]
		for step in steps:
			segments.append([world_point(from.lerp(to, float(step) / steps)), world_point(from.lerp(to, float(step + 1) / steps))])
	return segments

func _ribbon(a: Vector3, b: Vector3, eye: Vector3) -> void:
	var along := b - a
	if along.length_squared() < 0.0000001: return
	var middle := (a + b) * 0.5
	var view := (eye - middle) if eye.is_finite() else Vector3.BACK
	var side := along.cross(view)
	if side.length_squared() < 0.0000001: side = along.cross(Vector3.UP)
	if side.length_squared() < 0.0000001: return
	side = side.normalized()
	var half_a := side * GUIDE_WIDTH * 0.5 * ((eye - a).length() if eye.is_finite() else 1.0)
	var half_b := side * GUIDE_WIDTH * 0.5 * ((eye - b).length() if eye.is_finite() else 1.0)
	for vertex in [a - half_a, a + half_a, b + half_b, a - half_a, b + half_b, b - half_b]:
		_guide_mesh.surface_add_vertex(vertex)

## A window coordinate on the picture, in world space (drawn a little in front of the picture).
func world_point(point: Vector2) -> Vector3:
	var panel: Node3D = surface.panel
	if kind == "plane": return panel.global_transform * Vector3(point.x, point.y, 0.004)
	var radius := float(surface.SPHERE_RADIUS) * SPHERE_HOLE
	return panel.global_transform * (Vector3(sin(point.x) * cos(point.y), sin(point.y), -cos(point.x) * cos(point.y)) * radius)
