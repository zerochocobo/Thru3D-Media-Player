shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform float cycle;
// Start phase in the sky's 480 s cycle, first spare ribbon and direction.
uniform vec3 shower = vec3(-1.,0.,0.);
uniform vec3 accent : source_color;
varying float intensity;
varying flat float reply;

void vertex() {
	float slot = round(VERTEX.z);
	float lane = mod(slot-shower.y,13.);
	float growth = 1.;
	float age = fract(cycle/TAU-slot/13.)*480.;
	float power = smoothstep(.0,.13,age)*(1.-smoothstep(.74,1.52,age));
	float k = age-UV.x*.53;
	float a = VERTEX.x+k*.45;
	float e = VERTEX.y-k*.145-UV.y*.0016;
	reply = 0.;
	if (shower.x>=0. && lane<3.) {
		float elapsed = fract((cycle-shower.x)/TAU)*480.;
		if (elapsed<2.5) {
			reply = 1.;
			float t = (elapsed-.195*lane)*(.55+.036*lane);
			float peak = 1.-.22*lane;
			power = peak*smoothstep(.0,.13,t)*(1.-smoothstep(.74,1.,t));
			// The bright head arcs above the truss. Its smaller
			// companions diverge, leaving the middle of the LED wall clear.
			float path = t-(UV.x-.058)*(.45-.064*lane);
			// Fade the tail without moving one end of a ribbon to the camera.
			growth = smoothstep(-.10,.04,path);
			float x = .414-max(path,-.10)*(.878-.037*lane)-lane*.006;
			float wing = lane<.5 ? 0. : (lane<1.5 ? 1. : -1.);
			float size = .0041+.0033*(1.-smoothstep(.06,.22,UV.x));
			a = x*shower.z;
			e = .796+.025*x-.64*x*x+wing*(.018+.016*path)-UV.y*size*peak;
		}
	}
	VERTEX=power>.0001 ? vec3(sin(a)*cos(e),sin(e),-cos(a)*cos(e))*778. : vec3(0.);
	intensity=power*growth*(1.-UV.x)*(1.-UV.x);
}

void fragment() {
	float d = 1.-abs(UV.y);
	if (reply>.5) {
		float x = (UV.x-.058)*30.;
		float bead = max(0.,1.-x*x-UV.y*UV.y);
		float core = d*d*d*d;
		float value = .21*d+1.08*core+.58*bead*bead;
		vec3 shade = mix(vec3(.55,.73,.98),accent,.63);
		ALBEDO = mix(shade,vec3(.96,.985,1.),max(core*.8,bead));
		ALPHA = min(1.,intensity*value*smoothstep(0.,.052,UV.x));
	} else {
		ALBEDO=vec3(.72,.82,.98);
		ALPHA=intensity*d;
	}
}
