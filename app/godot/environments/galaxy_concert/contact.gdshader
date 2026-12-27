shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never, blend_mix;

// Soft foot contact and a slightly longer shadow away from the stage. One surface.
void fragment() {
    vec2 d = (UV-.5)*2.;
    float r = max(.0,1.-dot(d,d));
    ALBEDO = vec3(.003,.004,.011);
    ALPHA = COLOR.r * r * r * .82;
}
