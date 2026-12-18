shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "../vistas/deep_sea/outside.gdshaderinc"
uniform vec3 room_light = vec3(1.);
uniform vec4 passage;
uniform float response;

void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		// Recover the anatomical axes of the model before steering.
		vec3 f = normalize(vec3(.98,.093,-.162));
		vec3 side = normalize(cross(vec3(0.,1.,0.),f));
		vec3 delta = VERTEX - vec3(-1.29,7.92,-21.95);
		vec3 p = vec3(dot(delta,f),dot(delta,cross(f,side)),dot(delta,side));
		// Propulsion travels from shoulders to flukes. The pectorals trim the roll.
		float tail = 1.0-smoothstep(-6.4,1.0,p.x);
		float beat = t*1.55 + p.x*.54;
		p.y += tail*tail*.95*sin(beat) + .18*smoothstep(1.0,2.3,abs(p.z))*sin(t*.84);
		p.z += tail*.37*sin(beat*.5);
		float a = t*.093;
		vec3 centre = vec3(-1.29+11.0*sin(a),7.92+.88*sin(a*2.),-32.15+10.2*cos(a));
		vec3 dir = normalize(vec3(11.0*cos(a),1.76*cos(a*2.),-10.2*sin(a)));
		vec3 fin = normalize(vec3(dir.z,0.,-dir.x));
		VERTEX = centre + dir*p.x + cross(dir,fin)*p.y + fin*p.z;
		COLOR.rgb *= .82+.19*cos(a);
	} else if (UV.x < 2.5) {
		float angle = UV.y;
		float radius = UV2.x;
		vec3 radial = vec3(sin(angle),0.,-cos(angle));
		vec3 tangent = vec3(-radial.z,0.,radial.x);
		vec3 centre = radial*radius + vec3(0.,UV2.y,0.);
		vec3 p = VERTEX-centre;
		float phase = t*(.39+.006*radius)+angle*1.3+radius*.27;
		float along = dot(p,tangent);
		float d = sin(phase);
		float u = cos(phase);
		centre += tangent*(1.96*d) + radial*(.8*u);
		centre.y += .39*sin(phase*1.7+angle)+.13*sin(phase*3.1);
		// Flee the approaching silhouette as a school. A tap also startles the near shoal.
		vec3 away = centre - passage.xyz;
		float startle = passage.w * (1. - smoothstep(3.,17.,length(away)));
		centre += away * (.32*startle) + vec3(d*1.46,1.38*u,0.)*(startle + response);
		vec3 dir = normalize(tangent*(1.96*u)-radial*(.8*d));
		// The authored nose is at negative along, the split tail at positive along.
		VERTEX = centre - dir*along + vec3(0.,p.y,0.) + radial*(max(0.,along)*.28*sin(t*6.+radius));
		COLOR.rgb *= .94 + activity*.16*cos(phase*3.);
	} else {
		// Wrap a whole bubble, never individual rim vertices.
		vec3 centre = vec3(UV.y,UV2);
		float h = mod(centre.y-.45 + t*(.43+.06*sin(centre.x+centre.z)),5.2);
		float size = smoothstep(0.,.41,h)*(1.-smoothstep(4.48,5.2,h));
		VERTEX = centre + (VERTEX-centre)*size;
		VERTEX.y += h + .45 - centre.y;
		VERTEX.x += .12*sin(centre.x+h*2.1);
		COLOR.rgb *= .68+activity*.22*sin(h*1.81);
	}
	sea_pos = VERTEX;
	SEA_PROJECTION;
}

void fragment() {
	float clear = open_water();
	float sun = caustic(sea_pos);
	vec3 base = COLOR.rgb;
	vec3 lit = base+(base+.04)*vec3(.53,.94,1.04)*sun;
	ALBEDO = room_light*peripheral(clear,room_light.y)*outside(lit,clear);
}
