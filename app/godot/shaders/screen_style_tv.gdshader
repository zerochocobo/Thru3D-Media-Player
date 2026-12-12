shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque, shadows_disabled, fog_disabled;

// Fixed studio light, even over passthrough where there is no scene light.
// Vertex alpha selects paint, metal or perforated speaker cloth.
varying vec3 local;
varying float light;
void vertex() {
	local = VERTEX;
	light = 0.68 + 0.38 * dot(NORMAL, vec3(-0.42, 0.65, 0.64)) + 0.13 * local.y;
}

void fragment() {
	vec3 colour = COLOR.rgb * light;
	if (COLOR.a > 0.83) {
		vec2 cell = local.xy * 100.0;
		float blur = clamp(length(fwidth(cell)), 0.0, 1.0);
		float cloth = smoothstep(0.19, 0.35, length(fract(cell) - 0.5));
		colour *= mix(0.22 + 0.78 * cloth, 0.79, blur);
	} else if (COLOR.a > 0.16) {
		vec3 r = reflect(-VIEW, NORMAL);
		float band = dot(r, vec3(0.57, 0.74, -0.27)) + local.x * .25;
		colour += vec3(0.17) * (1.0 - smoothstep(.0,.25,abs(band)));
	}
	ALBEDO = OUTPUT_IS_SRGB ? colour : pow(max(colour, vec3(0.0)), vec3(2.2));
}
