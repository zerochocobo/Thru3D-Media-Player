shader_type sky;
#include "res://environments/layered_beach/sky.gdshaderinc"

uniform bool sky_output_srgb = true;
uniform bool cloud_coverage_debug = false;

void sky() {
	vec3 d = normalize(EYEDIR);
	if (cloud_coverage_debug) {
		COLOR = vec3(time_cloud_cover(d));
	} else {
		vec3 light = beach_sky_linear(d);
		COLOR = sky_output_srgb ? beach_sky_encode(light) : light;
	}
}
