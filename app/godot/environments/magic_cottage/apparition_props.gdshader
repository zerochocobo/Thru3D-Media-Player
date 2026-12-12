shader_type spatial;
render_mode cull_disabled, unshaded, shadows_disabled, fog_disabled;
uniform float room_light = 1.0;
uniform float age = 0.0;
uniform int subject = 0;

varying float phase;
varying vec3 local_pos;

void vertex() {
	phase = INSTANCE_CUSTOM.x * 6.2831853;
	local_pos = VERTEX;
	// Hinged flight surfaces with a delayed downstroke at the outer primaries. UV.y
	// marks moving tissue only, so shells, beaks and bodies keep their shape.
	if (UV.y > 0.0) {
		float hinge = subject == 0 ? .009 : .045;
		float span = max(abs(VERTEX.x) - hinge, 0.);
		float f = subject == 0 ? 15.9 : subject == 3 ? 10.7 : subject == 4 ? 23.0 : 7.55;
		float beat = age*f + phase - 1.1*span - 2.1*VERTEX.z;
		float stroke = sin(beat)+.13*sin(beat*2.-.5);
		float swing = subject == 0 ? .31+.92*stroke : subject == 4 ? .51*stroke : .056+.62*stroke;
		float a = swing * UV.y * sign(VERTEX.x);
		float y = subject == 0 ? 0. : .032;
		mat2 lift = mat2(vec2(cos(a),sin(a)),vec2(-sin(a),cos(a)));
		vec2 axis = vec2(sign(VERTEX.x)*hinge,y);
		VERTEX.xy = axis + lift * (VERTEX.xy-axis);
		VERTEX.z += .067*span*cos(beat);
		NORMAL.xy = lift * NORMAL.xy;
	}
	if (subject == 1 && VERTEX.y < -.22) {
		VERTEX.xz += (-VERTEX.y-.22)*vec2(.22*sin(age*3.1+phase),.16*cos(age*3.6+phase));
	}
	if (subject == 6) {
		VERTEX.z += .075*sin(VERTEX.x*5.+phase+age*2.7);
	}
}

float stripe(float dist, float width) {
	float pixel = clamp(fwidth(dist),.002,.042);
	return 1.-smoothstep(width,width+pixel,abs(dist));
}

vec3 moth_wing(vec2 uv, vec3 silk) {
	float x = uv.x;
	float t = uv.y;
	float rim = min(min(x,1.-x),min(t,1.-t));
	float vein = abs(fract((x+.042*sin(5.*t+x*3.))*6.)-.5);
	float scallop = .09+.035*cos(x*37.);
	float edge = smoothstep(.0,.056,rim-.014);
	vec3 dye = mix(vec3(.32,.115,.066),silk,edge);
	dye *= 1.-.31*stripe(vein,.019);
	dye += vec3(.39,.28,.115)*stripe(rim-scallop,.009);
	float eye = length((uv-vec2(.53,.696))*vec2(.80,1.39));
	dye = mix(dye,vec3(1.,.88,.45),1.-smoothstep(.166,.179,eye));
	dye = mix(dye,vec3(.24,.075,.09),1.-smoothstep(.126,.143,eye));
	dye = mix(dye,vec3(.22,.83,.78),1.-smoothstep(.052,.089,eye));
	return dye;
}

vec3 lattice(vec2 uv) {
	// A pointed arch, teal enamel corners, leaded diamonds and a star in each window.
	vec2 p = (uv-.5)*vec2(1.,1.72);
	vec2 r = abs(p);
	float frame = max(r.x-.441,r.y+.72*r.x*r.x-.776);
	float pane = 1.-smoothstep(-.018,.0,frame);
	float veins = max(stripe(abs(p.x+.65*p.y)-.44,.009),stripe(abs(p.x-.65*p.y)-.44,.009));
	float diamond = r.x + .64*r.y;
	float fire = .91+.042*sin(age*6.7+phase)+.043*cos(age*4.47+phase*5.);
	vec3 amber = mix(vec3(1.,.415,.084),vec3(1.18,1.04,.68),1.-smoothstep(.0,.80,length(p)));
	vec3 glass = mix(amber,vec3(.96,.23,.085),.59*smoothstep(.44,.47,diamond));
	glass *= fire*(1.-.67*veins);
	glass = mix(glass,vec3(.26,.104,.04),stripe(diamond-.30,.019));
	vec2 w = vec2(r.x,r.y*.74);
	float star = min(max(w.x,w.y),max(abs(w.x+w.y),abs(w.x-w.y))*.707);
	glass = mix(glass,vec3(.04,.42,.44),1.-smoothstep(.128,.14,star));
	glass += stripe(star-.15,.009)*vec3(1.,.68,.31);
	glass += vec3(1.,.87,.39)*exp(-250.*dot(w,w));
	vec3 brass = mix(vec3(.19,.057,.044),vec3(.96,.57,.17),stripe(frame-.024,.012));
	return mix(brass,glass,pane);
}

vec3 manuscript(vec2 uv, vec3 paper) {
	vec2 p=abs(uv-.5);
	float border = max(p.x,p.y);
	float lines = stripe(fract(uv.y*15.+.035*sin(uv.x*48.))-.5,.09);
	float ragged = smoothstep(.31,.34,.54-uv.x*.12-.14*sin(floor(uv.y*15.)*53.));
	float ink = lines*ragged*(1.-smoothstep(.34,.37,border))*(.51+.36*sin(uv.x*67.+uv.y*7.));
	ink += stripe(border-.405,.006);
	float seal = 1.-smoothstep(.067,.079,distance(uv,vec2(.75,.26)));
	return mix(paper*(1.-.75*ink),vec3(.64,.085,.033),seal);
}

void fragment() {
	vec3 n = normalize(NORMAL);
	float key = abs(dot(n,normalize(vec3(-.37,.68,.53))));
	float rim = pow(1.-clamp(abs(dot(n,VIEW)),0.,1.),2.);
	float spec = pow(abs(dot(n,normalize(vec3(.21,.49,.86)))),24.);
	vec3 color = COLOR.rgb;
	if (subject == 0 && UV2.x >= 0.) { color = moth_wing(UV2,color); }
	if (subject == 1 && UV2.x >= 0.) { color = lattice(UV2); }
	if (subject == 4 && UV2.x >= 0.) {
		float veins = stripe(fract((UV2.x+.093*sin(UV2.y*5.0))*6.)-.5,.019);
		float rim_glint = stripe(abs(UV2.x-.5)-.357,.015);
		color *= 1.-.21*veins;
		color += vec3(.19,.23,.13)*(rim_glint+.53*stripe(UV2.y-.79,.012));
	}
	if (subject == 5 && UV2.x >= 0.) {
		float barb = cos((UV2.y-.086*abs(UV2.x-.5))*110.);
		float scale = 1.-smoothstep(.22,.51,fwidth(UV2.y)*17.5);
		color += vec3(.085,.132,.17)*(.51*barb*scale+stripe(UV2.x-.5,.015));
	}
	if (subject == 6) { color = manuscript(UV2,color); }
	vec3 lit = color*(.56+.49*key);
	lit += (subject >= 3 ? vec3(.36,.68,1.) : vec3(1.,.72,.34))*(.23*rim+.39*spec);
	if (subject == 7) {
		lit += vec3(.65,.9,1.)*stripe(local_pos.y+.39+.38*sin(phase+age*2.2),.019)*.45;
	}
	ALBEDO = mix(lit,color,UV.x)*room_light;
}
