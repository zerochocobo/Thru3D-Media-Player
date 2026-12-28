shader_type spatial;
// The screen cloth around the picture and while nothing is shown. One dim cloth in both
// cases: a bright bare screen that turned pure black for the film was too great a jump.
render_mode unshaded, cull_back, shadows_disabled;

uniform float level : hint_range(0.0, 1.0) = 1.0;
// Linear light the film throws back onto its own screen from the room.
uniform vec3 film_glow = vec3(0.0);
const float DARK = 0.036;
const float LIT = 0.120;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	// A little darker in the corners and below, where the ceiling lamps reach least.
	float shade = 1.0 - 0.16 * p.x * p.x - 0.10 * p.y * p.y - 0.10 * p.y;
	vec3 cloth = vec3(1.0, 0.965, 0.92) * (shade * mix(DARK, LIT, level));
	cloth = cloth * cloth + film_glow * shade;
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(cloth) : cloth;
}
