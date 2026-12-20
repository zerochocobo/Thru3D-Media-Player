// QIYU factory runtime only (QiyuController.register): it encodes the eye buffer once more, so menu plates
// came out grey and washed while the decoded pictures looked right. Menus get
// the same sRGB decode as pictures. 0 off (every other headset), 1 decode, 2 decode and dither: with a linear
// 8-bit eye buffer (QiyuController.linear_eye_buffer) half a step of noise keeps the dark levels apart.
global uniform int qiyu_menu_decode;
#include "res://shaders/engine_dark_levels.gdshaderinc"

vec3 qiyu_menu_color(vec3 c, vec2 frag) {
	if (qiyu_menu_decode == 0) return c;
	c = max(c, vec3(0.0));
	c = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
	if (qiyu_menu_decode == 2) c = max(c + (fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0, vec3(0.0));
	return keep_dark_levels(c);
}
