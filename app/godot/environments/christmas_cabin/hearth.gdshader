shader_type spatial;
render_mode unshaded, fog_disabled;

uniform sampler2D hearth : source_color, filter_linear_mipmap, repeat_disable;

uniform vec3 room_tint = vec3(1.0);

void fragment() {
	// Only the upper flame moves. The iron surround, fuel and glowing embers keep their shape.
	float flame = (1.0 - smoothstep(0.42, 0.70, UV.y)) * smoothstep(0.025, 0.17, UV.y);
	vec2 drift = vec2(sin(18.0 * UV.y + TIME * 3.1) + 0.4 * sin(37.0 * UV.x - TIME * 4.1),
			0.7 * sin(21.0 * UV.x + TIME * 2.9));
	vec3 fire = texture(hearth, UV + drift * (0.0035 * flame)).rgb;
	ALBEDO = fire * (1.0 + flame * (0.035 * sin(3.9 * TIME + 9.0 * UV.x)));
	ALBEDO *= room_tint;
}
