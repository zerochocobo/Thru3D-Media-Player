shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

// Perimeter phase, opacity, hover amount and press. The photograph is a
// separate mesh so the highlights never tint the centre or cover a full photo.
uniform vec4 light_state = vec4(0.0, 1.0, 0.0, 0.0);

void fragment() {
	float hover = light_state.z;
	float press = light_state.w;
	float arc = abs(fract(UV.x - light_state.x + 0.5) - 0.5);
	float glint = 1.0 - smoothstep(0.0, 0.095, arc);
	float spark = 1.0 - smoothstep(0.0, 0.018, arc);
	float falloff = 1.0 - smoothstep(0.0, 0.085, abs(UV.y));
	float aa = clamp(fwidth(UV.y) * 0.6, 0.001, 0.014);
	float width = 0.007 + 0.005 * hover + 0.003 * spark;
	float edge = 1.0 - smoothstep(width - aa, width + aa, abs(UV.y));
	float bevel = smoothstep(-0.009, 0.004, UV.y);
	vec3 ice = mix(vec3(0.42, 0.68, 0.93), vec3(0.76, 0.94, 1.0), bevel);
	vec3 tint = mix(ice, vec3(0.10, 0.92, 1.0), hover);
	tint = mix(tint, vec3(1.0, 0.73, 0.30), press);
	ALBEDO = mix(tint, vec3(1.0, 0.99, 0.93), glint * 0.63 + spark * 0.37);
	float halo = falloff * falloff * (0.15 + 0.26 * hover + 0.25 * glint + 0.13 * press);
	float shine = 0.60 + 0.14 * bevel + 0.31 * hover + 0.43 * glint + 0.28 * press;
	ALPHA = mix(halo, min(shine, 1.0), edge) * light_state.y;
}
