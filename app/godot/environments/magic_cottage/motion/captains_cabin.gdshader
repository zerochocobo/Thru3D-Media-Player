shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float kind = UV.x;
	float t = scene_time;
	if (kind < 1.5) {
		// Wavelets share a swell, with shorter ripples breaking up the sun path.
		float swell = sin(UV2.y * 1.31 + UV2.x * 0.56 + t * 1.35);
		float ripple = sin(UV2.x * 4.03 - UV2.y * 2.39 + t * 2.27);
		float lift = (swell * 0.63 + ripple * 0.37) * activity;
		VERTEX.xz += (VERTEX.xz - UV2) * lift * (0.31 + UV.y * 0.28);
		VERTEX.z -= 0.19 * swell * activity;
		VERTEX.y += 0.016 * lift;
		COLOR.rgb *= 1.0 + (0.14 + UV.y * 0.16) * lift;
	} else if (kind < 2.5) {
		// Crests run astern along both arms of the wake. Keep the wash below fixed.
		float phase = -VERTEX.z * 1.73 - t * 2.3 + UV.y * 0.87;
		float crest = sin(phase + UV2.y * 0.43);
		float froth = sin(phase * 1.65 + VERTEX.x * 4.0);
		float strength = activity * (1.0 - UV2.x * 0.58);
		VERTEX.xz += vec2(UV.y * 0.228, -1.0) * cos(phase) * (0.34 * strength);
		VERTEX.y += (0.031 * crest + 0.017 * froth) * strength;
		COLOR.rgb *= 1.0 + (0.17 * crest + 0.06 * froth) * strength;
	} else if (kind < 5.5) {
		// Hull, rig and reflection share the same course. Pitch about the waterline.
		vec2 along = vec2(cos(UV.y), -sin(UV.y));
		vec2 local = VERTEX.xz - UV2;
		float drift = sin(t * 0.16 + UV2.x) * 0.72;
		float sea = t * 1.17 + UV2.y;
		VERTEX.xz += along * (drift * activity);
		if (kind < 4.5) {
			float pitch = sin(sea) * 0.017;
			float height = VERTEX.y + 1.48;
			VERTEX.xz -= along * (pitch * height * activity);
			VERTEX.y += (dot(local, along) * pitch + 0.047 * cos(sea)) * activity;
			if (kind > 3.5) {
				// Existing sail camber vanishes at both vertical edges.
				vec2 across = vec2(-along.y, along.x);
				float camber = dot(local, across);
				float gust = sin(sea - height * 0.83) + 0.32 * sin(t * 2.41 - height);
				float billow = gust * camber * activity;
				VERTEX.xz += across * (0.33 * billow);
				COLOR.rgb *= 1.0 + 0.19 * billow;
			}
		} else {
			float ripple = sin(dot(local, vec2(2.41, 4.0)) + sea * 1.57);
			VERTEX.z += 0.16 * ripple * activity;
			COLOR.rgb *= 1.0 + 0.17 * ripple * activity;
		}
	} else if (kind < 6.5) {
		// Gliding gulls occasionally flap. The two wings meet at UV2.
		float span = length(VERTEX.xz - UV2);
		float orbit = t * 0.21 + UV.y * 2.39;
		float beat = smoothstep(0.42, 0.96, sin(orbit * 3.0)) * sin(t * 9.4 + UV.y);
		VERTEX.xz += vec2(-UV2.y, UV2.x) * (0.135 * sin(orbit) * activity);
		VERTEX.y += (0.21 * cos(orbit * 1.8) + span * (0.55 * beat - 0.13)) * activity;
	} else {
		float sweep = smoothstep(0.86, 1.0, cos(t * 0.49));
		COLOR.rgb *= 1.0 + activity * (sweep * vec3(0.36, 0.48, 0.74) - 0.22);
	}
}
