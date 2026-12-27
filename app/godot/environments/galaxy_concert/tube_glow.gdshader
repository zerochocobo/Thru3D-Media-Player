shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, blend_mix, depth_draw_never;
uniform vec3 fan = vec3(.1,.93,.94);

void vertex() {
    // Face each eye without changing the centre line.
    vec3 view=INV_VIEW_MATRIX[3].xyz-MODEL_MATRIX[3].xyz;
    vec3 lateral=cross(MODEL_MATRIX[1].xyz,normalize(view));
    float s=max(.001,length(lateral));
    VERTEX=vec3(0.,VERTEX.y,0.)+transpose(mat3(MODEL_MATRIX))*lateral*(VERTEX.x/s);
}

void fragment() {
    vec2 d=abs(UV-.5)*2.;
    d.y=max(0.,d.y-.73)*3.7;
    float gain=1.-min(1.,length(d));
    // This quad crosses XR film underlays. Its coverage, not just the emitted
    // colour, has to fade to zero or the entire billboard masks the movie.
    ALBEDO=OUTPUT_IS_SRGB ? fan:fan*fan;
    ALPHA=.43*gain*gain;
}
