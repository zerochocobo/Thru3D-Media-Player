shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		// Falling streaks shorten under the eaves and on approach to the water.
		float age = fract(t * (1.05 + 0.58 * UV2.x) + UV2.x * 19.7);
		float streak = smoothstep(0.0, 0.1, age) * (1.0 - smoothstep(0.90, 1.0, age));
		VERTEX.y = 3.45 - age * 3.72 + (VERTEX.y - UV.y) * streak * activity * smoothstep(.39,.83,weather);
		VERTEX.x += (0.5 - age) * (0.18 + 0.10 * sin(t * 0.84 + UV2.y)) * activity;
	} else if (UV.x < 2.5) {
		// Decelerating capillary rings. Return to the colour of the pond at the seam.
		float age = fract(t * (0.51 + 0.36 * UV.y) + UV.y * 11.3);
		VERTEX.xz = mix(UV2, VERTEX.xz, age * (2.0 - age) * smoothstep(.35,.76,weather));
		float contrast = (1.0 - smoothstep(0.23, 0.88, age)) * activity;
		COLOR.rgb = mix(vec3(0.3255, 0.4745, 0.4667), COLOR.rgb, contrast);
	} else if (UV.x < 3.5) {
		COLOR.rgb *= 1.0 + activity * (0.033 * sin(t * 3.91 + UV.y) + 0.025 * sin(t * 1.68));
	} else if (UV.x < 6.5) {
		// A glint descends each successive cup, the drop breaks free, then two waves spread.
		float cycle = fract(t * 0.568 + 0.052 * sin(t * 0.64));
		if (UV.x < 4.5) {
			float arrival = 0.46 - 0.39 * UV.y;
			float wet = 1.0 - smoothstep(0.0, 0.064, abs(cycle - arrival));
			COLOR.rgb += vec3(0.23, 0.29, 0.31) * wet * activity;
		} else if (UV.x < 5.5) {
			float fall = clamp((cycle - 0.47) / 0.09, 0.0, 1.0);
			float size = smoothstep(0.32, 0.47, cycle) * (1.0 - smoothstep(0.56, 0.575, cycle));
			VERTEX.xz = mix(UV2, VERTEX.xz, size);
			VERTEX.y = UV.y - 0.12 * fall * fall + (VERTEX.y - UV.y) * size;
		} else {
			float age = clamp((cycle - 0.56 - UV.y * 0.061) / 0.36, 0.0, 1.0);
			VERTEX.xz = mix(UV2, VERTEX.xz, age * (1.64 - 0.64 * age));
			float contrast = (1.0 - smoothstep(0.22, 0.95, age)) * activity;
			COLOR.rgb = mix(vec3(0.6784, 0.7961, 0.7922), COLOR.rgb, contrast);
		}
	} else {
		// Only the outer needle sprays give to the passing gust. Keep their roots planted.
		float tip = smoothstep(0.33, 1.08, length(VERTEX.xz - vec2(UV.y, UV2.y)));
		float breeze = sin(t * 1.68 - UV.y * 0.65 + UV2.x) + 0.5 * sin(t * 2.46 + UV2.y);
		VERTEX.xy += vec2(0.032, -0.026) * tip * breeze * activity;
	}
}
