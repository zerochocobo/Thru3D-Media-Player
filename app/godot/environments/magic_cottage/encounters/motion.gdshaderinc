// The clock is supplied by the room. No dependency on TIME or frame rate.
// pose = (seconds, fraction, path length or leap, rest weight).
uniform vec4 pose;
uniform float energy;
uniform vec3 room_light = vec3(1.0);

vec2 turn(vec2 p, float a) {
	float c = cos(a), s = sin(a);
	return vec2(p.x*c-p.y*s,p.y*c+p.x*s);
}

#include "rare_motion.gdshaderinc"
void vertex() {
	vec3 p = VERTEX;
	float sec = pose.x;
	float t = pose.y;
	float travel = pose.z;
	float rest = pose.w;
	int tag = int(UV.x+.5);
	float a = UV.y, b = UV2.x, c = UV2.y;
	float end_mask = smoothstep(0.,.055,t)*(1.-smoothstep(.945,1.,t));
	if (tag >= 30) {
		animate_rare(tag,p,COLOR,vec3(a,b,c));
	} else if (tag == 1) { // Humpback: caudal wave, pectoral roll, shifting caustic bands.
		float tail = smoothstep(1.15,6.9,-p.x);
		float swing = sin(sec*1.61+.47*p.x);
		p.y += tail*1.04*swing + smoothstep(1.3,3.9,abs(p.z))*.49*sin(sec*1.39+.4*p.z);
		p.z += tail*.35*cos(sec*1.18);
		float stripe = sin(p.x*4.9+p.z*3.38+sec*.92+sin(p.y*3.41+sec));
		COLOR.rgb *= .93+.19*smoothstep(.49,.98,stripe);
		COLOR.rgb += vec3(.006,.046,.063)*(1.-smoothstep(0.,1.5,p.y));
	} else if (tag == 2) { // Arc and fluke of the leaping dolphin.
		p.y += smoothstep(.53,1.63,-p.x)*.29*sin(sec*6.283185+p.x);
	} else if (tag == 3 || tag == 4) { // World-fixed splash relative to the pitched body.
		float dt = mod(sec-.5,3.)-1.5;
		float age = dt-.91*a;
		float life = clamp(age/.56,0.,1.);
		if (tag == 3) {
			p.xz += vec2(cos(b),sin(b))*(.02+life*(.39+.57*c));
			p.y += max(0.,life*(1.-life))*(1.25+2.95*c);
		} else {
			p *= .16+1.56*life;
		}
		p.x += (.91*a-dt)*4.4;
		p.y += -1.427-(2.65-4.9*dt*dt);
		p.xy = turn(p.xy,atan(9.8*dt/4.4));
		COLOR.a *= smoothstep(0.,.08,life)*(1.-smoothstep(.3,1.,life));
	} else if (tag == 5) { // Jellyfish bells pulse before the wave reaches the tentacles.
		float h = (p.y-b)/c;
		float pulse = sec*2.12+a+.94*h;
		p.y += (.16*sin(pulse)+.12*h*cos(pulse))*c;
		p.x += .22*cos(sec*.93+a)+min(h,0.)*.18*sin(pulse);
		p.z += .23*sin(sec*.62+a)+min(h,0.)*.13*cos(pulse);
		COLOR.rgb *= .94+.17*sin(pulse);
	} else if (tag >= 6 && tag <= 8) { // Stag. The hooves move against the ground on contact.
		float step_phase = travel*4.08;
		float rise = .019*(1.-cos(2.*step_phase))*(1.-rest);
		if (tag == 7) {
			float limb = 1.-smoothstep(0.,.94,p.y);
			p.x -= .26*sin(step_phase)*a*limb;
			p.y += .117*max(0.,-cos(step_phase)*a)*limb*(1.-rest);
		}
		if (tag == 8) {
			float neck = smoothstep(1.05,1.61,p.y);
			p.xy = turn(p.xy-vec2(.51,1.04),neck*(.041*sin(sec*3.)-rest*.28))+vec2(.51,1.04);
			p.xz = turn(p.xz-vec2(.52,0.),neck*rest*(.74+.16*sin(sec*2.)))+vec2(.52,0.);
		}
		p.y += rise*smoothstep(.19,.82,p.y);
	} else if (tag >= 9 && tag <= 11) {
		if (tag == 10) {
			// a runs from the haunch to the tip. The plume follows the spring of the body.
			p.xy = turn(p.xy-vec2(-.1,.126),.14*sin(sec*5.15-a*1.2)+travel*.59)+vec2(-.1,.126);
			p.z += .072*sin(sec*6.-a*1.9)*a;
		} else if (tag == 11) {
			p.xz = turn(p.xz,rest*.7);
			p.y += .014*cos(14.4*sec)*rest;
		}
		p.x += travel*p.y*.56;
	} else if (tag == 12) { // Wing hinges and flexible outer primaries.
		float phase = sec*6.65+a;
		float span = p.z-b;
		float arm = max(0.,abs(span)-.072*c);
		float glide = .37+.63*smoothstep(-.4,.58,sin(sec*1.86+a*.37));
		float bend = (.23+.886*sin(phase-arm*.92)*glide)*smoothstep(.0,.127,arm);
		p.z += sign(span)*arm*(cos(bend)-1.);
		p.y += arm*sin(bend)+.097*sin(phase+2.);
	} else if (tag == 13) {
		p.xz = turn(p.xz,sec*21.);
	} else if (tag == 14) {
		p.xy = turn(p.xy-vec2(-5.217,1.016),sec*31.)+vec2(-5.217,1.016);
	} else if (tag == 15) {
		COLOR.a *= .28+.72*smoothstep(.84,.98,sin(sec*5.3+a*.25));
	} else if (tag == 17) {
		p.x += max(0.,-.61-p.y)*.37*sin(sec*.93);
		COLOR.a *= energy;
	} else if (tag == 18) {
		COLOR.rgb *= .86+.12*cos(11.*sec+a)+.06*sin(3.*p.x+sec*7.);
	} else if (tag == 19) {
		float age = (t-a)*14./b;
		p.xy -= vec2(.878,.48)*age*c*1.18;
		COLOR.a *= smoothstep(-.72,-.24,age)*(1.-smoothstep(.06,.56,age));
	} else if (tag == 20) {
		p.x += (t-.5)*14.*a;
		p.y += .145*sin(b+sec*2.65+p.x);
		COLOR.a *= energy;
	} else if (tag == 21) {
		p.x += 2.45-4.*t;
		COLOR.a *= energy*(.82+.18*sin(1.4*sec+a));
	} else if (tag == 22) {
		p.x += .57*sin(sec*.54+a)-2.*(t-.5);
		p.y += .32*sin(sec*.71+a)+.31*(t-.5);
		p.z += .11*cos(sec*.81+a);
		COLOR.a *= energy*(.66+.32*sin(sec*2.33+a));
	}
	// Ease in beyond the side windows, out under the sea or behind rock.
	if (tag < 19 && tag != 3 && tag != 4) {
		p *= end_mask;
	}
	VERTEX = p;
}
