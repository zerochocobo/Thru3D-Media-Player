shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
#include "film.gdshaderinc"
// Walls, cushions, food: colour by dusk in one picture, how much each lamp adds in others half that size.
// The plaster's grain is finer than either; COLOR.r tells how much of it a thing has, UV2 where it lies.
uniform sampler2D dusk_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D lamp_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D film_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform mediump float lamps = 1.0;
uniform mediump float flicker = 1.0;

void fragment() {
	mediump vec3 c = decode(texture(dusk_tex, UV).rgb);
	mediump vec4 e = texture(lamp_tex, UV);
	mediump vec3 light = dusk + decode(e.rgb) * (lamps * mix(1.0, flicker, e.a));
	if (film_on) {
		light += thrown(decode(texture(film_tex, UV).rgb));
	}
	c *= 1.0 + (texture(grain, UV2).r - 0.5) * COLOR.r * 0.20;
	ALBEDO = tone(c * light);
}
