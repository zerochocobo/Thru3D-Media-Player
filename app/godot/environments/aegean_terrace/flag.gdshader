shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// The blue and white on its pole, in the evening breeze. The card always faces the seat.
uniform vec2 size = vec2(3.0, 5.0);

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 to = CAMERA_POSITION_WORLD - centre;
	vec3 side = normalize(cross(vec3(0, 1, 0), to));
	POSITION = far_place(PROJECTION_MATRIX, VIEW_MATRIX * vec4(centre + side * VERTEX.x + vec3(0, 1, 0) * VERTEX.y, 1.0));
}

void fragment() {
	vec2 p = vec2(UV.x, 1.0 - UV.y) * size;
	float t = clock;
	float px = fwidth(p.x);
	float pole = smoothstep(0.04 + px, 0.04, abs(p.x - 0.12));
	float s = (p.x - 0.16) / 2.1;
	float w = s * (0.13 * sin(s * 7.0 - t * 5.2) + 0.05 * sin(s * 15.0 - t * 8.3)) - 0.16 * s * s;
	float v = (p.y - w - 3.35) / 1.45;
	float on = smoothstep(-px, px, (s - 0.0) * 2.1) * smoothstep(-px, px, (1.0 - s) * 2.1) * smoothstep(-px, px, v * 1.45) * smoothstep(-px, px, (1.0 - v) * 1.45);
	float band = step(fract(v * 4.5), 0.5);
	vec2 c = vec2(s * 2.1 / 0.81, (v - 0.444) / 0.556);
	if (c.x < 1.0 && c.y > 0.0) {
		band = 1.0 - max(step(abs(c.x - 0.5), 0.1), step(abs(c.y - 0.5), 0.1));
	}
	float shade = 0.85 + 0.45 * s * cos(s * 7.0 - t * 5.2);
	vec3 cloth = mix(vec3(0.75, 0.75, 0.76), vec3(0.02, 0.10, 0.42), band) * shade;
	ALBEDO = tone(mix(vec3(0.35), cloth, on) * dusk * 0.62);
	ALPHA = max(pole, on);
}
