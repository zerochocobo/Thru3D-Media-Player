shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
#include "swing.gdshaderinc"

void vertex() {
    VERTEX += crowd_motion(COLOR, NORMAL, UV2, 2);
}

void fragment() {
    // Match people/halo.gdshader, with distances already in metres.
    vec2 d = vec2(UV.x, max(0., abs(UV.y) - .115));
    float falloff = 1. - smoothstep(.015,.091,length(d));
    ALBEDO = fan;
    ALPHA = .17 * falloff * falloff;
}
