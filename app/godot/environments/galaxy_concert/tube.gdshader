shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 fan = vec3(.1,.93,.94);
varying vec3 shaft;

void vertex() {
    shaft = normalize(MODELVIEW_MATRIX[1].xyz);
}

void fragment() {
    float v = abs(dot(normalize(NORMAL),VIEW));
    float highlight = pow(v,22.);
    vec3 shell = vec3(.027,.033,.051)+vec3(.62,.65,.7)*UV.x*(.16+.7*v+.45*highlight);
    float emitter = max(fan.x,max(fan.y,fan.z));
    vec3 c;
    if (UV.y>.082) {
        // The thin milky core follows the length of the insert, even with
        // the wand tilted away from the eye. Keep darker transparent edges.
        float across = dot(cross(shaft, NORMAL), VIEW);
        across *= inversesqrt(max(.028, 1.-pow(abs(dot(shaft, VIEW)), 2.)));
        float radius = across*across;
        float body = smoothstep(.082,.094,UV.y)*(1.-smoothstep(.330,.334,UV.y));
        float frosted = .43 + .36*v + .102*(1.-radius);
        float centre = .066*max(0.,1.-radius*3.)+.64*exp2(-radius*53.);
        float rim = max(0.,1.-abs(across+.765)*18.);
        float bevel = .18 + .18*highlight + .1*smoothstep(.335,.343,UV.y);
        c = fan*(frosted*mix(.52,1.,body)) + emitter*vec3(mix(bevel,centre,body)+rim*rim*.24);
        c += fan*.10*smoothstep(.336,.339,UV.y);

    } else {
        c = shell + fan * (.08+.42*smoothstep(.06,.082,UV.y))*(v*.6+.4) + vec3(.11*highlight);
    }
    ALBEDO = OUTPUT_IS_SRGB ? c : c*c;
}
