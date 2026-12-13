shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;
#include "res://environments/layered_beach/sky.gdshaderinc"

uniform mat3 orientation = mat3(1.0);
varying vec3 world_direction;

void vertex() {
	world_direction = orientation * ((MODEL_MATRIX * vec4(VERTEX,1.0)).xyz - CAMERA_POSITION_WORLD);
}
void fragment() {
	vec3 light = beach_sky_linear(normalize(world_direction));
	ALBEDO = OUTPUT_IS_SRGB ? beach_sky_encode(light) : light;
}
