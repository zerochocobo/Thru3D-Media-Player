shader_type spatial;
render_mode unshaded, cull_disabled;
uniform vec3 moving_light_direction;
uniform vec3 moving_sun_color;
uniform vec3 moving_ambient_color;
uniform float day_mix;
varying vec3 local;
varying vec3 facing;

void vertex() {
	local = VERTEX;
	facing = normalize(MODEL_NORMAL_MATRIX*NORMAL);
}

void fragment() {
	vec3 n = normalize(facing);
	vec3 dye = COLOR.rgb;
	if (OUTPUT_IS_SRGB) dye *= dye;
	// A narrow rim catches light even on the flat faces of the moulds.
	float core = 1.-smoothstep(.013,.07,length(local.xy));
	float top = smoothstep(.001,.056,local.y);
	float glint = 1.-smoothstep(.002,.012,length(local.xy-vec2(-.015,.02)));
	vec3 sun = moving_sun_color*(.18+.74*max(.0,dot(n,moving_light_direction)));
	vec3 day = mix(dye,vec3(1.),.09)*(moving_ambient_color+sun)*(.52+.25*top+.24*core);
	vec3 lit = dye*(.61+.56*core)+vec3(.37,.22,.10)*core*core;
	vec3 color = mix(lit,day,day_mix)+glint*vec3(.47,.43,.36);
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(max(vec3(.0),color)) : color;
}
