shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
#include "res://shaders/qiyu_menu_decode.gdshaderinc"

uniform sampler2D panorama : source_color, filter_linear_mipmap;
uniform vec4 panel : source_color;
uniform vec2 surface_size = vec2(1.37, 0.25);

void fragment() {
	vec2 p = abs((UV - vec2(0.5)) * surface_size) - surface_size * 0.5 + vec2(0.026);
	float d = length(max(p, vec2(0.0))) + min(max(p.x, p.y), 0.0) - 0.026;
	float aa = max(0.0004, fwidth(d));
	vec2 uv = vec2(UV.x, 0.465 + (UV.y - 0.5) * 2.0 * surface_size.y / surface_size.x);
	vec3 photo = texture(panorama, uv).rgb;
	float wash = smoothstep(0.10, 0.73, UV.x) * (1.0 - 0.3 * smoothstep(0.74, 1.0, UV.y));
	ALBEDO = qiyu_menu_color(mix(panel.rgb, photo, 0.045 + 0.955 * wash), FRAGCOORD.xy);
	ALPHA = (1.0 - smoothstep(-aa, aa, d)) * panel.a;
}
