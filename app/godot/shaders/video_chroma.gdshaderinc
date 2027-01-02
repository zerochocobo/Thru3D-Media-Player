uniform float focus_scale = 1.0;
uniform vec3 focus_offset = vec3(0.0);
uniform vec3 focus_centre = vec3(0.0);

#include "res://shaders/video_coordinates.gdshaderinc"
#include "res://shaders/sharpness.gdshaderinc"
#include "res://shaders/projected_subtitles.gdshaderinc"
#include "res://shaders/bitmap_subtitles.gdshaderinc"

uniform bool separate_subtitles = false;
uniform bool projection_uv_packed = false;

uniform int chroma_preset = 0; // 0 green screen, 1 blue screen, 2 the colour in chroma_key
uniform vec3 chroma_key = vec3(0.0);
uniform float chroma_similarity = 0.55;
uniform float chroma_smoothness = 0.10;
uniform float chroma_despill = 0.55;

vec2 chroma_cbcr(vec3 c) {
	return vec2(-0.100644 * c.r - 0.338572 * c.g + 0.439216 * c.b + 0.5,
		0.439216 * c.r - 0.398942 * c.g - 0.040274 * c.b + 0.5);
}

float chroma_distance(vec3 c, int preset) {
	vec3 key_rgb = preset == 1 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec2 key_uv = chroma_cbcr(key_rgb);
	float radius = max(length(key_uv - vec2(0.5)), 1e-4);
	return length(chroma_cbcr(clamp(c, vec3(0.0), vec3(1.0))) - key_uv) / radius;
}

float chroma_alpha_from_dist(float dist, float similarity, float smoothness) {
	return smoothstep(similarity, similarity + max(smoothness, 0.002), dist);
}

vec3 chroma_apply_despill(vec3 c, int preset, float dist, float similarity, float smoothness, float despill) {
	if (despill <= 0.001) { return c; }
	float edge_end = similarity + max(smoothness, 0.002);
	float halo = max(0.04, 0.28 * despill);
	float strength = despill * (1.0 - smoothstep(edge_end, edge_end + halo, dist));
	if (strength <= 0.001) { return c; }
	float old_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	if (preset == 1) {
		float limit = mix(max(c.r, c.g), 0.5 * (c.r + c.g), 0.65);
		c.b -= max(0.0, c.b - limit) * strength;
		float new_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
		c = clamp(c + vec3(old_luma - new_luma) * 0.5, vec3(0.0), vec3(1.0));
	} else {
		float limit = mix(max(c.r, c.b), 0.5 * (c.r + c.b), 0.65);
		c.g -= max(0.0, c.g - limit) * strength;
		float new_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
		c = clamp(c + vec3(old_luma - new_luma) * 0.65, vec3(0.0), vec3(1.0));
	}
	return c;
}

// Any other colour (preset 2, chroma_key): by hue as the screens are, and by brightness too the greyer it
// is. Black, white and grey share one hue, so hue alone never tells a black backdrop from the person.
float key_greyness(vec2 key_uv) {
	return 1.0 - smoothstep(0.05, 0.15, length(key_uv - vec2(0.5)));
}
float key_distance(vec3 c) {
	vec2 key_uv = chroma_cbcr(chroma_key);
	float grey = key_greyness(key_uv);
	c = clamp(c, vec3(0.0), vec3(1.0));
	float hue = length(chroma_cbcr(c) - key_uv) / mix(length(key_uv - vec2(0.5)), 0.25, grey);
	float light = 2.0 * dot(c - chroma_key, vec3(0.2126, 0.7152, 0.0722));
	return sqrt(hue * hue + grey * light * light);
}
// An outline pixel is a mixture of the person and the backdrop, and over black it would stay as a dark rim.
// Beside the backdrop (least: the closest of four pixels around it) its share is how far it stands from the
// key against the farthest of them (most); the key's part is then taken out of its colour.
vec4 key_outline(vec3 c, float dist, float least, float most, float alpha) {
	float beside = chroma_despill * (1.0 - chroma_alpha_from_dist(least, chroma_similarity, chroma_smoothness));
	float share = clamp(dist / max(most, 0.001), 0.0, 1.0);
	vec3 own = clamp((c - (1.0 - share) * chroma_key) / max(share, 0.02), vec3(0.0), vec3(1.0));
	return vec4(mix(c, own, beside), alpha * mix(1.0, share, beside));
}
// The key's own hue taken out near the outline, brightness unchanged. Nothing to take for a grey key.
vec3 key_despill(vec3 c, float dist) {
	vec2 key_uv = chroma_cbcr(chroma_key);
	float edge_end = chroma_similarity + max(chroma_smoothness, 0.002);
	float strength = chroma_despill * (1.0 - key_greyness(key_uv)) * (1.0 - smoothstep(edge_end, edge_end + max(0.04, 0.28 * chroma_despill), dist));
	if (strength <= 0.001) { return c; }
	vec2 along = normalize(key_uv - vec2(0.5));
	vec2 spill = along * max(0.0, dot(chroma_cbcr(c) - vec2(0.5), along)) * strength;
	return clamp(c - vec3(1.792742 * spill.y, -0.213249 * spill.x - 0.532909 * spill.y, 2.112402 * spill.x), vec3(0.0), vec3(1.0));
}
// How far from a pixel its outline is looked for, in source pixels: soft edges are wider in larger pictures.
float key_reach(float eye_width) {
	return clamp(eye_width / 1000.0, 2.0, 4.0);
}

