shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

// Both atlases contain display-referred, prelit colours.
uniform sampler2D bodies : filter_linear_mipmap, repeat_disable;
uniform sampler2D arms : filter_linear_mipmap, repeat_disable;
#include "swing.gdshaderinc"
uniform vec3 screen = vec3(1.,.66,.39);

varying flat int part;
varying vec3 tint;
varying vec3 spill;

void vertex() {
    part = int(round(COLOR.g * 255.));
    VERTEX += crowd_motion(COLOR, NORMAL, UV2, part);
    // Neighbouring copies have different clothes, phase and motion rate.
    float gain = mix(.66, 1.42, COLOR.b);
    vec3 cloth = mix(vec3(.63,.83,1.20), vec3(1.30,.81,.63), COLOR.r);
    float jacket = part == 0 ? 1. - smoothstep(.81,1.,COLOR.a) : .67;
    float rear = smoothstep(.065,.49,abs(UV.x - .53));
    tint = (.42 + .36*screen) * mix(vec3(.93 + .14*COLOR.b), cloth * gain, jacket);
    tint *= 1. + .39 * rear;
    spill = vec3(0.);
    if (part == 1) {
        spill = fan * (.021 + .12 * smoothstep(.10,.38,UV2.y));
    } else if (part == 0) {
        // Pickup on hair, shoulder and back from the phones, rods and roof.
        vec3 reflected = fan * (.010+.034*COLOR.r) + vec3(.017,.021,.035);
        spill = reflected * COLOR.a * (.20 + .80*rear) * (.55 + .74*COLOR.b);
        // Only articulated limbs need a hinge. Torso UV2 holds the baked
        // rim and low aisle bounce, neutral (1,0) in the packed sections.
        tint *= UV2.x;
        spill = spill * UV2.x + vec3(.034,.037,.054) * UV2.y;
    }
}

void fragment() {
    vec3 col;
    if (part == 2) {
        float profile = max(0.,1. - UV.x*UV.x);
        float power = max(fan.r,max(fan.g,fan.b));
        vec3 unlit = vec3(.038,.042,.054) * (1. - power);
        col = unlit + fan * (.54 + .49 * profile) + vec3(.24 * power * profile*profile*profile);
        if (UV.y < 0.) col = vec3(.047,.053,.074);
    } else if (part == 3) {
        col = (.061 + .064*UV.x*UV.x) * tint;
    } else {
        vec4 baked = part == 0 ? texture(bodies, UV) : texture(arms, UV);
        if (baked.a < (part == 0 ? .4 : .29)) discard;
        col = baked.rgb * tint + spill;
    }
    ALBEDO = OUTPUT_IS_SRGB ? col : pow(max(col, vec3(0.)), vec3(2.2));
}
