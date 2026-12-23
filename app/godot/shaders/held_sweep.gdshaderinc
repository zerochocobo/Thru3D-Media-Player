#include "res://shaders/picture_sweep.gdshaderinc"
// Only on the picture held through a 2D to 3D switch (video_mode_transition.gd): its way across, z how far.
uniform vec3 held_sweep = vec3(1.0, 0.0, 0.0);
vec4 swept_away(vec4 color, vec2 uv) {
	vec2 sweep = picture_sweep(uv, held_sweep.xy, held_sweep.z);
	return vec4(mix(color.rgb, vec3(1.0), sweep.y), color.a * max(sweep.x, sweep.y));
}
