extends Node3D
## A selected patch in tracking space. One physical disk for both eyes.
## Only the outline and four outer ticks draw over the scanned surface.
const DIAMETER := 2.64
const RING := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform bool success = false;
uniform vec3 gold : source_color = vec3(1.0, 0.79, 0.19);
uniform vec3 mint : source_color = vec3(0.14, 1.0, 0.67);

void fragment() {
	vec2 p = (UV - 0.5) * 2.64;
	float px = clamp(max(fwidth(p.x), fwidth(p.y)), 0.001, 0.075);
	float width = max(0.012, 0.86 * px);
	vec2 a = abs(p);
	float angle = atan(a.y, max(a.x, 0.00001));
	// Twenty arcs, solid on small distant targets to avoid flicker.
	float gap = abs(fract(angle * (10.0 / PI) + 0.5) - 0.5);
	float arc = max(abs(length(p) - 1.0) - width,
		(gap - 0.34 - 0.32 * smoothstep(0.026, 0.06, px)) * (PI / 10.0));
	float tick = max(abs(max(a.x, a.y) - 1.147) - 0.073, min(a.x, a.y) - width * 1.27);
	float d = min(arc, tick);
	float line = 1.0 - smoothstep(-0.65 * px, 0.65 * px, d);
	float edge = 1.0 - smoothstep(0.4 * px, 1.85 * px, d);
	ALBEDO = mix(vec3(0.012, 0.023, 0.031), success ? mint : gold, line);
	ALPHA = edge * mix(0.65, 1.0, line);
}
"""

var _material: ShaderMaterial
var _success := false

func _init() -> void:
	top_level = true
	set_meta("menu_eye_buffer", true)
	set_meta("menu_overlay_own", true)
	hide()

func _prepare() -> void:
	_material = ShaderMaterial.new()
	_material.shader = Shader.new()
	_material.shader.code = RING
	_material.render_priority = 4
	var plane := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * DIAMETER
	plane.mesh = quad
	plane.material_override = _material
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plane)

func mark(head: Transform3D, point: Vector3, radius: float, unit: float, success: bool) -> void:
	if not head.is_finite() or not point.is_finite() or not is_finite(unit) or unit <= 0.0 or not is_finite(radius) or radius <= 0.0:
		hide()
		return
	# The optical pose is already in world units. Only the tracking data
	# needs scaling. Face the observer without following where they aim.
	var centre := point * unit
	var normal := head.origin - centre
	if normal.dot(head.basis.z) <= 0.0 or normal.is_zero_approx():
		hide()
		return
	normal = normal.normalized()
	var right := head.basis.y.cross(normal).normalized()
	if right.is_zero_approx():
		hide()
		return
	if not _material: _prepare()
	var axes := Basis(right, normal.cross(right), normal)
	global_transform = Transform3D(axes.scaled(Vector3.ONE * (radius * unit)), centre)
	if _success != success:
		_success = success
		_material.set_shader_parameter("success", success)
	show()
