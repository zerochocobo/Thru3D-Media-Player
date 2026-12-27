shader_type spatial;
render_mode blend_mix, depth_draw_never, unshaded, cull_disabled, depth_test_disabled, fog_disabled;
uniform sampler2D image_texture : source_color, filter_linear_mipmap_anisotropic;
uniform vec2 edge_feather = vec2(0.0);
uniform vec4 image_rect = vec4(0.0, 0.0, 1.0, 1.0);
// 0 one picture, 1 left and right eye side by side, 2 one above the other.
uniform int stereo_layout = 0;
uniform bool swap_eyes = false;
uniform int test_eye = -1;
varying flat float eye;
void vertex() {
	eye = float(test_eye >= 0 ? test_eye : int(VIEW_INDEX));
}
void fragment() {
	vec2 at = image_rect.xy + UV * image_rect.zw;
	if (stereo_layout > 0) {
		// Stay a texel inside the eye's own half: the filter would mix in the other eye's edge.
		vec2 margin = 1.0 / vec2(textureSize(image_texture, 0));
		at = clamp(at, margin * 2.0, vec2(1.0) - margin * 2.0);
		float half_of = swap_eyes ? 1.0 - eye : eye;
		if (stereo_layout == 1) at.x = (at.x + half_of) * 0.5;
		else at.y = (at.y + half_of) * 0.5;
	}
	vec4 image = texture(image_texture, at);
	ALBEDO = mix(vec3(0.025), image.rgb, image.a);
	vec2 fade = smoothstep(vec2(0.0), max(edge_feather, vec2(0.00001)), min(UV, vec2(1.0) - UV));
	ALPHA = fade.x * fade.y;
}
