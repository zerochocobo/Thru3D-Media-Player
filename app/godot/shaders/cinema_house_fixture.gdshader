shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

uniform vec3 tint : source_color = vec3(1.0);
uniform float cinema_light_mix : hint_range(0.0, 1.0) = 1.0;
// Aisle lights stay visible during the film, only much dimmer.
uniform float lights_off_level : hint_range(0.0, 1.0) = 0.0;
// The line of light along the steps shares its finish with the lamps overhead. Below this height (x, metres)
// it keeps a little light (y) for the stairs once the house is dark.
uniform vec2 step_line = vec2(0.0);
// A pleated lamp shade between these heights glows most beside its bulb.
uniform vec2 shade_span = vec2(0.0);
// Where a pleated shade stands (x, z) and how many pleats run round it.
uniform vec3 shade_pleats = vec3(0.0);
// What the lit room gives back to a shade whose own bulb is out.
uniform vec3 film_wash = vec3(0.0);
varying vec3 at;

void vertex() {
	at = VERTEX;
}

void fragment() {
	float level = mix(at.y < step_line.x ? step_line.y : lights_off_level, 1.0, cinema_light_mix);
	if (shade_span.y > shade_span.x) {
		float rise = (at.y - shade_span.x) / (shade_span.y - shade_span.x) - 0.35;
		level *= 1.28 - 1.4 * rise * rise;
	}
	float cloth = 1.0;
	if (shade_pleats.z > 0.0) {
		vec2 around = at.xz - shade_pleats.xy;
		float turn = atan(around.y, around.x) / 6.2832 * shade_pleats.z;
		float phase = fract(turn);
		// The folded edge lies on two thicknesses; the paper brightens away from it.
		float soft = clamp(1.0 - fwidth(turn) * 1.6, 0.0, 1.0);
		// A knife pleat climbs from its valley to the fold over 0.62 of its width and drops back in the
		// rest. From one side of the lamp only the short face shows, so both carry the shading.
		float depth = phase < 0.62 ? phase / 0.62 : (1.0 - phase) / 0.38;
		cloth += soft * (0.34 * smoothstep(0.0, 0.75, depth) - 0.24 - 0.10 * smoothstep(0.90, 1.0, depth));
		// Long fibres run round the shade.
		vec2 cell = vec2(turn * 3.0, at.y * 900.0);
		float near = clamp(1.0 - length(fwidth(cell)) * 0.6, 0.0, 1.0);
		vec2 whole = floor(cell), part = fract(cell); part *= part * (3.0 - 2.0 * part);
		vec4 seeds = fract(sin(vec4(whole.x, whole.x + 1.0, whole.x, whole.x + 1.0) * 12.99 + vec4(whole.yy, whole.yy + 1.0) * 78.23) * 437.58);
		cloth += near * 0.10 * (mix(mix(seeds.x, seeds.y, part.x), mix(seeds.z, seeds.w, part.x), part.y) - 0.5);
	}
	ALBEDO = (tint * level + mix(tint, vec3(0.7), 0.35) * film_wash * (0.6 + 0.4 * abs(NORMAL.z))) * cloth;
}
