// Opaque, depth-tested scenery. Only tagged vertices enter these shaders.
uniform float scene_time = 0.0;
uniform float activity = 1.0;
uniform vec3 room_light = vec3(1.0);
uniform vec3 sky_gain = vec3(1.);
uniform float weather = 1.;
uniform float response = 0.;
uniform vec4 passage = vec4(0.);

void fragment() {
	ALBEDO = COLOR.rgb * room_light * sky_gain;
}
