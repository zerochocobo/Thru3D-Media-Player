shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/private_beach/common.gdshaderinc"
#include "res://shaders/private_beach/moving_shadow.gdshaderinc"

uniform sampler2D wood_color : source_color,filter_linear_mipmap_anisotropic,repeat_enable;
uniform vec3 moving_ambient_color;
uniform vec3 moving_light_direction;
uniform float moving_direct_mix = 1.;
uniform vec3 moving_sun_color;
uniform vec3 jetty_lamp;
varying vec3 p;
varying vec3 normal_world;
varying vec2 grain;
varying vec2 plank;
varying vec3 tone;
varying float top;
varying float pile;

void vertex() {
	p = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	normal_world = normalize(MODEL_NORMAL_MATRIX*NORMAL);
	vec3 centre = MODEL_MATRIX[3].xyz;
	// The host uses one MultiMesh for the deck and this same timber on
	// stringers and posts. Work in metres along the length of each part.
	float lateral = abs(centre.x-13.);
	bool board = lateral < .1;
	bool post = lateral > .72;
	float seed = fract(sin(dot(centre.xz,vec2(31.04,7.935)))*137.31);
	vec2 axes = board ? VERTEX.zx : VERTEX.xz;
	if (post && abs(NORMAL.y)<.5) axes = vec2(UV.x*.59,VERTEX.y);
	if (abs(NORMAL.y)<.5 && !post) axes.x = VERTEX.y;
	grain = axes*vec2(1.64,.55) + vec2(seed,fract(seed*17.213));
	plank = VERTEX.xz;
	top = (board && NORMAL.y>.95) ? 1. : 0.;
	pile = post ? 1. : 0.;
	tone = mix(vec3(.71,.62,.50),vec3(1.07,1.06,1.03),seed);
}

void fragment() {
	vec3 n = normalize(normal_world);
	vec3 scan = texture(wood_color,grain).rgb;
	if (OUTPUT_IS_SRGB) scan = decode_srgb(scan);
	float luma = dot(scan,vec3(.213,.715,.072));
	vec3 finish = (vec3(.062,.050,.037)+vec3(1.42,1.26,1.08)*luma)*tone;
	// A narrow bleached shoulder, then the recess at the board joint.
	// Filter the paired fasteners before they become subpixel.
	if (top>.5) {
		vec2 edge = vec2(.75,.10)-abs(plank);
		float d = min(edge.x,edge.y);
		float pixel = max(fwidth(plank.x),fwidth(plank.y));
		float resolve = 1.-smoothstep(.006,.032,pixel);
		float salt = 1.-smoothstep(.001,.027,d);
		float bevel = 1.-smoothstep(.0,.006,d);
		float nail = length(abs(plank)-vec2(.628,.055));
		float rim = 1.-smoothstep(.006,.011+pixel*.4,nail);
		finish *= 1.+resolve*(.31*salt-.49*bevel-.75*rim);
	}
	float wet = pile*(1.-smoothstep(.03,.32,p.y-sea_level+.075*(luma-.15)));
	finish *= mix(vec3(1.),vec3(.28,.39,.37),wet);
	float solar = max(dot(n,moving_light_direction),0.)*moving_direct_mix;
	if (solar>.0) solar *= moving_visibility(p,n)*sun_visibility(p);
	vec3 hemi = mix(vec3(.47,.39,.29),vec3(1.),.5+.5*n.y);
	vec3 light = moving_ambient_color*hemi+moving_sun_color*solar;
	vec3 d = jetty_lamp-p;
	float falloff = 1./(1.+.82*dot(d,d));
	float lamp = (1.-day_mix)*falloff*(.18+.82*max(.0,dot(n,normalize(d))));
	light += vec3(2.25,1.04,.32)*lamp;
	vec3 result = finish*light;
	ALBEDO = OUTPUT_IS_SRGB ? encode_srgb(result) : result;
}
