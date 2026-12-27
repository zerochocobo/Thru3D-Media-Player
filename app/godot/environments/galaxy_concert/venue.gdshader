shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

// Opaque stock. Every face carries the stable part of its lighting from the scene bake.
// Reflected colours vary in the vertex stage. No normal maps or dynamic lights in the bowl.
uniform vec3 spill = vec3(1.,.58,.29);
uniform vec3 fan = vec3(.1,.93,.94);
#include "res://environments/galaxy_concert/stage_light.gdshaderinc"
uniform int kind = 0;
uniform float chase = -1.;
uniform float clock = 0.;
uniform float drive = 1.;
uniform float follow = 0.;
varying vec3 lamp;

void vertex(){
    vec3 col = COLOR.rgb;
    if (kind == 1) {
        if (UV2.x >= 0.) {
            float phase = UV2.y*5.1;
            float group = sin(clock*1.49+phase)*.5+.5;
            float energy = 1.-smoothstep(.0,.14,abs(chase-UV2.x-.065*abs(UV2.y)));
            // Warm practicals keep a luminous core in a black frame.
            vec3 gel = vec3(.84) + min(stage_colour(VERTEX),vec3(1.2))*.22;
            vec3 light = mix(col*gel,fan,.07*follow+.68*energy);
            col = light * (.68 + .48 * group + .26 * follow + .62 * energy) * drive;
        }
    } else if (kind != 2) {
        float raise = clamp((VERTEX.y+1.)*.29,0.,1.);
        float pit = 1. - smoothstep(18.,74.,length(VERTEX.xz-vec2(0.,38.)));
        float reply = 1. - smoothstep(0.,.16,abs(chase - .17 - raise*.22));
        vec3 flood = mix(spill,stage_colour(VERTEX),.81*pit);
        vec3 fill = vec3(.57,.61,.78) + flood * (.38+raise*.41);
        col *= fill + fan * (pit*(.17+.06*follow)+.37*reply);
        col += vec3(.007,.007,.018);
    }
    lamp = col;
}

void fragment(){
    vec3 col = lamp;
    if (kind == 1 && UV2.x > 0. && abs(UV2.x-.27)>.002) {
        vec2 d = 2.*UV-1.;
        float core = max(0.,1.-dot(d,d));
        col *= .07 + core*(2.24-core*.88);
    } else if (kind == 3) {
        // Small ridged composite panels, with a smooth vignette around the fixing holes.
        vec2 edge = .5-abs(UV-.5);
        float edge2 = min(edge.x,edge.y);
        vec2 cell = fract(UV*vec2(41.,57.))-.5;
        float grip = max(0.,1.-abs(cell.x-cell.y)*7.-abs(cell.y+cell.x)*1.49);
        col *= .71+.21*smoothstep(.0,.014,edge2) + grip*.37;
        col *= .61+.39*smoothstep(.003,.009,length(edge-vec2(.026,.019)));
    }
    ALBEDO = OUTPUT_IS_SRGB ? col : col*col;
}
