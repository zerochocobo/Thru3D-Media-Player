shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
#include "film.gdshaderinc"
// Leaves, flowers, fringes and wires: too narrow for a picture, so each corner knows its light.
// COLOR: dusk; upper half of its alpha for what moves in the wind, the rest how much of the lamplight is candles.
// UV: lamps and film, each a colour in one number, for the Compatibility renderer hands CUSTOM0 over incomplete.
uniform mediump float lamps = 1.0;
uniform mediump float flicker = 1.0;
varying mediump vec3 shown;

mediump vec3 three(float n) {
	return vec3(floor(n / 65536.0), floor(mod(n, 65536.0) / 256.0), mod(n, 256.0)) / 255.0;
}

void vertex() {
	bool moves = COLOR.a > 0.503;
	mediump float candle = clamp((COLOR.a - (moves ? 0.506 : 0.0)) * 2.024, 0.0, 1.0);
	mediump vec3 c = decode(COLOR.rgb) * dusk + decode(three(UV.x)) * (lamps * mix(1.0, flicker, candle));
	if (film_on) {
		c += thrown(decode(three(UV.y)));
	}
	shown = tone(c);
	if (moves) {
		// A breath of wind off the water: whole sprays lean, single leaves tremble.
		vec3 p = VERTEX;
		float gust = sin(clock * 0.55 + p.x * 0.7 + p.z * 0.4) * 0.5 + 0.5;
		VERTEX += vec3(sin(clock * 1.3 + p.x * 3.1 + p.y * 2.3), 0.35 * sin(clock * 1.9 + p.z * 4.7), sin(clock * 1.1 + p.z * 3.7 + p.y * 1.9)) * (0.0035 + 0.006 * gust)
				+ vec3(sin(clock * 5.3 + dot(p, vec3(61.0, 37.0, 83.0))), sin(clock * 4.1 + dot(p, vec3(29.0, 71.0, 43.0))), 0.0) * (0.0006 + 0.0012 * gust);
	}
}

void fragment() {
	ALBEDO = shown;
}
