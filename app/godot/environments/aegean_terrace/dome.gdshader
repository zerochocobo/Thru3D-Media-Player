shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
uniform sampler2D dome : filter_linear, repeat_enable;

void vertex() {
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

void fragment() {
	// Half a step of noise hides the bands an eight-bit sky would show.
	ALBEDO = tone(textureLod(dome, UV, 0.0).rgb * dusk) + (hash(FRAGCOORD.xy) - 0.5) / 255.0;
}
