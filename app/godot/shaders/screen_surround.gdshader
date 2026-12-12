shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec2 half_size;
uniform float line_width;
uniform vec4 line_color : source_color;
uniform bool neon;
uniform float reach;
uniform float opacity;
uniform vec4 back_color : source_color;
uniform bool shade;

void fragment() {
	vec2 outside = max(abs(UV) - half_size, vec2(0.0));
	float d = length(outside);
	float aa = max(fwidth(d), 0.00001);
	float back = 0.0;
	if (reach > 0.0) {
		float fade = shade ? smoothstep(0.0, reach, d)
			: smoothstep(reach - aa, reach, max(outside.x, outside.y));
		back = opacity * (1.0 - fade);
	}
	float stroke = 0.0;
	vec3 ink = line_color.rgb;
	if (line_width > 0.0) {
		stroke = 1.0 - smoothstep(line_width - aa, line_width + aa, d);
		if (neon) {
			ink = mix(ink, vec3(1.0), stroke * 0.48);
			stroke = max(stroke, 0.78 * exp(-max(d - line_width, 0.0) / line_width));
		}
	}
	float alpha = stroke + back * (1.0 - stroke);
	ALBEDO = mix(shade ? vec3(0.0) : back_color.rgb, ink, stroke / max(alpha, 0.00001));
	ALPHA = alpha;
}
