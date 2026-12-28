shader_type spatial;
// Clears the eye buffer to transparent black where the compositor video layer shows through.
// Keep premultiplied colour and alpha together where the screen fades into the scenery.
// Drawn first among transparent objects. It writes depth: a scene's glows, glass and other blended
// surfaces behind the screen are drawn later and would otherwise land on the hole, over the video.
// Menus and anything else in front are nearer and still cover it.
render_mode unshaded, blend_mul, cull_disabled, depth_draw_always, shadows_disabled, fog_disabled;
#include "res://shaders/screen_edge.gdshaderinc"

// Surface UV rectangle to clear; the rest of the mesh stays (a photo's soft edge drawn beside it).
uniform vec4 keep_rect = vec4(0.0, 0.0, 1.0, 1.0);
// A photo can be letterboxed inside a fixed slideshow window. Alignment is per source eye.
uniform vec4 content_rect = vec4(0.0, 0.0, 1.0, 1.0);
#include "res://shaders/video_coordinates.gdshaderinc"

uniform vec3 size_shift = vec3(0.0);
void vertex() {
	eye_index = int(VIEW_INDEX);
	media_direction = VERTEX;
	VERTEX += eye_index == 0 ? -size_shift : size_shift;
}

void fragment() {
	if (near_side(media_direction)) { discard; }
	// A pixel centre can lie outside the quad while some MSAA samples are inside.
	// For a full picture only the rasterizer knows which of those samples to clear. A sphere has such edges too: its
	// first and last columns meet behind the viewer, and samples left there are a hairline of scenery over the video.
	if (any(notEqual(keep_rect, vec4(0.0, 0.0, 1.0, 1.0)))) {
		if (any(lessThan(UV, keep_rect.xy)) || any(greaterThan(UV, keep_rect.xy + keep_rect.zw))) { discard; }
	}
	// Uniform branch: the spherical mapping runs only while a stereo alignment offset crops the
	// edges. VR180/360 holes cover most of each eye, and the trigonometry per pixel cost frame
	// rate on XR2 Gen1 headsets that scales with the display quality setting.
	if (stereo_sbs && viewing_eye == 0 && any(notEqual(stereo_offset, vec2(0.0)))) {
		vec2 content_uv = video_geometry == 0 ? (UV - content_rect.xy) / content_rect.zw : UV;
		if (outside_alignment(aligned_eye_uv(eye_uv(content_uv, media_direction)))) { discard; }
	}
	float keep = video_geometry == 0 ? 1.0 - screen_coverage(UV) : 0.0;
	if (keep >= 1.0) { discard; }
	ALBEDO = vec3(screen_edge.w > 0.0 ? layer_feather_rgb(keep) : keep);
	ALPHA = keep;
}
