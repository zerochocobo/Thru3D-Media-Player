shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, fog_disabled;
uniform sampler2D tile_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform float opacity = 1.0;
uniform bool stereo_tile = false;
varying flat int eye_index;
varying vec3 sphere_direction;
uniform bool detail_projection = false;
uniform vec2 full_size = vec2(1.0);
uniform vec4 core_rect = vec4(0.0);
uniform vec4 decoded_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec3 detail_forward = vec3(0.0, 0.0, -1.0);
uniform vec3 detail_right = vec3(1.0, 0.0, 0.0);
uniform vec3 detail_up = vec3(0.0, 1.0, 0.0);
uniform float content_zoom = 1.0;
// The flip of the picture beneath (panorama_tiles.gd turns the tiles themselves over).
uniform vec2 mirror_axes = vec2(0.0);
#include "res://shaders/color_grade.gdshaderinc"
void vertex() { eye_index = int(VIEW_INDEX); sphere_direction = VERTEX; }
void fragment() {
    vec2 uv = UV;
    if (detail_projection || stereo_tile) {
        vec3 d = normalize(sphere_direction);
        if (detail_projection) {
            vec2 p = (UV - vec2(0.5)) * vec2(0.8, -0.5) / (1.4 * content_zoom);
            d = normalize(detail_forward + detail_right * p.x + detail_up * p.y);
            d.xy *= vec2(1.0) - 2.0 * mirror_axes;
        }
        vec2 pixel = vec2(atan(d.x, -d.z) / (2.0 * PI) + 0.5, 0.5 - asin(clamp(d.y, -1.0, 1.0)) / PI) * full_size;
        pixel.x += full_size.x * round((core_rect.x + core_rect.z * 0.5 - pixel.x) / full_size.x);
        if (detail_projection && (any(lessThan(pixel, core_rect.xy)) || any(greaterThanEqual(pixel, core_rect.xy + core_rect.zw)))) { discard; }
        uv = (pixel - decoded_rect.xy) / decoded_rect.zw;
    }
    if (stereo_tile) {
        vec2 eye_size = vec2(textureSize(tile_texture, 0)) * vec2(0.5, 1.0);
        uv = clamp(uv, vec2(0.5) / eye_size, vec2(1.0) - vec2(0.5) / eye_size);
        uv.x = (uv.x + float(mirror_axes.x > 0.5 ? 1 - eye_index : eye_index)) * 0.5;
    }
    vec4 color = texture(tile_texture, uv);
    ALBEDO = color_grade(color.rgb, FRAGCOORD.xy);
    ALPHA = color.a * opacity;
}
