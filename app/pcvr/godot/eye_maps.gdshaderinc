// Edge stretching where the page or still is drawn: two near maps side by side, the left eye's first
// (quest::photo_eye_map). The search is depth_parallax's in shaders/video_rvm_pair.gdshader.

// A still's map is square, so two of them are 2:1. A moving picture still has one map, never of that shape.
bool two_maps(sampler2D maps) {
	ivec2 size = textureSize(maps, 0);
	return size.x == 2 * size.y;
}

// For what only asks how near a place is, whichever eye.
vec4 either_near(sampler2D maps, vec2 p) {
	return textureLod(maps, two_maps(maps) ? vec2(p.x * 0.5, p.y) : p, 0.0);
}

float eye_near(sampler2D maps, vec4 rect, vec2 uv, int view) {
	vec2 half_texel = vec2(0.5) / (vec2(textureSize(maps, 0)) * vec2(0.5, 1.0));
	vec2 p = clamp(rect.xy + uv * rect.zw, rect.xy + half_texel, rect.xy + rect.zw - half_texel);
	return textureLod(maps, vec2((p.x + float(view)) * 0.5, p.y), 0.0).r;
}

// The place whose own parallax lands at shown. axis: across the picture the way the eyes separate, one unit
// being its width as it stands. half_shift: one eye's share of the parallax, in that unit.
vec2 eye_source(sampler2D maps, vec4 rect, vec2 shown, vec2 axis, int view, float half_shift, float plane) {
	float side = view == 0 ? 1.0 : -1.0;
	vec2 size = vec2(textureSize(maps, 0)) * vec2(0.5, 1.0);
	vec2 origin = shown - side * (1.0 - plane) * half_shift * axis;
	vec2 along = axis * rect.zw * size;
	vec2 start = (rect.xy + origin * rect.zw) * size - vec2(0.5);
	bool across = abs(along.x) >= abs(along.y);
	float columns = across ? along.x : along.y;
	float first = across ? start.x : start.y;
	float next = 1.0 - fract(side * columns > 0.0 ? first : -first);
	columns = max(abs(columns), 0.001);
	float span = half_shift * columns;
	float t0 = 0.0;
	float t = 0.0;
	float g0 = eye_near(maps, rect, origin, view) - 1.0;
	if (g0 < 0.0 && span > 0.001) {
		t = span;
		for (int i = 0; i < 48; i++) {
			float t1 = min(next + float(i), span);
			float g1 = eye_near(maps, rect, origin + side * t1 / columns * axis, view) - (1.0 - t1 / span);
			if (g1 >= 0.0 || t1 >= span) { t = t0 + (t1 - t0) * clamp(-g0 / max(g1 - g0, 0.00001), 0.0, 1.0); break; }
			t0 = t1;
			g0 = g1;
		}
	}
	return origin + side * t / columns * axis;
}
