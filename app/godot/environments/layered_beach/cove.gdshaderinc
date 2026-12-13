#include "res://shaders/private_beach/common.gdshaderinc"
#include "res://shaders/private_beach/moving_shadow.gdshaderinc"
#include "res://environments/layered_beach/sky.gdshaderinc"
uniform sampler2D wave_slopes : filter_linear_mipmap, repeat_enable;
uniform sampler2D beach_micro_color : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D beach_macro_color : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D ground_visibility : filter_linear, repeat_disable;
uniform vec4 ground_visibility_rect;
uniform vec3 moving_ambient_color;
uniform vec3 moving_sun_color;
uniform vec3 moving_light_direction;
uniform float moving_direct_mix;
uniform float wave_slope_range = .25;
uniform bool limited_sea;

varying vec3 p;
varying vec3 local_irradiance;
varying float inland;
varying float bed_gain;
varying float cloud;
varying float dusk;

void vertex() {
	p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Each row follows the same polyline, so the distance within a triangle
	// is affine. A vertex lookup replaces the 26-point search in every pixel.
	inland = p.z - shore_z(p.x);
	float wave = sin(p.z*.75 + study_time*.8 + sin(p.x*.24)) * .012;
	VERTEX.y += .008 + wave * smoothstep(0.0, 2.0, -inland) * (1.0-smoothstep(18.0,35.0,-inland));
#ifdef BEACH_BREAKERS
	// Lift only the existing two rows over the shallow shelf. The last
	// centimetres of wash must still meet the exact terrain/water line.
	if (inland < -.1 && inland > -9.0) {
		float phase = swash_phase(p.x) - .84*inland;
		float lip = max(0.0,cos(phase-.48));
		VERTEX.y += lip*lip*.082;
	}
#endif
	p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	local_irradiance = day_mix < 1.0 ? local_light(p, vec3(0,1,0)) : vec3(0.0);
	bed_gain = 1.4;
	if (inland >= -10.0 && !limited_sea) {
		vec3 broad = textureLod(beach_macro_color, p.xz/30.0, 3.0).rgb;
		if (OUTPUT_IS_SRGB) broad = decode_srgb(broad);
		bed_gain = mix(1.15, 1.65, clamp(dot(broad, vec3(.2126,.7152,.0722))*2.5, 0.0, 1.0));
	}
	// Rough water integrates a broad patch of sky. Resolve the cloud field
	// once on the grid, leaving the moving wave normals to bend the gradient.
	dusk = beach_dusk(time_sun_direction.y);
	cloud = 0.0;
	if (!limited_sea && cloud_density > .001) {
		vec3 d = normalize(p-CAMERA_POSITION_WORLD);
		d.y = abs(d.y);
		vec2 ray = mat2(cloud_motion.xy, vec2(-cloud_motion.y,cloud_motion.x))*d.xz;
		vec2 uv = vec2(atan(ray.x,ray.y)/TAU+.5, acos(min(1.0,d.y))/PI);
		cloud = beach_cloud_opacity(textureLod(cloud_coverage,uv,5.0).r) * smoothstep(.03,.22,d.y);
	}
}

vec3 cove_reflection(vec3 ray) {
	vec3 sky = beach_sky_air(ray,day_mix,dusk);
	sky = mix(sky, mix(vec3(.006,.010,.018),vec3(.69,.73,.77),day_mix), cloud*.68);
	// Low rays looking sideways across the cove reflect the darker headlands.
	// Use a broad, low-frequency silhouette, with open water beyond the points.
	float crossing = (48.0-sign(ray.x)*p.x)/max(.05,abs(ray.x));
	float z = p.z+ray.z*crossing;
	float bank = smoothstep(-130.0,-62.0,z) * (1.0-smoothstep(-15.0,6.0,z));
	bank *= (1.0-smoothstep(2.0,18.0,max(ray.y,0.0)*crossing))*smoothstep(.0,.22,abs(ray.x));
	return mix(sky, mix(vec3(.002,.004,.007), vec3(.055,.092,.074),day_mix), .69*bank);
}

float cove_visibility(inout float ambient_mask) {
	vec2 uv = (p.xz-ground_visibility_rect.xy)/max(vec2(.01),ground_visibility_rect.zw);
	vec2 inset = min(uv,1.0-uv);
	float light = 1.0;
	if (min(inset.x,inset.y)>.01 && abs(p.x)<34.0 && p.z > -23.5) {
		vec2 stored = textureLod(ground_visibility, uv, 0.0).rg;
		ambient_mask = stored.r;
		light = stored.g;
	} else if (moving_shadow_enabled) {
		vec3 q = (moving_shadow_far_view*vec4(p,1)).xyz;
		light = moving_pcf(moving_shadow_far,q,moving_shadow_extent.y,mat3(moving_shadow_far_view)[1]);
	}
	// The screen panel is deliberately absent from the caster maps.
	float den = dot(moving_light_direction,screen_normal);
	if (screen_shadow_enabled && abs(den) >= .02 && moving_light_direction.y > 0.0) {
		float t = dot(screen_origin-p,screen_normal)/den;
		if (t>0.0) {
			vec3 hit = p+t*moving_light_direction-screen_origin;
			vec2 gap = screen_half_size-abs(vec2(dot(hit,screen_right),dot(hit,screen_up)));
			float soft = .08+t*.006;
			light *= 1.0-smoothstep(-soft,soft,min(gap.x,gap.y));
		}
	}
	return light;
}
