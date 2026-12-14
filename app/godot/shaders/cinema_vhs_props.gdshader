shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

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
}
