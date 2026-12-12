shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float room_light = 1.0;
uniform int shape = 0;
varying vec3 local;

void vertex() {
	local = VERTEX;
	if (shape == 8) {
		float cycle = INSTANCE_CUSTOM.r * 6.283185;
		float u = UV.x;
		VERTEX.x += .042 * u*u * sin(cycle - 4.55*u);
		VERTEX.y += abs(UV.y)*.024*sin(cycle + UV.y*.37);
	}
}

void fragment() {
	vec3 n = normalize(NORMAL);
	if (dot(n,VIEW)<0.0) { n = -n; }
	float edge = 1.0 - max(dot(n,VIEW),0.0);
	vec3 hue = COLOR.rgb;
	float lightness = 0.72 + 0.32 * dot(n,vec3(-.37,.63,.68));
	float highlight = 0.07 * edge*edge;
	if (shape == 4 || shape == 2 || shape == 9) {
		vec3 reflected = reflect(-VIEW,n);
		float band = dot(reflected,vec3(.80,.28,.36));
		highlight += .5 * (1.0-smoothstep(.0,.24,abs(band-.04)));
		lightness += .32*reflected.y;
		if (shape == 4) {
			float trim = min(abs(local.y+.31),abs(local.y-.55));
			hue = mix(hue,vec3(.93,.55,.22),1.0-smoothstep(.04,.05,trim));
			lightness *= .89 + .11*sin(12.0*local.y+.7);
		}
	} else if (shape == 3) {
		vec2 p = abs(UV-.5);
		float border = max(p.x,p.y);
		float ink = 1.0 - smoothstep(.009,.022,abs(border-.433));
		vec2 row = vec2(UV.x,UV.y*13.);
		float wave = .14*sin(53.*row.x + floor(row.y)*3.1);
		float lines = 1.0-smoothstep(.05,.22,abs(fract(row.y)-.5+wave));
		ink = max(ink,lines * (1.0-smoothstep(.305,.357,border)));
		hue *= vec3(1.,.93,.78)*(1.-.57*ink);
	} else if (shape == 8) {
		// Koi markings stay attached to the unbent skin throughout the tail beat.
		float patch = cos((local.z+.16)*47.0) + .31*sin(104.0*local.x+64.0*local.y);
		float mask = smoothstep(.05,.27,patch + local.y*13.0);
		mask *= (1.-smoothstep(.135,.167,local.z)) * (1.-smoothstep(.05,.064,abs(local.x)));
		mask *= 1.-smoothstep(.058,.073,local.y);
		hue = mix(hue,vec3(.96,.25,.07),mask);
		highlight += .31*pow(max(dot(n,vec3(-.35,.62,.70)),0.),18.);
	} else if (shape == 7) {
		lightness = .66+.3*abs(n.z)+.1*n.y;
	}
	ALBEDO = (hue*lightness + vec3(1.,.92,.81)*highlight) * room_light;
}
