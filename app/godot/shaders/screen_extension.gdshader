shader_type spatial;
#include "res://shaders/screen_edge.gdshaderinc"
#include "res://shaders/screen_wrap.gdshaderinc"
#include "res://shaders/engine_dark_levels.gdshaderinc"
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D strips : filter_linear, repeat_disable;
uniform vec2 half_size = vec2(0.889, 0.5);
uniform float reach = 0.6;
uniform float strength = 1.0;
uniform float strip_rows = 16.0;
uniform vec2 edge = vec2(0.0);
uniform float overlay_peak = 0.0;
// The strips hold colours already decoded for a QIYU display (color_grade.gdshaderinc).
uniform bool display_decode = false;
uniform float spread = 0.0;
uniform bool into_glow = false;
varying flat float eye;
varying vec4 peripheral;

// Spread fine, high-contrast details before they become long radial streaks.
// Sample the widest blur row per vertex, not per peripheral pixel.
vec3 broad_strip(vec2 at) {
	vec3 sum = vec3(0.0);
	for (int i = -4; i <= 4; i++) {
		float k = float(i);
		sum += textureLod(strips, at + vec2(k * 0.05, 0.0), 0.0).rgb * (5.0 - abs(k));
	}
	return sum / 25.0;
}

void vertex() {
	eye = float(VIEW_INDEX);
	peripheral = vec4(0.0);
	if (wrap_view.x > 0.0) {
		VERTEX = wrapped_vertex(VERTEX, UV2, UV, half_size);
	}
	if (wrap_view.x > 0.0 || spread > 0.0) {
		float short_side = min(2.0 * half_size.x, 1.0);
		vec2 p = clamp(0.5 + vec2(1.0,-1.0)*UV/(2.0*half_size), vec2(0.0), vec2(1.0));
		float row = eye * 4.0 + 1.0 - 0.5 / strip_rows;
		vec2 h = vec2(p.x, (row + (UV.y < 0.0 ? 1.0 : 0.0)) / 8.0);
		vec2 v = vec2(p.y, (row + (UV.x < 0.0 ? 2.0 : 3.0)) / 8.0);
		vec2 corner = max(abs(UV) - half_size + 0.27 * short_side, vec2(0.0));
		float side = smoothstep(0.0, 1.0, corner.x / (corner.x + corner.y));
		peripheral.rgb = mix(broad_strip(h), broad_strip(v), side);
		float soft_span = (into_glow ? 0.12 : 0.18) * short_side;
		peripheral.a = min(1.0, wrap_view.x) * smoothstep(0.0, soft_span, UV2.x);
		peripheral.a = max(peripheral.a, spread * smoothstep(0.0, 0.65 * short_side, UV2.x));
	}
	POSITION = surround_position(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), overlay_peak > 0.0, PROJECTION_MATRIX);
}

// Smooth between neighbouring columns of the low-resolution strips. Far
// from the picture a thin, bright detail otherwise becomes a long stripe.
vec3 strip_color(vec2 at, vec2 delta) {
	return (texture(strips, at - 1.5 * delta).rgb
		+ texture(strips, at - 0.5 * delta).rgb * 2.0
		+ texture(strips, at + 0.5 * delta).rgb * 2.0
		+ texture(strips, at + 1.5 * delta).rgb) / 6.0;
}

void fragment() {
	vec2 square = abs(UV) - half_size;
	vec2 outside = max(square, vec2(0.0));
	float d = length(outside);
	float opacity = strength;
	float band = 0.0;
	if (edge.y > 0.0) {
		// Follow the normal of the rounded edge, including under the feather.
		vec2 q = square + vec2(edge.x);
		float sd = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - edge.x;
		// If the fade is wider than the corner, blend both strips all the way
		// to the opaque part of the picture instead of switching on a diagonal.
		outside = max(square + vec2(max(edge.x,edge.y)), vec2(0.0));
		if (outside.x + outside.y < 0.00001) {
			outside = square.x > square.y ? vec2(1.0,0.0) : vec2(0.0,1.0);
		}
		band = clamp(1.0 + sd / edge.y, 0.0, 1.0);
		// Keep the join at picture brightness, even with a dim surround.
		// The strength slider takes effect gradually beyond the picture.
		float distance_to_level = min(0.12 * min(2.0 * half_size.x, 1.0), 0.5 * reach);
		float fade = smoothstep(0.0, distance_to_level, d);
		if (overlay_peak > 0.0) {
			// Native layer below the projection. Match the compensated mask.
			float c = feather_coverage(-sd, edge.y);
			opacity = mix(overlay_peak * (1.0 - c), min(overlay_peak, strength), fade);
		} else {
			// The movie or scene aperture already attenuates the inner band.
			opacity = mix(1.0, strength, fade);
		}
	}
	vec2 p = clamp(0.5 + vec2(1.0,-1.0)*UV/(2.0*half_size), vec2(0.0), vec2(1.0));
	float t = clamp(d / reach, 0.0, 1.0);
	float blur = 1.0 - exp(-5.0*t);
	if (edge.y > 0.0) {
		blur = (2.0 * band + blur) / 3.0;
	}
	float row = eye * 4.0 + (0.5 + blur * (strip_rows - 1.0)) / strip_rows;
	vec2 h = vec2(p.x, (row + (UV.y < 0.0 ? 1.0 : 0.0)) / 8.0);
	vec2 v = vec2(p.y, (row + (UV.x < 0.0 ? 2.0 : 3.0)) / 8.0);
	vec2 delta = vec2(edge.y > 0.0 ? 0.010 * blur * blur : 0.005 * blur, 0.0);
	if (outside.x <= 0.0 || outside.y <= 0.0) {
		ALBEDO = strip_color(outside.x > outside.y ? v : h, delta);
	} else {
		float side = outside.x / (outside.x + outside.y);
		ALBEDO = mix(strip_color(h, delta), strip_color(v, delta), smoothstep(0.0, 1.0, side));
	}
	ALBEDO = mix(ALBEDO, peripheral.rgb, peripheral.a);
	if (into_glow) {
		// The diffuse halo underneath already carries the brightness and
		// distance falloff. Crossfade into it exactly once.
		float coverage = overlay_peak > 0.0 ? overlay_peak : 1.0;
		ALPHA = coverage * (1.0 - smoothstep(0.0, reach, d));
	} else {
		float falloff = edge.y > 0.0 ? t * smoothstep(0.0, 0.25, t) : t;
		ALPHA = opacity * (1.0 - smoothstep(0.0, 1.0, t)) * (0.68 + 0.32 * exp(-5.0*falloff));
	}
	// Match the existing colour at the seam. The outer falloff and the
	// eye-buffer movie still blend entirely within the projection.
	float rgb_weight = ALPHA;
	if (overlay_peak > 0.0 && d <= 0.0) {
		rgb_weight = overlay_peak * layer_feather_rgb(ALPHA / overlay_peak);
	}
	ALBEDO *= rgb_weight;
	if (display_decode) { ALBEDO = keep_dark_levels(ALBEDO); }
}
