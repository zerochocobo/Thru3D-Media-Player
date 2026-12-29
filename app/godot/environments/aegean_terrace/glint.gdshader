shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// A lamp too small to resolve still throws a little glow. INSTANCE_CUSTOM: its home in the table, which
// circuit, and its size in degrees.
uniform float gain = 0.10;
uniform mediump float lamps = 1.0;
uniform sampler2D homes : filter_nearest, repeat_enable;
varying mediump vec3 tint;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 to = CAMERA_POSITION_WORLD - centre;
	float d = length(to);
	vec3 side = normalize(cross(vec3(0, 1, 0), to));
	vec3 up = normalize(cross(to, side));
	float g = INSTANCE_CUSTOM.z;
	float on = 1.0;
	if (g > 0.5) {
		vec2 home = textureLod(homes, (floor(INSTANCE_CUSTOM.xy) + 0.5) / vec2(290.0, 142.0), 0.0).rg;
		on = g > 1.5 ? home.y : home.x;
	}
	tint = COLOR.rgb * (on * gain * lamps * (0.9 + 0.1 * sin(clock * 2.1 + INSTANCE_CUSTOM.x * 24.8)));
	// Out at night they cover nothing.
	float size = on > 0.01 ? d * radians(INSTANCE_CUSTOM.w) : 0.0;
	POSITION = far_place(PROJECTION_MATRIX, VIEW_MATRIX * vec4(centre + (side * VERTEX.x + up * VERTEX.y) * size + to * 0.03, 1.0));
}

void fragment() {
	mediump vec2 p = UV * 2.0 - 1.0;
	mediump float r = dot(p, p);
	mediump float a = max(0.0, 1.0 - r);
	a *= a;
	ALBEDO = tint * (a * a + 0.9 * exp(-r * 90.0));
}