vec3 chroma_clarity_sample(vec2 p, vec2 lo, vec2 hi) {
	return CHROMA_SAMPLE_COLOR(clamp(p, lo, hi));
}

vec3 chroma_footprint_color(vec2 p, vec2 dx, vec2 dy, vec2 lo, vec2 hi, vec3 center) {
	vec2 span = (abs(dx) + abs(dy)) * source_size;
	if (max(span.x, span.y) > 32.0) { return center; }
	ivec2 taps = ivec2(clamp(ceil(span * 0.5), vec2(1.0), vec2(3.0)));
	if (taps.x * taps.y == 1 && max(span.x, span.y) < 1.5) { return center; }
	vec2 corner = floor(p * source_size + 0.5);
	vec3 sum = vec3(0.0);
	for (int i = 0; i < taps.x; i++) {
		for (int j = 0; j < taps.y; j++) {
			vec2 texel = corner + vec2(float(2 * i - taps.x + 1), float(2 * j - taps.y + 1));
			sum += chroma_clarity_sample(texel / source_size, lo, hi);
		}
	}
	return sum / float(taps.x * taps.y);
}

vec2 chroma_raw_eye_uv(vec2 displayed_uv) {
	vec2 p = displayed_uv;
	if (rotation_degrees == 90) { p = vec2(p.y, 1.0 - p.x); }
	else if (rotation_degrees == 180) { p = vec2(1.0) - p; }
	else if (rotation_degrees == 270) { p = vec2(1.0 - p.y, p.x); }
	return p;
}

