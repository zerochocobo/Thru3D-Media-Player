shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

// Follow the same second sand ridge as crest() in the offline builder.
vec2 ridge(float a) {
	return -19.0 * (1.0 + .065 * sin(4.0 * (a + 1.7))) * vec2(sin(a), cos(a));
}

void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		COLOR.rgb *= 1.0 + .21 * activity * sin(t * (.61 + UV2.x) + UV.y);
	} else if (UV.x < 2.5) {
		float age = clamp(mod(t + UV2.y + 51.0, 62.0), 0.0, 1.0);
		float f = activity * smoothstep(0.0, .19, age) * (1.0 - smoothstep(.50, 1.0, age));
		vec2 p = vec2(UV.y, UV2.x);
		VERTEX.xy = p + (VERTEX.xy - p) * f - vec2(17.0, 6.73) * age;
	} else if (UV.x < 5.5) {
		float heat = sin(t * 4.73 + UV.y) + .58 * sin(t * 9.15 - UV.y);
		if (UV.x < 3.5) {
			COLOR.rgb *= 1.0 + .105 * activity * heat * (1.0 - smoothstep(.0, 1.75, abs(VERTEX.x - UV.y)));
		} else if (UV.x < 4.5) {
			VERTEX.x += VERTEX.y * (.12 + .14 * sin(t*5.8 + UV2.x)) * activity;
			VERTEX.y *= 1.0 + (.13 * heat + .20 * sin(t*7.13 + UV2.x)) * activity;
		} else {
			float age = fract(UV2.x + t * (.47 + .12 * UV2.x));
			float f = 4.0 * age * (1.0 - age);
			VERTEX.y = .35 + age + (VERTEX.y - UV2.x) * f * activity;
			VERTEX.x += age * (.32 + .13 * sin(t*4.0 + UV2.x * 30.0));
		}
	} else {
		float a = mod(UV.y + 1.44 + t*.018, 2.88) - 1.44;
		float u = a + 1.7;
		float height = 19.0 * (.095 + .037*sin(5.0*u) + .024*cos(9.0*u+.7) + .013*sin(14.0*u));
		float step_phase = t*4.0 + 26.0*UV.y;
		float lower = 1.0 - smoothstep(.0, .96, VERTEX.y - UV2.x);
		vec2 offset = VERTEX.xz - ridge(UV.y);
		offset -= vec2(.89,.46) * (.18 * lower * UV2.y * sin(step_phase));
		float c = cos(a-UV.y);
		float s = sin(a-UV.y);
		VERTEX.xz = ridge(a) + mat2(vec2(c,-s),vec2(s,c)) * offset;
		// Sink out of sight on the reverse slope before wrapping the path.
		VERTEX.y += height - .045 - UV2.x - 3.9*smoothstep(.98,1.4,abs(a));
		VERTEX.y += .035*sin(2.0*step_phase) + .14*lower*max(0.0,UV2.y*cos(step_phase));
	}
}
