render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled, specular_disabled, ambient_light_disabled;

uniform highp sampler2D shapes : filter_nearest, repeat_disable;
uniform highp sampler2D colors : filter_nearest, repeat_disable;
uniform highp sampler2D order_data : filter_nearest, repeat_disable;
uniform int point_count = 0;
uniform mat4 splat_transform;
uniform float scene_brightness = 1.0;
uniform float sharp_area = 0.0;
uniform bool sog3 = false;
uniform float tail_floor = 0.0;

// Radius in standard deviations. The compact quadratic has unit peak
// and the same integral as exp(-r²/2) at sqrt(6). Shorten its support
// only under sustained fill pressure, independently of the point budget.
uniform float kernel_radius = 2.4;
// The integral of a * (a + gain * (1 - a)) over the unit disc
// is pi * (2 + gain) / 6. Keep it stable as the support contracts.
// 0 <= gain <= 2 preserves the peak and a monotone falloff.
uniform mediump float kernel_gain = 0.0;
varying flat mediump vec4 v_color;
#ifdef GS_GRID
varying flat mediump float v_gain;
#endif
#ifdef GS_POINTS
varying flat mediump vec3 v_inverse;
varying flat mediump vec2 v_origin;
#else
varying mediump vec2 v_local;
#endif

vec3 srgb_to_linear(vec3 color) {
	return mix(pow((color + 0.055) / 1.055, vec3(2.4)), color / 12.92,
		step(color, vec3(0.04045)));
}

