shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float time = scene_time;
	float id = UV.x;
	float seed = UV.y;
	// Height is unsigned so the submerged image follows its source exactly.
	float height = abs(VERTEX.y + 0.46);
	if (id < 1.5) {
		// Crests accelerate down the cascade, pinned at the rock lip and the pool.
		float wave = time * 5.3 + sqrt(height + 0.28) * 6.4 + seed;
		float sweep = sin(wave);
		float bend = smoothstep(0.0, 0.69, height) * (1.0 - smoothstep(3.1, 4.2, height));
		VERTEX.x += 0.047 * sweep * bend * activity;
		COLOR.rgb *= 1.0 + (0.24 * sweep + 0.10 * sin(1.54 * wave)) * activity;
	} else if (id < 2.5) {
		// Foam rises and falls in short ballistic arcs.
		float t = fract(time * (0.98 + 0.28 * seed) + seed);
		float bounce = 4.0 * t * (1.0 - t);
		VERTEX.y += (bounce - 1.0) * (UV2.x + 0.46) * activity;
		COLOR.rgb *= 0.86 + 0.14 * bounce * activity;
	} else if (id < 3.5) {
		// Drops fall in the light well. Contract each one before it resets overhead.
		float t = fract(time * (0.29 + 0.055 * sin(seed)) + seed);
		float size = smoothstep(0.0, 0.14, t) * (1.0 - smoothstep(0.92, 1.0, t));
		VERTEX.xy = UV2 + (VERTEX.xy - UV2) * size * activity;
		VERTEX.y = VERTEX.y - UV2.y + 11.2 - 11.65 * t * t;
		VERTEX.x += 0.16 * sin(seed + t * 3.0) * activity;
	} else if (id < 4.5) {
		// Each crest keeps its own centre as the breeze stretches the highlight.
		float wave = sin(1.61 * time + seed * 2.17);
		float light = sin(2.37 * time + UV2.y * 7.4 + wave);
		VERTEX.x = UV2.x + (VERTEX.x - UV2.x) * (1.0 + 0.39 * wave * activity);
		VERTEX.z += 0.14 * wave * activity;
		COLOR.rgb *= 0.79 + activity * (0.25 * light + 0.16 * wave);
	} else if (id < 5.5) {
		// Four outward travelling ellipses cross the pool at the foot of the falls.
		float t = fract(0.25 * time + seed * 0.25);
		vec2 delta = VERTEX.xz - UV2;
		float radius = 0.90 + 0.25 * seed;
		float width = length(delta * vec2(1.0, 1.49254)) / radius;
		float crest = smoothstep(0.0, 0.17, t) * (1.0 - smoothstep(0.55, 1.0, t));
		delta *= (0.69 + t * 1.64) / radius;
		VERTEX.xz = UV2 + delta * mix(1.0 / max(width, 0.9), 1.0, crest * activity);
		COLOR.rgb *= 0.63 + 0.37 * crest * activity;
	} else {
		// A moving blue-green caustic along the line where the pillars meet the water.
		float wave = sin(1.73 * time + dot(VERTEX.xz, vec2(2.3, 1.34)) + 9.0 * height);
		float wet = 1.0 - smoothstep(0.07, 0.25, height);
		COLOR.rgb *= vec3(1.0) + vec3(0.11, 0.27, 0.23) * (wave - 0.35) * wet * activity;
	}
}