void vertex() {
	eye_index = int(VIEW_INDEX);
	if (projection_mesh) { VERTEX.xy *= vec2(1.0) - 2.0 * mirror_axes; }
	media_direction = VERTEX;
	VERTEX = VERTEX * focus_scale + focus_centre + (eye_index == 0 ? -focus_offset : focus_offset);
	subtitle_patch_position = vec3(0.0);
	subtitle_patch_eye = vec3(0.0);
	if (subtitle_enabled && !separate_subtitles) {
		subtitle_patch_position = (subtitle_world_to_patch * MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		subtitle_patch_eye = (subtitle_world_to_patch * INV_VIEW_MATRIX * vec4(EYE_OFFSET, 1.0)).xyz;
	}
}

void fragment() {
	if (near_side(media_direction)) { discard; }
	if (projection_mesh && abs(COLOR.r - float(source_eye())) > 0.25) { discard; }
	vec2 base_uv = projection_mesh ? UV : eye_uv(UV, media_direction);
	vec2 shown_uv = aligned_eye_uv(base_uv);
	vec2 local_uv = chroma_raw_eye_uv(shown_uv);
	int eye = source_eye();
	vec2 eye_size = projection_uv_packed ? source_size : view_size();
	vec2 color_p = clamp(local_uv, vec2(0.5) / eye_size, vec2(1.0) - vec2(0.5) / eye_size);
	if (!projection_uv_packed && stereo_sbs && top_bottom) { color_p.y = (color_p.y + float(eye)) * 0.5; }
	else if (!projection_uv_packed && stereo_sbs) { color_p.x = (color_p.x + float(eye)) * 0.5; }
	vec2 color_dx = dFdx(color_p);
	vec2 color_dy = dFdy(color_p);
	vec2 lo = vec2(0.5) / source_size;
	vec2 hi = vec2(1.0) - lo;
	if (stereo_sbs && top_bottom) { lo.y += float(eye) * 0.5; hi.y -= float(1 - eye) * 0.5; }
	else if (stereo_sbs) { lo.x += float(eye) * 0.5; hi.x -= float(1 - eye) * 0.5; }

	bool outside = (!projection_mesh && outside_lens(media_direction)) || outside_alignment(shown_uv);
#ifdef KEY_PICK
	// The eyedropper (key_color_picker.gd) reads the film's own colour here: not keyed, not graded.
	// keep_dark_levels: what reaches the picture is the value written, near black as well.
	ALBEDO = outside ? vec3(0.0) : keep_dark_levels(CHROMA_SAMPLE_COLOR(color_p));
	ALPHA = outside ? 0.0 : 1.0;
#else
	vec3 rgb = vec3(0.0);
	float alpha = 0.0;
	if (!outside && chroma_preset == 2) {
		rgb = CHROMA_SAMPLE_COLOR(color_p);
		if (!projection_mesh) {
			rgb = chroma_footprint_color(color_p, color_dx, color_dy, lo, hi, rgb);
		}
		float dist = key_distance(rgb);
		alpha = chroma_alpha_from_dist(dist, chroma_similarity, chroma_smoothness);
		if (alpha > 0.0) {
			float least = dist;
			if (chroma_despill > 0.001) {
				vec2 reach = max(vec2(key_reach(eye_size.x)) / source_size, fwidth(color_p));
				vec4 around = vec4(key_distance(chroma_clarity_sample(color_p + reach, lo, hi)),
					key_distance(chroma_clarity_sample(color_p - reach, lo, hi)),
					key_distance(chroma_clarity_sample(color_p + vec2(reach.x, -reach.y), lo, hi)),
					key_distance(chroma_clarity_sample(color_p + vec2(-reach.x, reach.y), lo, hi)));
				least = min(min(around.x, around.y), min(around.z, around.w));
				vec4 cut = key_outline(rgb, dist, least, max(dist, max(max(around.x, around.y), max(around.z, around.w))), alpha);
				rgb = cut.rgb;
				alpha = cut.a;
			}
			rgb = key_despill(rgb, dist);
			// Clear of the outline only: sharpening against the backdrop would draw it again.
			if (sharpness > 0.0 && !projection_mesh && least > chroma_similarity + chroma_smoothness) {
				vec2 step_uv = max(vec2(1.0) / source_size, fwidth(color_p));
				rgb = sharpen_rgb(rgb, chroma_clarity_sample(color_p + vec2(0.0, step_uv.y), lo, hi),
					chroma_clarity_sample(color_p - vec2(0.0, step_uv.y), lo, hi),
					chroma_clarity_sample(color_p + vec2(step_uv.x, 0.0), lo, hi),
					chroma_clarity_sample(color_p - vec2(step_uv.x, 0.0), lo, hi));
			}
			rgb = color_grade(rgb, FRAGCOORD.xy);
		} else {
			rgb = vec3(0.0);
		}
	} else if (!outside) {
		rgb = CHROMA_SAMPLE_COLOR(color_p);
		if (!projection_mesh) {
			rgb = chroma_footprint_color(color_p, color_dx, color_dy, lo, hi, rgb);
		}
		float dist = chroma_distance(rgb, chroma_preset);
		alpha = chroma_alpha_from_dist(dist, chroma_similarity, chroma_smoothness);
		if (alpha > 0.0) {
			rgb = chroma_apply_despill(rgb, chroma_preset, dist, chroma_similarity, chroma_smoothness, chroma_despill);
			if (sharpness > 0.0 && !projection_mesh) {
				vec2 step_uv = max(vec2(1.0) / source_size, fwidth(color_p));
				rgb = sharpen_rgb(rgb,
					chroma_apply_despill(chroma_clarity_sample(color_p + vec2(0.0, step_uv.y), lo, hi), chroma_preset, dist, chroma_similarity, chroma_smoothness, chroma_despill),
					chroma_apply_despill(chroma_clarity_sample(color_p - vec2(0.0, step_uv.y), lo, hi), chroma_preset, dist, chroma_similarity, chroma_smoothness, chroma_despill),
					chroma_apply_despill(chroma_clarity_sample(color_p + vec2(step_uv.x, 0.0), lo, hi), chroma_preset, dist, chroma_similarity, chroma_smoothness, chroma_despill),
					chroma_apply_despill(chroma_clarity_sample(color_p - vec2(step_uv.x, 0.0), lo, hi), chroma_preset, dist, chroma_similarity, chroma_smoothness, chroma_despill));
			}
			rgb = color_grade(rgb, FRAGCOORD.xy);
		} else {
			rgb = vec3(0.0);
		}
	}
	ALBEDO = rgb;
	ALPHA = alpha;
	if (!separate_subtitles) {
		vec4 composited = caption_composite(ALBEDO, ALPHA, projected_caption());
		composited = caption_composite(composited.rgb, composited.a, bitmap_caption(chroma_raw_eye_uv(base_uv)));
		ALBEDO = composited.rgb;
		ALPHA = composited.a;
	}
#endif
}
