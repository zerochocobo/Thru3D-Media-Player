shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_back, depth_draw_never, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
#include "sky.gdshaderinc"
// Glasses, wine, lantern and window panes: clear in the middle, the evening on their edges.
// COLOR: what they tint, and how much of it hides what is behind. UV.x: how strongly they mirror.
uniform mediump float lamps = 1.0;
varying vec3 at;
varying vec3 facing;
varying mediump vec4 body;
varying mediump float shine;

void vertex() {
	at = VERTEX;
	facing = NORMAL;
	body = COLOR;
	shine = UV.x;
}

void fragment() {
	vec3 v = normalize(at - CAMERA_POSITION_WORLD);
	vec3 n = normalize(facing);
	if (dot(n, v) > 0.0) { n = -n; }
	mediump float f = 1.0 - clamp(dot(n, -v), 0.0, 1.0);
	mediump float g = f * f;
	f = (0.05 + 0.55 * g * g * f) * shine;
	vec3 r = reflect(v, n);
	mediump vec3 c = heaven(r) * dusk;
	// The lantern by the glasses, as a spark on the side that faces it.
	vec3 lantern = normalize(vec3(1.58, 0.57, -1.22) - at);
	mediump float spark = max(dot(r, lantern), 0.0);
	spark = pow(spark, 180.0) * 26.0 + pow(spark, 14.0) * 0.35;
	c += WARM * (spark * lamps);
	mediump float hides = body.a + (1.0 - body.a) * f;
	ALBEDO = tone(mix(body.rgb * (dusk * 0.50 + WARM * lamps * 0.26), c, f / max(hides, 0.001))) * hides;
	ALPHA = hides;
}
