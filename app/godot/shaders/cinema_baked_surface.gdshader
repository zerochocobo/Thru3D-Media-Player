shader_type spatial;
// Cinema architecture: a tiling CC0 scan (UV) times the Blender light bake
// (UV2). Unlit, two texture reads; no runtime lights or shadows.
render_mode unshaded, cull_back;

uniform sampler2D surface_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D light_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
// The tint decoded once on the CPU: per-pixel sRGB decoding of a constant cost ALU on every pixel.
uniform mediump vec3 linear_tint = vec3(1.0);
// Must match LIGHT_SCALE in tools/cinema/build_full_lighting.py.
uniform sampler2D light_off_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform mediump float light_scale = 8.0;
uniform mediump float cinema_light_mix : hint_range(0.0, 1.0) = 1.0;
// Only the Grand felt material opts in. COLOR.rgb stores half the linear fill
// on the underside and on each bevel. Film light never receives this gain.
uniform mediump float panel_fill_start = 1.0;
// How much livelier walls, floor and ceiling look under the full house lights than in the bake
// (cinema_halls.gd). It starts above the brightest viewing preset: a film sees the bake alone.
uniform mediump vec3 house_lift = vec3(0.0);
uniform mediump float house_lift_start = 0.2;
// Screen light baked per zone (R/G/B = left/centre/right strip, same encoding
// as the house maps) and the film's current linear colour for each strip.
uniform sampler2D screen_texture : source_color, hint_default_black, filter_linear_mipmap, repeat_disable;
uniform mediump vec3 film_left = vec3(0.0);
uniform mediump vec3 film_center = vec3(0.0);
uniform mediump vec3 film_right = vec3(0.0);
// What the lit walls hand on to floors and corners the bake's few bounces leave pitch black.
uniform mediump float room_glow = 0.045;
// Debug A/B only: 1 skips the sRGB conversions, 2 draws flat colour without texture reads.
uniform int debug_probe = 0;

// sRGB transfer without pow(): pow is log2 + exp2 per channel on the special-function unit, and these
// conversions were ~40% of the Quest 3 eye buffer in the hall. Exact linear segments; the curved
// segments are least-squares fits (decode in v, encode in sqrt(v)).
mediump vec3 decode_srgb(mediump vec3 v) {
	mediump vec3 curve = 0.00100836226 + v * (0.0297539691 + v * (0.549324115 + v * (0.553066506 - v * 0.134897133)));
	return mix(v / 12.92, curve, step(vec3(0.04045), v));
}
mediump vec3 encode_srgb(mediump vec3 v) {
	// Compatibility runs every ALBEDO through two approximate curves of its own before the write, and
	// they return anything below 7/255 as black (engine_dark_levels.gdshaderinc). A dark hall lives down
	// there: grooves, tray tops and chair backs closed up into flat black shapes. This is the encoding and
	// the way back through those curves in one fit, within a level of the exact result over the whole range.
	// Values above 1 saturate in the framebuffer either way.
	mediump vec3 r = sqrt(clamp(v, 0.0, 1.0));
	return (0.02978544 + r * (0.2175467 + r * (79.28103 - 12.131768 * r))) / (1.0 + 66.62345 * r);
}

// Half precision throughout: PICO 4 draws the lounge with a tenth less GPU time and the picture stays
// within a level or two.
void fragment() {
	if (debug_probe == 2) {
		ALBEDO = tint;
	} else {
		bool srgb = OUTPUT_IS_SRGB && debug_probe == 0;
		// Uniform branches: read and decode only the bake the current light mix uses (the hall is
		// fully lit or fully dark outside the brief fade), and the screen zones only while a film
		// colour is set. Decoding a skipped zero read would change nothing.
		mediump vec3 on = vec3(0.0);
		mediump vec3 off = vec3(0.0);
		if (cinema_light_mix > 0.0) {
			on = texture(light_texture, UV2).rgb;
			if (srgb) on = decode_srgb(on);
			if (cinema_light_mix > panel_fill_start) {
				mediump float fade = smoothstep(panel_fill_start, 1.0, cinema_light_mix);
				// Subdue the baked hot spots and keep just a faint edge on the felt.
				on = mix(on, on * 0.55 + COLOR.rgb * 0.26, fade);
			}
			if (cinema_light_mix > house_lift_start) on += on * house_lift * smoothstep(house_lift_start, 1.0, cinema_light_mix);
		}
		if (cinema_light_mix < 1.0) {
			off = texture(light_off_texture, UV2).rgb;
			if (srgb) off = decode_srgb(off);
		}
		mediump vec3 film = vec3(0.0);
		if (dot(film_left + film_center + film_right, vec3(1.0)) > 0.0) {
			mediump vec3 zones = texture(screen_texture, UV2).rgb;
			// Compatibility's LDR pipeline operates on sRGB values. Decode before GI math.
			if (srgb) zones = decode_srgb(zones);
			zones += room_glow;
			film = zones.r * film_left + zones.g * film_center + zones.b * film_right;
		}
		mediump vec3 surface = texture(surface_texture, UV).rgb;
		if (srgb) surface = decode_srgb(surface);
		mediump vec3 color = surface * (OUTPUT_IS_SRGB ? linear_tint : tint) * (mix(off, on, cinema_light_mix) + film) * light_scale;
		ALBEDO = srgb ? encode_srgb(color) : color;
	}
}
