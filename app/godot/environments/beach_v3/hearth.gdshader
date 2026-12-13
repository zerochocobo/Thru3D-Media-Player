shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/private_beach/common.gdshaderinc"

uniform sampler2D stone_scan : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D bark : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 moving_ambient_color;
uniform vec3 moving_sun_color;
uniform vec3 moving_light_direction;
uniform float moving_direct_mix;
uniform bool limited;
varying vec3 p;
varying vec3 facing;

void vertex() {
	p = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	facing = normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
float fleck(vec2 uv) {
	vec3 v = texture(stone_scan,uv).rgb;
	return OUTPUT_IS_SRGB ? v.g : sqrt(v.g);
}
void fragment() {
	vec3 n = normalize(facing);
	vec3 delta = fire_position-p;
	float r = length(delta.xz);
	float bed = 1.-smoothstep(.16,.43,r);
	float y = p.y-fire_position.y+.35;
	float occlusion = smoothstep(-.015,.092,y);
	float spark = 0.;
	vec3 pigment;
	if (UV2.x < .5) {
		// Project the original rock scan across the sphere poles and seams.
		vec3 w = n*n;
		vec3 xyz = p*2.28;
		float s;
		if (limited) s = fleck(xyz.xz+xyz.y*vec2(.46,.8));
		else s = dot(w,vec3(fleck(xyz.zy),fleck(xyz.xz),fleck(xyz.xy)));
		pigment = mix(vec3(.045,.042,.04),vec3(.35,.316,.275),smoothstep(.22,.8,s));
		pigment *= (.60+.62*UV2.y)*(.48+.52*occlusion);
	} else {
		// Bark follows the log axis. Dense irregular seams stay hot
		// near the centre, while the outward ends remain charred.
		float grain = texture(bark,UV*vec2(1.5,.64)).r;
		float coal = fleck(p.xz*6.2+p.y*vec2(3.2,1.9));
		float hot = fleck(p.zy*11.1-p.x*vec2(4.2,6.1));
		float charred = smoothstep(.19,.78,coal);
		pigment = mix(vec3(.024,.014,.01),vec3(.174,.094,.047),grain);
		pigment *= .52+.73*charred+.38*hot;
		spark = smoothstep(.36,.68,hot)*(.1+.7*charred)*bed*(1.-smoothstep(.26,.41,y));
	}
	float sun = max(.0,dot(n,moving_light_direction))*moving_direct_mix*sun_visibility(p);
	float scatter = max(.0,dot(n,normalize(delta))*.72+.28)/(1.+4.*dot(delta,delta));
	vec3 ambient = moving_ambient_color*(.63+.37*n.y);
	vec3 lit = pigment*(ambient+moving_sun_color*sun+fire_light*scatter);
	lit += vec3(1.,.135,.012)*(1.-day_mix)*spark*(.67+.13*fire_light.r);
	ALBEDO = OUTPUT_IS_SRGB ? encode_srgb(lit) : lit;
}
