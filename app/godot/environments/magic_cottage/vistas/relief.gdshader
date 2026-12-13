shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

// One compressed, mipmapped fetch. The material selectors share the unused
// alpha byte of the opaque colour attribute. UVs are anchored in the room.
uniform sampler2D fields : filter_linear_mipmap, repeat_enable;
uniform vec3 room_light = vec3(1.);
uniform vec3 sky_gain = vec3(1.);
uniform vec3 haze = vec3(.71,.77,.80);
uniform float veil = 0.;
uniform float scene_time = 0.;
uniform float activity = 1.;
uniform bool fine = true;
uniform bool ocean = false;
uniform bool orbital = false;
uniform float night = 0.;
uniform vec4 palette = vec4(0.);
uniform vec4 passage = vec4(0.);
varying vec3 weights;

void vertex() {
	vec3 p = VERTEX;
	float layer = round(COLOR.a * 255.);
	bool sky = layer < 1.5 || (layer >= 5. && layer <= 6.);
	if (layer >= 5. && layer <= 6.) {
		float day = smoothstep(.16,.6,palette.y + .54*(palette.x+palette.z));
		VERTEX.xy = mix(vec2(-8.,15.),p.xy,layer < 5.5 ? 1.-day : day);
	}
	bool stars = abs(layer-4.) < .5;
	bool leaves = abs(layer - 3.) < .5;
	float distance_out = length(p);
	float falloff = smoothstep(7., 49., distance_out);
	float light = dot(COLOR.rgb, vec3(.35,.5,.15));
	float t = scene_time;
	float overcast = veil * (.81 + .15*sin(t*.12+p.x*.19+p.z*.032));
	vec3 gain = sky_gain;
	// Preserve amber windows and the pale disc even after dusk.
	float lamp = sky ? smoothstep(.89,.984,light) : smoothstep(.70,.88,light) * smoothstep(.17,.42,COLOR.r-COLOR.b);
	gain = mix(gain, vec3(1.,.92,.81), night*lamp*.84);
	if (stars) {
		float appear = smoothstep(.35,.97,night)*(1.-veil);
		VERTEX.xy -= (COLOR.rg-.5)*(.25*COLOR.b)*(1.-appear);
		COLOR.rgb = vec3(.83,.91,1.)*(.71+.31*COLOR.b);
		UV = vec2(0.);
		weights = vec3(0.);
		gain = vec3(1.);
	} else if (sky) {
		UV = vec2(.81*p.x+.38*p.z,p.y-.16*p.z)*.009 + vec2(t*.0011,0.);
		weights = vec3(.47 + veil*.16,0.,0.) * (1.-.77*lamp);
		if (orbital) weights *= .65;
		if (ocean) {
			float shaft = sin(p.x*.48 + p.y*.26 + sin(p.z*.43+t*.26) + t*.23);
			gain *= 1. + activity * .19*shaft;
			gain *= 1. - .23*passage.w;
		}
	} else {
		UV = vec2(p.x + p.z*.38, p.y - p.z*.72 + p.x*.17) * (leaves ? .20 : .107);
		weights = leaves ? vec3(0.,0.,.83) : vec3(.12,.38,0.);
		weights *= (1.-.54*falloff)*(1.-.85*lamp);
		float shadow = sin(p.x*.28+p.z*.12+t*.11 + sin(p.y*.71+t*.23));
		gain *= 1. + activity * (.07 + .08*veil)*shadow;
	}
	vec3 lit = COLOR.rgb*gain;
	if (sky) {
		// Retain the painted aureole, change the air behind it with elevation.
		float high = smoothstep(-.04,.68,p.y/max(distance_out,.1));
		vec3 air = mix(vec3(1.,.75,.55),vec3(.39,.55,.75),high)*palette.x
			+ mix(vec3(.82,.9,.96),vec3(.21,.48,.78),high)*palette.y
			+ mix(vec3(1.,.55,.29),vec3(.32,.22,.46),high)*palette.z
			+ mix(vec3(.17,.23,.38),vec3(.028,.058,.18),high)*palette.w;
		float weight = dot(palette,vec4(1.));
		float horizon = smoothstep(-.05,.035,p.y/max(.1,distance_out));
		float mix_air = (.67+.13*night)*horizon*(1.-lamp);
		lit = lit*(1.-weight*mix_air) + air*mix_air;
	}
	COLOR.rgb = mix(lit, haze, overcast * (sky ? .57 : falloff*.71));
	COLOR.rgb *= room_light;
}

void fragment() {
	vec3 f = texture(fields,UV).rgb - .5;
	float relief = dot(weights,f);
	if (fine) {
		// A second frequency on high quality breaks up adjoining ridges.
		relief += .28*dot(weights,texture(fields,UV.yx*2.83+vec2(.173,.31)).rgb-.5);
	}
	ALBEDO = COLOR.rgb * (1. + relief);
}
