shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// The neighbours past the walls (street.gd): whitewash by corners, one arched window for each stretch of wall.
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform mediump float lamps = 1.0;

void fragment() {
	mediump vec3 c = decode(COLOR.rgb) * (1.0 + (texture(grain, UV2).r - 0.5) * 0.42);
	c *= 0.88 + 0.24 * texture(grain, UV2 * 0.13).r;
	vec2 p = UV;
	mediump vec3 warm = vec3(0.0);
	if (abs(p.x) < 5.0) {
		// 0.9 m wide, 1.55 m to the top of its arch, set 0.2 m into the wall.
		float px = max(fwidth(p.x), fwidth(p.y));
		float up = p.y - 1.10;
		float edge = max(up > 0.0 ? length(vec2(p.x, up)) - 0.45 : abs(p.x) - 0.45, -p.y);
		mediump float hole = smoothstep(px, -px, edge);
		mediump float wood = smoothstep(-0.10 - px, -0.10 + px, edge);
		float bar = max(0.028, px * 0.6);
		wood = max(wood, max(smoothstep(px, -px, abs(p.x) - bar), smoothstep(px, -px, abs(p.y - 0.98) - bar)) * min(1.0, 0.045 / px));
		// Curtains drawn to the sides, the lamp in the middle of the room.
		mediump float room = 0.42 + 0.75 * exp(-dot(p - vec2(0.05, 0.75), p - vec2(0.05, 0.75)) * 3.2);
		room *= 0.80 + 0.20 * sin(abs(p.x) * 46.0) * smoothstep(0.10, 0.34, abs(p.x)) * smoothstep(0.03, 0.008, px);
		// The reveal: the arch keeps its own shadow, the sill catches the sky and the lamp.
		c *= 1.0 - 0.30 * smoothstep(0.16, 0.0, edge) * step(0.0, p.y);
		c *= 1.0 + 0.55 * smoothstep(0.62, 0.56, abs(p.x)) * smoothstep(-0.13, -0.09, p.y) * smoothstep(0.01, -0.02, p.y);
		c = mix(c, mix(vec3(0.012, 0.014, 0.020), vec3(0.012, 0.045, 0.16), wood), hole);
		warm = WARM * lamps * (hole * room * (1.0 - wood * 0.94) * 0.95 + (1.0 - hole) * 0.05 * exp(-max(edge, 0.0) * 1.7) * smoothstep(1.3, -0.1, p.y));
	}
	ALBEDO = tone(c * dusk + warm);
}
