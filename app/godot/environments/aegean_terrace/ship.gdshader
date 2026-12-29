shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "light.gdshaderinc"
// Boats a kilometre or more off, drawn as a card: a hull, its decks, its lamps, and their streaks.
uniform int kind = 0;                   // 0 ferry, 1 catamaran, 2 fishing boat, 3 yacht at anchor
uniform vec2 size;                      // metres; the lower half of the card is water
uniform vec3 hull = vec3(0.10, 0.10, 0.13);
uniform float bow = 1.0;
uniform mediump float lamps = 1.0;

void vertex() {
	POSITION = far_place(PROJECTION_MATRIX, MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
}

float box(vec2 p, vec2 c, vec2 h) {
	vec2 q = abs(p - c) - h;
	return max(q.x, q.y);
}

void fragment() {
	vec2 p = (vec2(UV.x, 1.0 - UV.y) - vec2(0.5, 0.5)) * size;
	p.x *= bow;
	if (kind >= 2) {
		float roll = 0.022 * sin(clock * 0.8 + hull.r * 90.0) + 0.012 * sin(clock * 1.31 + hull.r * 40.0);
		p = vec2(p.x + p.y * roll, p.y - p.x * roll);
	}
	float t = clock;
	bool mirror = p.y < 0.0;
	vec2 q = p;
	float fine = max(fwidth(p.x), fwidth(p.y));
	if (mirror) {
		q.y = -p.y * 0.8;
		q.x += sin(p.y * 2.3 + t * 2.0) * 0.12 * -p.y * 0.3 + sin(p.y * 6.1 - t * 3.1) * 0.10 * step(fine, 0.35);
	}
	float px = fine * 0.8;
	float shape = 1e3;
	vec3 paint = hull;
	float light = 0.0;
	float L = size.x * 0.5;
	if (kind == 0) {
		// Dark blue hull with a white line, white decks stepped back, funnel aft, the bridge forward.
		float sheer = 5.4 + 1.8 * smoothstep(0.50, 0.95, q.x / L);
		float side = max(max(q.y - sheer, -q.y), abs(q.x) - (L * 0.90 + q.y * 0.5 * step(0.0, q.x)));
		float decks = min(box(q, vec2(-4.0, 7.6), vec2(L * 0.72, 2.6)), min(box(q, vec2(-5.0, 11.3), vec2(L * 0.64, 1.6)), box(q, vec2(L * 0.38, 13.4), vec2(L * 0.13, 1.3))));
		decks = min(decks, min(box(q, vec2(-L * 0.42, 15.0), vec2(3.4, 3.2)), box(q, vec2(L * 0.40, 17.0), vec2(0.25, 3.0))));
		shape = min(side, decks);
		paint = side < px && q.y < sheer ? mix(vec3(0.030, 0.055, 0.145), vec3(0.62), smoothstep(0.35, 0.15, abs(q.y - 4.4))) : vec3(0.62, 0.61, 0.62);
		if (box(q, vec2(-L * 0.42, 15.0), vec2(3.4, 3.2)) < 0.0) { paint = vec3(0.05, 0.10, 0.26); }
		for (int k = 0; k < 3; k++) {
			float y = k == 0 ? 6.9 : (k == 1 ? 9.1 : 11.4);
			float run = step(abs(q.x + 4.0 + float(k)), L * (k == 2 ? 0.62 : 0.70));
			light += run * smoothstep(0.62, 0.30, abs(q.y - y)) * (0.50 + 0.22 * step(0.4, fract(q.x * 0.30)) + 0.18 * step(0.5, hash(vec2(floor(q.x * 0.30), float(k)))));
		}
		// From afar the rows run together; picking at them would only make them crawl.
		float whole = smoothstep(5.6, 6.8, q.y) * smoothstep(12.4, 11.2, q.y) * step(abs(q.x + 4.0), L * mix(0.71, 0.62, smoothstep(9.4, 10.2, q.y)));
		light = mix(light, whole * 0.30, smoothstep(0.35, 0.80, px));
		light += 0.8 * smoothstep(0.6, 0.3, abs(q.y - 13.5)) * step(abs(q.x - L * 0.40), L * 0.11);
		light += 2.0 * smoothstep(1.2, 0.2, length(q - vec2(L * 0.40, 19.6)));
	} else if (kind == 1) {
		shape = max(max(q.y - 1.5 - 0.4 * q.x / L, -q.y), abs(q.x) - L * 0.86);
		shape = min(shape, box(q, vec2(-0.6, 2.1), vec2(L * 0.42, 0.65)));
		shape = min(shape, box(q, vec2(0.8, 9.0), vec2(max(0.09, px * 0.75), 9.0)));
		// Main and jib still up on the way home.
		float s = clamp((q.y - 2.8) / 14.6, 0.0, 1.0);
		shape = min(shape, max(max(q.x - 0.7, -(q.x - 0.7) - 4.6 * (1.0 - s) - 0.3), max(2.8 - q.y, q.y - 17.0)));
		shape = min(shape, max(max(1.0 - q.x, (q.x - 1.0) - 4.3 * (1.0 - s * 1.12)), max(1.8 - q.y, q.y - 15.5)));
		light = smoothstep(0.35, 0.1, abs(q.y - 2.1)) * step(abs(q.x + 0.6), L * 0.38) * 0.9 + 3.0 * smoothstep(0.5, 0.05, length(q - vec2(0.8, 18.1)));
	} else if (kind == 3) {
		shape = max(max(q.y - 1.25 - 0.45 * q.x / L, -q.y), abs(q.x) - L * 0.80 - q.y * mix(-0.35, 0.85, step(0.0, q.x)));
		// Daylight under the bridge deck, between the two hulls.
		shape = max(shape, -box(q, vec2(0.0, 0.0), vec2(L * 0.42, 0.42)));
		shape = min(shape, box(q, vec2(-0.3, 1.6), vec2(L * 0.36, 0.42)));
		shape = min(shape, box(q, vec2(0.7, 8.4), vec2(max(0.075, px * 0.75), 8.2)));
		paint = q.y < 0.32 ? vec3(0.03, 0.04, 0.07) : (abs(q.y - 1.62) < 0.20 && abs(q.x + 0.3) < L * 0.33 ? vec3(0.05, 0.06, 0.09) : hull * vec3(0.84, 0.92, 1.10));
		shape = min(shape, box(q, vec2(-1.6, 2.75), vec2(2.4, 0.16)));
		shape = min(shape, min(box(q, vec2(0.7, 8.2), vec2(0.9, 0.03)), box(q, vec2(0.7, 11.8), vec2(0.6, 0.03))));
		light = 3.2 * smoothstep(0.42, 0.05, length(q - vec2(0.7, 16.9))) + 0.9 * smoothstep(0.22, 0.10, abs(q.y - 1.65)) * step(abs(q.x + 0.3), L * 0.30) * mix(step(0.45, fract(q.x * 0.9)), 0.40, smoothstep(0.10, 0.30, px)) * (mirror ? 0.25 : 1.0);
	} else {
		shape = max(max(q.y - 1.0 - 0.7 * pow(abs(q.x) / L, 2.0), -q.y), abs(q.x) - L * 0.86);
		shape = min(shape, box(q, vec2(-1.0, 1.7), vec2(0.9, 0.9)));
		shape = min(shape, box(q, vec2(0.6, 2.2), vec2(0.06, 2.0)));
		light = 3.5 * smoothstep(0.55, 0.05, length(q - vec2(0.6, 4.3))) + 0.8 * step(box(q, vec2(-1.0, 1.9), vec2(0.6, 0.3)), 0.0);
	}
	float a = smoothstep(px, -px, shape);
	if (kind == 1 && q.y < 0.35) { paint = vec3(0.03, 0.04, 0.07); }
	vec3 c = paint * dusk * (kind == 0 ? 0.55 : 1.0) * mix(1.0, 1.5, step(0.5, float(kind == 1 && q.y > 2.7)));
	if (mirror) {
		float fade = exp(p.y / (size.y * 0.16));
		// No finer than the eye can hold: anything smaller than a pixel would only sparkle.
		float k = min(1.0, 0.28 / px);
		float broken = 0.55 + 0.45 * sin(p.y * 3.7 * k + t * 2.6 + sin(p.x * 1.1 * k + t) * 2.0);
		// Every lamp draws a line towards us, longer than the ship is high.
		if (kind == 0) {
			float line = (0.62 + 0.38 * sin(p.x * 1.9 * k + 1.3 * sin(p.x * 0.31))) * (0.6 + 0.4 * hash(vec2(floor(p.x * 0.30 * k), 3.0))) * step(abs(p.x + 4.0), L * 0.70);
			light = max(light * 0.25, line * 0.50 * (0.72 + 0.28 * sin(p.y * 2.9 * k + p.x * 0.9 * k + t * 2.2)));
		} else if (kind == 3) {
			// The lamp at the masthead lies on the water as one long broken stroke.
			float wide = 0.22 + 0.10 * -p.y * 0.3 + px;
			float stroke = exp(-pow((p.x - 0.7 + 0.25 * sin(p.y * 1.7 + t * 1.9)) / wide, 2.0)) * smoothstep(0.0, -1.5, p.y);
			light = max(light, stroke * 0.75 * (0.5 + 0.5 * sin(p.y * 4.3 + t * 3.0)));
			fade = exp(p.y / (size.y * 0.30));
		}
		ALBEDO = tone(mix(vec3(0.0), c, 0.7) + light * WARM * lamps * 1.6 * broken * fade);
		ALPHA = max(a * 0.55, min(light, 1.0) * 0.9 * broken) * fade;
	} else {
		ALBEDO = tone(c + light * WARM * lamps * 3.0);
		ALPHA = max(a, min(light, 1.0));
	}
}
