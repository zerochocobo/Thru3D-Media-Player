shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform float room_light = 1.0;
uniform float age = 0.0;
varying float phase;
void vertex() {
	phase = MODEL_MATRIX[3].z;
	float x = UV.x*10.+age*.51+phase;
	float fold = sin(x+.48*sin(x*1.64-age*.7));
	VERTEX.z += .57*fold+.21*sin(UV.x*28.-age*.54+phase);
	VERTEX.y += .27*fold+.26*sin(UV.x*5.+phase)+.065*sin(UV.x*24.+age*.71);
}
void fragment() {
	float x = UV.x*16.+phase+.56*sin(age*.63);
	float across = x+.28*sin(x*1.71+age*.61)-.084*sin(x*4.3-age*.53);
	float altitude = .862-UV.y+.057*sin(x*2.4+age*.48)+.03*sin(across*6.+age*1.14);
	float fringe = smoothstep(-.058,.018,altitude);
	float ribbon = exp(-abs(altitude)*16.);
	float column = smoothstep(.0,.97,.5+.5*sin(across*18.+sin(x*3.1-age)));
	float silk = .29+.40*column+.31*(.5+.5*sin(across*42.+age*.28));
	float beam = fringe*exp(-max(altitude,0.)*3.5)*silk;
	float folds = .71+.29*sin(x*2.3-age*.56);
	float edge = smoothstep(0.,.22,min(UV.x,1.-UV.x))*smoothstep(.0,.21,UV.y)*smoothstep(.0,.10,1.-UV.y);
	float envelope = smoothstep(.10,2.35,age)*(1.-smoothstep(5.5,8.,age));
	vec3 tint = mix(vec3(.068,.89,.56),vec3(.12,.56,.93),.5+.5*sin(x*.57-age*.33));
	tint = mix(tint,vec3(.51,.15,.86),smoothstep(.09,.61,altitude));
	tint += vec3(.21,.27,.21)*ribbon;
	ALBEDO = tint * room_light;
	ALPHA = envelope*edge*folds*(beam*.85+ribbon*.52+.048*silk);
}
