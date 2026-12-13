shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/private_beach/common.gdshaderinc"
#include "res://shaders/private_beach/moving_shadow.gdshaderinc"
#include "res://environments/beach_v3/evening.gdshaderinc"
uniform sampler2D wood_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 moving_ambient_color;
uniform vec3 moving_sun_color;
uniform vec3 moving_light_direction;
uniform float moving_direct_mix = 1.;
uniform int surface_kind;
varying vec3 point;
varying vec3 facing;
varying vec3 bounce;

void vertex() {
	point = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	facing = normalize(MODEL_NORMAL_MATRIX*NORMAL);
	bounce = vec3(.0);
	if (day_mix<1.) {
		vec3 delta = point-lamp_position;
		float lamp = .17/(1.+dot(delta,delta)*1.65);
		bounce = local_light(point,facing)+(1.-day_mix)*(strand_light(point,facing)+vec3(1.,.46,.12)*lamp);
	}
}
void fragment() {
	vec3 n = normalize(facing);
	vec3 base = vec3(.047,.054,.06);
	if (surface_kind == 0) {
		vec3 scan = texture(wood_color,UV).rgb;
		if (OUTPUT_IS_SRGB) scan = decode_srgb(scan);
		// Scuffed varnish scatters some of the warm sand return.
		base = scan*vec3(.92,1.09,1.15)+vec3(.046,.031,.019);
	} else if (surface_kind == 1) {
		vec2 thread = UV/vec2(.0012,.0014);
		vec2 wave = vec2(thread.x-thread.y,thread.x+thread.y);
		vec2 weave = (1.-smoothstep(vec2(.2),vec2(.5),fwidth(wave)))*cos(wave*6.283185);
		base = vec3(.52,.47,.39)*(1.+.01*(weave.x-weave.y));
	}
	vec3 hemi = mix(vec3(.46,.33,.24),vec3(1.),.5+.5*n.y);
	float sun = max(0.,dot(n,moving_light_direction))*moving_direct_mix;
	if (sun>0.) sun *= moving_visibility(point,n)*sun_visibility(point);
	vec3 color = base*(moving_ambient_color*hemi*COLOR.r+moving_sun_color*sun+bounce);
	vec3 h = normalize(moving_light_direction+normalize(CAMERA_POSITION_WORLD-point));
	color += moving_sun_color*sun*pow(max(dot(n,h),.0),32.)*(surface_kind==1 ? .015 : .05);
	ALBEDO = OUTPUT_IS_SRGB ? encode_srgb(color) : color;
}
