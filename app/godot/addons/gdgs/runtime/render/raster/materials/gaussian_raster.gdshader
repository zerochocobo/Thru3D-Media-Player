// Adapted from ReconWorldLab GDGS (MIT). See res://addons/gdgs/LICENSE.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled, specular_disabled, ambient_light_disabled;

// Four RGBA32F texels per splat: centre, covariance, opacity and base colour.
uniform highp sampler2D splat_core : filter_nearest, repeat_disable;
uniform int core_width = 1;
uniform highp sampler2D order_data : filter_nearest, repeat_disable;
uniform int order_width = 1;
uniform int point_count = 0;
uniform float scene_brightness = 1.0;
uniform mat4 splat_transform;
const int SPLATS_PER_INSTANCE = 128;
const float quad_extent = 3.0;
const float alpha_cutoff = 0.00392;

varying flat vec4 v_color; // rgb + opacity
varying vec2 v_t;          // ellipse-local coordinate in std-dev units

// sRGB -> linear (exact EOTF). SH colours are trained in sRGB space, but on
// Forward+/Mobile this material feeds the scene's linear HDR pipeline, whose
// output encode (linear -> sRGB) must land back on the trained values. Parity
// with srgb_to_linear() in compositor/shaders/gaussian_composite.glsl —
// Compute converts once after blending in sRGB space; here each splat converts
// before the scene's linear blend (same per-splat colour; the blend-space
// difference is inherent to the standard pipeline). PlayCanvas does the same
// per-splat decodeGamma in its gsplatOutput chunk whenever the pipeline is
// linear. Applied in fragment() and skipped when OUTPUT_IS_SRGB (Compatibility
// renders and blends directly in sRGB, matching Compute's accumulation).
vec3 srgb_to_linear(vec3 color) {
	vec3 lower = color / 12.92;
	vec3 higher = pow((color + 0.055) / 1.055, vec3(2.4));
	vec3 cutoff = step(color, vec3(0.04045));
	return mix(higher, lower, cutoff);
}

vec4 fetch_core(int texel) {
	int x = texel % core_width;
	int y = texel / core_width;
	return texelFetch(splat_core, ivec2(x, y), 0);
}

