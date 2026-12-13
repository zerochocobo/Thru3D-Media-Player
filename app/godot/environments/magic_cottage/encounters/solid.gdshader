shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "motion.gdshaderinc"

void fragment() {
	ALBEDO = COLOR.rgb*room_light;
}
