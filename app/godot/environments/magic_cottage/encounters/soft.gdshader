shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, blend_add, depth_draw_never;
#include "motion.gdshaderinc"

void fragment() {
	ALBEDO = COLOR.rgb*room_light;
	ALPHA = COLOR.a;
}
