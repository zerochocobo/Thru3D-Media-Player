shader_type spatial;
render_mode unshaded, depth_draw_always, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// Depth is needed between the bridge, decks and hull. Draw after the wake
// but before the headland that hides the end of the run.
uniform mediump float lamps = 1.0;
uniform vec3 paint;
varying float station;

void vertex() {
	station = VERTEX.x;
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

void fragment() {
	// Average the window spacing once the panes are smaller than a pixel.
	float u = station * 0.30;
	float pane = mix(step(0.33, fract(u)), 0.67, smoothstep(0.18, 0.65, fwidth(u)));
	float glow = COLOR.a * (COLOR.a > 0.8 ? 1.0 : pane);
	vec3 surface = COLOR.rgb;
	if (surface.b > surface.r * 3.0) surface *= paint;
	ALBEDO = tone(mix(surface, vec3(0.27, 0.24, 0.30), 0.24) * dusk + WARM * (lamps * glow));
	ALPHA = 1.0;
}
