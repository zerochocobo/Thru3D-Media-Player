shader_type spatial;
render_mode unshaded, cull_back, fog_disabled;
#include "reflection.gdshaderinc"
uniform sampler2D detail : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 gain;
uniform vec3 fill = vec3(1.);
uniform vec3 window_tint;
uniform vec4 passage;
uniform vec3 panel_origin = vec3(0.,1.75,-4.725);
uniform vec3 panel_axis = vec3(.44,0.,0.);
uniform mat3 spill = mat3(0.);
varying float pool;
uniform vec2 tables = vec2(1.);
varying float visibility;

void vertex() {
	vec3 p = (world_to_sea*MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	sea_pos = p;
	pool = smoothstep(-3.1,2.,-p.z+.46*abs(p.x));
	// Ceiling visibility, then the independent shadows of the two chart desks.
	float occupied = p.x<0. ? tables.x : tables.y;
	visibility = UV2.x * (1.-UV2.y*occupied);
	COLOR.rgb *= mix(1.,COLOR.a,occupied);
	COLOR.a = 1.;
	vec2 under = (p.xz-passage.xz)*vec2(.16,.28);
	float shadow = passage.w*(1.-smoothstep(.1,1.7,dot(under,under)));
	vec3 light = fill + window_tint*clamp(.31-.105*p.z-.039*p.y,0.,1.);
	light *= 1.-.49*shadow;
	// Same three-zone film lighting and falloff as motion/bounce.gdshader.
	vec3 d = p-panel_origin;
	float side = clamp(dot(d,panel_axis),-1.,1.);
	vec3 weights = vec3(max(-side,0.),1.-abs(side),max(side,0.));
	vec3 film = (spill*weights)/(1.+.075*dot(d,d));
	COLOR.rgb = gain*(COLOR.rgb*light+(COLOR.rgb+.14)*film);
}

void fragment() {
	vec3 oak = texture(detail,UV).rgb*COLOR.rgb;
	oak *= .49+.51*visibility;
	float sun = caustic(sea_pos)*pool*visibility;
	vec3 r = mat3(world_to_sea)*mat3(INV_VIEW_MATRIX)*reflect(-VIEW,NORMAL);
	float rim = 1.-clamp(dot(VIEW,NORMAL),0.,1.);
	float gloss = (.094+.38*rim*rim)*(.54+pool*.46);
	vec3 varnish = reflected(r,3.05);
	vec3 lit = oak*vec3(.81,.84,.91) + varnish*gloss*visibility;
	lit += vec3(.22,.54,.72)*sun*(oak+.19);
	ALBEDO = lit*room_light;
}
