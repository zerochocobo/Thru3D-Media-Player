shader_type canvas_item;
render_mode unshaded, blend_disabled;
// One direction of the blur behind the glass (scripts/menu_glass.gd). Drawn once a picture, never per frame.
uniform sampler2D source : filter_linear, repeat_disable;
uniform vec2 stride = vec2(0.01, 0.0);
// The last pass draws the tones together: x floor, y gain.
uniform vec2 tones = vec2(0.0, 1.0);
uniform vec3 tint = vec3(1.0); // of the floor: a light panel by night stays in its colour

void fragment() {
	vec4 sum = vec4(0.0);
	float weight = 0.0;
	for (int i = -12; i <= 12; i++) {
		float part = exp(-float(i * i) / 50.0);
		sum += texture(source, UV + stride * float(i)) * part;
		weight += part;
	}
	sum /= weight;
	// Nothing was drawn where a film or a page has its own layer: there the surface keeps its own colour.
	vec3 room = sum.rgb / max(sum.a, 0.001);
	// The blur greys what it mixes: give the scene its colour back.
	room = clamp(mix(vec3(dot(room, vec3(0.2126, 0.7152, 0.0722))), room, 1.35), vec3(0.0), vec3(1.0));
	COLOR = vec4(tones.y < 1.0 ? tint * tones.x + tones.y * room : sum.rgb, sum.a);
}
