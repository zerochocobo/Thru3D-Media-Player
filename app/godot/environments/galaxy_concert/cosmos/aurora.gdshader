shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D veil : repeat_enable, filter_linear_mipmap;
uniform float cycle;
uniform float layer;
uniform float response;
uniform vec3 accent : source_color;
varying vec2 curtain;
varying float strength;
varying vec3 ribbon;
void vertex(){
	float u=UV.x;
	float a=u*TAU+layer*2.+VERTEX.x*.012;
	float fold=sin(a*1.4+cycle*31.)+.45*cos(a*3.-cycle*43.);
	float surge=sin(a*1.7-cycle*22.);
	VERTEX.y+=fold*9.+surge*4.+response*(1.-UV.y)*18.;
	curtain=vec2(u*.83+.046*fold+cycle/TAU,.15+.58*UV.y+.10*surge);
	float ends=smoothstep(.0,.22,min(u,1.-u));
	strength=ends*max(.16,.58+.33*surge+.15*fold+.49*response);
	ribbon=mix(vec3(.064,.96,.94),vec3(.58,.22,.94),.37+.36*sin(a*1.45+cycle*19.));
	ribbon=mix(ribbon,accent,.76*response);
}
void fragment() {
	float fibre=texture(veil,curtain).r;
	float band=UV.y+.036*fibre;
	float falloff=smoothstep(.0,.78,band)*smoothstep(.0,.25,1.-band);
	float fillet=max(0.,1.-abs(band-.79)*14.);
	ALBEDO=ribbon;
	ALPHA=(.15+.74*fibre)*strength*(falloff*.62+fillet*fillet*.22);
}
