shader_type spatial;
// One plate for the themed placeholder and the picture that replaces it.
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
#include "res://shaders/qiyu_menu_decode.gdshaderinc"
#include "res://shaders/menu_glass.gdshaderinc"

uniform sampler2D picture : source_color, filter_linear_mipmap;
uniform vec2 surface_size = vec2(1.0);
uniform float corner_radius = 0.022;
uniform bool has_picture = false;
uniform vec4 surface_color : source_color;
uniform vec4 tint : source_color;
varying vec3 glass_at;

void vertex() { glass_at = menu_glass_at((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz); }

void fragment() {
    float radius = min(corner_radius, min(surface_size.x, surface_size.y) * 0.5);
    vec2 q = abs((UV - vec2(0.5)) * surface_size) - (surface_size * 0.5 - vec2(radius));
    float distance = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
    float edge = max(fwidth(distance), 0.0003);
    vec4 texel = surface_color;
    if (has_picture) {
        texel = texture(picture, UV);
    } else {
        // A soft, static sweep in the palette's own colours, clear of the lower badge.
        float x = UV.x - 0.18;
        float sweep = UV.y - 0.08 - 0.58 * x * x;
        float wash = 1.0 - smoothstep(0.0, 0.55, abs(sweep));
        texel.rgb = mix(menu_glass_face(texel.rgb, glass_at), tint.rgb, 0.36 * wash * (1.0 - UV.y));
    }
    // Keep the image untouched inside a fine bevel. The lower edge falls into shade.
    float rim = smoothstep(-0.0014 - edge, -0.0014 + edge, distance);
    float light = 1.0 - 2.0 * UV.y;
    ALBEDO = mix(texel.rgb, vec3(1.0), 0.14 * rim * max(light, 0.0));
    ALBEDO *= 1.0 - 0.10 * rim * max(-light, 0.0);
    ALBEDO = qiyu_menu_color(ALBEDO, FRAGCOORD.xy);
    ALPHA = texel.a * (1.0 - smoothstep(-edge, edge, distance));
}
