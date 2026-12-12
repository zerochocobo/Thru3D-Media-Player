shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;

// This material runs on the opaque landscape beyond each window and on the idle print.
// Both eyes see the same flakes. No per-frame scripts or transparent particle layers.
uniform sampler2D landscape : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 tint = vec3(1.0);
uniform float density = 1.0;

vec3 cell_seed(vec2 cell) {
	vec3 h = fract(cell.xyx * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yzx + 33.33);
	return fract((h.xxy + h.yzz) * h.zyx);
}

float flakes(vec2 uv, float scale, float speed, float radius) {
	vec2 grid = uv * scale;
	grid.y -= TIME * speed;
	grid.x += TIME * speed * 0.18 + 0.28 * sin(TIME * 0.78 + uv.y * 5.0);
	vec3 seed = cell_seed(floor(grid));
	vec2 delta = fract(grid) - (0.15 + 0.70 * seed.xy);
	delta.x += 0.065 * sin(TIME * 1.8 + seed.z * 19.0);
	float r = radius * (0.52 + seed.z * 0.68);
	float aa = clamp(fwidth(grid.y) * 0.65, 0.008, 0.095);
	return (1.0 - smoothstep(r * 0.50 - aa, r + aa, length(delta))) * (0.40 + seed.z * 0.60);
}

uniform vec3 room_tint = vec3(1.0);

void fragment() {
	vec2 uv = UV * vec2(1.55, 1.0) * density;
	float snow = 0.41 * flakes(uv, 27.0, 1.12, 0.043)
		+ 0.69 * flakes(uv + 2.39, 15.0, 1.04, 0.040)
		+ 0.85 * flakes(uv - 1.28, 8.0, 0.83, 0.033);
	vec3 view = texture(landscape, UV).rgb * tint;
	ALBEDO = mix(view, vec3(0.88, 0.94, 1.0), min(0.90, snow));
	ALBEDO *= room_tint;
}
