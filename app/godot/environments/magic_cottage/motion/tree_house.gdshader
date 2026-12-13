shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float time = scene_time;
	float id = UV.x;
	if (id < 1.5) {
		// Sample one continuous gust field across every shared edge of a crown.
		float phase = dot(VERTEX.xz, vec2(0.69, 0.28)) - 1.16 * time;
		float sway = sin(phase) + 0.32 * sin(2.3 * phase + VERTEX.z);
		VERTEX += vec3(0.106, 0.037, 0.033) * sway * activity;
		COLOR.rgb *= 1.0 + 0.050 * activity * sway;
	} else if (id < 2.5) {
		// A formation circles the valley. A few strokes alternate with a glide.
		float beat = time * (12.6 + UV2.y * 0.19) + UV2.x;
		float strokes = smoothstep(-0.4, 0.42, sin(time * 1.36 - UV2.y * 0.7));
		float wing = abs(VERTEX.x - UV.y);
		VERTEX.y += (0.25 * sin(time * 0.78 + UV2.x) + 0.83 * wing * strokes * sin(beat)) * activity;
		float angle = time * 0.073;
		float c = cos(angle);
		float s = sin(angle);
		VERTEX.xz = vec2(c * VERTEX.x - s * VERTEX.z, s * VERTEX.x + c * VERTEX.z);
	} else if (id < 3.5) {
		// Contract an opaque core between pulses instead of layering transparent halos.
		float seed = UV.y;
		float phase = time * (0.71 + 0.05 * seed) + seed;
		float flash = smoothstep(0.14, 0.97, sin(phase * 1.58 + 3.0 * seed));
		VERTEX.xy = UV2 + (VERTEX.xy - UV2) * flash * activity;
		VERTEX += vec3(0.36 * sin(phase + seed), 0.20 * cos(phase * 1.52), 0.23 * sin(phase * 0.77)) * activity;
		COLOR.rgb *= 0.67 + 0.33 * flash * activity;
	} else {
		// Lamplight stays inside the mullions.
		float flicker = 0.06 * sin(2.47 * time + UV.y) + 0.03 * sin(5.3 * time - UV.y);
		COLOR.rgb *= 0.91 + flicker * activity;
	}
}
