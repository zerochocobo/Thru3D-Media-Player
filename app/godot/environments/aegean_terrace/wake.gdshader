shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// What a ship leaves behind it: a smooth strip where the screws went, and two lines of broken crests opening out.
uniform vec2 size;                      // width at the far end, length, metres
uniform float strength = 1.0;
uniform float beam = 20.0;

void vertex() {
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

void fragment() {
	float s = UV.y;                         // nought at the stern
	float x = (UV.x - 0.5) * size.x;
	float y = s * size.y;
	float open = beam * 0.5 + y * (size.x * 0.5 - beam * 0.5) / size.y * 0.86;
	float n = hash(floor(vec2(x * 0.5, y * 0.16 - clock * 0.4)));
	float arms = exp(-pow((abs(x) - open) / (1.6 + y * 0.018), 2.0)) * (0.55 + 0.45 * sin(y * 0.55 + x * 0.35)) * (0.6 + 0.4 * n);
	float foam = exp(-pow(x / (beam * (0.38 + s * 0.8)), 2.0)) * (exp(-s * 5.0) * (0.55 + 0.45 * n) + 0.25 * (1.0 - s));
	ALBEDO = tone(vec3(0.62, 0.58, 0.66) * dusk);
	ALPHA = clamp(arms * 0.55 * pow(1.0 - s, 1.2) + foam * 0.6, 0.0, 0.8) * strength * (1.0 - smoothstep(0.8, 1.0, s));
}
