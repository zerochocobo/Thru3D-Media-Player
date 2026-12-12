shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform float room_light = 1.0;
varying flat int profile;
varying flat float phase;
varying flat vec4 taper;

void vertex() {
	profile = int(INSTANCE_CUSTOM.r * 4.0 + 0.5);
	phase = INSTANCE_CUSTOM.g * 6.283185;
	float width = length(MODELVIEW_MATRIX[0].xyz);
	if (profile == 2) {
		vec3 side = cross(MODELVIEW_MATRIX[1].xyz,-MODELVIEW_MATRIX[3].xyz);
		float run = length(side)/max(.00001,length(MODELVIEW_MATRIX[3].xyz)*width);
		float padding = min(.55,.27/max(.01,run));
		// Keep the quad rectangular, even at a pointed end. Collapsing its last
		// two vertices skews the centreline and leaves a triangular hole.
		taper = vec4(INSTANCE_CUSTOM.gb,1.0+padding,run);
		MODELVIEW_MATRIX[1].xyz *= taper.z;
		MODELVIEW_MATRIX[0].xyz = side * (width * inversesqrt(max(1e-10, dot(side,side))));
	} else if (profile < 2) {
		MODELVIEW_MATRIX[0].xyz = vec3(width,0.0,0.0);
		MODELVIEW_MATRIX[1].xyz = vec3(0.0,width,0.0);
	}
}

float filament(float d) {
	return 1.0/(1.0+65.0*d*d) * max(0.0,1.0-d*d);
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r2 = dot(p,p);
	float power;
	float white = 0.0;
	if (profile == 2) {
		float y = p.y*taper.z;
		float scale = mix(taper.y,taper.x,clamp(y*.5+.5,0.,1.));
		float cap = max(0.,abs(y)-1.)*taper.w;
		float d = length(vec2(p.x,cap))/max(.0001,scale);
		power = (filament(d) + .16 * max(0.0,1.0-d*d)) * (1.-smoothstep(1.,taper.z,abs(y)));
		white = 0.33 * smoothstep(0.7,1.2,power);
	} else if (profile > 2) {
		float r = sqrt(r2);
		power = filament((r-.8)*5.0);
		if (profile == 4) {
			float a = atan(p.y,p.x+0.0001);
			float turn = 0.5 + 0.5 * cos(a*3.0 + phase*3.0);
			float rune = abs(fract((a-phase)*3.819719)-0.5);
			float tick = (1.0-smoothstep(.035,.11,rune)) * (1.0-smoothstep(.04,.064,abs(r-.71)));
			power += tick + filament((r-.62)*9.0) * (.55+.42*turn);
			power += .37 * filament((r-.49-.048*sin(a*5.0+phase*3.0))*7.0);
			power += max(0.,.62-r) * (.18+.21*turn);
		}
		white = power*.3;
	} else {
		float edge = max(0.0,1.0-r2);
		power = edge*edge / (1.0+12.0*r2);
		if (profile == 1) {
			vec2 s = abs(p);
			float ray = min(s.x,s.y) * (3.0+7.0*max(s.x,s.y));
			power = power + edge*edge*filament(ray);
			white = 0.82 * smoothstep(.63,1.68,power);
		} else {
			power *= .72;
		}
	}
	ALBEDO = mix(COLOR.rgb,vec3(1.0),white) * room_light;
	ALPHA = min(1.0, power * COLOR.a);
}
