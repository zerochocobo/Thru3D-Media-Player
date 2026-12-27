shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform sampler2D bodies : filter_linear_mipmap, repeat_disable;
uniform vec3 spill = vec3(1.,.58,.29);
uniform vec3 fan = vec3(.1,.93,.94);
varying vec3 tint;

void vertex(){
    tint = COLOR.rgb * (.35 + .31*spill + .068*fan);
}
void fragment(){
    vec4 b = texture(bodies,UV);
    if (b.a<.38) discard;
    vec3 c = b.rgb*tint;
    ALBEDO = OUTPUT_IS_SRGB ? c : c*c;
}
