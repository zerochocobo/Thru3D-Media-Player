shader_type spatial;
// The screen cloth around the picture and while nothing is shown. One dim cloth in both
// cases: a bright bare screen that turned pure black for the film was too great a jump.
render_mode unshaded, cull_back, shadows_disabled;

uniform float level : hint_range(0.0, 1.0) = 1.0;
// Linear light the film throws back onto its own screen from the room.
uniform vec3 film_glow = vec3(0.0);
const float DARK = 0.036;
const float LIT = 0.120;
// With the lamps out and nothing shown, the last three steps of grey would stand as rings in the dark.
const float UNLIT_SHADE = 0.72;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	// A little darker in the corners and below, where the ceiling lamps reach least.
	float shade = 1.0 - 0.16 * p.x * p.x - 0.10 * p.y * p.y - 0.10 * p.y;
	float seen = clamp(level * 20.0 + dot(film_glow, vec3(4000.0)), 0.0, 1.0);
	vec3 cloth = vec3(1.0, 0.965, 0.92) * (mix(UNLIT_SHADE, shade, seen) * mix(DARK, LIT, level));
	cloth = cloth * cloth + film_glow * shade;
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(cloth) : cloth;
}