void vertex() {
	// Start culled: NDC (2,2,2) is outside the clip volume, so an unmodified
	// quad is clipped away. The success path at the bottom overwrites POSITION
	// and the varyings; any splat that fails a guard stays culled. (Godot forbids
	// both `return` in vertex() and writing POSITION from a helper, so this is a
	// single nested-guard path.)
	POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	v_color = vec4(0.0);
	v_t = vec2(0.0);

	int local = VERTEX_ID / 4;
	int corner = VERTEX_ID % 4;
	int sorted_pos = INSTANCE_ID * SPLATS_PER_INSTANCE + local;

	if (sorted_pos < point_count) {
		int ox = sorted_pos % order_width;
		int oy = sorted_pos / order_width;
		int sidx = int(texelFetch(order_data, ivec2(ox, oy), 0).r + 0.5);
		int base = sidx * 4;
		vec4 t0 = fetch_core(base + 0); // position.xyz, (pad)
		vec4 t1 = fetch_core(base + 1); // cov xx, xy, xz, yy
		vec4 t2 = fetch_core(base + 2); // cov yz, zz, opacity, (pad)

		vec3 splat_pos = t0.xyz;
		float opacity = t2.z;
		mat3 cov3d = mat3(
			vec3(t1.x, t1.y, t1.z),
			vec3(t1.y, t1.w, t2.x),
			vec3(t1.z, t2.x, t2.y));

		mat4 splat_modelview = VIEW_MATRIX * splat_transform;
		vec4 view_pos = splat_modelview * vec4(splat_pos, 1.0);
		vec4 clip_pos = PROJECTION_MATRIX * view_pos;

		// Godot cameras look down -Z; only splats in front of the camera project.
		bool in_front = (view_pos.z < -0.0001) && (clip_pos.w > 0.0);
		if (in_front) {
			vec2 tan_fov_inv = vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1]);
			vec2 focal = (VIEWPORT_SIZE - 1.0) * 0.5 * tan_fov_inv;
			vec2 tan_fov = 1.0 / abs(tan_fov_inv);
			float depth_inv = -1.0 / view_pos.z;
			focal *= depth_inv;
			vec2 m = clamp(view_pos.xy * depth_inv, -tan_fov * 1.3, tan_fov * 1.3);
			mat3 view_linear = mat3(splat_modelview);
			mat3 jacobian = mat3(
				vec3(focal.x, 0.0, 0.0),
				vec3(0.0, focal.y, 0.0),
				vec3(focal.x * m.x, focal.y * m.y, 0.0));
			mat3 screen_transform = jacobian * view_linear;
			mat3 cov2d_m = screen_transform * cov3d * transpose(screen_transform);
			vec3 cov2d = vec3(cov2d_m[0][0] + 0.3, cov2d_m[0][1], cov2d_m[1][1] + 0.3);

			float det = cov2d.x * cov2d.z - cov2d.y * cov2d.y;
			if (det > 0.0) {
				// eigenvalues of the symmetric 2x2 [[x, y], [y, z]]
				float mid = 0.5 * (cov2d.x + cov2d.z);
				float disc = sqrt(max(0.0, mid * mid - det));
				float lambda1 = mid + disc;
				float lambda2 = max(mid - disc, 0.0);

			// eigenvector for lambda1 (major axis); e2 is perpendicular
			vec2 e1;
			if (abs(cov2d.y) < 1e-6) {
				e1 = (cov2d.x >= cov2d.z) ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
			} else {
				e1 = normalize(vec2(cov2d.y, lambda1 - cov2d.x));
			}
			vec2 e2 = vec2(-e1.y, e1.x);

			// Clip the quad exactly where the Gaussian tail falls below
			// alpha_cutoff: opacity*exp(-t^2/2) < cutoff <=> t > sqrt(2 ln(opacity/cutoff)).
			// fragment() discards that region anyway, so low-opacity splats get
			// proportionally smaller quads (less overdraw from faint floaters)
			// with zero visible truncation. (A pow(opacity, 0.2)-style shrink is
			// NOT safe here: unlike Compute's 16px-tile coverage rounding, the
			// quad edge is exact, and mid-opacity splats would show hard clipped
			// borders well above the discard threshold.)
			float cutoff = max(alpha_cutoff, 1e-6);
			float ext = min(quad_extent, sqrt(2.0 * log(max(opacity, cutoff) / cutoff)));
			float r1 = ext * sqrt(lambda1);
			float r2 = ext * sqrt(lambda2);

			// corner ids: 0=(-,-) 1=(+,-) 2=(+,+) 3=(-,+)
			vec2 corner_sign = vec2(
				(corner == 1 || corner == 2) ? 1.0 : -1.0,
				(corner >= 2) ? 1.0 : -1.0);

			vec2 pixel_offset = corner_sign.x * r1 * e1 + corner_sign.y * r2 * e2;
			vec2 ndc_offset = pixel_offset * 2.0 / VIEWPORT_SIZE;

			vec4 pos = clip_pos;
			pos.xy += ndc_offset * clip_pos.w;
			POSITION = pos;

			// std-dev coordinate at this corner; interpolates across the quad
			v_t = corner_sign * ext;

			v_color = vec4(fetch_core(base + 3).rgb, opacity);
			}
		}
	}
}

void fragment() {
	float power = -0.5 * dot(v_t, v_t);
	float a = v_color.a * exp(power);
	if (a < alpha_cutoff) {
		discard;
	}
	vec3 albedo = v_color.rgb;
	if (!OUTPUT_IS_SRGB) {
		albedo = srgb_to_linear(albedo);
	}
	ALBEDO = albedo * scene_brightness;
	ALPHA = clamp(a, 0.0, 1.0);
}
