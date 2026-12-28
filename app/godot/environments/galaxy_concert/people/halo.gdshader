shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
#include "motion.gdshaderinc"
uniform float shoulder_wave = 0.;
// The same lagged waist rotation also moves the tube and grasping hand.

void vertex() {
    vec4 seed = INSTANCE_CUSTOM;
    vec3 p = COLOR.rgb * vec3(-1., 2.5, -1.);
    float handed = seed.a >= .5 ? -1. : 1.;
    vec2 pivot = vec2(-.205, COLOR.a * 2.);
    mat2 flex = arm_rotation(seed, handed, 1.);
    p.xy = pivot + flex * (p.xy - pivot);
    p.x *= handed;
    float roll = cheer_roll(seed, shoulder_wave);
    p.xy = roll_upper(p.xy - vec2(0.,.84),roll) + vec2(0.,.84);
    vec2 up = flex * vec2(0.,1.);
    up = roll_upper(vec2(up.x*handed, up.y),roll);
    vec3 beat = groove(seed);
    vec3 along = dance_normal(vec3(up,0.),p.y,beat);
    p = dance(p,beat);
    p.xy += body_sway(seed, breathing(seed));
    vec3 origin = (MODELVIEW_MATRIX * vec4(p,1.)).xyz;
    vec3 axis = mat3(MODELVIEW_MATRIX) * along;
    vec3 side = cross(axis,origin);
    if (dot(side, side) < .000001) side = vec3(1.,0.,0.);
    vec3 pos = origin + .39 * axis * VERTEX.y + .18 * normalize(side) * VERTEX.x;
    POSITION = PROJECTION_MATRIX * vec4(pos,1.);
}

void fragment() {
    vec2 d = abs(UV - .5) * vec2(.18,.39);
    d.y = max(0.,d.y-.115);
    float edge = smoothstep(.015,.091,length(d));
    ALBEDO = fan;
    ALPHA = .17 * (1. - edge) * (1. - edge);
}
