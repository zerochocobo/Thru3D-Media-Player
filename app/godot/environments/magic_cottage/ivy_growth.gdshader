shader_type spatial;
render_mode cull_disabled, unshaded, shadows_disabled, fog_disabled;
uniform float room_light = 1.0;
uniform float height = 0.0;
varying float behind_tip;

void vertex() {
	// Convert the old 4.5 m cue to distance up each pier and around the circular arch.
	// Attached shoots inherit their stem's distance, then open from base to tip.
	float along = UV.x;
	if (along < 0.) {
		float angle = atan(max(0.,VERTEX.y-2.13),max(.001,abs(VERTEX.x)));
		along = (min(VERTEX.y,2.13) + 2.63*angle) / (2.13 + 2.63*1.5707963);
	} else if (UV2.x >= 0.) {
		along += .042*UV2.y + .012*step(.9,UV.y);
	}
	behind_tip = clamp(height/4.5,0.,1.)*1.075 - along;
}

void fragment() {
	if (behind_tip < 0.) discard;
	float wave = 1. - smoothstep(.0,.059,behind_tip);
	float sun = abs(dot(NORMAL,normalize(vec3(-.46,.62,.78))));
	vec3 dye = COLOR.rgb * (.64 + .42*sun);
	if (UV2.x >= 0.) {
		float s = 2.*abs(UV2.x-.5);
		float rib = 1. - smoothstep(.014,.089,s);
		float rim = smoothstep(.81,.99,s);
		if (UV.y < .6) {
			float branch = 1.-smoothstep(.015,.082,abs(fract(6.*UV2.y-1.42*s+.25*s*s)-.5));
			dye += vec3(.44,.49,.17)*(.62*rib+.12*branch*(1.-s)+.13*rim);
		} else {
			dye += vec3(.27,.29,.12)*(rib*.43 + rim*.25 + .55*(1.-UV2.y));
		}
	} else if (UV.y > .7) {
		dye += vec3(.45,.26,.055);
	}
	vec3 shine = vec3(.84,1.,.51)*wave;
	ALBEDO = (dye + shine*max(vec3(0.),vec3(1.)-.89*dye)) * room_light;
}
