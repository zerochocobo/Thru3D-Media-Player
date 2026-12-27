shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, blend_add, depth_draw_never;

// Each quad covers the projected core and its fringe. At a distance this becomes a
// softer, slightly larger footprint, avoiding almost invisible sub-pixel lines.
uniform float clock = 0.;
uniform vec3 fan = vec3(.1,.93,.94);
uniform float chase = -1.;
uniform float follow = 0.;
uniform float wave = 0.;
varying vec3 glow;
#include "baton_motion.gdshaderinc"
void vertex(){
    float phase = 6.2831853*COLOR.g;
    // bowl.gd stores distance / 130 up to .47 on the floor, .48+ in the stands.
    float terrace = step(.475,COLOR.a);
    float gain = 1.-smoothstep(0.,.155-.038*terrace,abs(COLOR.a-chase));
    // Fade the slow pools in over 13-26 m. A diagonal offset breaks up the
    // bright line at the far edge of the pit. The wave crest stays at full power.
    float pit = 1.-terrace;
    float pool = clamp(10.*COLOR.a-1.,0.,1.)*(1.-pit*gain);
    float bank = pool*(.15+.109*sin(26.*COLOR.a-.77*clock + pit*dot(VERTEX.xz,vec2(.105,.085))));
    VERTEX += move_wrist(VERTEX, .35+UV2.x*(1.-UV.y), COLOR);
    float scatter = (.86+.14*sin(clock*2.+phase)) * COLOR.r;
    float high = max(fan.r,max(fan.g,fan.b));
    glow = (fan+vec3(.042*high))*scatter*(.82-bank+gain*(.85+.59*terrace)+follow*.15);
}
void fragment(){
    vec2 d = abs(UV*2.-1.);
    float u = 1.-d.x;
    float v = 1.-d.y;
    float core = clamp(u*u*u*1.56,0.,1.)*clamp(v*4.,0.,1.);
    float energy = core+.16*u*v;
    vec3 c = glow*energy;
    ALBEDO = OUTPUT_IS_SRGB ? c : c*c;
    ALPHA = 1.;
}
