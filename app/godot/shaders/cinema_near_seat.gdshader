shader_type spatial;
// The finely built chairs around the viewer. The ordinary chairs keep cinema_lounge_seat.
render_mode unshaded, cull_back, depth_draw_opaque;

#include "res://shaders/cinema_near_field.gdshaderinc"

// Middle of the viewer's head and the room it needs. The cover gives way like a real cushion, so
// leaning back or looking round never puts an eye inside the chair.
uniform vec4 head = vec4(0.0);

// The chair was baked with the next step close behind it, so its back is all but black. In the last
// row nothing stands there: what falls on the backs of that row, at the floor and a metre up.
uniform float rear_open = 0.0;
uniform vec3 rear_house[2];
uniform vec3 rear_safety[2];
uniform vec3 rear_screen[2];

void vertex() {
	house_light = near_house(COLOR, UV2);
	film_light = near_film(CUSTOM0.xyz, COLOR);
	// The halls stand at the world origin and every chair faces the screen: model axes are world axes.
	near_normal = NORMAL;
	if (rear_open > 0.0) {
		float up = clamp(VERTEX.y, 0.0, 1.1);
		float behind = max(smoothstep(-0.10, 0.55, NORMAL.z), 0.8 * smoothstep(0.0, 0.32, VERTEX.z) * (1.0 - abs(NORMAL.y))) * rear_open;
		house_light = max(house_light, behind * mix(mix(rear_safety[0], rear_safety[1], up), mix(rear_house[0], rear_house[1], up), cinema_light_mix));
		vec3 zones = mix(rear_screen[0], rear_screen[1], up) + ROOM_GLOW * 8.0;
		film_light = max(film_light, behind * (zones.x * film_left + zones.y * film_center + zones.z * film_right));
	}
	turned_over = step(8.0, CUSTOM0.w);
	grain_repeat = 1.05 / max(CUSTOM0.w - 10.0 * turned_over, 0.2);
	near_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	screen_open = near_screen_open(CUSTOM0.xyz, near_point, near_normal);
	vec3 off = near_point - head.xyz;
	float reach = max(length(off), 0.001);
	if (reach < head.w) {
		vec3 push = off * (head.w / reach - 1.0);
		VERTEX += push;
		near_point += push;
	}
}
