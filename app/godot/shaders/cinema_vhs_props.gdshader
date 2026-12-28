shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

// Things standing by the set are in its shadow and live on what the pale walls hand back. The house
// lamps' reach (vertex_light) keeps the insides of shelves dark.
#define ROOM_GLOW 0.015
#define CHAIR_DETAIL
#include "res://shaders/cinema_vertex_light.gdshaderinc"

// Only the VHS prop batch carries clock hands. The model points them at
// twelve. Each pair is (sin, cos) for clockwise rotation about the brass pin.
uniform vec2 hour_hand = vec2(0.0, 1.0);
uniform vec2 minute_hand = vec2(0.0, 1.0);
uniform vec2 second_hand = vec2(0.0, 1.0);

void vertex() {
	if (CUSTOM0.w > 0.5) {
		vec2 axis = CUSTOM0.w < 1.5 ? hour_hand : (CUSTOM0.w < 2.5 ? minute_hand : second_hand);
		vec2 pivot = vec2(0.0, 2.083);
		VERTEX.xy = pivot + mat2(vec2(axis.y, -axis.x), axis) * (VERTEX.xy - pivot);
	}
	baked_light = vertex_light(COLOR, UV2, CUSTOM0.xyz);
	seat_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	from_eye = seat_point - CAMERA_POSITION_WORLD;
}
