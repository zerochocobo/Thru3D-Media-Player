shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D strata : repeat_enable, filter_linear_mipmap;
uniform float cycle;
varying float fire;
varying float eclipse;
void vertex() {
	float a=UV.y*TAU;
	float glint=cos(a-.53-.36*sin(cycle*19.));
	float spot=max(0.,glint);
	spot*=spot;
	spot*=spot;
	spot*=spot;
	fire=spot*spot*spot;
	eclipse=1.-.7*smoothstep(.73,.97,dot(normalize(VERTEX),vec3(.83,0.,.557)));
}
void fragment() {
	vec3 ring=texture(strata,vec2(UV.x,.5)).rgb;
	ALBEDO=(vec3(.38,.41,.63)+ring*.44+vec3(.41,.26,.18)*fire)*eclipse;
	ALPHA=min(.92,ring.b*(.89+.29*fire));
}
