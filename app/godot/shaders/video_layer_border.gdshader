shader_type spatial;
// Cropped alignment edges remain black, just as on the shader-video path.
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
#include "res://shaders/video_coordinates.gdshaderinc"
#include "res://shaders/screen_edge.gdshaderinc"
uniform vec3 size_shift = vec3(0.0);
void vertex() {
	eye_index = int(VIEW_INDEX);
	media_direction = VERTEX;
	VERTEX += eye_index == 0 ? -size_shift : size_shift;
}
void fragment() {
	if (near_side(media_direction)) { discard; }
	if (!outside_alignment(aligned_eye_uv(eye_uv(UV, media_direction)))) { discard; }
	ALBEDO = vec3(0.0);
	ALPHA = video_geometry == 0 ? screen_coverage(UV) : 1.0;
}
