extends Node3D
## Shares the model proof's local XY plane. The surrounding 8 mm are only
## for the handles when the box is flush with an edge of the image.
const SIZE := Vector2(.52, .36)
const MARGIN := .008
const CODE := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;
uniform vec4 bounds;
uniform vec3 accent : source_color = vec3(0.37, 1.0, 0.83);
uniform vec3 shade : source_color = vec3(0.025, 0.047, 0.074);

// Distance to a rounded horizontal handle extending from 0 to reach.
float handle(vec2 p, float reach) {
	p.x -= clamp(p.x, 0.0, reach);
	return length(p);
}
void fragment() {
	// Millimetres in the proof plane. UV has its origin at the top left.
	vec2 p = (UV - 0.5) * vec2(536.0, -376.0);
	float aa = max(0.35, 0.65 * max(fwidth(p.x), fwidth(p.y)));
	vec2 extent = (bounds.zw - bounds.xy) * 500.0;
	vec2 q = abs(p - (bounds.xy + bounds.zw) * 500.0);
	vec2 delta = extent - q;
	float outside = -min(delta.x, delta.y);
	float image_edge = max(abs(p.x) - 260.0, abs(p.y) - 180.0);
	float veil = smoothstep(-aa, aa, outside) * (1.0 - smoothstep(-aa, aa, image_edge));
	// Fold the four quadrants into one. Keep handles separate on small boxes.
	vec2 arm = min(vec2(23.0), extent * 0.40);
	vec2 grip = min(vec2(13.0), extent * 0.26);
	float corner = min(handle(delta, arm.x), handle(delta.yx, arm.y)) - 3.7;
	float middle = min(handle(vec2(q.x, delta.y), grip.x), handle(vec2(q.y, delta.x), grip.y)) - 4.5;
	float rim = abs(outside - 0.55) - 1.05;
	float stroke = min(rim, min(corner, middle));
	float ink = 1.0 - smoothstep(-aa, aa, stroke);
	float outline = 1.0 - smoothstep(1.6-aa, 1.6+aa, stroke);
	vec3 line = mix(accent, vec3(1.0), 1.0 - smoothstep(-aa, aa, middle));
	ALBEDO = mix(shade, line, ink);
	ALPHA = max(veil * 0.61, max(outline * 0.83, ink));
}
"""

var _surface: ShaderMaterial
var _bounds := Vector4.ZERO

func _init() -> void:
	set_meta("menu_overlay_own", true)
	hide()

func _prepare() -> void:
	_surface = ShaderMaterial.new()
	_surface.shader = Shader.new()
	_surface.shader.code = CODE
	_surface.render_priority = 14 # The proof is at 13.
	var quad := QuadMesh.new()
	quad.size = SIZE + Vector2.ONE * (2.0 * MARGIN)
	var plane := MeshInstance3D.new()
	plane.mesh = quad
	plane.material_override = _surface
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plane)

func reset() -> void:
	hide()

func draw_box(low: Vector2, high: Vector2) -> void:
	if not low.is_finite() or not high.is_finite():
		reset()
		return
	var lo := low.min(high).max(-SIZE * .5)
	var hi := high.max(low).min(SIZE * .5)
	if hi.x <= lo.x or hi.y <= lo.y:
		reset()
		return
	if not _surface: _prepare()
	var bounds := Vector4(lo.x, lo.y, hi.x, hi.y)
	if bounds != _bounds:
		_bounds = bounds
		_surface.set_shader_parameter("bounds", bounds)
	show()
