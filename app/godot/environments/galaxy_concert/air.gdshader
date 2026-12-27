shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, blend_add, depth_draw_never;

uniform vec3 fan = vec3(.1,.93,.94);
uniform vec3 spill = vec3(1.,.58,.29);
uniform float clock = 0.;
uniform float chase = -1.;
uniform float follow = 0.;
uniform float drive = 1.;
#include "res://environments/galaxy_concert/stage_light.gdshaderinc"
uniform int kind = 0;
varying vec3 tint;
varying vec2 shaft;
void vertex(){
    float phase = UV2.y*5.1;
    float group = sin(clock*1.49+phase)*.5+.5;
    float energy = 1.-smoothstep(.0,.14,abs(chase-UV2.x-.065*abs(UV2.y)));
    vec3 gel = vec3(.84) + min(stage_colour(VERTEX),vec3(1.2))*.22;
    vec3 light = mix(COLOR.rgb*gel,fan,.07*follow+.68*energy);
    tint = light * (.68 + .48*group+.26*follow+.62*energy);
    // A cone does not have a linearly interpolated U coordinate. Divide the signed
    // distance to the centre line by the changing width to keep both triangles seamless.
    shaft = vec2(UV.x*2.-1.,1.) * mix(UV2.x>10. ? 5.3:6.3,.19,UV.y);
    if (kind == 1) {
        float burst = 1.-smoothstep(.0,.27,abs(chase-.38));
        float side = UV2.y;
        // Three-light fans open and close locally. The whole bar then slews
        // as a unit. The fixture stays bolted to the truss for the entire orbit.
        float local = mod(UV2.x,3.)-1.;
        float bank = floor(UV2.x/3.);
        float sweep = sin(clock*.52+side*.88)*7.5+side*7.*sin(clock*.42);
        float bloom = .5-.5*cos(clock*1.14-bank*.32);
        float mirror = UV2.x>10. ? sign(side) : 1.;
        float fan_out = mirror * local * (8.6*bloom-2.6);
        // Alternate between banks of three and opposing pairs. Only steer the
        // far ends. Focus the existing cones into narrow shafts on the cross;
        // a crowd cue opens the fan at any point in the sequence.
        float crossfade = smoothstep(.37,.95,sin(clock*.219-.26))*(1.-burst);
        float pair = mod(UV2.x,2.)*2.-1.;
        float reach = pair*(11.+2.*cos(clock*.82))-side*9.;
        if (UV2.x>10.) reach = mirror*(pair*7.8-6.4);
        float steer = mix(sweep+fan_out,reach,crossfade)+burst*side*23.;
        VERTEX.x += (1.-UV.y)*steer;
        shaft.x *= 1.+crossfade*1.46;
        float dimmer = sin(clock*.93+bank*1.26);
        vec3 cool = mix(COLOR.rgb,vec3(.42,.57,1.),.38*bloom);
        vec3 pair_colour = mix(vec3(.26,.87,1.),vec3(1.,.48,.29),.5+.5*pair);
        cool = mix(cool,pair_colour,crossfade*.83);
        tint = mix(cool,fan,burst*.63)*(.82+.28*dimmer+.55*burst+.12*follow+.48*crossfade);
    } else if (kind == 2) {
        VERTEX.x += sin(clock*.42 + 35.*UV2.x)*1.35;
        VERTEX.y += sin(clock*.63 + 19.*UV2.x)*.22;
        tint = COLOR.rgb * (.38 + stage_colour(VERTEX)*.8) * (.78+.22*group);
    }
    tint *= drive;
}
void fragment(){
    vec2 d = (UV-.5)*2.;
    float r = clamp(1.-dot(d,d),0.,1.);
    float gain = r*r*r*.41+r*.08;
    if(kind == 1) {
        float streak = clamp(1.-abs(shaft.x/shaft.y),0.,1.);
        float narrow = streak*streak*streak;
        gain = (.77*narrow*narrow+.136*streak*streak) * UV.y * (.31+.69*UV.y);
    } else if(kind == 2) {
        gain = (.127*r+.155*r*r)*smoothstep(.0,.7,UV.y);
    }
    vec3 light = tint*gain;
    ALBEDO = OUTPUT_IS_SRGB ? light : light*light;
    ALPHA = 1.;
}
