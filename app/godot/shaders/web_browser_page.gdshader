shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;
#include "res://shaders/screen_edge.gdshaderinc"
#include "res://shaders/engine_dark_levels.gdshaderinc"

uniform samplerExternalOES page;
uniform mat4 surface_transform = mat4(1.0);
uniform vec4 crop = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec2 page_size = vec2(1.0);
// QIYU factory runtime: white pages come out overexposed (user reports, 2026-11-17/18).
uniform bool decode_srgb = false;
uniform float decode_gamma = 1.0; // QiyuController.DISPLAY_GAMMA
// As display_dither in color_grade.gdshaderinc: PC streams lost all shadow detail without it (QIYU user, 2026-12-20).
uniform bool decode_dither = false;
// Browser 3D: a side-by-side pair, left eye on the left; matte keeps the producer's alpha.
uniform bool stereo = false;
uniform bool swap_eyes = false;
uniform bool matte = false;
// The default preserves the browser's original alpha.
uniform vec2 matte_range = vec2(0.0, 1.0);

const int MAX_TAPS = 4;

void fragment() {
	vec2 at = crop.xy + UV * crop.zw;
	bool packed_pair = stereo;
	float start = ((VIEW_INDEX == VIEW_RIGHT) != swap_eyes) ? 0.5 : 0.0;
	if (packed_pair) at.x = start + at.x * 0.5;
	vec2 uv = (surface_transform * vec4(at.x, 1.0 - at.y, 0.0, 1.0)).xy;
	// The OES texture has no mipmaps: one bilinear tap per pixel drops text strokes once a
	// pixel covers more than a texel (1440 eye buffers). Box-filter the pixel's footprint.
	vec2 dx = dFdx(uv), dy = dFdy(uv);
	// Limit each filter tap to the current eye, including when half SBS is enlarged.
	vec2 eye_x = vec2(start, start + 0.5) * surface_transform[0].x + surface_transform[3].x;
	vec2 bounds = vec2(min(eye_x.x,eye_x.y), max(eye_x.x,eye_x.y)) + vec2(0.5,-0.5) / page_size.x;
	ivec2 taps = clamp(ivec2(ceil(vec2(length(dx * page_size), length(dy * page_size)))), ivec2(1), ivec2(MAX_TAPS));
	vec4 sum = vec4(0.0);
	for (int j = 0; j < MAX_TAPS; j++) {
		if (j >= taps.y) break;
		for (int i = 0; i < MAX_TAPS; i++) {
			if (i >= taps.x) break;
			vec2 f = (vec2(float(i), float(j)) + 0.5) / vec2(taps) - 0.5;
			vec2 sample_uv = uv + f.x * dx + f.y * dy;
			if (packed_pair && bounds.x < bounds.y) sample_uv.x = clamp(sample_uv.x, bounds.x, bounds.y);
			sum += texture(page, sample_uv);
		}
	}
	// The OES sampler yields SDR encoded RGB. Compatibility's lighting space is sRGB.
	sum /= float(taps.x * taps.y);
	vec3 color = sum.rgb;
	if (decode_srgb) { color = pow(max(color, vec3(0.0)), vec3(decode_gamma)); color = mix(color / 12.92, pow((color + 0.055) / 1.055, vec3(2.4)), step(0.04045, color)); }
	if (decode_dither) color = max(color + (fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0, vec3(0.0));
	if (decode_srgb) color = keep_dark_levels(color);
	ALBEDO = color;
	float opacity = clamp((sum.a - matte_range.x) / max(matte_range.y - matte_range.x, 0.001), 0.0, 1.0);
	ALPHA = (matte ? opacity : 1.0) * screen_coverage(UV);
}
