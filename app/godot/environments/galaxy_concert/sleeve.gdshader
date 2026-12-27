shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform float clock = 0.;
uniform vec3 fan = vec3(.1,.93,.94);
uniform vec3 spill = vec3(1.,.58,.29);
uniform float chase = -1.;
uniform float wave = 0.;
uniform float follow = 0.;
varying vec3 tint;
#include "baton_motion.gdshaderinc"
void vertex(){
    VERTEX += move_wrist(VERTEX, .35*(1.-UV.y), COLOR);
    tint = mix(vec3(.79,.53,.37)*(.28+.18*spill)+.14*fan,vec3(.049,.047,.078),UV.y);
}
void fragment(){
    vec3 c = tint*(.73+.29*UV.x);
    ALBEDO = OUTPUT_IS_SRGB ? c : c*c;
}
