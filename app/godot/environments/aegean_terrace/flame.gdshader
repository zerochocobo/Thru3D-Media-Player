shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// Two and a half centimetres of candlelight on a card that turns with the viewer. INSTANCE_CUSTOM.x: its own time.
varying float own;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 side = normalize(cross(vec3(0, 1, 0), CAMERA_POSITION_WORLD - centre));
	float size = length(MODEL_MATRIX[1].xyz);
	own = INSTANCE_CUSTOM.x;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(centre + (side * VERTEX.x + vec3(0, 1, 0) * VERTEX.y) * size, 1.0)).xyz;
}

void fragment() {
	// Card: 9 cm square, the wick a third of the way up.
	mediump vec2 p = vec2(UV.x - 0.5, 0.667 - UV.y) * 0.09;
	float t = clock + own;
	mediump float h = p.y / 0.028;
	mediump float tall = 1.0 + 0.10 * sin(t * 7.3) * sin(t * 2.1) + 0.05 * sin(t * 13.7);
	h /= tall;
	mediump float lean = (0.0016 * sin(t * 1.7) + 0.0009 * sin(t * 6.1)) * h * h;
	mediump float k = clamp(h, 0.0, 1.0);
	mediump float wide = 0.0047 * sqrt(k) * (1.0 - k) * 2.45 + 0.0002;
	mediump float in_ = (1.0 - smoothstep(0.55, 1.0, abs(p.x - lean) / wide)) * step(0.0, h) * step(h, 1.0);
	mediump vec3 c = mix(vec3(0.10, 0.20, 0.95) * 0.20, vec3(1.0, 0.60, 0.22) * 9.0, smoothstep(0.10, 0.42, h)) * mix(1.0, 0.45, smoothstep(0.75, 1.0, h));
	// The air round it glows a little.
	mediump vec2 q = (p - vec2(0.0, 0.012)) / 0.030;
	mediump float halo = max(0.0, 1.0 - dot(q, q));
	ALBEDO = tone(c * in_ + WARM * (halo * halo * 0.055));
}
