shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// First stars, high up and away from the glow; they come out as the dusk goes. COLOR: brightness, phase.
varying mediump float bright;

void vertex() {
	bright = COLOR.r * (0.85 + 0.15 * sin(clock * 3.0 + COLOR.g * 900.0)) * smoothstep(0.62, 0.25, dusk.r);
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

void fragment() {
	mediump vec2 p = UV * 2.0 - 1.0;
	mediump float a = max(0.0, 1.0 - dot(p, p));
	ALBEDO = vec3(a * a * bright);
}
