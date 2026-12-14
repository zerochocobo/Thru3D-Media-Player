shader_type spatial;
render_mode unshaded, cull_back, fog_disabled;

// The existing baked light, UVs and single albedo fetch stay in place.
// Work in room coordinates so the pool of light never tracks the eye.
uniform sampler2D detail : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 gain;
uniform vec3 origin;
uniform int kind;
uniform float scene_time;
uniform float activity;
uniform vec3 room_light = vec3(1.0);
uniform vec3 fill = vec3(1.);
uniform float response = 0.;
uniform vec4 passage = vec4(0.);
uniform vec3 daylight = vec3(0.);
uniform vec3 window_tint = vec3(0.);
uniform float solar_angle = 0.;
uniform vec3 panel_origin = vec3(0.,1.75,-4.725);
uniform vec3 panel_axis = vec3(.44,0.,0.);
uniform mat3 spill = mat3(0.);
uniform float miracle = 0.;

void vertex() {
	vec3 p = VERTEX + origin;
	float t = scene_time;
	vec3 bounce;
	if (kind == 12) {
		// Walls and furniture only get slow changes, no clock uploads.
		bounce = vec3(0.);
	} else if (kind < 3) {
		// Refracted sunlight, two currents. Light grows stronger near the water.
		float a = sin(p.x*2.96+p.z*1.61+t*.81);
		float b = sin(p.z*3.72-p.x*1.17-t*1.17+a);
		float crest = max(0.0, 1.0-abs(a+b)*1.75);
		float pool = smoothstep(-1.0, 5.1, -p.z + .76*sin(p.x*1.81+t*.57));
		float strength = kind == 1 ? .44 : .25;
		bounce = vec3(.25,.88,1.0)*strength*pool*(crest*crest + .18*b - .08);
		vec2 under = (p.xz-passage.xz)*vec2(.16,.28);
		if (kind == 1) bounce -= vec3(.55,.53,.48) * passage.w * (1.-smoothstep(.1,1.7,dot(under,under)));
		else bounce += vec3(.29,.55,.82) * response * (.5+.5*cos(length(p.xz)*4.-t*5.));
	} else if (kind == 3) {
		float heat = .62*sin(t*4.27)+.38*sin(t*7.39+1.2);
		vec3 d = p-vec3(-4.57,.78,-2.91);
		bounce = vec3(.49,.23,.085)*(.47+heat)/(1.0+dot(d,d)*2.8);
		bounce += vec3(.61,.28,.07)*response/(1.+dot(d,d));
		float q = p.x+(p.z+5.2)*solar_angle;
		float pane = smoothstep(.03,.15,abs(fract(q/1.8)-.5));
		float fall = 1.-smoothstep(-4.6,2.65,p.z+1.3*p.y);
		bounce += (daylight*(pane-.31)+vec3(.034,.086,.14))*fall;
	} else if (kind == 4) {
		float shadow = sin(1.84*p.x+sin(p.z*1.83+t*.77)+t*.32);
		float edge = sin(3.37*p.z-p.x*2.01+t*.58);
		bounce = vec3(.17,.131,.078)*(smoothstep(.33,1.67,shadow+edge)-.26);
	} else if (kind == 5 || kind == 6 || kind == 7) {
		// Lattice light projected over boards, tatami and columns.
		vec2 q = p.xz - p.y*vec2(.46,1.32);
		float w = .14*sin(t*.16+q.y*.6);
		float bars = smoothstep(.08,.22,abs(fract(q.x*.73+w)-.5));
		float sun = smoothstep(.0,.87,cos(q.x*.56+q.y*.43+w));
		float pass = 1.-smoothstep(0.,4.1,abs(p.x-passage.x*.43));
		bounce = daylight*(bars*sun-.23 + passage.w*pass*.82);
	} else if (kind == 8) {
		float train = mod(t*2.42+17.,72.)-20.;
		float sweep = 1.-smoothstep(.5,4.,abs(train*.42-p.x));
		bounce = vec3(.085,.14,.32)*sweep + vec3(.24,.11,.07)*passage.w;
	} else if (kind == 9) {
		vec2 q = vec2(p.x,p.z)+vec2(1.56,.6)*p.y;
		float wave = sin(q.x*3.8+t*1.3+sin(q.y*3.-t*.88));
		bounce = vec3(.086,.15,.18)*wave;
	} else if (kind == 10) {
		float edge = 1.-smoothstep(1.3,6.,abs(p.x-passage.x*.38));
		bounce = vec3(.08,.21,.32)*sin(.46*p.z+t*.28) - vec3(.49)*edge*passage.w;
	} else {
		bounce = vec3(.31,.123,.046)*(.22*sin(t*3.6+p.x)+response);
	}
	float exposure = clamp(.31-.105*p.z-.039*p.y,0.,1.);
	vec3 light = fill + window_tint*exposure;
	if (kind != 12) {
		float cloud = .61+.39*sin(.084*t+.37*p.x+.29*p.z);
		light += activity*(bounce*fill + daylight*exposure*(cloud-.54)*.39);
	}
	if (kind==7) light += miracle*vec3(.94,.68,.24)/(1.+.27*dot(p.xz,p.xz));
	if (kind==2) light += miracle*vec3(.26,.45,.86)*(.5+.5*cos(3.2*length(p.xz)-t*4.));
	vec3 d = p-panel_origin;
	float side = clamp(dot(d,panel_axis),-1.,1.);
	vec3 weights = vec3(max(-side,0.),1.-abs(side),max(side,0.));
	vec3 film = (spill*weights)/(1.+.075*dot(d,d));
	COLOR.rgb = gain*room_light*(COLOR.rgb*max(light,vec3(.18))+(COLOR.rgb+.14)*film);
}

void fragment() {
	ALBEDO = texture(detail, UV).rgb * COLOR.rgb;
}
