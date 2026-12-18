#include "light.gdshaderinc"
uniform vec3 sky_gain = vec3(1.);
uniform mat4 world_to_panel;
uniform vec3 panel_bounds = vec3(0.); // half width, half height, maximum distance along arc Z
varying vec3 panel_ray;
varying flat vec3 panel_eye;

// Match subtitle_surface.gdshader's per-eye origin in XR. Compute both
// transforms per vertex and interpolate the ray before normalising.
#define SEA_PROJECTION panel_eye = (world_to_panel*(INV_VIEW_MATRIX*vec4(EYE_OFFSET,1.))).xyz; panel_ray = (world_to_panel*(MODEL_MATRIX*vec4(VERTEX,1.))).xyz-panel_eye

// Project the actual eye ray onto the plane of the picture. The arc's sag
// expands the guard band at grazing angles. Keep this independent of spill.
float open_water() {
	if (panel_bounds.x <= 0.) { return 1.; }
	vec3 r = normalize(panel_ray);
	vec3 p = panel_eye;
	if (r.z >= -.001 || p.z <= .0) { return 1.; }
	vec2 edge = abs(r.xy*p.z-p.xy*r.z)+panel_bounds.xy*r.z-abs(r.xy)*panel_bounds.z;
	return smoothstep(-.06,.31,length(max(edge,vec2(0.)))/p.z);
}

// Keep some blue adaptation in peripheral vision when playing. This is
// multiplicative so the user's full blackout and the room fade stay black.
float peripheral(float clear, float level) {
	return 1.+.88*(1.-activity)*clear*clamp(1.-level,0.,1.);
}

vec3 outside(vec3 lit, float clear) {
	vec3 tint = mix(vec3(.014,.13,.22),lit,.26+.74*clear);
	return tint*sky_gain;
}
