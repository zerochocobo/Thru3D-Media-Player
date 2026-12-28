uniform float clock = 0.;
uniform float wave = 0.;
uniform float follow = 0.;
uniform vec3 fan = vec3(.04,.9,1.);
// Radians between the earliest and the latest guest. Wider while a film plays.
uniform float loose = 1.9;

mat2 turn_fan(float a) {
    float c = cos(a), s = sin(a);
    return mat2(vec2(c,s),vec2(-s,c));
}

float breathing(vec4 seed) {
    return sin(clock * (1.6 + seed.y * .7) + seed.x * 6.2831853);
}

vec2 body_sway(vec4 seed, float pulse) {
    float phase = seed.r * 6.2831853;
    return vec2(.014*pulse + .007*sin(clock*1.7 + phase), .006*sin(clock*2.37 + phase));
}

// Only near guests call this. The mid-field atlas keeps its current motion.
// A small-angle roll about the waist keeps the stick, grip and light axis
// attached. The photographer and guests listening to the song stand still.
float cheer_roll(vec4 seed, float shoulder_wave) {
    float energy = .45 + .55 * seed.y;
    if (seed.z < .17 || seed.a > .995) energy = 0.;
    if (abs(fract(seed.a*2.)-.5) < .01) energy = .93;
    return -.068 * energy * mix(shoulder_wave, wave, .31*seed.z) * follow;
}

// The body keeps the arm's time: x leans with the light, y dips the knees on
// each beat, z is a slow change of the standing leg. The photographer is steady.
vec3 groove(vec4 seed) {
    float solo = sin(clock * 2.455 + loose * (seed.r - .5) + .38);
    float beat = mix(solo, wave, follow);
    float leg = clamp(2.4 * sin(clock * (.23 + .11*seed.z) + seed.g * 6.2831853), -1., 1.);
    return vec3(beat, beat*beat, leg) * (seed.a > .995 ? .28 : 1.);
}

// One bend for skin, cloth, hood, grip and tube, so nothing slides apart. The
// feet stay planted and nobody ever stands taller than the measured pose.
vec3 dance(vec3 p, vec3 g) {
    float hip = smoothstep(.04,.90,p.y);
    float chest = smoothstep(.88,1.40,p.y);
    float knee = clamp(1.-abs(p.y-.48)*2.4,0.,1.);
    float tilt = -(.016*g.x + .026*g.z) * chest;
    float twist = (.060*g.x - .045*g.z) * chest;
    p.x += (.012*g.x + .027*g.z) * hip * (1.-.80*chest);
    p.y -= .019 * g.y * hip;
    p.z -= .034 * g.y * knee * knee;
    p.xz += twist * vec2(p.z+.02,-p.x);
    p.xy += tilt * vec2(-(p.y-1.15),p.x);
    return p;
}

vec3 dance_normal(vec3 n, float y, vec3 g) {
    float chest = smoothstep(.88,1.40,y);
    n.xz += (.060*g.x - .045*g.z) * chest * vec2(n.z,-n.x);
    n.xy += -(.016*g.x + .026*g.z) * chest * vec2(-n.y,n.x);
    return n;
}

vec2 roll_upper(vec2 xy, float roll) {
    return xy + roll * vec2(-xy.y, xy.x);
}

// Same rest-space elbow pivot for the forearm, fingers, tube and luminous envelope.
mat2 arm_rotation(vec4 seed, float handed, float weight) {
    // A shared tempo, a quarter of the drum rate in performers.gdshader.
    float solo = sin(clock * 2.455 + loose * (seed.r - .5));
    float direction = mix(solo, wave, follow);
    float bend = seed.a > .995 ? solo * .013 : -.35 * handed * direction * (.91 + .16 * seed.x);
    return turn_fan(bend * weight);
}
