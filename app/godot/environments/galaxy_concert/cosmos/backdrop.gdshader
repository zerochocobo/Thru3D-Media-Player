shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;
#include "res://environments/galaxy_concert/cosmos/sky.gdshaderinc"
uniform mat3 orientation = mat3(1.0);
varying vec3 ray;
void vertex() {
	ray=orientation*((MODEL_MATRIX*vec4(VERTEX,1.)).xyz-CAMERA_POSITION_WORLD);
}
void fragment() {
	ALBEDO=deep_space(normalize(ray));
}
