shader_type spatial;
render_mode unshaded, cull_back, fog_disabled;
#include "common.gdshaderinc"

// Local Y of the flame bed and the tallest tongue, measured from the bed.
uniform vec2 flame_profile = vec2(-1.3335, 0.53);

void vertex() {
	float t = scene_time;
	vec2 p = VERTEX.xz;
	float draft = sin(3.74 * t + dot(p, vec2(2.3, 3.7)));
	// Both ember surfaces also contain dark lumps of charcoal. Keep those fixed.
	if (COLOR.r < 0.4) {
		float glow = sin(2.26 * t + dot(p, vec2(17.5, -11.3)));
		COLOR.rgb *= 1.61 + activity * (0.21 * draft + 0.31 * glow);
	} else {
		float height = max(VERTEX.y - flame_profile.x, 0.0);
		float rise = min(height / flame_profile.y, 1.0);
		float curl = sin(6.48 * t + dot(p, vec2(13.7, -17.3)) - 3.5 * rise);
		float lick = sin(9.27 * t + dot(p, vec2(19.4, 9.6)) - 4.8 * rise);
		float free_tip = height * smoothstep(0.08, 0.54, rise) * activity;
		VERTEX.y += free_tip * response * .49;
		VERTEX.xz += vec2(0.086 * curl + 0.059 * draft, 0.061 * lick - 0.068 * draft) * free_tip;
		VERTEX.y += (0.093 * draft + 0.117 * lick + 0.043 * curl) * free_tip;

		// The temple already has a baked temperature gradient. The tent's four
		// flames and the small saucer lamps have a single colour from base to tip.
		float heat = activity * (0.065 * draft + 0.071 * curl + 0.044 * lick);
		float tip = smoothstep(0.08, 1.0, rise - heat);
		vec3 fire = mix(vec3(1.30, 0.97, 0.43), vec3(0.98, 0.20, 0.024), tip);
		if (flame_profile.y > 0.4) {
			fire = mix(fire, COLOR.rgb * 1.61, 0.58);
		}
		COLOR.rgb = fire * (1.0 + heat);
	}
}
