shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D veil : repeat_enable, filter_linear_mipmap;
uniform float cycle;
varying vec2 streak;
void vertex(){
	streak=vec2(UV.x*.145,UV.y*.49-cycle*109./TAU);
}
void fragment() {
	float density=texture(veil,streak).b;
	float banks=smoothstep(0.,.25,min(UV.x,1.-UV.x));
	float upper=smoothstep(.0,.09,UV.y);
	float lower=smoothstep(.0,.37,1.-UV.y);
	float ribbons=.30+.46*smoothstep(.25,.38,UV.x)+.20*step(.73,UV.x);
	ALBEDO=vec3(.71,.72,1.);
	ALPHA=banks*upper*lower*(.16+density*(.23+.53*ribbons));
}
