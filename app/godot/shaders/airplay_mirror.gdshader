shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
#include "res://shaders/engine_dark_levels.gdshaderinc"
uniform samplerExternalOES video_texture;
uniform mat4 surface_transform = mat4(1.0);
// QIYU factory runtime only (airplay_window.gd): same decode as web_browser_page.gdshader.
uniform bool decode_srgb = false;
uniform float decode_gamma = 1.0; // QiyuController.DISPLAY_GAMMA
uniform bool decode_dither = false;
void fragment() {
	vec2 uv = (surface_transform * vec4(UV.x, 1.0 - UV.y, 0.0, 1.0)).xy;
	vec3 color = texture(video_texture, uv).rgb;
	if (decode_srgb) {
		if (decode_gamma != 1.0) color = pow(max(color, vec3(0.0)), vec3(decode_gamma));
		color = decode_dark_levels(color, decode_dither ? (fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0 : 0.0);
	}
	ALBEDO = color;
}
