shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D dust : source_color, repeat_enable, filter_linear_mipmap;
uniform float cycle;
varying float shimmer;
void vertex() {
	float angle=UV.x*TAU;
	float pulse=sin(7.*angle-9.*cycle+UV.y*3.)+.53*sin(13.*angle+14.*cycle);
	shimmer=.64+.16*pulse;
}
void fragment() {
	ALBEDO=texture(dust,UV).rgb*shimmer;
	ALPHA=1.;
}
