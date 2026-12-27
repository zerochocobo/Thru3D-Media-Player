shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

// Satin-finished handrail. A narrow stripe from the stage and the cold softbox of
// the sky move across the metal when the viewer leans even a few centimetres.
uniform vec3 spill = vec3(1.,.64,.42);
uniform vec3 fan = vec3(.12,.84,1.);
uniform float follow = 0.;
uniform float chase = -1.;
varying vec3 local;
varying vec3 to_eye;
varying vec3 across;

void vertex(){
    local = VERTEX;
    across = vec3(UV.x,UV2.xy);
    to_eye = (-MODELVIEW_MATRIX[3].xyz) * mat3(MODELVIEW_MATRIX) - VERTEX;
}

void fragment(){
    vec3 v = normalize(to_eye);
    vec3 n = normalize(across);
    vec3 refl = reflect(-v,n);
    float top = max(0.,n.y);
    float edge = 1.-clamp(dot(n,v),0.,1.);
    float roof = smoothstep(-.11,.69,refl.y);
    float stripe = max(.0, dot(refl,normalize(vec3(-.22,.53,-.84))));
    float wrap = 1.-smoothstep(.0,.21,abs(refl.y-.62));
    float key = (1.-smoothstep(.01,.073,abs(refl.y-.62))) * smoothstep(-.05,.4,-refl.z);
    float hit = (1. - smoothstep(.0,.15,abs(chase-.061))) + .4 * follow;
    vec3 cold = vec3(.11,.145,.21);
    vec3 colour = COLOR.rgb * (.166 + .12 * top);
    colour += cold * (roof*.68 + .43 * edge*edge + .24 * wrap);
    colour += mix(vec3(.91,.88,1.),spill,.48)*(.13*wrap+.175*key+.31*pow(stripe,16.));
    colour += fan * (.036+.064*hit) * (1.-roof);
    float along = dot(local,vec3(1.,.817,1.44));
    colour *= .95+.037*sin(2.*along)+.035*sin(11.*along);
    ALBEDO = OUTPUT_IS_SRGB ? colour : colour*colour;
}
