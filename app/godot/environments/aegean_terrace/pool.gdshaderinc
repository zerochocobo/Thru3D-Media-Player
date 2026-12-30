#include "light.gdshaderinc"
#include "sky.gdshaderinc"
// The terrace's own pool: painted cement under a moving skin, the evening and the picture lying on top.
uniform sampler2D waves : filter_linear_mipmap, repeat_enable;
uniform sampler2D web : filter_linear_mipmap, repeat_enable;     // the net of light on the floor
uniform vec4 rim;                       // x from, to; forward from, to
uniform mediump float lamps = 1.0;
uniform vec3 screen_at = vec3(0.0, 2.06, -9.5);
uniform vec3 screen_x = vec3(1.0, 0.0, 0.0);
uniform vec3 screen_y = vec3(0.0, 1.0, 0.0);
uniform vec3 screen_z = vec3(0.0, 0.0, 1.0);
uniform vec2 screen_size = vec2(6.6, 3.71);
uniform bool mirror = true;
// The film in a few hundred points, the last two looks at it, and the part of it on the screen.
uniform sampler2D film_was : filter_linear, repeat_disable;
uniform sampler2D film_now : filter_linear, repeat_disable;
uniform mediump float film_turn = 1.0;
uniform mediump float film_shown = 0.0;
uniform vec4 film_part = vec4(0.0, 0.0, 1.0, 1.0);
varying vec3 at;

void vertex() {
	at = VERTEX;
}

void fragment() {
	vec3 v = normalize(at - CAMERA_POSITION_WORLD);
	vec2 p = vec2(at.x, -at.z);
	float t = clock;
	mediump vec2 slope = (texture(waves, p / 2.3 + t * vec2(0.021, 0.013)).rg - 0.5) * 0.03 + (texture(waves, p.yx / 0.75 + t * vec2(-0.03, 0.022)).rg - 0.5) * 0.05;
	vec3 n = normalize(vec3(-slope.x, 1.0, slope.y));
	// The floor, 90 cm down, shifted by what the water bends.
	vec3 down = refract(v, n, 1.0 / 1.333);
	vec2 q = p + vec2(down.x, -down.z) / max(-down.y, 0.3) * 0.9;
#ifdef LOW
	mediump float c = texture(web, q * 0.78 + slope * 0.6 + t * vec2(0.010, 0.007)).r * 0.15;
#else
	// Two nets sliding over each other; where both are bright the light gathers.
	mediump float c = min(texture(web, q * 0.78 + slope * 0.6 + t * vec2(0.013, 0.008)).r, texture(web, q.yx * 0.71 + slope * 0.6 + t * vec2(-0.011, 0.014)).r) * 0.30;
#endif
	// One round lamp low in the near wall: a fan of light over the floor, a third as bright at the far edge.
	vec2 off = q - vec2((rim.x + rim.y) * 0.5 + 0.35, rim.z - 0.10);
	float wide = off.x / max(off.y * 0.85 + 0.22, 0.1);
	mediump float fan = exp(-0.9 * wide * wide);
	mediump float light = exp(-0.85 * length(off * vec2(0.75, 1.0))) * (0.42 + 0.95 * fan);
	float edge = min(min(q.x - rim.x, rim.y - q.x), rim.w - q.y);
	light *= 0.72 + 0.28 * smoothstep(0.0, 0.16, edge);
	mediump vec3 body = mix(vec3(0.050, 0.300, 0.330), vec3(0.120, 0.500, 0.480), smoothstep(0.25, 1.0, light)) * (0.94 + c) * light * 1.9 * lamps;
	mediump float f = 1.0 - clamp(dot(n, -v), 0.0, 1.0);
	f = 0.02 + 0.98 * f * f * f * f * f;
	vec3 r = reflect(v, n);
	mediump vec3 above = heaven(normalize(vec3(r.x, abs(r.y) + 0.05, r.z))) * dusk;
	mediump vec3 seen = tone(mix(body, above, f));
	float towards = dot(r, screen_z);
	float before = dot(screen_at - at, screen_z);
	if (mirror && film_shown > 0.0 && towards < -0.05 && before < 0.0) {
		vec3 there = at + r * (before / towards) - screen_at;
		vec2 hit = vec2(dot(there, screen_x), dot(there, screen_y));
		vec2 past = abs(hit) - screen_size * 0.5;
		float out_by = max(past.x, past.y);
		vec2 uv = film_part.xy + clamp(vec2(0.5 + hit.x / screen_size.x, 0.5 - hit.y / screen_size.y), 0.02, 0.98) * film_part.zw;
		mediump vec3 film = mix(textureLod(film_was, uv, 0.0).rgb, textureLod(film_now, uv, 0.0).rgb, film_turn);
		film *= film * (film * 0.305306 + 0.682171) + 0.012523;
		// Dark scenes are helped along; an all white one must not make a white sheet of the pool.
		film *= 2.1 / (0.9 + 2.3 * max(film.r, max(film.g, film.b)));
		// The picture itself with its edges, and a little of its light around it. Water this clear would show less
		// of it, yet then nobody finds it; the lit floor stays under it, so that a white film leaves it a pool.
		mediump float share = film_shown * min(0.46 + 1.0 * f, 0.76);
		mediump float inside = smoothstep(0.10, -0.10, out_by);
		seen = seen * (1.0 - 0.70 * share * inside) + film * share * max(inside, 0.36 * exp(-1.1 * max(out_by, 0.0)));
	}
	ALBEDO = seen;
}
