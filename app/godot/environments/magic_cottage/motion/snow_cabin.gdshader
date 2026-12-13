shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		// Whole flakes travel together. The cycle seam is below the rail and above the lintel.
		vec2 center = UV2;
		float seed = fract(dot(center, vec2(3.71, 1.29)));
		float fall = fract(UV.y / 5.5 - t * (0.071 + 0.066 * seed));
		float scale = smoothstep(0.0, 0.13, fall) * (0.52 + 0.48 * activity) * smoothstep(.31,.79,weather);
		float gust = sin(t * 0.217 + center.y * 0.12);
		VERTEX.xz = center + (VERTEX.xz - center) * scale;
		VERTEX.x += activity * (0.29 * gust + 0.11 * sin(t * 1.41 + seed * 18.0));
		VERTEX.y = -0.32 + fall * 5.5 + (VERTEX.y - UV.y) * scale;
	} else if (UV.x > 4.5) {
		// A short shower of powder with a splayed, accelerating fall.
		float seed = UV.y;
		float age = clamp(mod(t + 23.0, 31.0) - seed * 0.28, 0.0, 1.0);
		float alive = smoothstep(0.0, 0.08, age) * (1.0 - smoothstep(0.65, 1.0, age));
		VERTEX.x += (0.26 + 0.77 * sin(seed * 21.0)) * age * activity;
		VERTEX.z += age * 0.33;
		VERTEX.y = UV2.x - age * age * UV2.y + (VERTEX.y - UV2.x) * alive * activity;
	} else {
		// Flame tips, seams and reflected streaks share the same heat pulse.
		float heat = 0.62 * sin(t * 4.27) + 0.38 * sin(t * 7.39 + 1.2);
		if (UV.x < 2.5) {
			float height = max(0.0, VERTEX.y - 0.819);
			float tip = height / UV2.x;
			VERTEX.y += height*.28*response;
			COLOR.rgb *= 1. + vec3(.28,.51,.37)*response;
			float wave = sin(t * 6.78 - 3.4 * tip + UV.y);
			float curl = height * activity * (0.084 * wave + 0.047 * heat);
			VERTEX.xz += vec2(curl, -curl);
			VERTEX.y = min(1.47, VERTEX.y + height * activity * (0.09 * heat + 0.16 * wave));
			COLOR.rgb *= 1.0 + activity * (0.08 * heat + 0.09 * wave);
		} else if (UV.x < 3.5) {
			float seed = UV2.x;
			float age = fract(t * (0.37 + seed * 0.54) + 8.7 * seed);
			float spark = smoothstep(0.06, 0.18, age) * (1.0 - smoothstep(0.45, 0.72, age));
			VERTEX.y = 0.91 + 0.65 * age + (VERTEX.y - UV.y) * spark * activity;
			VERTEX.x += age * 0.107 * sin(t * 3.0 + seed * 8.0);
		} else {
			COLOR.rgb *= 1.0 + activity * UV.y * (0.26 * heat + 0.08 * sin(t * 5.8 + VERTEX.x));
		}
	}
}
