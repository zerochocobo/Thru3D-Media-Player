shader_type spatial;
// The line that hugs a panel's rounded corner from outside: the corner's own arc and a short straight
// run along both edges, one width with round ends. A hairline of shade keeps it on a bright picture;
// a wide soft one read as the line itself being out of focus.
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, blend_mix;
uniform float surface_size = 0.34;  // of the square quad, metres; its middle is the arc's centre
uniform vec2 side = vec2(1.0, 1.0); // which corner, outward
uniform float radius = 0.078;
uniform float width = 0.008;
uniform float run = 0.0;            // the straight part past the arc, each way
uniform float strength = 0.0;
const float SHADE_WIDTH = 0.0018;
const float SHADE = 0.5;
void fragment() {
	vec2 p = (vec2(UV.x, 1.0 - UV.y) - vec2(0.5)) * surface_size * side;
	if (p.y > p.x) p = p.yx;
	// Below the diagonal: the arc from the diagonal down to the edge, then straight along it.
	float d = p.y >= 0.0 ? abs(length(p) - radius) : length(vec2(p.x - radius, min(p.y + run, 0.0)));
	d -= width * 0.5;
	float soft = max(fwidth(d) * 0.75, 0.00001);
	float ink = 1.0 - smoothstep(-soft, soft, d);
	float cover = max(ink, SHADE * (1.0 - smoothstep(-soft, soft, d - SHADE_WIDTH)));
	ALBEDO = vec3(ink / max(cover, 0.0001));
	ALPHA = strength * cover;
}
