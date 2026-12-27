// QIYU factory runtime only (QiyuController.register): it encodes the eye buffer once more, so menu plates
// came out grey and washed while the decoded pictures looked right. Menus get
// the same sRGB decode as pictures. 0 off (every other headset), 1 decode, 2 decode and dither: with a linear
// 8-bit eye buffer (QiyuController.linear_eye_buffer) half a step of noise keeps the dark levels apart.
global uniform int qiyu_menu_decode;
#include "res://shaders/engine_dark_levels.gdshaderinc"

vec3 qiyu_menu_color(vec3 c, vec2 frag) {
	if (qiyu_menu_decode == 0) return c;
	float noise = qiyu_menu_decode == 2 ? (fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0 : 0.0;
	return decode_dark_levels(c, noise);
}
