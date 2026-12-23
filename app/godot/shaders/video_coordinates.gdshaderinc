uniform mat4 surface_transform = mat4(1.0);
uniform bool stereo_sbs = false; // two views: side by side, or above each other with top_bottom
uniform bool top_bottom = false;
uniform bool stereo_half = false;
// Lens field of view of fisheye sources (180, 190, 200, 220...).
uniform float fisheye_fov = 180.0;
uniform bool swap_eyes = false;
uniform vec2 mirror_axes = vec2(0.0); // Per-eye display axes, after file orientation.
uniform bool projection_mesh = false;
uniform int viewing_eye = 0; // 0 stereo, 1 logical left, 2 logical right (after swap)
uniform int pip_viewing_eye = 0; // private window override; 0 follows the main stereo view
uniform vec2 stereo_offset = vec2(0.0); // total displacement in displayed per-eye UV
uniform int rotation_degrees = 0;
// Margins in visible screen coordinates, before mirroring and file rotation.
uniform vec4 video_trim = vec4(0.0);
vec2 trimmed_uv(vec2 p) {
	return video_trim.xy + p * (vec2(1.0) - video_trim.xy - video_trim.zw);
}
// 0 flat, 1 half-equirect 180, 2 equidistant fisheye 180.
uniform int video_geometry = 0;
uniform vec2 source_size = vec2(1920.0, 1080.0);
uniform vec2 packed_size = vec2(768.0, 432.0);
uniform bool packed_color = false;
// The eyes in the mesh's own space when zoomed out beyond the sphere; zero inside it.
uniform vec3 viewer_seat = vec3(0.0);
varying flat int eye_index;
varying vec3 media_direction;

// From outside, only the far bowl shows its inner face: the near side (where the inner face
// turns away from the eyes) would cover the picture. Always false while inside the sphere.
bool near_side(vec3 p) {
	return dot(p, viewer_seat) > dot(p, p);
}

int mirror_view() {
	return mirror_axes.x > 0.5 ? 1 - eye_index : eye_index;
}

int source_eye() {
	if (!stereo_sbs) { return 0; }
	int selected = pip_viewing_eye > 0 ? pip_viewing_eye : viewing_eye;
	int view = selected == 0 ? mirror_view() : selected - 1;
	return swap_eyes ? 1 - view : view;
}

vec2 aligned_eye_uv(vec2 uv) {
	// Authored meshes reflect their vertices instead. Their UVs may even pack both eyes.
	if (!projection_mesh) { uv = mix(uv, vec2(1.0) - uv, mirror_axes); }
	if (!stereo_sbs || viewing_eye != 0 || pip_viewing_eye != 0) { return uv; }
	vec2 p = uv + (mirror_view() == 0 ? -0.5 : 0.5) * stereo_offset;
	// Longitude wraps within this eye, never into the other half of a packed frame.
	if (video_geometry == 3 && stereo_offset.x != 0.0) { p.x = fract(p.x); }
	return p;
}

bool outside_alignment(vec2 p) {
	if (!stereo_sbs || viewing_eye != 0 || pip_viewing_eye != 0 || all(equal(stereo_offset, vec2(0.0)))) { return false; }
	// Alignment must not uncover a trimmed edge, even after mirroring.
	vec2 lo = mix(video_trim.xy, video_trim.zw, mirror_axes);
	vec2 hi = vec2(1.0) - mix(video_trim.zw, video_trim.xy, mirror_axes);
	return any(lessThan(p, lo)) || any(greaterThan(p, hi));
}

// One view's size in source pixels.
vec2 view_size() {
	return vec2(source_size.x * (stereo_sbs && !top_bottom ? 0.5 : 1.0), source_size.y * (stereo_sbs && top_bottom ? 0.5 : 1.0));
}

// Fisheye directions beyond the lens circle have no picture.
bool outside_lens(vec3 direction) {
	return video_geometry == 2 && acos(clamp(-normalize(direction).z, -1.0, 1.0)) > radians(fisheye_fov * 0.5);
}

vec2 eye_uv(vec2 planar_uv, vec3 direction) {
	if (video_geometry == 0) { return planar_uv; }
	vec3 d = normalize(direction);
	if (video_geometry == 3) {
		// Full equirectangular 360: longitude 0 (looking along -Z) is the centre column.
		return vec2(atan(d.x, -d.z) / (2.0 * PI) + 0.5, 0.5 - asin(clamp(d.y, -1.0, 1.0)) / PI);
	}
	if (video_geometry == 1) {
		return vec2(atan(d.x, -d.z) / PI + 0.5, 0.5 - asin(clamp(d.y, -1.0, 1.0)) / PI);
	}
	float transverse = length(d.xy);
	float radial = acos(clamp(-d.z, -1.0, 1.0)) / radians(fisheye_fov * 0.5);
	vec2 axis = transverse > 0.000001 ? vec2(d.x, -d.y) / transverse : vec2(0.0);
	vec2 eye_size = view_size();
	// An anamorphic lens occupies the whole eye rectangle (an ellipse in encoded pixels).
	// Padded, full-resolution circles retain their pixel-circle mapping.
	if (stereo_sbs && stereo_half) { return vec2(0.5) + 0.5 * radial * axis; }
	return vec2(0.5) + 0.5 * radial * axis * min(eye_size.x, eye_size.y) / eye_size;
}

vec2 color_uv(vec2 per_eye_uv) {
	vec2 eye_size = view_size();
	vec2 uv = clamp(per_eye_uv, vec2(0.5) / eye_size, vec2(1.0) - vec2(0.5) / eye_size);
	if (stereo_sbs) {
		int eye = swap_eyes ? 1 - eye_index : eye_index;
		if (top_bottom) { uv.y = uv.y * 0.5 + float(eye) * 0.5; }
		else { uv.x = uv.x * 0.5 + float(eye) * 0.5; }
	}
	if (rotation_degrees == 90) { uv = vec2(uv.y, 1.0 - uv.x); }
	else if (rotation_degrees == 180) { uv = vec2(1.0) - uv; }
	else if (rotation_degrees == 270) { uv = vec2(1.0 - uv.y, uv.x); }
	return uv;
}

vec2 oes_uv(vec2 top_left_uv) {
	return (surface_transform * vec4(top_left_uv.x, 1.0 - top_left_uv.y, 0.0, 1.0)).xy;
}

bool reserved_color(vec2 full_uv) {
	vec2 p = full_uv * source_size;
	float half_w = packed_size.x * 0.5;
	float quarter_w = packed_size.x * 0.25;
	float half_h = packed_size.y * 0.5;
	bool edge_row = p.y < half_h || p.y >= source_size.y - half_h;
	float center_x = source_size.x * 0.5 - half_w * 0.5;
	bool edge_column = p.x < quarter_w || p.x >= source_size.x - quarter_w || (p.x >= center_x && p.x < center_x + half_w);
	return edge_row && edge_column;
}
