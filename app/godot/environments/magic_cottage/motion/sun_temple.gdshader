shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		// Ibises cross the river between glides. Fold away below the distant palms.
		float phase = mod(t + 18.0, 67.0);
		float wing = abs(VERTEX.x - UV.y);
		float beat = smoothstep(.0, .52, sin(t*.86 + UV.y));
		VERTEX.y += wing * mix(.12, .8*sin(t*8.4 - UV.y*3.2), beat) + .33*sin(t*.62+UV.y);
		VERTEX.y -= 10.0 * (1.0 - smoothstep(.0, 6.0, min(phase, 67.0-phase)));
		VERTEX.x -= (phase-18.0) * 1.13;
	} else if (UV.x < 2.5) {
		float wave = sin(UV2.x*3.2 - t*2.5 + UV.y*1.7);
		VERTEX.x = UV.y + (VERTEX.x-UV.y)*(.77+.43*wave) + .12*sin(UV2.x-t*.94);
		COLOR.rgb *= 1.0 + .17*wave*activity;
	} else if (UV.x < 3.5) {
		float weight = length(VERTEX.xz - vec2(UV.y,UV2.x))/UV2.y;
		float gust = .58*sin(t*1.13 + VERTEX.x*.74) + .42*sin(t*3.34 + VERTEX.z*2.5);
		VERTEX.xy += vec2(.088, .19)*weight*activity*gust;
	} else {
		// Follow one anchor for hull, rigging and reflection. Only the cloth billows.
		float origin = UV.y;
		float drift = sin(t*.078 + origin);
		float bob = .042*sin(t*1.65 + origin);
		float x = VERTEX.x - origin;
		if (UV.x < 6.5) {
			VERTEX.y += (bob + x*.023*sin(t*1.3 + UV2.x)) * smoothstep(-.79,-.55,VERTEX.y);
			if (UV.x > 4.5 && UV.x < 5.5) {
				vec2 p = vec2(x,VERTEX.y+.79)/UV2.y;
				float s = (p.x*2.63 - .95*(p.y-.27));
				float weight = clamp(abs(s)*.7,0.0,1.0)*smoothstep(.28,1.78,p.y)*(1.0-smoothstep(2.0,3.55,p.y));
				float breeze = sin(2.17*t+p.x*2.3+origin);
				VERTEX.z += weight*(.18+.08*breeze*activity);
				COLOR.rgb *= 1.0+weight*(.10+.05*breeze);
			} else if (UV.x > 5.5) {
				VERTEX.y += (VERTEX.x-UV2.y)*.14*sin(t*6.1+origin);
			}
		} else {
			VERTEX.x += .17*sin(UV2.y*1.6+t*2.8);
			COLOR.rgb *= 1.0 + .11*activity*sin(UV2.y*.86+t*3.0);
		}
		VERTEX.x += (abs(origin)<3.0 ? 2.4 : .9)*drift;
		VERTEX.z += .35*sin(t*.15 + UV2.x);
	}
}
