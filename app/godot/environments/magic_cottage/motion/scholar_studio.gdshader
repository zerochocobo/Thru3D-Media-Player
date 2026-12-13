shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float t = scene_time;
	if (UV.x > 7.5) {
		float a = UV.y + t*(.93-.048*UV2.y);
		vec3 pivot = vec3(-1.,-.442,-8.25);
		vec3 local = VERTEX - pivot;
		float show = smoothstep(0.,.33,response);
		local.z += max(0.,-local.x)*.38*sin(8.*t+local.x*9.+a);
		vec2 tangent = normalize(vec2(-2.*sin(a),cos(a)));
		VERTEX = pivot + vec3(1.8*cos(a),0.,sin(a))*UV2.x*(1.41-.52*response);
		VERTEX.xz += mat2(tangent, vec2(-tangent.y,tangent.x))*local.xz*show;
		VERTEX.y += local.y;
	} else if (UV.x < 1.5) {
		float wave = sin(t*2.47+UV.y*1.3+UV2.x*4.68);
		float backwash = sin(t*1.92+UV.y*3.76-UV2.x*2.5);
		VERTEX.x = UV.y + (VERTEX.x-UV.y)*(.77+.38*wave) + .075*backwash;
		VERTEX.z += .075*wave;
		COLOR.rgb *= 1.0 + activity*(.084*wave+.061*backwash);
	} else if (UV.x < 2.5) {
		float age = mod(t+17.0,51.0);
		float glide = smoothstep(.0,.57,sin(UV.y+t*1.35));
		VERTEX.y += abs(VERTEX.x-UV.y)*mix(-.41,.86*sin(10.0*t+UV.y*3.0),glide);
		VERTEX.y += .47*sin(t*.61+UV.y*.53);
		VERTEX.x += (age-17.0)*1.56;
		VERTEX.xy = vec2(UV.y+(age-17.0)*1.56,UV2.x) + (VERTEX.xy - vec2(UV.y+(age-17.0)*1.56,UV2.x))*smoothstep(0.0,5.0,min(age,51.0-age));
	} else if (UV.x < 4.5) {
		// Waterline is shared by hull and inverted geometry. Rock their upper
		// edges symmetrically without opening a seam at the keel.
		float h = VERTEX.y+.48;
		float sway = sin(t*.23) + .39*sin(t*.67);
		float roll = .021*sin(t*1.39) + .012*sin(t*2.11);
		float x = VERTEX.x-.48;
		VERTEX.xz += vec2(.53,.17)*sway;
		VERTEX.x -= abs(h)*roll;
		VERTEX.y += smoothstep(.0,.22,abs(h))*sign(h)*(.037*sin(t*1.78)+roll*x);
		if (h < .0) {
			VERTEX.x += .093*sin(6.0*h+t*2.8)*smoothstep(.0,.23,-h);
		}
		if (UV.x > 3.5) {
			VERTEX.xz += .21*(VERTEX.xz-vec2(UV.y,UV2.x)-vec2(.53,.17)*sway)*sin(t*3.7+UV.y*4.0);
		}
	} else if (UV.x < 5.5) {
		vec3 arm = VERTEX - vec3(UV.y,UV2);
		float wind = .73*sin(t*1.67 + VERTEX.x*.92) + .27*sin(t*3.7 + VERTEX.z*2.5);
		VERTEX.yz += length(arm)*vec2(.083,.157)*wind*activity;
		COLOR.rgb *= 1.0 + wind*.076*activity;
	} else {
		vec2 center = vec2(UV.y,UV2.x);
		float age = mod(t+UV2.y, 19.0);
		float fall = clamp(age/5.25,0.0,1.0);
		vec2 v = VERTEX.xz-center;
		if (UV.x < 6.5) {
			float flying = 1.0-smoothstep(.85,1.0,fall);
			float spin = UV2.y + fall*15.0;
			float tilt = 1.56*flying*sin(spin*.84);
			v *= activity*smoothstep(.0,.41,age)*(1.0-smoothstep(10.0,15.0,age));
			VERTEX.y += (3.99 + .21*cos(UV2.y))*(1.0-fall) + v.y*sin(tilt);
			VERTEX.xz = center + mat2(vec2(cos(spin),sin(spin)),vec2(-sin(spin),cos(spin)))*vec2(v.x,v.y*cos(tilt));
			VERTEX.x += (.41*sin(spin)+.15*sin(t*4.1)-.42)*flying + max(age-5.25,.0)*.109;
			VERTEX.z += .21*sin(spin)*flying;
		} else {
			float ring = clamp((age-5.25)*.54,0.0,1.0);
			float edge = smoothstep(.0,.275,length(v));
			float width = (1.0-smoothstep(.54,1.,ring))*activity;
			VERTEX.xz = center + normalize(v)*ring*(mix(.30,length(v),width)*edge);
			if (ring >= 1.0) VERTEX.xz = center;
		}
	}
}
