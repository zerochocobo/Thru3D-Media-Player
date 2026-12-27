shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D rock : source_color, repeat_enable, filter_linear_mipmap;
void fragment() {
	vec3 stone=texture(rock,vec2(UV.x,min(UV.y,.995))).rgb;
	ALBEDO=mix(stone,vec3(.025,.033,.061),smoothstep(.88,1.09,UV.y));
}
