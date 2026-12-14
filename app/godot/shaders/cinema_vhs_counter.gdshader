shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

// Six seven-segment digits share the VFD's original surface with its status bars.
// UV identifies the pair (hours, minutes, seconds) and segment bit within it.
uniform ivec3 digits = ivec3(8127); // 00:00:00
uniform vec3 tint : source_color;
varying flat float glow;

void vertex() {
	int pair = int(round(UV.x));
	if (pair < 3) {
		int bit = int(round(UV.y));
		glow = (digits[pair] & (1 << bit)) != 0 ? 1.0 : 0.065;
	} else {
		glow = 0.7;
	}
}

void fragment() {
	ALBEDO = tint * glow;
}
