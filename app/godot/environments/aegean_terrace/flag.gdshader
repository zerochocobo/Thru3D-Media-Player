shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// A fixed hoist, a sagging free edge and a travelling fold on a world-space mesh.
uniform bool pole = false;
uniform float phase = 0.0;
uniform mediump float lamps = 1.0;
varying float fold;

void vertex() {
	float u = UV.x;
	float t = clock + phase;
	float wave = 7.4 * u - 3.6 * t + 0.6 * sin(t * 1.9 + UV.y);
	float gust = 0.75 + 0.24 * sin(t * 1.1);
	fold = 0.66 + 0.18 * cos(wave) + 0.08 * sin(2.0 * wave);
	if (!pole) {
		VERTEX.x -= u * (0.12 + 0.08 * sin(t * 2.0));
		VERTEX.y += u * (0.07 * sin(wave) - 0.27 * u);
		VERTEX.z += u * gust * (0.29 * sin(wave) + 0.11 * sin(1.7 * wave + UV.y));
	}
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

void fragment() {
	// Nine stripes and the cross. Blend to their average before they can sparkle.
	vec2 p = vec2(UV.x * 13.5, UV.y * 9.0);
	vec2 width = max(fwidth(p), vec2(0.01));
	float stripe = 0.5 - 0.5 * cos(3.141593 * (p.y - 0.5));
	stripe = mix(stripe, 0.45, smoothstep(0.55, 1.45, width.y));
	vec2 arms = 1.0 - smoothstep(vec2(0.5) - width * 0.5, vec2(0.5) + width * 0.5, abs(p - 2.5));
	float canton = 1.0 - smoothstep(4.8, 5.2, max(p.x, p.y));
	float white = mix(stripe, max(arms.x, arms.y), canton);
	vec3 cloth = mix(vec3(0.065, 0.124, 0.24), vec3(0.42, 0.415, 0.40), white) * fold;
	vec3 paint = pole ? vec3(0.155, 0.15, 0.165) : cloth;
	ALBEDO = tone((paint + vec3(0.056, 0.055, 0.072)) * dusk);
	ALPHA = 1.0;
}
