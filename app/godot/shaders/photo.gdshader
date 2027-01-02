shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
uniform sampler2D photo_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : filter_linear, repeat_disable;
uniform sampler2D stereo_texture : source_color, filter_linear_mipmap, repeat_disable;
// The fast-model pair being replaced by the quality pair (same size), faded out over stereo_blend.
uniform sampler2D stereo_previous : source_color, filter_linear_mipmap, repeat_disable;
uniform float stereo_blend = 1.0;
uniform bool photo_stereo = false;
uniform bool portrait_enabled = false;
uniform sampler2D portrait_texture : filter_linear_mipmap, repeat_disable;
// The mask shares the photo's own packing (a stereo or VR180/360 photo), not the generated pair's.
uniform bool portrait_native = false;
uniform bool native_stereo = false;
uniform float spatial_disparity = 0.0;
uniform vec2 generated_size = vec2(1.0);
#include "res://shaders/video_coordinates.gdshaderinc"
#include "res://shaders/sharpness.gdshaderinc"
#include "res://shaders/photo_slideshow.gdshaderinc"
#include "res://shaders/color_grade.gdshaderinc"
uniform vec2 crop_center = vec2(0.5);
uniform vec2 crop_aspect = vec2(1.0);
uniform vec2 crop_skew = vec2(0.0);
uniform float content_zoom = 1.0;
uniform vec4 pano_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform bool detail_projection = false;
uniform vec3 detail_forward = vec3(0.0, 0.0, -1.0);
uniform vec3 detail_right = vec3(1.0, 0.0, 0.0);
uniform vec3 detail_up = vec3(0.0, 1.0, 0.0);
uniform bool photo_depth = false;
uniform bool spatial_hidden = false;
uniform float depth_convergence = 0.35;
uniform float depth_strength = 1.0;
uniform vec2 depth_eyes = vec2(1.0); // what each of the viewer's eyes takes of the parallax (depth_eyes.gd)
uniform vec2 depth_shift_axis = vec2(1.0, 0.0);
uniform bool motion_depth = false;
uniform vec4 depth_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform int test_eye = -1;
uniform vec2 edge_feather = vec2(0.0);
uniform float presentation_opacity = 1.0;
uniform float reveal_progress = 1.0;
#include "res://shaders/photo_reveal.gdshaderinc"
// Compatibility fields for the shared photo API; full photos no longer draw a target frame.
uniform int target_state = 0;
uniform vec2 target_width = vec2(0.008);
// Surface UV rectangle shown by the compositor picture layer (zero size: none).
// The feathered edge around it remains in the eye buffers.
uniform vec4 layer_cut = vec4(0.0);
// Translation is part of the photo's eye-buffer draw, including its feathered rim.
uniform bool comic_overlay_enabled = false;
uniform sampler2D comic_overlay_texture : source_color, filter_linear, repeat_disable;

vec4 photo_color(vec2 p) {
	if (photo_stereo) {
		vec2 local = clamp(color_uv(p), vec2(0.5) / generated_size, vec2(1.0) - vec2(0.5) / generated_size);
		local.x = (local.x + float(mirror_view())) * 0.5;
		if (stereo_blend < 1.0) { return mix(texture(stereo_previous, local), texture(stereo_texture, local), stereo_blend); }
		return texture(stereo_texture, local);
	}
	if (video_geometry == 3 && stereo_sbs && top_bottom) {
		// A wrap at the back is a small step, not a full-image footprint.
		// Otherwise the coarsest mip mixes the two eyes into a vertical line.
		vec2 q = color_uv(vec2(fract(p.x), p.y));
		vec2 dx = dFdx(q), dy = dFdy(q);
		if (rotation_degrees == 90 || rotation_degrees == 270) {
			dx.y -= round(dx.y);
			dy.y -= round(dy.y);
		} else {
			dx.x -= round(dx.x);
			dy.x -= round(dy.x);
		}
		return textureGrad(photo_texture, q, dx, dy);
	}
	return texture(photo_texture, color_uv(p));
}

