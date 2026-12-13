shader_type spatial;
render_mode unshaded, cull_disabled;
#include "res://shaders/private_beach/common.gdshaderinc"
#include "res://environments/beach_v3/evening.gdshaderinc"
uniform sampler2D growth : source_color, hint_default_white, filter_linear_mipmap;
uniform vec3 dye = vec3(1.);
uniform float roughness = .45;
uniform bool linear_tint = false;
uniform vec3 moving_ambient_color;
uniform vec3 moving_sun_color;
uniform vec3 moving_light_direction;
uniform float moving_direct_mix = 1.;
varying vec3 point;
varying vec3 facing;

void vertex() {
	point = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	facing = MODEL_NORMAL_MATRIX*NORMAL;
}

void fragment() {
	vec3 n = normalize(facing);
	vec3 view = normalize(CAMERA_POSITION_WORLD-point);
	if (dot(n,view)<0.) n = -n;
	vec3 pigment = texture(growth,UV).rgb*COLOR.rgb;
	if (OUTPUT_IS_SRGB && !linear_tint) pigment = decode_srgb(pigment);
	pigment *= dye;
	// Only the direct light and its specular reflection fall into the
	// projection screen's shadow. Keep skylight and light from the film.
	float sun = moving_direct_mix*sun_visibility(point);
	float diffuse = max(.0,dot(n,moving_light_direction))*smoothstep(-.74,-.16,n.y);
	vec3 light = moving_ambient_color*mix(vec3(.51,.42,.35),vec3(1.),.5+.5*n.y);
	light += moving_sun_color*(diffuse*sun);
	if (day_mix<1.) light += local_light(point,n)+(1.-day_mix)*strand_light(point,n);
	vec3 h = normalize(moving_light_direction+view);
	float gloss = pow(max(0.,dot(n,h)),mix(116.,10.,roughness));
	vec3 color = pigment*light+moving_sun_color*(.16*gloss*sun*(1.-roughness));
	ALBEDO = OUTPUT_IS_SRGB ? encode_srgb(color) : color;
}
