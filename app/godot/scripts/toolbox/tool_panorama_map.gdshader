shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

uniform sampler2D missing : filter_linear, repeat_disable;
uniform vec2 gaze_uv = vec2(0.5);
uniform vec2 target_uv = vec2(-1.0);
uniform vec3 frame : source_color = vec3(0.034, 0.062, 0.094);
uniform vec3 sea : source_color = vec3(0.10, 0.17, 0.23);
uniform vec3 covered : source_color = vec3(0.078, 0.79, 0.70);
uniform vec3 amber : source_color = vec3(1.0, 0.76, 0.20);

float box_distance(vec2 p, vec2 half_size, float radius) {
	vec2 d = abs(p) - half_size + radius;
	return length(max(d, vec2(0.0))) + min(max(d.x, d.y), 0.0) - radius;
}

void fragment() {
	vec2 pos = (UV - 0.5) * vec2(52.0, 26.0);
	float aa = max(fwidth(pos.x), fwidth(pos.y)) * 0.65;
	float rim = box_distance(pos, vec2(25.65, 12.75), 1.65);
	float edge = box_distance(pos, vec2(24.0, 12.0), 0.80);
	vec2 uv = pos / vec2(48.0, 24.0) + 0.5;
	// Rows 10..13 (latitude +/-15 degrees) are the required sweep. Keep the
	// actual coverage outside the band visible, fading towards the poles.
	float latitude = abs(pos.y);
	float band = 1.0 - smoothstep(2.0-aa, 2.0+aa, latitude);
	float rail = 1.0 - smoothstep(0.02, aa + 0.12, abs(latitude - 2.0));
	float need = texture(missing, uv).r;
	vec3 map = mix(covered, sea, smoothstep(0.0, 1.0, need));
	vec2 major = abs(fract(pos / 4.0 + 0.5) - 0.5) * 4.0;
	float line = 1.0 - smoothstep(0.0, aa + 0.115, min(major.x, major.y));
	float horizon = 1.0 - smoothstep(0.0, aa + 0.12, latitude);
	map = mix(map, vec3(0.91, 0.98, 1.0), (line * 0.15 + horizon * 0.20) * (0.45 + 0.55 * need));
	// A few missing pixels can round to an almost invisible colour change.
	// Only required cells get individual pinholes.
	vec2 cell = floor(pos) + 0.5;
	float tile = texture(missing, cell / vec2(48.0, 24.0) + 0.5).r;
	float pin = band * step(0.001, tile) * (1.0 - step(0.012, tile));
	map = mix(map, frame, pin * (1.0 - smoothstep(0.10, 0.20 + aa, length(pos - cell))));
	float falloff = mix(0.48, 0.19, smoothstep(2.0, 12.0, latitude));
	map = mix(frame, map, mix(falloff, 1.0, band));
	map = mix(map, vec3(0.80, 0.95, 1.0), 0.56 * rail);

	vec3 ink = mix(frame, vec3(0.52, 0.68, 0.76), 1.0 - smoothstep(0.015, aa + 0.14, abs(rim + 0.21)));
	ink = mix(ink, map, 1.0 - smoothstep(-aa, aa, edge));
	// Amber diamond on the horizon only. At the aim point the white
	// ring surrounds an amber dot, so the two marks cannot hide each other.
	float nearby = 0.0;
	if (target_uv.x >= 0.0) {
		vec2 delta = abs(uv - target_uv) * vec2(48.0, 24.0);
		float diamond = (delta.x + delta.y) * 0.7071;
		// Wrap the angular distance but keep a single marker at the seam.
		vec2 gap = abs(gaze_uv - target_uv);
		gap.x = min(gap.x, 1.0 - gap.x);
		nearby = 1.0 - smoothstep(0.9, 1.45, length(gap * vec2(48.0, 24.0)));
		ink = mix(ink, frame, (1.0 - nearby) * (1.0 - smoothstep(0.92-aa, 0.92+aa, diamond)));
		ink = mix(ink, amber, (1.0 - nearby) * (1.0 - smoothstep(0.66-aa, 0.66+aa, diamond)));
	}
	float focus = length((uv - gaze_uv) * vec2(48.0, 24.0));
	ink = mix(ink, frame, 1.0 - smoothstep(1.04-aa, 1.04+aa, focus));
	ink = mix(ink, vec3(1.0), 1.0 - smoothstep(0.15-aa, 0.15+aa, abs(focus - 0.71)));
	ink = mix(ink, mix(vec3(1.0), amber, nearby), 1.0 - smoothstep(0.26-aa, 0.26+aa, focus));
	ALBEDO = ink;
	ALPHA = 0.985 * (1.0 - smoothstep(-aa, aa, rim));
}
