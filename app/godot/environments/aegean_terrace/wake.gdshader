shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// What a ship leaves behind it: a smooth strip where the screws went, and two lines of broken crests opening out.
uniform vec2 size;                      // width at the far end, length, metres
uniform float strength = 1.0;
uniform float beam = 20.0;

void vertex() {
	// Pull the foam slightly towards the eye in depth only. At a grazing angle
	// a long strip can otherwise quantise to the depth of the sea itself.
	vec4 water = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION = far_place(PROJECTION_MATRIX, vec4(water.xyz * 0.94, 1.0));
}

void fragment() {
	float s = clamp(UV.y, 0.0, 1.0);                         // nought at the stern
	float x = (UV.x - 0.5) * size.x;
	float y = s * size.y;
	float open = beam * 0.5 + y * (size.x * 0.5 - beam * 0.5) / size.y * 0.86;
	float n = hash(floor(vec2(x * 0.5, y * 0.16 - clock * 0.4)));
	float ridge = (abs(x) - open) / max(1.6 + y * 0.018, 0.65 * fwidth(x));
	float arms = exp(-ridge * ridge) * (0.74 + 0.24 * sin(y * 0.21 + x * 0.18)) * (0.6 + 0.4 * n);
	float prop = x / (beam * (0.38 + s * 0.8));
	float foam = exp(-prop * prop) * (exp(-s * 5.0) * (0.55 + 0.45 * n) + 0.25 * (1.0 - s));
	// The strip of smoother water reflects the blue overhead sky between the white crests.
	float disturbed = exp(-prop * prop * 0.12) * exp(-s * 3.0);
	float white = arms * 0.56 * pow(1.0 - s, 1.2) + foam * 0.82;
	vec3 trail = mix(vec3(0.07, 0.115, 0.21), vec3(1.5, 1.38, 1.4), clamp(white, 0.0, 1.0));
	ALBEDO = tone(trail * dusk);
	ALPHA = min(0.87, white + disturbed * 0.40) * strength * (1.0 - smoothstep(0.76, 1.0, s));
}
