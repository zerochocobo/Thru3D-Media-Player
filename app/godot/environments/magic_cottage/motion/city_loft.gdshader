shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "common.gdshaderinc"

uniform vec2 offices = vec2(0.);
void vertex() {
	float t = scene_time;
	if (UV.x < 1.5) {
		// A few offices on different floors gradually go dark.
		float dusk = smoothstep(.52,.72,sin(UV.y + t*.096));
		COLOR.rgb *= 1.0 - .64*activity*dusk;
		// The original occupied panes already sit on the actual facades.
		float delay = clamp(.34+.008*VERTEX.x+.009*VERTEX.y+.084*sin(UV.y),.01,.69);
		COLOR.rgb += offices.y*smoothstep(delay,delay+.06,offices.x)*vec3(.78,.54,.27);
	} else if (UV.x < 2.5) {
		float light = smoothstep(.56, .97, cos(t*2.46 + UV.y));
		COLOR.rgb *= .45 + .67*activity*light;
	} else if (UV.x < 3.5) {
		// Fixed spacing within a lane prevents vehicles passing through one another.
		vec3 bridge = normalize(vec3(.92,0.,.39));
		float speed = UV2.x > 0.0 ? -2.74 : 3.29;
		float at = mod(UV.y + t*speed, 66.0);
		VERTEX += bridge*(at - UV.y);
		COLOR.rgb *= .78+.22*activity;
	} else if (UV.x < 4.5) {
		float wave = sin(t*1.17 + UV.y);
		VERTEX.x += wave*.16;
		COLOR.rgb *= .92+.28*wave*activity;
	} else {
		float run = mod(t*2.42 + 17.0, 72.0);
		VERTEX.x = clamp(VERTEX.x + run - 20.0, -18.1, 14.9);
		COLOR.rgb *= .65+.35*activity;
	}
}
