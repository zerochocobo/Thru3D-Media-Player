extends Node3D
## Top view of the object, with the observer always at the foot of the dial.
## Like the panorama map this is one non-interactive quad in the tool panel.
const SIZE := Vector2(.13, .118)
const CODE := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;
uniform int state = 0;
uniform vec3 base : source_color = vec3(0.038, 0.074, 0.112);
uniform vec3 vacant : source_color = vec3(0.28, 0.39, 0.48);
uniform vec3 mint : source_color = vec3(0.11, 0.87, 0.72);
uniform vec3 amber : source_color = vec3(1.0, 0.77, 0.22);

float stroke(vec2 p, vec2 a, vec2 b) {
	vec2 v = b - a;
	return length(p - a - v * clamp(dot(p - a, v) / dot(v, v), 0.0, 1.0));
}

void fragment() {
	vec2 p = (UV - 0.5) * vec2(130.0, 118.0);
	float aa = max(fwidth(p.x), fwidth(p.y)) * 0.65;
	float radius = length(p);
	vec3 ink = mix(base, vacant, smoothstep(54.6-aa, 54.6+aa, radius));
	bool overhead = (state & 256) != 0;
	if (radius > 27.0) {
		// From six o'clock towards the observer's right (+X in ScanGuide).
		float sector = atan(p.x, p.y) * (4.0 / PI);
		int bit = int(floor(sector + 0.5) + 8.0) & 7;
		float end = max(abs(fract(sector + 0.5) - 0.5) - 0.265, 0.0) * (PI / 4.0);
		float arc = length(vec2(radius * cos(end) - 37.0, radius * sin(end)));
		bool done = (state & (1 << bit)) != 0;
		bool here = bit == 0 && !overhead;
		vec3 color = done ? mint : (here ? amber : vacant);
		float width = (done || here) ? 5.2 : 3.4;
		ink = mix(ink, color, 1.0 - smoothstep(width-aa, width+aa, arc));
		if (here) {
			float pointer = stroke(vec2(abs(p.x), p.y), vec2(0.0,45.6), vec2(5.3,50.0));
			ink = mix(ink, vec3(1.0), 1.0 - smoothstep(1.8-aa, 1.8+aa, pointer));
		}
	} else if ((state & 2048) != 0) {
		float tick = min(stroke(p, vec2(-13.0,0.0), vec2(-4.0,9.0)),
			stroke(p, vec2(-4.0,9.0), vec2(14.0,-10.0)));
		ink = mix(ink, mint, 1.0 - smoothstep(3.5-aa, 3.5+aa, tick));
	} else {
		// Isometric box. Top face and base accent are optional observations,
		// never additional side segments or a substitute for the ready signal.
		float x = abs(p.x);
		float roof = abs(p.y + 10.0) + x * 0.54 - 8.5;
		float side = max(max(x - 16.0, 1.25 - x), abs(p.y + x * 0.54 - 9.0) - 8.0);
		vec3 lid = (state & 512) != 0 ? mint : (overhead ? amber : vec3(0.96));
		ink = mix(ink, lid, 1.0 - smoothstep(-aa, aa, roof));
		ink = mix(ink, p.x < 0.0 ? vec3(0.55,0.72,0.85) : vec3(0.27,0.48,0.63),
			1.0 - smoothstep(-aa, aa, side));
		if ((state & 1024) != 0) {
			float foot = stroke(vec2(x,p.y), vec2(0.0,22.0), vec2(15.0,14.0));
			ink = mix(ink, mint, 1.0 - smoothstep(1.6-aa, 1.6+aa, foot));
		}
	}
	ALBEDO = ink;
	ALPHA = 0.99 * (1.0 - smoothstep(56.0-aa, 56.0+aa, radius));
}
"""

var _surface: ShaderMaterial
var _heading := 0
var _last := -1

func _init() -> void:
	set_meta("menu_overlay_own", true)
	reset()

func reset() -> void:
	visible = false
	_heading = 0
	_last = -1

func _prepare() -> void:
	_surface = ShaderMaterial.new()
	_surface.shader = Shader.new()
	_surface.shader.code = CODE
	_surface.render_priority = 13
	var quad := QuadMesh.new()
	quad.size = SIZE
	var plane := MeshInstance3D.new()
	plane.mesh = quad
	plane.material_override = _surface
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plane)

func update_map(mask: int, current: int, top: bool, bottom: bool, ready: bool) -> void:
	if _surface == null: _prepare()
	visible = true
	# Looking straight down has no reliable heading. Hold the previous rotation.
	var overhead := current < 0 or current > 7
	if not overhead: _heading = current
	var bits := mask & 255
	var relative := ((bits >> _heading) | (bits << (8 - _heading))) & 255
	var state := relative | (int(overhead) << 8) | (int(top) << 9) | (int(bottom) << 10) | (int(ready) << 11)
	if state == _last: return
	_last = state
	_surface.set_shader_parameter("state", state)
