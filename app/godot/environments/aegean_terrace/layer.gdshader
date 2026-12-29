shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// The town, and the islands behind it: pictures laid over their true shapes, so that near houses pass before far ones.
uniform sampler2D dusk_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D lamp_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D homes : filter_linear, repeat_enable;
uniform vec4 window;                    // bearing from, elevation to, width, height, degrees
uniform float facing = 0.0;             // bearing of the middle of this piece, radians
uniform float first_row = 0.0;          // of its homes
uniform mediump float lamps = 1.0;
varying vec3 at;

void vertex() {
	vec3 p = VERTEX - vec3(0.0, 1.2, 0.0);
	float c = cos(facing), s = sin(facing);
	at = vec3(c * p.x + s * p.z, p.y, s * p.x - c * p.z);          // right, up, ahead
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

void fragment() {
	// Looked up along the ray from the seat, point by point: carried by the corners it would swim with depth.
	vec2 deg = degrees(vec2(facing + arc_tangent(at.x / at.z), arc_tangent(at.y / length(at.xz))));
	vec2 place = vec2(deg.x - window.x, window.y - deg.y);
	vec2 uv = place / window.zw;
	mediump vec4 s = texture(dusk_tex, uv);
	mediump vec4 e = texture(lamp_tex, uv);
	mediump vec3 l = decode(e.rgb);
	mediump vec2 home = texture(homes, (place / vec2(0.62, 0.5) + vec2(0.0, first_row)) / vec2(290.0, 142.0)).rg;
	mediump float warm = l.r + l.g * home.x + l.b * home.y;
	mediump float pool = decode(e.aaa).r;
	ALBEDO = tone(decode(s.rgb) * dusk + (warm * WARM + pool * AQUA) * lamps);
	ALPHA = s.a;
}
