shader_type spatial;
// The opaque Android Surface is submitted by OpenXR. Preserve depth-tested pointers in front.
render_mode unshaded, blend_mul, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;
#include "res://shaders/screen_edge.gdshaderinc"
void fragment() {
	float keep = 1.0 - screen_coverage(UV);
	ALBEDO = vec3(keep);
	ALPHA = keep;
}
