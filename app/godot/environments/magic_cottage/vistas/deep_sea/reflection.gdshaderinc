#include "light.gdshaderinc"
uniform sampler2D saloon : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 room_light = vec3(1.);

// Mirror the eye vector in room space into the offline probe. Its mip
// level represents polish. Nothing needs to be drawn into a second view.
vec3 reflected(vec3 r, float roughness) {
	r /= dot(abs(r),vec3(1.));
	vec2 uv = r.xz;
	if (r.y < 0.) { uv = (1.-abs(uv.yx))*sign(uv); }
	return textureLod(saloon,uv*.5+.5,roughness).rgb;
}
