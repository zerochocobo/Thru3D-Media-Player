shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		// Only the rim and its spokes rotate. Leave the docking axis inertial.
		vec3 n = normalize(vec3(-.89,.18,.42));
		vec3 c = vec3(8.9,4.6,-21.8);
		vec3 p = VERTEX - c;
		float a = t * .043;
		float cs = cos(a);
		VERTEX = c + p*cs + cross(n,p)*sin(a) + n*dot(p,n)*(1.0-cs);
	} else if (UV.x < 2.5) {
		// Keep the limb fixed. A cloud or a whole city shares its bearing,
		// so it passes below the visible horizon before it wraps.
		float a = mod(UV.y + t*.0065 + 1.16, 2.32) - 1.16 - UV.y;
		vec2 p = VERTEX.xy - vec2(-25.0,-33.0);
		VERTEX.xy += p*(cos(a)-1.0) + vec2(p.y,-p.x)*sin(a);
	} else if (UV.x < 3.5) {
		vec3 c = vec3(-21.4,7.9,-19.7);
		float a = t*.041;
		float s = sin(a);
		float u = cos(a);
		vec3 p = VERTEX - c;
		// Local X follows the tangent to the inclined orbit.
		vec3 f = normalize(vec3(10.4*u,1.65*u,-9.5*s));
		vec3 r = normalize(vec3(-f.z,0.0,f.x));
		vec3 pos = c + vec3(10.4*s,1.65*s,9.5*(u-1.0));
		VERTEX = pos + p.x*f + p.y*cross(r,f) + p.z*r;
		if (UV.y > .01) {
			float pulse = smoothstep(.86,1.0,cos(t*2.23+UV.y));
			COLOR.rgb *= .48 + activity*.72*pulse;
		}
	} else {
		float pulse = smoothstep(.35,1.0,cos(t*1.8+UV.y));
		COLOR.rgb *= .44 + activity*.65*pulse;
	}
}
