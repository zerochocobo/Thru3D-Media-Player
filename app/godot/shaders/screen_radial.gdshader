shader_type spatial;
#include "res://shaders/screen_edge.gdshaderinc"
#include "res://shaders/screen_wrap.gdshaderinc"
#include "res://shaders/engine_dark_levels.gdshaderinc"
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

// One unfiltered row per edge, four rows per eye.
uniform sampler2D strips : filter_nearest, repeat_disable;
uniform vec2 half_size = vec2(0.889, 0.5);
uniform float reach = 0.6;
uniform float strength = 1.0;
uniform vec2 edge = vec2(0.0);
uniform float overlay_peak = 0.0;
// The strips hold colours already decoded for a QIYU display (color_grade.gdshaderinc).
uniform bool display_decode = false;
varying flat float eye;
varying vec2 bearing;
varying float floor_column;

void vertex() {
	eye = float(VIEW_INDEX);
	bearing = UV;
	floor_column = UV.x;
	if (UV2.x > 0.0) {
		// Recover the original point on the rectangular rim from wrap_ring.
		float distance_out = max(abs(UV.x) - half_size.x, abs(UV.y) - half_size.y);
		vec2 rim = UV * half_size / (half_size + distance_out);
		vec3 anchor = VERTEX;
		VERTEX = wrapped_vertex(anchor, UV2, UV, half_size);
		// Even at zero wrap, let the bottom edge run towards the viewer.
		// Carry the bottom corners into the sides without splitting the mesh.
		float floor_weight = smoothstep(0.0, 1.0, -rim.y / half_size.y);
		float forward = floor_weight * (1.0 - smoothstep(0.0, 0.5 * PI, wrap_view.x));
		vec3 floor_point = anchor + vec3(0.0, 0.0, UV2.x);
		floor_column = mix(UV.x, rim.x, forward);
		VERTEX = mix(VERTEX, floor_point, forward);

		// Project both sight lines relative to the line to the screen centre.
		// Their change of bearing rotates the original spoke on a curved or
		// wrapped surface. No division by ray.z when looking to the side.
		vec3 viewer = (inverse(MODELVIEW_MATRIX) * vec4(EYE_OFFSET, 1.0)).xyz;
		vec2 a = anchor.xy * viewer.z - viewer.xy * anchor.z;
		vec2 b = VERTEX.xy * viewer.z - viewer.xy * VERTEX.z;
		vec2 turn = vec2(dot(a, b), a.x * b.y - a.y * b.x);
		if (dot(turn, turn) > 1e-12) {
			turn = normalize(turn);
			bearing = mat2(turn, vec2(-turn.y, turn.x)) * rim;
		} else {
			bearing = rim;
		}
	}
	POSITION = surround_position(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), overlay_peak > 0.0, PROJECTION_MATRIX);
}

void fragment() {
	vec2 square = abs(UV) - half_size;
	float d = length(max(square, vec2(0.0)));
	vec2 p = bearing / half_size;
	p /= max(max(abs(p.x), abs(p.y)), 0.00001);
	bool horizontal = abs(p.y) >= abs(p.x);
	bool bottom = horizontal && p.y < 0.0;
	// Keep the floor aligned with the bottom edge. Top and sides fan
	// out along the projected ray, meeting at the same corner texel.
	float along = bottom ? floor_column / half_size.x : (horizontal ? p.x : -p.y);
	float side = horizontal ? (bottom ? 1.0 : 0.0) : (p.x < 0.0 ? 2.0 : 3.0);
	vec2 at = vec2(0.5 + 0.5 * along, (eye * 4.0 + side + 0.5) / 8.0);
	float opacity = strength;
	// Honour an explicitly selected picture border and the compositor mask.
	// No blur or feather is applied to the stretched pixels themselves.
	if (edge.y > 0.0) {
		vec2 q = square + edge.x;
		float sd = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - edge.x;
		float fade = smoothstep(0.0, min(0.12 * min(2.0 * half_size.x, 1.0), 0.5 * reach), d);
		if (overlay_peak > 0.0) {
			float mask = overlay_peak * (1.0 - feather_coverage(-sd, edge.y));
			opacity = mix(mask, min(overlay_peak, strength), fade);
		} else {
			opacity = mix(1.0, strength, fade);
		}
	}
	ALPHA = opacity * (1.0 - smoothstep(0.72 * reach, reach, d));
	float weight = ALPHA;
	if (overlay_peak > 0.0 && d <= 0.0) {
		weight = overlay_peak * layer_feather_rgb(ALPHA / overlay_peak);
	}
	ALBEDO = texture(strips, at).rgb * weight;
	if (display_decode) { ALBEDO = keep_dark_levels(ALBEDO); }
}
