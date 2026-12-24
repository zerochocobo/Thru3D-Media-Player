shader_type spatial;
// The soft shadow a raised capsule throws on the panel right behind it. Blur, not a plate: its ink
// fades out before the quad ends, and [strength] follows how far the capsule is open.
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
uniform vec2 surface_size = vec2(1.0); // of the quad, metres
uniform vec4 caster = vec4(0.0, 0.0, 1.0, 0.1); // centre and size of the capsule, from the quad's centre
uniform float corner_radius = 0.037;
uniform float blur = 0.03;
uniform float strength = 0.0;
void fragment() {
	vec2 p = (vec2(UV.x, 1.0 - UV.y) - vec2(0.5)) * surface_size - caster.xy;
	float radius = min(corner_radius, min(caster.z, caster.w) * 0.5);
	vec2 q = abs(p) - (caster.zw * 0.5 - vec2(radius));
	float d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
	float fall = clamp(1.0 - d / blur, 0.0, 1.0);
	ALBEDO = vec3(0.0);
	ALPHA = strength * fall * fall;
}
