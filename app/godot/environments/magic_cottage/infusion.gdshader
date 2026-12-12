shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform float room_light = 1.;
uniform float failure = 0.;
uniform bool pouring;
uniform vec3 spout;
uniform vec3 soil;
varying float phase;
varying vec2 sheet;
varying flat float spark;

void vertex() {
	float seed = float(INSTANCE_ID);
	spark=mod(seed,4.);
	float r = fract(seed*.618034);
	phase = fract(r+TIME*(pouring ? 2.4 : (.38+.15*fract(seed*.387))));
	vec3 p;
	float span;
	if (pouring) {
		// From the actual lip, initially level, falling faster near the soil.
		vec3 control = mix(vec3(soil.x,spout.y,soil.z),spout,.35);
		p=mix(mix(spout,control,phase),mix(control,soil,phase),phase);
		p.x+=.006*sin(9.*TIME+phase*6.);
		span=.023+.011*phase;
	} else {
		float a = seed*4.79 + phase*2. + TIME*.43;
		p=vec3(cos(a),0.,sin(a))*(.04+.16*fract(seed*.237)+.15*phase*failure);
		p.y=phase*(.51+failure*1.13);
		p.x+=sin(TIME*1.18+phase*5.+seed)*.076*phase;
		span=mix(.088,.32,phase)*(1.+.98*failure);
		if (mod(seed,4.)==0.) span=.026+.01*r;
	}
	// Centre in real 3D, soft sprite in each eye. Include the room scale.
	sheet = UV*2.-1.;
	vec3 pos = (MODELVIEW_MATRIX*vec4(p,1.)).xyz;
	pos.xy += VERTEX.xy*span*length(MODEL_MATRIX[0].xyz);
	POSITION = PROJECTION_MATRIX*vec4(pos,1.);
}

void fragment() {
	float d=dot(sheet,sheet);
	float opacity;
	vec3 color;
	if (pouring) {
		float shine=1.-smoothstep(.035,.20,length(sheet+vec2(.27)));
		opacity=.85*(1.-smoothstep(.47,1.,d));
		color=mix(vec3(.24,.73,.9),vec3(.97,1.,1.),shine+.40*d);
	} else {
		float fog=pow(max(0.,1.-d),2.);
		float glow=exp(-6.*d)*(1.-smoothstep(.82,1.,d));
		float edge=smoothstep(0.,.13,phase)*(1.-smoothstep(.39,1.,phase));
		opacity=(spark==0. ? glow : (.20+.40*failure)*fog)*edge;
		color=mix(vec3(.47,1.,.84),vec3(.27,.18,.31),failure);
	}
	ALBEDO=color*room_light;
	ALPHA=opacity;
}
