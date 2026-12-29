#include "light.gdshaderinc"
#include "sky.gdshaderinc"
// The offline render says what colour the sea has in each direction, islands and town lights mirrored
// and all. The waves drawn here only move that colour about.
uniform sampler2D waves : filter_linear_mipmap, repeat_enable;   // slope in rg, height in b
uniform sampler2D water_sky : filter_linear, repeat_disable;
uniform sampler2D water_glow : filter_linear, repeat_disable;
uniform vec4 window;                    // bearing from, elevation to, width, height, degrees
uniform mediump float lamps = 1.0;
varying vec3 at;
varying float bearing;
varying mediump vec3 usual;             // one over what the sea mirrors on the average

mediump vec3 mirrored(vec3 v, mediump vec2 slope, float ahead) {
	mediump float c = clamp(dot(slope, v.xz) - v.y, 0.0, 1.0);
	vec3 r = v + 2.0 * c * vec3(-slope.x, 1.0, -slope.y);
	float up = abs(r.y) + 0.02;
	// The side a wave leans to turns the mirrored ray a little; no need to start over with angles.
	vec2 to = normalize(v.xz);
	float turn = (r.z * to.x - r.x * to.y) / max(dot(r.xz, to), 0.2);
	mediump float f = 1.0 - c;
	f = 0.02 + 0.98 * f * f * f * f * f;
	return mix(vec3(0.004, 0.013, 0.030), heaven_at(vec2(ahead - turn, arc_sine(min(up, 1.0)))), f);
}

void vertex() {
	at = VERTEX;
	vec3 v = normalize(at - vec3(0.0, 1.2, 0.0));
	bearing = atan(v.x, -v.z);
	usual = 1.0 / max(mirrored(v, normalize(-v.xz) * 0.030, bearing), vec3(0.0005));
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

// One patch of waves, turned so that no two sizes of it line up: else the repeats comb the water.
mediump vec2 lean(vec2 p, vec4 turned, vec2 drift) {
	mediump vec2 g = texture(waves, vec2(dot(turned.xy, p), dot(turned.zw, p)) + clock * drift).rg - 0.5;
	return g;
}

mediump vec2 back(mediump vec2 g, vec2 c) {
	return vec2(c.x * g.x + c.y * g.y, c.x * g.y - c.y * g.x);
}

void fragment() {
	vec3 v = normalize(at - CAMERA_POSITION_WORLD);
	vec2 p = at.xz;
	// An evening breeze inside the caldera: long swells barely lean, most of the slope is in the short ones.
	const vec2 C1 = vec2(0.92106, 0.38942), C2 = vec2(-0.41615, 0.90930), C3 = vec2(0.45360, 0.89121), C4 = vec2(-0.90407, 0.42738), C5 = vec2(0.69671, 0.71736);
	mediump vec2 slope = back(lean(p, vec4(C3.x, -C3.y, C3.y, C3.x) / 97.0, vec2(-0.008, 0.006)), C3) * 0.12
			+ back(lean(p, vec4(C4.x, -C4.y, C4.y, C4.x) / 29.0, vec2(0.014, 0.019)), C4) * 0.16
			+ back(lean(p, vec4(C5.x, -C5.y, C5.y, C5.x) / 9.7, vec2(0.03, -0.025)), C5) * 0.18;
	slope += back(lean(p, vec4(C2.x, -C2.y, C2.y, C2.x) / 211.0, vec2(-0.0045, 0.0030)), C2) * 0.07;
#ifndef LOW
	slope += back(lean(p, vec4(C1.x, -C1.y, C1.y, C1.x) / 337.0, vec2(0.0035, 0.0020)), C1) * 0.05;
	// Broad lanes of calmer water, as every lee shore has them.
	mediump float lane = texture(waves, p / 2600.0 + vec2(0.3, clock * 0.0006)).b;
	slope *= mix(0.5, 1.15, smoothstep(0.35, 0.65, lane));
#endif
	// The side of a wave that faces us shows the sky higher up; the mean lean is already in the picture.
	vec2 to = normalize(-v.xz);
	mediump vec3 share = mirrored(v, to * 0.030 + slope, bearing) * usual;
	// Glints and lights stretch along the line of sight, broken up by the waves.
	vec2 uv = vec2(degrees(bearing) - window.x, window.y - degrees(arc_sine(v.y))) / window.zw;
	uv += vec2(dot(slope, vec2(to.y, -to.x)), abs(dot(slope, to)) * 0.4) * vec2(8.0, 3.0) / window.zw;
	mediump vec3 c = texture(water_sky, uv).rgb * dusk + texture(water_glow, uv).rgb * lamps;
	// Twenty kilometres of sea air: the last half degree of water fades into the foot of the sky.
	c = mix(c * clamp(share, 0.3, 2.2), heaven_at(vec2(bearing, 0.004)) * dusk, 0.65 * smoothstep(-0.0165, -0.0060, v.y));
	ALBEDO = tone(c) + (hash(FRAGCOORD.xy) - 0.5) / 255.0;
}
