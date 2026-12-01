shader_type spatial;
// Window passthrough: clears the eye buffer over the drawn window so the camera (or the masked video
// layer above it) shows there. Multiplying keeps colour and alpha together, as the menu hole does.
// The edge softness matches the compositor mask (PassthroughWindow.inside()).
render_mode unshaded, blend_mul, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;
uniform vec2 feather_uv = vec2(0.06);
void fragment() {
	vec2 edge = min(UV, vec2(1.0) - UV) / max(feather_uv, vec2(0.0001));
	float inside = smoothstep(0.0, 1.0, clamp(min(edge.x, edge.y), 0.0, 1.0));
	float keep = 1.0 - inside;
	ALBEDO = vec3(keep);
	ALPHA = keep;
}
