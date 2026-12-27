shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D belts : source_color, repeat_enable, filter_linear_mipmap;
uniform vec3 observer;
uniform float cycle;
varying float drift;
varying vec3 radial;
void vertex() {
	radial=VERTEX/119.;
	drift=cycle/TAU;
}
void fragment() {
	vec3 n=normalize(radial);
	float edge=1.-clamp(dot(n,normalize(observer-n)),0.,1.);
	float solar=dot(n,vec3(-.74,.45,-.50));
	float shade=smoothstep(-.28,.52,solar);
	vec3 gas=texture(belts,vec2(UV.x-drift,UV.y)).rgb;
	gas=(gas-.55)*1.72+.55;
	vec3 shadow=vec3(.034,.067,.13)+gas*vec3(.135,.154,.235);
	vec3 lit=gas*vec3(1.14,1.07,.99)+vec3(.06,.035,.12);
	vec3 limb=mix(vec3(.17,.25,.44),vec3(.99,.84,.88),shade);
	ALBEDO=mix(mix(shadow,lit,shade),limb,edge*edge*.9)+.15*shade*edge;
}
