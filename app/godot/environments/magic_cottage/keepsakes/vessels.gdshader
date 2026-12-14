shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "glaze.gdshaderinc"
uniform vec3 room_light = vec3(1.);
uniform vec3 fill = vec3(1.);
void vertex() {
	COLOR.rgb = (COLOR.rgb + glaze(NORMAL,VERTEX,COLOR.a,MODELVIEW_MATRIX))*room_light*fill;
}
void fragment() {
	ALBEDO = COLOR.rgb;
}
