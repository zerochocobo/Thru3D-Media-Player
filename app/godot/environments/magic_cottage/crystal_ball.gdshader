shader_type spatial;
// The attic's crystal ball: the room it leads to, seen small inside the glass and always upright
// to the viewer, under a cool rim and one glint.
render_mode unshaded, shadows_disabled;
uniform sampler2D scene : source_color, filter_linear_mipmap, repeat_disable;
uniform float room_light = 1.0;
void fragment() {
	vec3 n = normalize(NORMAL);
	float facing = clamp(dot(n, VIEW), 0.0, 1.0);
	// The picture bulges toward the edge like a lens.
	vec2 uv = n.xy * vec2(0.5, -0.5) * (0.62 + 0.38 * facing) + 0.5;
	float rim = pow(1.0 - facing, 2.5);
	vec3 glass = texture(scene, uv).rgb * (1.0 - 0.6 * rim) + vec3(0.55, 0.75, 1.0) * rim * 0.6;
	float glint = pow(clamp(dot(reflect(-VIEW, n), normalize(vec3(0.4, 0.8, 0.45))), 0.0, 1.0), 40.0);
	ALBEDO = (glass + glint * 0.8) * max(room_light, 0.35);
}
