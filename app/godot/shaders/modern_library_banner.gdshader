shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
#include "res://shaders/qiyu_menu_decode.gdshaderinc"
#include "res://shaders/menu_glass.gdshaderinc"

uniform sampler2D panorama : source_color, filter_linear_mipmap;
uniform vec4 panel : source_color;
uniform vec2 surface_size = vec2(1.37, 0.25);
// 0: library panorama, 1: widescreen artwork, 2: picture with a bottom caption.
uniform int artwork = 0;
varying vec3 glass_at;

void vertex() { glass_at = menu_glass_at((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz); }

void fragment() {
	vec2 p = abs((UV - vec2(0.5)) * surface_size) - surface_size * 0.5 + vec2(0.026);
	float d = length(max(p, vec2(0.0))) + min(max(p.x, p.y), 0.0) - 0.026;
	float aa = max(0.0004, fwidth(d));
	vec2 uv = vec2(UV.x, 0.465 + (UV.y - 0.5) * 2.0 * surface_size.y / surface_size.x);
	float wash = smoothstep(0.10, 0.73, UV.x) * (1.0 - 0.3 * smoothstep(0.74, 1.0, UV.y));
	wash = 0.045 + 0.955 * wash;
	if (artwork != 0) {
		vec2 pixels = vec2(textureSize(panorama, 0));
		float ratio = surface_size.x * pixels.y / (surface_size.y * pixels.x);
		uv = (UV - 0.5) * min(vec2(1.0), vec2(ratio, 1.0 / ratio)) + 0.5;
		wash = artwork == 1 ? mix(0.55, 1.0, smoothstep(0.24, 0.43, UV.x))
			: mix(1.0, 0.08, smoothstep(0.36, 0.98, UV.y));
	}
	vec3 photo = texture(panorama, uv).rgb;
	vec3 ground = artwork == 0 ? menu_glass_face(panel.rgb, glass_at) : panel.rgb;
	ALBEDO = qiyu_menu_color(mix(ground, photo, wash), FRAGCOORD.xy);
	ALPHA = (1.0 - smoothstep(-aa, aa, d)) * panel.a;
}
