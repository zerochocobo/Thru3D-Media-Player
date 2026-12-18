shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "reflection.gdshaderinc"
uniform float lift = 2.;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;

void vertex() {
	sea_pos = (world_to_sea*MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
}

void fragment() {
	mat3 orientation = mat3(world_to_sea)*mat3(INV_VIEW_MATRIX);
	vec3 n = orientation*NORMAL;
	vec3 r = orientation*reflect(-VIEW,NORMAL);
	float rim = pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),3.);
	vec3 base = COLOR.rgb*lift;
	float sun = caustic(sea_pos)*(.36+.64*max(0.,n.y))*UV2.x;
	// Finishes share a surface per desk. Only metal catches a sharp glint.
	float finish = UV2.y;
	vec3 lit = base;
	if (finish<.5 || (finish>2.5 && finish<3.5)) {
		float glint = pow(max(dot(r,normalize(vec3(.55,.7,.45))),0.),32.);
		vec3 alloy = vec3(1.,.8,.48);
		vec3 gleam = reflected(r,2.25)*mix(alloy,vec3(1.),.45+.43*rim);
		lit = base*(.68+rim*.17) + (gleam*(.42+.47*rim) + alloy*glint*.32)*(.15+.85*UV2.x);
	} else if (finish>3.5 && finish<4.5) {
		lit = vec3(1.,.89,.57) - rim*vec3(.0,.28,.35);
		sun = 0.;
	} else {
		vec2 scale = finish<1.5 ? vec2(.86,12.) : vec2(7.);
		float relief = texture(grain,UV*scale).g-.5;
		lit *= (.93+.17*UV2.x)*(1.+relief*(finish<1.5 ? .55 : .22));
		if (finish>4.5) {
			float pores = texture(grain,UV.yx*2.9).r-.5;
			lit = lit/(1.+lit*.54)*vec3(.98,.81,.79)*(1.+.38*pores);
		}
		if (finish>4.5 || finish<1.5) {
			lit += reflected(r,4.)*(.058+.29*rim)*UV2.x;
		}
		sun *= .45;
	}
	ALBEDO = (lit + (base+.17)*vec3(.43,.76,1.)*sun)*room_light;
}