void vertex() {
	POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	v_color = vec4(0.0);
#ifdef GS_GRID
	v_gain = 0.0;
#endif
#ifdef GS_POINTS
	POINT_SIZE = 1.0;
	v_inverse = vec3(0.0);
	v_origin = vec2(0.5);
	int slot = INSTANCE_ID * 128 + VERTEX_ID;
#else
	v_local = vec2(0.0);
	int slot = INSTANCE_ID * 128 + (VERTEX_ID >> 2);
#endif
	if (slot < point_count) {
		highp float encoded = texelFetch(order_data, ivec2(slot & 1023, slot >> 10), 0).r;
		uint packed_id = floatBitsToUint(abs(encoded)) - 1065353216u;
		int id = int(packed_id & 2097151u);
		float growth = 1.0 + float(packed_id >> 21u) * (1.0 / 64.0);
		ivec2 uv = ivec2(id & 511, id >> 9);
		ivec2 cell = ivec2(uv.x * 3, uv.y);
		vec4 a = texelFetch(shapes, cell, 0);
		vec4 b = texelFetch(shapes, cell + ivec2(1, 0), 0);
		vec3 center = a.xyz * 16.0 + b.xyz;
		mat4 mv = VIEW_MATRIX * splat_transform;
		vec4 v = mv * vec4(center, 1.0);
		vec4 clip = PROJECTION_MATRIX * v;
		if (v.z < -0.0001 && clip.w > 0.0) {
			vec4 c = texelFetch(shapes, cell + ivec2(2, 0), 0);
			vec4 rgba = texelFetch(colors, uv, 0);
			vec2 lens = vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1]);
			float inv_z = -1.0 / v.z;
			vec2 focal = (VIEWPORT_SIZE - 1.0) * (0.5 * inv_z) * lens;
			vec2 limit = vec2(1.3) / abs(lens);
			vec2 slope = clamp(v.xy * inv_z, -limit, limit);
			// Project the three axes directly. L*L' is positive semidefinite
			// despite half precision. Keep the screen filter independent of LOD.
			vec3 u = (vec3(1.0, 0.0, slope.x) * mat3(mv)) * focal.x;
			vec3 w = (vec3(0.0, 1.0, slope.y) * mat3(mv)) * focal.y;
			vec3 l0 = vec3(a.w, b.w, c.y);
			vec2 l1 = vec2(c.x, c.z);
			vec3 x = vec3(dot(u, l0), dot(u.yz, l1), u.z * c.w) * growth;
			vec3 y = vec3(dot(w, l0), dot(w.yz, l1), w.z * c.w) * growth;
			vec3 cov = vec3(dot(x, x) + 0.3, dot(x, y), dot(y, y) + 0.3);
			// A SHARP sample represents an area in its original image plane.
			// Its extra footprint follows the local depth and both eye Jacobians.
			float extra = 0.4 * sharp_area * (growth * growth * growth - 1.0) * center.z * center.z;
			cov += extra * vec3(dot(u.xy, u.xy), dot(u.xy, w.xy), dot(w.xy, w.xy));
#ifdef GS_GRID
			float grid_cell = sharp_area * center.z * center.z * (growth * growth * growth);
			float projected = grid_cell * abs(u.x * w.y - u.y * w.x);
			float footprint_sq = max(cov.x, cov.z);
			float crowded = smoothstep(2.5 * projected, 8.0 * projected + 0.01, footprint_sq - 0.3);
			// Density was measured from the source camera. Its overlap
			// no longer holds where parallax exposes the background.
			vec3 ray = v.xyz - mv[3].xyz;
			float facing = dot(ray, v.xyz) * inversesqrt(max(1e-16, dot(ray,ray) * dot(v.xyz,v.xyz)));
			float aligned = smoothstep(0.978, 0.999, facing);
			float redundant = (encoded < 0.0 ? aligned : 0.0) * crowded;
			float compress = 1.0 - 0.78 * redundant;
			cov *= compress;
#endif

			// A triangular square root maps the same unit Gaussian into the
			// ellipse without an eigenvector solve, including the circular case.
			float inv_x = inversesqrt(cov.x);
			float skew = cov.y * inv_x;
			float ry = sqrt(max(0.3, cov.z - skew * skew));
			float opacity = sog3 ? (1.5625 * rgba.a * rgba.a) : rgba.a;
#ifdef GS_GRID
			opacity += opacity * (1.0 - opacity) * crowded;
#endif
#ifdef GS_COMPACT
			float support = kernel_radius;
#ifdef GS_GRID
			// Keep continuous coverage on fine details even when the
			// frame governor has to reduce expensive broad footprints.
			float fine = clamp(1.19 * support, 2.0, 2.4);
			support = mix(fine, support, crowded);
			// Sparse background samples cannot afford further trimming.
			// Keep the governor's emergency support for dense surfaces,
			// even after moving away from the capture axis.
			if (encoded >= 0.0) { support = max(support, 1.70); }
			// Only after the point budget bottoms out. A few very
			// large patches can dominate the entire frame up close.
			if (kernel_radius < 1.70 && point_count >= 2048) {
				float pressure = smoothstep(0.0, 0.60, 1.70 - kernel_radius);
				float large = smoothstep(100.0, 625.0, max(cov.x, cov.z));
				// A distant background may be broad even at the original
				// viewpoint. Limit the extra cut to real close approaches.
				float enlargement_sq = dot(ray, ray) / max(dot(v.xyz, v.xyz), 1e-12);
				float close_up = smoothstep(2.89, 6.25, enlargement_sq);
				support = mix(support, kernel_radius, pressure * large * close_up);
			}
			v_gain = clamp(11.52 / (support * support) - 2.0, 0.0, 2.0);
#endif
			// At the frame budget floor a few nearby splats can still
			// cover most of the display. Protect the small ellipses and
			// shorten only the ones covering many fragments.
			if (support < 1.55) {
#ifdef GS_POINTS
				float footprint = max(cov.x, cov.z);
#else
				float footprint = cov.x * inv_x * ry;
#endif
				float trim;
				if (sharp_area > 0.0) {
					// A sparse grid can have very large ellipses simply
					// because the camera is close. Keep their support if a
					// sample barely covers the area of its source rays.
					float cell = sharp_area * center.z * center.z * (growth * growth * growth);
					cell = max(0.0001, cell * abs(u.x * w.y - u.y * w.x));
					trim = smoothstep(64.0, 400.0, footprint);
					trim *= smoothstep(1.8 * cell, 4.0 * cell, cov.x * inv_x * ry);
				} else {
					trim = smoothstep(9.0, 100.0, footprint);
				}
				support = mix(1.55, support, point_count < 2048 ? 0.0 : trim);
			}
			// Only decimated camera grids need opacity compensation.
			// Keep both 0 and 1 fixed and avoid changing unthinned data.
			if (sharp_area > 0.0) {
				float thinned = min(1.0, (growth - 1.0) * 2.0);
				float restore = clamp((2.2 - support) * 0.58, 0.0, 0.45) * thinned;
				opacity += opacity * (1.0 - opacity) * restore;
				if (support < 1.55) {
					opacity = min(1.0, opacity * (1.0 + (1.55 - support) * 1.6 * thinned));
				}
			}
#endif
#ifdef GS_POINTS
			// One vertex per small splat. POINT_COORD spans a square. Apply
			// the inverse triangular root to keep orientation and anisotropy.
			// Pull a centre outside the clip rectangle onto its edge, then
			// compensate in the fragment to preserve partial eye-edge splats.
			float radius = support * sqrt(max(cov.x, cov.z));
			vec2 screen = clip.xy / clip.w;
			vec2 shifted = clamp(screen, vec2(-0.9999), vec2(0.9999));
			vec2 delta = (screen - shifted) * (0.5 * VIEWPORT_SIZE);
			float edge = max(abs(delta.x), abs(delta.y));
			float diameter = ceil(2.0 * (radius + edge));
			if (edge <= radius) {
				clip.xy = shifted * clip.w;
			} else {
				clip = vec4(2.0, 2.0, 2.0, 1.0);
			}
			POINT_SIZE = diameter;
			v_origin = vec2(0.5) + delta / diameter;
			v_inverse = vec3(inv_x, -skew * inv_x / ry, 1.0 / ry) * (diameter / support);
			float alpha = opacity;
#else
#ifdef GS_COMPACT
			float alpha = opacity;
			float extent = support;
#else
			float alpha = opacity / (1.0 - tail_floor);
			float cutoff = 0.00392 + alpha * tail_floor;
			float extent = sqrt(clamp(2.0 * log(alpha / cutoff), 0.0, 9.0));
#endif
			int corner = VERTEX_ID & 3;
			vec2 coord = vec2((corner == 1 || corner == 2) ? 1.0 : -1.0, corner >= 2 ? 1.0 : -1.0);
			vec2 offset = vec2(coord.x * cov.x * inv_x, coord.x * skew + coord.y * ry) * extent;
			clip.xy += offset * (2.0 / VIEWPORT_SIZE) * clip.w;
#ifdef GS_COMPACT
			v_local = coord;
#else
			v_local = coord * extent;
#endif
#endif
			POSITION = clip;
			vec3 color = OUTPUT_IS_SRGB ? rgba.rgb : srgb_to_linear(rgba.rgb);
			v_color = vec4(color * scene_brightness, alpha);
		}
	}
}

void fragment() {
	ALBEDO = v_color.rgb;
#ifdef GS_COMPACT
#ifdef GS_POINTS
	mediump vec2 uv = vec2(POINT_COORD.x, 1.0 - POINT_COORD.y) - v_origin;
	mediump vec2 local = vec2(uv.x * v_inverse.x, dot(uv, v_inverse.yz));
#else
	mediump vec2 local = v_local;
#endif
	mediump float a = max(0.0, 1.0 - dot(local, local));
#ifdef GS_GRID
	ALPHA = v_color.a * a * mix(a, 1.0, v_gain);
#else
	ALPHA = v_color.a * a * mix(a, 1.0, kernel_gain);
#endif
#else
	ALPHA = max(0.0, v_color.a * (exp(-0.5 * dot(v_local, v_local)) - tail_floor));
#endif
}
