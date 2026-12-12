shader_type spatial;
render_mode unshaded, depth_draw_never;

void fragment() {
	float radius = length(UV - vec2(0.5));
	ALBEDO = vec3(0.08, 0.035, 0.018);
	ALPHA = 0.36 * (1.0 - smoothstep(0.05, 0.5, radius));
}
