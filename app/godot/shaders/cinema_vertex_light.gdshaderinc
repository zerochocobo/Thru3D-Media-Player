// How much of the film any surface receives, however it faces.
#ifndef ROOM_GLOW
#define ROOM_GLOW 0.0055
#endif
uniform sampler2D surface_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform mediump float cinema_light_mix : hint_range(0.0, 1.0) = 1.0;
// Film colour per screen strip; the strips' baked chair light is CUSTOM0.xyz.
uniform mediump vec3 film_left = vec3(0.0);
uniform mediump vec3 film_center = vec3(0.0);
uniform mediump vec3 film_right = vec3(0.0);
// Debug A/B only: 1 skips the sRGB conversions, 2 draws flat colour without texture reads.
uniform int debug_probe = 0;
// Light and colour do with half precision, which the headsets run about twice as fast; only places
// and distances in metres need the full one.
varying mediump vec3 baked_light;

// sRGB transfer without pow(): pow is log2 + exp2 per channel on the special-function unit, and these
// conversions were ~40% of the Quest 3 eye buffer in the hall. Exact linear segments; the curved
// segments are least-squares fits (decode in v, encode in sqrt(v)).
mediump vec3 decode_srgb(mediump vec3 v) {
	mediump vec3 curve = 0.00100836226 + v * (0.0297539691 + v * (0.549324115 + v * (0.553066506 - v * 0.134897133)));
	return mix(v / 12.92, curve, step(vec3(0.04045), v));
}
mediump vec3 encode_srgb(mediump vec3 v) {
	// The encoding and the way back through the engine's own curves in one fit, or anything below 7/255
	// would come out black (see cinema_baked_surface.gdshader). Values above 1 saturate either way.
	mediump vec3 r = sqrt(clamp(v, 0.0, 1.0));
	return (0.02978544 + r * (0.2175467 + r * (79.28103 - 12.131768 * r))) / (1.0 + 66.62345 * r);
}

vec3 vertex_light(vec4 light_on, vec2 light_off, vec3 screen_light) {
	// Square-root encoding keeps useful precision in dark vertex lighting.
	vec3 on = light_on.rgb;
	vec3 off = vec3(light_off, light_on.a);
	vec3 zones = screen_light * screen_light;
	// Chair backs face away from the picture. A trace of the room's own glow keeps them from
	// closing up into flat black shapes.
	zones += ROOM_GLOW * (0.15 + 0.85 * clamp(dot(on * on, vec3(4.0, 7.9, 1.5)), 0.0, 1.0));
	vec3 film = zones.x * film_left + zones.y * film_center + zones.z * film_right;
	return (mix(off * off, on * on, cinema_light_mix) + film) * 8.0;
}

#ifdef CHAIR_DETAIL
// Object-space normal and finish of the chairs within reach. Finish: 0 pile fabric,
// 0.4 matt, then rising through leather and lacquer to polished metal at 1.
uniform sampler2D detail_texture : filter_linear_mipmap, repeat_disable;
uniform vec3 screen_center = vec3(0.0, 11.9, -4.0);
uniform vec2 screen_half = vec2(13.0, 9.0);
varying vec3 seat_point;
varying vec3 from_eye;

// What the vertex bake cannot hold because it moves with the viewer: the bloom of velvet seen
// edge on, the picture mirrored in leather, wood and metal, and the lamps overhead. Fades out
// before the plain chairs take over at 4.3 m.
mediump vec3 chair_response(mediump vec3 surface, vec2 uv) {
	mediump vec4 detail = texture(detail_texture, uv);
	mediump vec3 normal = normalize(detail.xyz * 2.0 - 1.0);
	float away = length(from_eye);
	mediump vec3 view = from_eye / away;
	mediump float facing = -dot(normal, view);
	mediump float graze = 1.0 - clamp(facing, 0.0, 1.0);
	mediump float graze2 = graze * graze;
	mediump float pile = 1.0 - smoothstep(0.12, 0.30, detail.a);
	mediump vec3 color = baked_light * (surface * 1.6 + 0.012) * (pile * graze2 * graze * smoothstep(0.04, 0.30, facing));

	mediump float gloss = clamp((detail.a - 0.4) / 0.6, 0.0, 1.0);
	mediump float metal = smoothstep(0.86, 0.96, detail.a);
	mediump vec3 mirror = reflect(view, normal);
	// Hide and lacquer keep some of their own colour in the sheen; metal keeps all of it.
	mediump vec3 hue = mix(vec3(1.0), surface / (max(surface.r, max(surface.g, surface.b)) + 0.01), 0.45);
	mediump vec3 fresnel = mix(hue * (0.030 + mix(0.08, 0.36, gloss) * graze2 * graze2 * graze), surface * 2.2, metal);
	vec2 hit = (seat_point.xy + mirror.xy * ((screen_center.z - seat_point.z) / min(mirror.z, -0.02)) - screen_center.xy) / screen_half;
	mediump float blur = mix(1.0, 0.30, gloss);
	mediump vec2 inside = vec2(1.0) - smoothstep(vec2(1.0 - blur), vec2(1.0 + blur), abs(hit));
	mediump float side = clamp(hit.x * 1.5, -1.0, 1.0);
	mediump vec3 picture = film_center * (1.0 - abs(side)) + film_left * max(-side, 0.0) + film_right * max(side, 0.0);
	mediump float lamps = smoothstep(0.50, 1.0, mirror.y);
	color += fresnel * (1.0 - pile) * (picture * (inside.x * inside.y * step(mirror.z, -0.02) * mix(0.16, 0.34, gloss))
		+ baked_light * (lamps * lamps * mix(0.2, 0.75, gloss)));
	// The far wall of a seam faces away from the eye. It must stay dark, not catch the full sheen.
	color *= smoothstep(-0.20, 0.10, facing);
	return color * (1.0 - smoothstep(2.4, 4.0, away));
}
#endif

#ifndef NEAR_FIELD
void fragment() {
	if (debug_probe == 2) {
		ALBEDO = vec3(0.2);
	} else {
		bool srgb = OUTPUT_IS_SRGB && debug_probe == 0;
		mediump vec3 surface = texture(surface_texture, UV).rgb;
		if (srgb) surface = decode_srgb(surface);
		mediump vec3 color = surface * baked_light;
#ifdef CHAIR_DETAIL
		color += chair_response(surface, UV);
#endif
		ALBEDO = srgb ? encode_srgb(color) : color;
	}
}
#endif
