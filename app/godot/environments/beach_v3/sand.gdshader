shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/private_beach/common.gdshaderinc"
#include "res://environments/beach_v3/wash.gdshaderinc"
#include "res://environments/beach_v3/evening.gdshaderinc"
#include "res://shaders/private_beach/moving_shadow.gdshaderinc"
uniform sampler2D micro_color : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_color : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D wind : filter_linear_mipmap, repeat_enable;
uniform sampler2D roots : filter_linear, repeat_disable;
uniform sampler2D ground_visibility : filter_linear, repeat_disable;
uniform vec4 ground_visibility_rect;
uniform sampler2D grill_ground_contact : filter_linear_mipmap, repeat_disable;
uniform vec4 grill_contact_world;
uniform sampler2D vegetation_contact : filter_linear_mipmap, repeat_disable;
uniform vec4 vegetation_contact_rect;
uniform sampler2DArray relief : filter_linear, repeat_disable;
uniform sampler2D page_table : filter_nearest, repeat_disable;
uniform vec4 page_info;
uniform bool has_marks;
uniform bool limited;
uniform vec4 ember_a;
uniform vec4 ember_b;
uniform vec3 moving_ambient_color;
uniform vec3 moving_light_direction;
uniform vec3 moving_sun_color;
uniform float moving_direct_mix;
varying vec3 p;
varying vec3 local_irradiance;
varying vec3 screen_shadow;
varying vec3 normal_world;
varying float inland;
varying vec3 exposure;
varying float eye_distance;
varying vec2 wind_uv;

void vertex() {
	p = VERTEX;
	normal_world = normalize(NORMAL);
	eye_distance = distance(CAMERA_POSITION_WORLD,p);
	local_irradiance = day_mix < 1.0 ? local_light(p,normal_world) : vec3(0.0);
	if (day_mix < 1.0) local_irradiance += (1.0-day_mix)*strand_light(p,normal_world);
	inland = p.z-shore_z(p.x);
	// The broad scan breaks up repetition. Fade to the perimeter material
	// along the common edge, and to the submerged bed at the swash.
	vec3 macro = textureLod(macro_color,p.xz/30.0,3.0).rgb;
	if (OUTPUT_IS_SRGB) macro = decode_srgb(macro);
	float luma = dot(macro,vec3(.2126,.7152,.0722));
	float edge = min(35.0-abs(p.x),min(21.0-p.z,p.z+24.0));
	float blend = smoothstep(.0,5.0,edge)*smoothstep(.3,4.0,inland);
	float packet = clamp((luma-.12)*3.2,0.0,1.0);
	exposure = vec3(mix(1.15,1.65,clamp(luma*2.5,0.0,1.0)),blend,.52+.48*packet);
	wind_uv = p.xz/3.7+vec2(.23,-.18)*luma;
	// For a planar panel the projected coordinates and depth are affine.
	// Compute the ray-plane intersection once per vertex, not per grain.
	float den = dot(screen_normal,moving_light_direction);
	screen_shadow = vec3(0.0,0.0,-1.0);
	if (abs(den)>.02 && moving_light_direction.y>0.0 && screen_shadow_enabled) {
		float t = dot(screen_normal,screen_origin-p)/den;
		vec3 hit = p+t*moving_light_direction-screen_origin;
		screen_shadow = vec3(dot(hit,screen_right),dot(hit,screen_up),t);
	}
}

