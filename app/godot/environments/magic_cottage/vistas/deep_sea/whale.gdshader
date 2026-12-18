shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "outside.gdshaderinc"
#define SEA_WHALE
#include "../../encounters/motion.gdshaderinc"

void fragment() {
	float clear = open_water();
	float glint = caustic(sea_pos)*(.44+.46*smoothstep(-1.,.45,UV.y));
	vec3 base = COLOR.rgb*vec3(.88,.93,.97);
	vec3 lit = base+(base+.08)*vec3(.44,.84,.94)*glint;
	// The visitor already receives the room's daylight via encounter.light().
	ALBEDO = room_light*peripheral(clear,room_light.y)*mix(vec3(.014,.13,.22),lit,clear);
}
