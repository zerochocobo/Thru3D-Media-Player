shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "outside.gdshaderinc"

uniform sampler2D canyon : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D surface : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D fields : filter_linear_mipmap, repeat_enable;
uniform vec3 room_light = vec3(1.);
uniform vec4 passage;
uniform vec3 haze;
uniform float veil;
uniform bool fine = true;

void vertex() {
	// Small current through the flexible sea fans. Leave the reef still.
	if (COLOR.a>.1 && COLOR.a<.9) {
		float bend = .177*activity*(COLOR.a-.12549)*sin(scene_time*.87+VERTEX.z*.74+VERTEX.x*.47);
		VERTEX.xz += vec2(.36,.81)*bend;
	}
	sea_pos = VERTEX;
	SEA_PROJECTION;
	// Layer 1 is the closed water column. All nearer objects keep depth.
	if (COLOR.a < .01) {
		float shaft = sin(VERTEX.x*.48+VERTEX.y*.26+sin(VERTEX.z*.43+scene_time*.26)+scene_time*.23);
		COLOR.rgb *= 1. + .32*activity*shaft;
	}
}

vec3 water(vec3 d, vec3 shafts) {
	// Overlap two offset banks instead of mirroring at the side windows.
	float az = atan(d.x,-d.z+.00001);
	float edge = abs(az);
	vec2 uv = vec2(.5+az*.453,clamp(.56-d.y*.91,.003,.997));
	vec3 reef = texture(canyon,uv).rgb;
	if (edge>.88) {
		vec2 next = vec2(.5+sign(az)*(.408*(edge-.91)-.49),uv.y+.091);
		float uneven = .045*sin(d.y*21.)+.027*sin(d.y*62.);
		reef = mix(reef,texture(canyon,next).rgb*.67,smoothstep(.92,1.095,edge+uneven));
	}
	float back = smoothstep(1.59,2.95,edge);
	reef = mix(reef,vec3(.015,.18,.28),back);
	reef *= vec3(.83,.99,.86)*(.43+.57*smoothstep(-.18,.29,d.y));
	// Independent overhead disk with two moving surface slopes. Normals
	// modulate the transmitted light, never the geometry of the canyon.
	float top = smoothstep(.27,.62,d.y);
	vec3 light = reef;
	if (d.y>.27) {
		vec3 ceiling = texture(surface,.5+d.xz*.478).rgb;
		vec2 q = d.xz/max(.32,d.y);
		float crest = caustic(vec3(q.x*5.,0.,q.y*5.));
		ceiling *= vec3(.68,.83,.91)*(.95+crest*.49);
		if (fine) {
			// Broad swells change the incidence angle behind the fine capillaries.
			vec2 slope = vec2(.16,.075)*cos(dot(q,vec2(23.,11.))+scene_time*1.43)
				+ vec2(-.04,.12)*cos(dot(q,vec2(-16.,49.))-scene_time*1.87);
			float glint = smoothstep(.81,.99,dot(d,normalize(vec3(slope.x+.28,1.,slope.y-.49))));
			ceiling += vec3(.19,.14,.095)*activity*glint;
		}
		light = mix(reef,ceiling,top);
	}
	light += shafts*vec3(.22,.32,.27)*smoothstep(-.26,.46,d.y);
	return light*(1.-.18*passage.w);
}

void fragment() {
	vec3 lit;
	if (COLOR.a < .01) {
		lit = water(normalize(sea_pos-vec3(0.,1.15,1.82)),COLOR.rgb);
	} else {
		vec2 q = vec2(sea_pos.x+sea_pos.z*.38,sea_pos.y-sea_pos.z*.72+sea_pos.x*.17)*.21;
		float relief = texture(fields,q).g-.5;
		if (fine) { relief += .43*(texture(fields,q.yx*2.83).g-.5); }
		float sun = caustic(sea_pos);
		vec3 base = COLOR.rgb*vec3(.89,.91,1.1);
		// Layer 7 marks real ledges. Project a fixed patch of the distant
		// reef onto the broken edges only on the high quality idle path.
		if (COLOR.a<.034) {
			base = base*vec3(1.21,1.34,1.11)+vec3(.016,.042,.028);
			sun *= .43;
		}
		if (fine && COLOR.a<.034) {
			vec2 bank = vec2(.89,.63)+.126*sin(q*.95);
			vec3 mineral = texture(canyon,bank).rgb;
			base *= .67 + 1.22*mineral.g + .56*mineral.r;
		}
		if (COLOR.a>.034 && COLOR.a<.9) { base *= vec3(1.23,1.08,.93); }
		lit = base*(.91+relief*.74)+(base+.055)*vec3(.59,1.06,1.21)*sun;
		lit = mix(lit,vec3(.015,.17,.27),.42*smoothstep(9.,33.,length(sea_pos)));
	}
	float clear = open_water();
	ALBEDO = room_light*peripheral(clear,room_light.y)*mix(outside(lit,clear),haze,veil*.56*clear);
}
