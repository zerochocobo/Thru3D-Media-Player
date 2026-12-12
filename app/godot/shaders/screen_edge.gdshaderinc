// Width, height, corner radius, feather width in units of the shorter side.
uniform vec4 screen_edge = vec4(0.0);

float screen_coverage(vec2 uv) {
	if (screen_edge.z <= 0.0 && screen_edge.w <= 0.0) { return 1.0; }
	vec2 q = screen_edge.z - min(uv, 1.0 - uv) * screen_edge.xy;
	float d = screen_edge.z - length(max(q, vec2(0.0))) - min(max(q.x, q.y), 0.0);
	if (screen_edge.w > 0.0) { return smoothstep(0.0, screen_edge.w, d); }
	return clamp(d / max(fwidth(d), 0.00001) + 0.5, 0.0, 1.0);
}
