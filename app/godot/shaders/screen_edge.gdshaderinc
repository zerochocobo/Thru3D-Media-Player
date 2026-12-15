// Width, height, corner radius, feather width in units of the shorter side.
uniform vec4 screen_edge = vec4(0.0);
uniform float screen_feather_strength = 1.0;

// Bias the transition towards the outside at lower strengths. The movie
// must still reach zero on the boundary and one at the chosen radius.
float feather_coverage(float d, float width) {
	float soft = smoothstep(0.0, width, d);
	return soft / max(soft + (1.0 - soft) * screen_feather_strength, 0.00001);
}

// Only for the projection above a native layer. Compatibility multiplies
// encoded RGB, but OpenXR decodes that RGB before adding the underlying
// movie. Approximate the inverse transfer on the weight, keeping alpha
// linear. This also works when blend_mul cannot read the scenery colour.
float layer_feather_rgb(float weight) {
	if (!OUTPUT_IS_SRGB || weight <= 0.0 || weight >= 1.0) { return weight; }
	return pow(weight, 1.0 / 2.2);
}

float screen_coverage(vec2 uv) {
	if (screen_edge.z <= 0.0 && screen_edge.w <= 0.0) { return 1.0; }
	vec2 q = screen_edge.z - min(uv, 1.0 - uv) * screen_edge.xy;
	float d = screen_edge.z - length(max(q, vec2(0.0))) - min(max(q.x, q.y), 0.0);
	if (screen_edge.w > 0.0) { return feather_coverage(d, screen_edge.w); }
	return clamp(d / max(fwidth(d), 0.00001) + 0.5, 0.0, 1.0);
}
