shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D veil : repeat_enable, filter_linear_mipmap;
uniform float cycle;
varying vec2 cloud;
varying vec3 haze;
void vertex() {
	cloud=vec2(UV.x*6.+cycle/TAU, UV.y*.75);
	haze=mix(vec3(.42,.50,.71),vec3(.74,.51,.81),.48+.41*cos(UV.x*TAU*5.));
}
void fragment() {
	float mist=texture(veil,cloud).g;
	float opacity=smoothstep(.12,.79,mist+.92*UV.y-.64);
	ALBEDO=haze*(.72+.32*mist);
	ALPHA=opacity*.61*smoothstep(.0,.28,1.-UV.y);
}