float slideshow_amount(vec2 frame_uv, vec2 photo_uv) {
	if (slideshow_style == 1) { return slideshow_band(slideshow_mix, frame_uv.x, 0.2); }
	if (slideshow_style == 3) { return 1.0 - picture_sweep(frame_uv, slideshow_along, slideshow_mix).x; }
	if (slideshow_style == 2 && slideshow_depth_source > 0) {
		float near_value = slideshow_depth_source == 1
			? texture(depth_texture, clamp(depth_rect.xy + clamp(mix(photo_uv, vec2(1.0) - photo_uv, mirror_axes), vec2(0.0), vec2(1.0)) * depth_rect.zw, depth_rect.xy, depth_rect.xy + depth_rect.zw)).r
			: texture(slideshow_old_depth_texture, clamp(slideshow_old_depth_rect.xy + clamp(slideshow_old_uv(frame_uv), vec2(0.0), vec2(1.0)) * slideshow_old_depth_rect.zw,
				slideshow_old_depth_rect.xy, slideshow_old_depth_rect.xy + slideshow_old_depth_rect.zw)).r;
		return slideshow_band(slideshow_mix, 1.0 - clamp(near_value, 0.0, 1.0), 0.25);
	}
	return slideshow_mix;
}

void vertex() { eye_index = test_eye >= 0 ? test_eye : int(VIEW_INDEX); media_direction = VERTEX; }
void fragment() {
	if (near_side(media_direction)) { discard; }
	if (spatial_hidden) { discard; }
	vec2 photo_uv = video_geometry == 0 ? slideshow_uv(UV, slideshow_mapping) : UV;
	vec4 comic = comic_overlay_enabled ? texture(comic_overlay_texture, photo_uv) : vec4(0.0);
	bool translated = comic.a > 0.5;
	// A layer showing all of it leaves nothing here, even where a multisampled edge carries UV past the picture: the two
	// ends of a sphere meet behind the viewer, and the samples drawn there were a hairline (video_layer_hole.gdshader).
	if (!translated && (layer_cut == vec4(0.0, 0.0, 1.0, 1.0) ||
		(layer_cut.z > 0.0 && all(greaterThanEqual(UV, layer_cut.xy)) && all(lessThanEqual(UV, layer_cut.xy + layer_cut.zw))))) { discard; }
	vec3 direction = media_direction;
	if (detail_projection) {
		// Match the 0.8 x 0.5 m window at 1.4 m: 1x shows its natural angular coverage.
		vec2 p = (UV - vec2(0.5)) * vec2(0.8, -0.5) / (1.4 * content_zoom);
		direction = normalize(detail_forward + detail_right * p.x + detail_up * p.y);
	}
	vec2 shown = eye_uv(photo_uv, direction);
	if (video_geometry == 0) {
		vec2 offset = shown - vec2(0.5);
		shown = crop_center + vec2(offset.x * crop_aspect.x + offset.y * crop_skew.x,
			offset.x * crop_skew.y + offset.y * crop_aspect.y) / content_zoom;
	}
	// Before a partial panorama finds its place and the eyes their halves: both belong to the file.
	shown = mix(shown, vec2(1.0) - shown, mirror_axes);
	if (photo_depth && !photo_stereo && !stereo_sbs && video_geometry == 0) {
		vec2 fixed_uv = shown;
		float eye_shift = 0.0175 * depth_strength * (eye_index == 0 ? depth_eyes.x : depth_eyes.y);
		for (int i = 0; i < 4; i++) {
			float near_value = texture(depth_texture, clamp(depth_rect.xy + shown * depth_rect.zw, depth_rect.xy, depth_rect.xy + depth_rect.zw)).r;
			if (motion_depth) {
				shown = fixed_uv - (vec2(1.0) - 2.0 * mirror_axes) * depth_shift_axis * (eye_index == 0 ? 1.0 : -1.0) * (near_value - depth_convergence) * eye_shift;
			} else {
				shown.x = fixed_uv.x - (mirror_view() == 0 ? 1.0 : -1.0) * (near_value - depth_convergence) * eye_shift;
			}
		}
	}
	if (video_geometry == 3 && !stereo_sbs) { shown = (shown - pano_rect.xy) / pano_rect.zw; }
	if (native_stereo && stereo_sbs && !top_bottom && video_geometry == 0) {
		int source_eye = swap_eyes ? 1 - eye_index : eye_index;
		shown.x += (source_eye == 0 ? 0.5 : -0.5) * spatial_disparity;
	}
	bool outside = any(lessThan(shown, vec2(0.0))) || any(greaterThan(shown, vec2(1.0))) || outside_lens(direction);
	vec4 color = photo_color(shown);
	if (sharpness > 0.0) {
		vec2 step_uv = max(vec2(1.0) / view_size(), fwidth(shown));
		if (video_geometry == 3 && stereo_sbs && top_bottom) {
			float dx = dFdx(shown.x), dy = dFdy(shown.x);
			step_uv.x = max(1.0 / view_size().x, abs(dx - round(dx)) + abs(dy - round(dy)));
		}
		color.rgb = sharpen_rgb(color.rgb,
			photo_color(shown + vec2(0.0, step_uv.y)).rgb,
			photo_color(shown - vec2(0.0, step_uv.y)).rgb,
			photo_color(shown + vec2(step_uv.x, 0.0)).rgb,
			photo_color(shown - vec2(step_uv.x, 0.0)).rgb);
	}
	ALBEDO = outside ? vec3(0.0) : color_grade(color.rgb, FRAGCOORD.xy);
	ALPHA = outside ? (video_geometry == 0 ? 0.0 : 1.0) : color.a;
	if (video_geometry == 0 && any(greaterThan(edge_feather, vec2(0.0)))) {
		// Surface UV is per eye, independent of packed SBS/TB and depth reprojection.
		vec2 fade = smoothstep(vec2(0.0), max(edge_feather, vec2(0.00001)), min(native_stereo ? shown : photo_uv, vec2(1.0) - (native_stereo ? shown : photo_uv)));
		ALPHA = outside ? 0.0 : color.a * fade.x * fade.y;
	}
	if (portrait_enabled) {
		vec2 mask_uv = color_uv(shown);
		if (!portrait_native) {
			mask_uv = clamp(mask_uv, vec2(0.5) / generated_size, vec2(1.0) - vec2(0.5) / generated_size);
			mask_uv.x = (mask_uv.x + float(mirror_view())) * 0.5;
		}
		ALPHA *= outside ? 0.0 : smoothstep(0.02, 0.98, texture(portrait_texture, mask_uv).r);
	}
	// OCR masks must cover the source ink even at the image's soft outer edge.
	// Keep readable text on the screen plane while the photo uses generated stereo.
	if (translated) {
		// The viewport stores premultiplied colour; avoid a grey seam on white masks.
		ALBEDO = clamp(comic.rgb / max(comic.a, 0.001), vec3(0.0), vec3(1.0));
		ALPHA = 1.0;
	}
	// The loading cover also hides translated ink while the final stereo view is prepared.
	ALPHA *= presentation_opacity * photo_reveal_clear(UV, reveal_progress);
	if (slideshow_mix < 1.0) {
		vec4 blended = slideshow_blend(slideshow_previous(UV), vec4(ALBEDO, ALPHA), slideshow_amount(UV, photo_uv));
		ALBEDO = blended.rgb; ALPHA = blended.a;
		if (slideshow_style == 3) { ALBEDO = mix(ALBEDO, vec3(1.0), picture_sweep(UV, slideshow_along, slideshow_mix).y); }
	}
}
