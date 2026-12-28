shader_type spatial;
// Chairs within reach. The far chairs keep cinema_baked_seat, which reads one texture.
render_mode unshaded, cull_back, depth_draw_opaque;

#define CHAIR_DETAIL
#include "res://shaders/cinema_vertex_light.gdshaderinc"

uniform vec3 replaced[12];
uniform int replaced_count = 0;

void vertex() {
	baked_light = vertex_light(COLOR, UV2, CUSTOM0.xyz);
	// The finely built chairs stand in for these (cinema_near_seats.gd). CUSTOM0.w is the place of
	// the vertex's own chair along its run; a replaced chair shrinks to a point.
	vec3 chair = (MODEL_MATRIX * vec4(CUSTOM0.w, 0.0, 0.0, 1.0)).xyz;
	for (int i = 0; i < replaced_count; i++) {
		if (distance(chair, replaced[i]) < 0.2) VERTEX = vec3(0.0);
	}
	// Halls stand at the world origin and every chair faces the screen, so the
	// normals in the texture are world normals already.
	seat_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	from_eye = seat_point - CAMERA_POSITION_WORLD;
}
