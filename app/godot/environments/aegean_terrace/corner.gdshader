shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// The domes and roofs next door: like the town, a picture laid over their true shapes, but solid.
// Three circuits of lamps: one burns all night, two follow the people at home.
uniform sampler2D dusk_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D lamp_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D homes : filter_linear, repeat_enable;
uniform vec4 window;                    // yaw from, elevation to, degrees to a sheet's width and height
uniform vec2 corner_at;                 // where that begins on the sheet
uniform float yaw_end;
uniform float facing = 0.0;             // yaw of the middle of this piece, radians
uniform mediump float lamps = 1.0;
varying vec3 at;

void vertex() {
	vec3 p = VERTEX - vec3(0.0, 1.2, 0.0);
	float c = cos(facing), s = sin(facing);
	at = vec3(c * p.x + s * p.z, p.y, s * p.x - c * p.z);          // right, up, ahead
}

void fragment() {
	vec2 deg = degrees(vec2(facing + arc_tangent(at.x / at.z), arc_tangent(at.y / length(at.xz))));
	// Edge triangles overshoot the baked sector. Keep them in their own atlas tile.
	deg.x = clamp(deg.x, window.x + 0.08, yaw_end - 0.08);
	vec2 uv = corner_at + vec2(deg.x - window.x, window.y - deg.y) / window.zw;
	mediump vec3 l = decode(texture(lamp_tex, uv).rgb);
	mediump vec2 home = texture(homes, (deg / 1.6 + vec2(70.0, 60.0)) / vec2(290.0, 142.0)).rg;
	ALBEDO = tone(decode(texture(dusk_tex, uv).rgb) * dusk + WARM * (lamps * (l.r + l.g * home.x + l.b * home.y)));
}