void fragment() {
	vec3 bed = texture(micro_color,p.xz*.5).rgb;
	if (!limited && OUTPUT_IS_SRGB) bed = decode_srgb(bed);
	vec3 n = normal_world;
	float wet = 0.0;
	float wash = 1.0;
	if (inland < uprush_offset+.65) {
		vec2 levels = wash_levels(p.x,swash_phase(p.x),uprush_offset);
		wet = 1.0-smoothstep(levels.y-.13,levels.y+.40,inland);
		wash = smoothstep(levels.x-.01,levels.x+.19,inland);
	}
	float density = exposure.y;
	vec3 albedo = exposure.x*mix(vec3(1.0),vec3(1.24,1.18,1.10),density);
	if (abs(p.x)>15. || p.z>16.)
		albedo *= 1.-.71*textureLod(roots,p.xz/vec2(128.,96.)+.5,0.).r;
	// With no raking daylight the base scan already carries the grain.
	// Fade the extra wind normal out at dusk on the minimum tier. Written
	// grooves and the hot ash retain their own detail in both tiers.
	float wind_gain = limited ? smoothstep(.0,.24,day_mix) : 1.;
	float grit = 0.0;
	if (wind_gain>0. && eye_distance < 15.0) {
		vec3 wind_sample = texture(wind,wind_uv).rgb;
		float fade = 1.0-smoothstep(6.0,15.0,eye_distance);
		float relief_strength = fade*wind_gain*mix(.27,exposure.z,density)*(1.0-.85*wet);
		n.xz += (wind_sample.xy-.502)*(.9*relief_strength);
		grit = (wind_sample.z-.5)*wind_gain;
		albedo *= 1.0+grit*.94*relief_strength;
	}
	if (has_marks && eye_distance < 12.0) {
		vec2 page = p.xz*page_info.w;
		vec2 address = page/vec2(64.0,40.0)+.5;
		float id = floor(textureLod(page_table,address,0.0).r*255.0+.5);
		if (id > 0.0) {
			vec3 uv = vec3((fract(page)*page_info.x+page_info.z)/page_info.y,id-1.0);
			vec4 mark = textureLod(relief,uv,0.0);
			// Offset each eye along its own viewing ray, with a limit inside
			// the shared border. The navigation mesh remains unchanged.
			if (!limited && mark.a>.02 && eye_distance<5.0) {
				vec3 v = CAMERA_POSITION_WORLD-p;
				float height = (mark.b-.502)*.048;
				vec2 delta = v.xz / max(v.y,.45*eye_distance)*height;
				uv.xy += clamp(delta*(page_info.w*page_info.x),vec2(-2.4),vec2(2.4))/page_info.y;
				mark = mix(mark,textureLod(relief,uv,0.0),.72);
			}
			float weight = mark.a*wash*(1.0-smoothstep(6.0,12.0,eye_distance));
			n.xz += (mark.rg-.502)*(2.78*weight);
			float height = mark.b-.502;
			// Compressed sand darkens, the pronounced dry ridges scatter light.
			float compression = clamp(-height*3.8,0.0,1.0);
			float raised = clamp(height*12.0,0.0,1.0);
			albedo *= 1.0+weight*(raised*(.22+grit)-.48*compression);
		}
	}
	n = normalize(n);
	albedo *= mix(1.0,.46,wet);
	vec2 ground_uv = (p.xz-ground_visibility_rect.xy)/max(ground_visibility_rect.zw,vec2(.001));
	vec2 inset = min(ground_uv,1.0-ground_uv);
	vec2 mask = COLOR.gb;
	if (min(inset.x,inset.y)>.01) {
		mask = textureLod(ground_visibility,ground_uv,0.0).rg;
	} else if (moving_shadow_enabled) {
		vec3 q = (moving_shadow_far_view*vec4(p,1.0)).xyz;
		mask.g = moving_pcf(moving_shadow_far,q,moving_shadow_extent.y,mat3(moving_shadow_far_view)*normal_world);
	}
	float soot = 0.;
	float coal = 0.;
	if (p.z>5.9) {
		vec2 to_fire = p.xz-fire_position.xz;
		float radius = length(to_fire);
		soot = 1.-smoothstep(.33,.68,radius+.16*grit);
		if (radius<.55) {
			// Ash follows the sand and fades between the stones. Reuse the
			// wind field for pockets of live coal and smaller pale flakes.
			float flakes = textureLod(wind,p.zx*.47,1.).b;
			float flecks = smoothstep(.37,.62,flakes+.19*grit);
			float cover = 1.-smoothstep(.19,.48,radius+.115*(flecks-.5));
			soot *= 1.-.39*cover*flecks;
			albedo *= mix(vec3(1.),vec3(.42,.48,.61),cover);
			coal = cover*(.065+.58*flecks*flecks)*(1.-day_mix);
		}
		if (p.z > 10. && p.z < 14.) {
			vec2 a = p.xz-vec2(-5.6,10.6);
			vec2 b = p.xz-vec2(.3,13.2);
			vec2 c = p.xz-vec2(5.7,11.);
			float pole = min(dot(a,a),min(dot(b,b),dot(c,c)));
			mask *= .24+.76*smoothstep(.0,.042,pole);
		}
	}
	if (!limited) {
		vec2 grill = (p.xz-grill_contact_world.xy)/max(vec2(.001),grill_contact_world.zw);
		if (all(greaterThan(grill,vec2(0))) && all(lessThan(grill,vec2(1))))
			mask *= texture(grill_ground_contact,vec2(grill.x,1.0-grill.y)).rg;
		vec2 foliage = (p.xz-vegetation_contact_rect.xy)/max(vec2(.001),vegetation_contact_rect.zw);
		if (all(greaterThan(foliage,vec2(0))) && all(lessThan(foliage,vec2(1))))
			mask *= texture(vegetation_contact,foliage).rg;
	}
	if (screen_shadow.z>0.0) {
		vec2 edge = screen_half_size-abs(screen_shadow.xy);
		float aa = .08+screen_shadow.z*.006;
		mask.g *= 1.0-smoothstep(-aa,aa,min(edge.x,edge.y));
	}
	float direct = max(0.0,dot(n,moving_light_direction))*mask.g*moving_direct_mix;
	vec3 ambient = moving_ambient_color*(mask.r*(.64+.36*n.y));
	vec3 incident = ambient+moving_sun_color*direct+local_irradiance;
	if (ember_a.w > 0.0) {
		vec3 da = ember_a.xyz-p;
		float glow = ember_a.w / (.035+dot(da,da));
		if (ember_b.w > 0.0) {
			vec3 db = ember_b.xyz-p;
			glow += ember_b.w / (.035+dot(db,db));
		}
		incident += vec3(1.0,.46,.12)*glow;
	}
	vec3 color = albedo*incident*(1.-.83*soot);
	// The compatibility renderer outputs display colour. For the minimum
	// quality tier apply the light gain in gamma space to the original scan.
	bool fast = limited && OUTPUT_IS_SRGB;
	if (fast) color = bed*sqrt(max(vec3(.0),color));
	else color *= bed;
	if (coal>0.) color += (fast ? vec3(1.,.43,.1) : vec3(1.,.14,.017))*coal*(.68+.12*fire_light.r);
	if (wet>.001) {
		vec3 half_ray = normalize(moving_light_direction+normalize(CAMERA_POSITION_WORLD-p));
		float shine = 1.0/(1.0+78.0*max(0.0,1.0-dot(half_ray,n)));
		color += moving_sun_color*(.17*wet*shine*shine*direct);
	}
	ALBEDO = OUTPUT_IS_SRGB && !fast ? encode_srgb(color) : color;
}
