// Two stacked quads. Each draws four horizontal strips (top, bottom, left,
// right) from one eye. Increase the filter width across each strip so the
// full-size surround never has to read the high-resolution source.
uniform vec2 extension_inset = vec2(0.0);
uniform vec2 feather_span = vec2(0.0);
uniform float strip_rows = 16.0;
uniform bool layer_lines = false;

void vertex() {
	eye_index = MODEL_MATRIX[3].y > 0.0 ? 0 : 1;
}

void fragment() {
	float row = UV.y * 4.0;
	float side = floor(row);
	bool sharp = strip_rows == 1.0;
	float t = clamp((fract(row) * strip_rows - 0.5) / max(1.0, strip_rows - 1.0), 0.0, 1.0);
	bool horizontal = side < 2.0;
	float inward = 0.0005 + 0.030 * t;
	// Row 0 follows the inner edge of the fade, row 10 meets the screen
	// boundary. Blur progressively in both directions before stretching.
	float width = horizontal ? feather_span.y : feather_span.x;
	if (width > 0.0) {
		float across_band = min(1.5 * t, 1.0);
		float remaining = 1.0 - across_band;
		inward = 0.0005 + width * remaining * sqrt(remaining)
			+ min(0.04, width * 0.28) * smoothstep(0.0, 1.0, across_band);
	}
	bool turned = rotation_degrees == 90 || rotation_degrees == 270;
	if (sharp) {
		// Start at the first/last visible texel centre, including where a
		// stereo shift will move this sample away from the crop boundary.
		vec2 pixels = turned ? view_size().yx : view_size();
		pixels *= vec2(1.0) - video_trim.xy - video_trim.zw;
		inward = 0.5 / max(1.0, horizontal ? pixels.y : pixels.x);
	}
	float across = mod(side, 2.0) < 1.0 ? inward : 1.0 - inward;
	vec2 p = horizontal ? vec2(UV.x, across) : vec2(across, UV.x);
	vec2 shown = aligned_eye_uv(trimmed_uv(p));
	if (depth_enabled && !stereo_sbs) { shown = depth_parallax(shown, mirror_view()); }
	vec2 raw = raw_eye_uv(shown);
	vec2 lo = max(extension_inset, vec2(0.5) / view_size());
	vec2 hi = vec2(1.0) - lo;
	if (any(notEqual(video_trim, vec4(0.0)))) {
		// Shift the sample with the eye, never the limits of the crop.
		vec2 a = raw_eye_uv(mix(video_trim.xy, video_trim.zw, mirror_axes));
		vec2 b = raw_eye_uv(vec2(1.0) - mix(video_trim.zw, video_trim.xy, mirror_axes));
		lo = min(a, b) + vec2(0.5) / view_size();
		hi = max(a, b) - vec2(0.5) / view_size();
	}
	// Only move samples landing in the bars. Preserve the height of the
	// horizon on the sides of a letterboxed video.
	raw = clamp(raw, lo, hi);
	vec2 along = (horizontal != turned) ? vec2(1.0,0.0) : vec2(0.0,1.0);
	vec2 step_uv = along * (0.0006 + 0.013 * t*t);
	vec2 normal = along.yx * (0.0004 + 0.006 * t);
	if (width > 0.0) {
		step_uv = along * (0.0006 + 0.034 * t*t);
		normal = along.yx * (0.0004 + min(width * 0.25, 0.028) * t);
	}
	vec2 span = !stereo_sbs ? vec2(1.0) : (top_bottom ? vec2(1.0,0.5) : vec2(0.5,1.0));
	vec2 start = (vec2(1.0) - span) * float(source_eye());
	if (sharp) {
		// Snap to one source texel after crop, alignment and rotation. A
		// fractional crop must not mix a discarded black pixel into the ray.
		vec2 pixel = floor(raw * view_size()) + vec2(0.5);
		vec2 texel = (start + span * (pixel / view_size())) * color_uv_scale;
		if (layer_lines) {
			// Rows are stored in source order with padding on the shorter axis.
			bool flip = (horizontal ? mirror_axes.y : mirror_axes.x) > 0.5;
			float line = flip ? (horizontal ? 1.0 : 5.0) - side : side;
			float stride = max(view_size().x, view_size().y);
			texel = vec2((horizontal ? pixel.x : pixel.y) / stride,
				(4.0 * float(source_eye()) + line + 0.5) / (stereo_sbs ? 8.0 : 4.0));
		}
		ALBEDO = color_grade(texture(color_texture, texel).rgb, FRAGCOORD.xy);
	} else {
		vec3 sum = vec3(0.0);
		for (int i = -4; i <= 4; i++) {
			float k = float(i);
			vec2 centre = raw + step_uv*k;
			vec2 offset = normal * (mod(k*2.0+2.0,5.0)-2.0);
			vec2 at = clamp(centre + offset, lo, hi);
			vec3 tap = texture(color_texture, (start + span*at) * color_uv_scale).rgb;
			if (width > 0.0) {
				// Stagger the second row across the first to suppress streaks from
				// high-contrast details. This runs only on the small strip texture.
				at = clamp(centre - offset + step_uv * 0.5 + normal * 0.5, lo, hi);
				tap = 0.5 * (tap + texture(color_texture, (start + span*at) * color_uv_scale).rgb);
			}
			sum += tap * (5.0-abs(k));
		}
		ALBEDO = color_grade(sum / 25.0, FRAGCOORD.xy);
	}
}
