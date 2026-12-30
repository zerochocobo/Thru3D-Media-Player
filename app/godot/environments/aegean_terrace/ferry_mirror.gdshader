shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// A ferry upside down in the water under it: the dark of the hull first, then its decks of lamps as long broken
// strokes. A card on end, for from the terrace the water lies almost edge on.
uniform vec2 size;                      // metres: the length of the ship, and how far down the lamps reach
uniform mediump float lamps = 1.0;
uniform vec3 paint = vec3(1.0);

void vertex() {
	POSITION = mirror_place(PROJECTION_MATRIX, VIEW_MATRIX, (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD);
}

void fragment() {
	float x = (UV.x - 0.5) * size.x;
	float y = UV.y * size.y;            // down from the waterline
	float px = max(fwidth(x), fwidth(y));
	// Crossing waves tear it sideways, more the further it lies from the ship. None finer than the eye can hold.
	float k = min(1.0, 0.30 / px);
	x += (sin(y * 1.9 * k - clock * 2.3) * 0.7 + sin(y * 0.83 * k + clock * 1.5 + x * 0.05) * 1.1) * (0.3 + y * 0.06);
	float half_length = size.x * 0.5;
	float ends = smoothstep(0.0, -3.0 - 0.10 * y, abs(x) - half_length * (0.96 - 0.10 * smoothstep(6.0, 24.0, y)));
	mediump float broken = 0.58 + 0.42 * sin(y * 2.7 * k + clock * 2.6 + 2.0 * sin(x * 0.21 * k + clock * 0.9));
	// The hull keeps the sky off the first metres; the white decks give some of it back.
	mediump float hull = ends * exp(-y / 9.0);
	// Lamps under the hand rails, not quite even, each deck's row drawn out into the next.
	mediump float rows = 0.55 + 0.25 * sin(x * 0.9 * k + 1.3 * sin(x * 0.31)) + 0.20 * hash(vec2(floor(x * 0.16), 3.0));
	mediump float decks = smoothstep(3.0, 9.0, y) * exp(-max(y - 9.0, 0.0) / (size.y * 0.30));
	mediump float light = ends * decks * rows * broken * smoothstep(0.0, -4.0, abs(x + 3.0) - half_length * 0.84);
	mediump vec3 dark = vec3(0.030, 0.042, 0.085) * paint;
	mediump float shade = hull * (0.52 + 0.20 * broken);
	mediump float lit = min(light * 0.55 * lamps, 1.0);
	float a = shade + lit * (1.0 - shade);
	ALBEDO = tone(mix(dark * dusk, WARM * lamps * 0.62, lit / max(a, 0.001)));
	ALPHA = a * smoothstep(1.0, 0.72, UV.y);
}
