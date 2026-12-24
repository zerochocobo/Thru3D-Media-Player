// Each eye owns a separate mip chain. Even a distant picture cannot bleed into the other eye.
uniform sampler2D left_image : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D right_image : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 crop = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec2 feather = vec2(0.0);
uniform vec4 tint : source_color = vec4(1.0);
uniform int test_eye = -1;
varying flat int eye;

void vertex() {
	eye = test_eye >= 0 ? test_eye : int(VIEW_INDEX);
	// Rear view and upside-down prints reverse horizontal disparity.
	if (MODELVIEW_MATRIX[0].x < 0.0) { eye = 1 - eye; }
}

void fragment() {
	vec2 p = crop.xy + UV * crop.zw;
	vec4 ink = eye == 0 ? texture(left_image, p) : texture(right_image, p);
	ALBEDO = ink.rgb * tint.rgb;
#ifdef SOFT_PICTURE
	vec2 fade = smoothstep(vec2(0.0), max(feather, vec2(0.000001)), min(UV, vec2(1.0) - UV));
	ALPHA = ink.a * fade.x * fade.y;
#endif
}
