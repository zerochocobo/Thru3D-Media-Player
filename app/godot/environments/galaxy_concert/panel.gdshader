shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D picture : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 spill = vec3(1.,.58,.29);
uniform vec3 fan = vec3(.1,.93,.94);
uniform float clock = 0.;
uniform float chase = -1.;
uniform bool stand = false;
uniform bool wings_idle = false;
varying vec3 tint;
varying vec3 ember;

void vertex() {
    tint = COLOR.rgb;
    // The eclipse only occupies idle screens. Compute time-dependent directions
    // on these twelve vertices, so the film itself never receives this light.
    if (!stand) {
        // The two outboard panels magnify opposite limbs of the same corona.
        // The returns in fallback mode must retain the full, unshifted UV range.
        if (!wings_idle && abs(VERTEX.x)>23.) {
            UV = (UV-.5)*.395 + vec2(.498+.243*sign(VERTEX.x), .41);
        }
        float angle = 2.64 + clock*.193;
        ember = vec3(cos(angle),sin(angle),.5+.5*sin(clock*1.27));
    }
    if (stand) {
        // Match the lamp routes baked in bowl.gd. From the two sides of the
        // stage the light travels around the bowl and climbs one tier at a time.
        float around = 1.-abs(atan(VERTEX.x,VERTEX.z+20.))/PI;
        float route = .48+.32*around+.0055*(VERTEX.y-1.);
        float reply = 1.-smoothstep(.0,.127,abs(chase-route));
        tint *= vec3(.35,.37,.50) + spill*.23 + fan*(.13+.61*reply);
    }
}

void fragment() {
    vec3 c;
    if (wings_idle) {
        // Quiet, content-free side fill if there are not two compositor slots to spare.
        float u = abs(UV.x-.5);
        float y = abs(UV.y-.5);
        float band = max(0., .39+.11*sin(clock*.49+u*5.)-y);
        c = spill * (.032+band*.22+smoothstep(.4,.5,y)*.22);
    } else {
        c = texture(picture, UV).rgb * tint;
        if (!stand) {
            // No UV displacement. The silhouette, horizon and black of the screens stay fixed.
            vec2 disc = (UV-vec2(.498,.418))*vec2(1.777778,1.);
            float beam = dot(disc,ember.xy);
            float rim = max(0.,1.-abs(dot(disc,disc)-.139)*11.);
            float sweep = smoothstep(.14,.38,beam)*rim;
            float bead = smoothstep(.31,.38,beam)*rim;
            float caustic = clamp(c.r*1.45,0.,1.);
            c *= .94+.073*ember.z+vec3(.39,.56,.77)*sweep;
            c += vec3(.201,.180,.105)*bead*bead*caustic*(.67+.33*ember.z);
        }
    }
    ALBEDO = OUTPUT_IS_SRGB ? c : pow(max(c,vec3(0.)),vec3(2.2));
}
