shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

#include "res://shaders/cinema_vertex_light.gdshaderinc"

void vertex() {
	baked_light = vertex_light(COLOR, UV2, CUSTOM0.xyz);
}
