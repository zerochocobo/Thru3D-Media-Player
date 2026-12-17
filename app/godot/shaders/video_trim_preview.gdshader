shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec4 margins;
uniform int selected_edge;

void vertex() {
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	POSITION.z += 0.000002 * POSITION.w;
}

void fragment() {
	vec4 d = vec4(UV, vec2(1.0) - UV) - margins;
	vec4 px = d / max(vec4(fwidth(UV), fwidth(UV)), vec4(0.00001));
	float nearest = min(min(px.x, px.y), min(px.z, px.w));
	bool active_edge = abs(px[selected_edge]) < 2.5;
	bool rim = nearest > -1.0 && nearest < (active_edge ? 2.5 : 1.0);
	ALBEDO = rim ? (active_edge ? vec3(0.12, 0.84, 0.94) : vec3(0.94)) : vec3(0.0);
	ALPHA = rim ? 0.97 : (nearest < 0.0 ? 0.50 : 0.0);
}
