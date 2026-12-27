shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
uniform float clock = 0.;

void vertex() {
    float id = round(COLOR.a*2.);
    float breath = sin(clock*(1.7+.29*id)+1.42*id);
    float nod = sin(4.91*clock + id*1.71); // Half the drum rate below.
    vec3 p = VERTEX;
    if (id < 1.5) {
        p.x += UV.x * (.043*breath+.006*nod);
        p.y += .013*UV.x*breath + .017*UV.y*nod;
        p.z += UV.y * .022 * nod;
        float pick = sin((id<.5 ? 10.1 : 15.3)*clock+breath);
        p.xy += max(0.,-UV2.x) * vec2(-.015,.043)*pick;
        p.xy += max(0.,UV2.x) * (id < .5 ? vec2(.032,.019) : vec2(.037,.009))*breath;
    } else {
        p.x += (UV.x - abs(UV2.x))*.023*breath;
        p.y += .018*UV.y*nod;
        p.z += .021*UV.y*nod;
        float high = step(0.,UV2.x);
        float hits = .5+.5*sin(clock*9.82 + 3.14159*high + .25*breath);
        float pitch = hits * (.46 + .50*high);
        float s = sin(pitch);
        float c = cos(pitch)-1.;
        p.y += (.028+.043*high)*abs(UV2.x)*hits + UV2.y*(s-.25*c);
        p.z += UV2.y*(c+.25*s);
    }
    VERTEX=p;
    COLOR.rgb *= .97+.05*nod;
}

void fragment() {
    ALBEDO = OUTPUT_IS_SRGB ? COLOR.rgb : pow(COLOR.rgb, vec3(2.2));
}
