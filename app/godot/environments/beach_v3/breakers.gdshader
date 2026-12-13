shader_type spatial;
render_mode unshaded, cull_back;

#define BEACH_BREAKERS
#include "res://environments/layered_beach/cove.gdshaderinc"
#include "res://environments/beach_v3/wash.gdshaderinc"

uniform sampler2D breaker_field : filter_linear_mipmap, repeat_enable;

// The red and green channels describe the crossing wind. The blue and alpha
// channels carry bubble walls and the larger gaps between islands of foam.
void fragment() {
	vec2 dx = dFdx(p.xz), dy = dFdy(p.xz);
	float width = length(abs(dx)+abs(dy));
	// The wind cuts across the swell. A shorter crosswind fetch breaks
	// up long glints without adding a second sample on the minimum tier.
	vec2 drift = p.xz-study_time*vec2(.092,.38);
	vec2 long_uv = drift*vec2(.116,.056);
	// At grazing angles the deep footprint would filter out all lateral
	// variation. Keep some of that variation, fade it before the horizon.
	vec2 swell = (textureGrad(wave_slopes,long_uv,dx*.017,dy*.017).rg*255.0-128.0)*(wave_slope_range/128.0);
	vec4 field = vec4(.5);
	vec2 ripple = vec2(.0);
	if (!limited_sea || inland > -10.0) {
		mat2 wind = mat2(vec2(.8,.6),vec2(-.6,.8));
		vec2 tiles = wind*((p.xz-study_time*vec2(-.065,.48))/5.8);
		// Displace the foam at swell scale. Explicit gradients avoid a
		// second, unstable mip choice at the foamy edge in each eye.
		field = textureGrad(breaker_field,tiles+swell*.092,wind*dx*.065,wind*dy*.065);
		ripple = transpose(wind)*(field.xy-.5)*.294;
		// Lose the short crests before the low tier stops sampling them.
		if (limited_sea) ripple *= smoothstep(-10.0,-5.6,inland);
	}
	float shelf = 1.0-smoothstep(-3.0,1.0,inland);
	// Low-angle distant reflections converge to the mean sky colour
	// instead of aliasing across the horizon as isolated horizontal lines.
	vec2 slope = (.43*swell+.97*ripple)*mix(.36,1.02,shelf)
		* (1.0-.89*smoothstep(.10,1.12,width));
	float front = 10.0;
	float foam = 0.0;
	float roller = 0.0;
	float cover = field.a-.5;
	float opaque = smoothstep(.028,.29,field.b);
	float aa = clamp(width,.016,.34);
	if (inland > -10.0) {
		float phase = swash_phase(p.x);
		front = wash_levels(p.x,phase,uprush_offset).x-inland;
		if (front < 0.0) discard;
		// One shoreward front per swash period. A steep leading face and a
		// broad trailing wake form over the shelf, then fan out into run-up.
		float theta = phase-.84*inland-.48 + .18*sin(p.x*1.3+study_time*.24) + swell.y*1.6;
		float arc = (fract(theta/TAU+.5)-.5)*TAU;
		float ridge = arc+cover*.39;
		float strength = smoothstep(-9.8,-4.1,inland)*(1.0-smoothstep(-1.8,.08,inland));
		roller = strength*(1.0-smoothstep(.0,.84,abs(arc)));
		slope.y -= roller*arc*.43;
		float crest = 1.0-smoothstep(.015,.15+aa,abs(ridge));
		float wake = smoothstep(-.14-aa,.16,ridge)*(1.0-smoothstep(.20,1.25+aa,ridge));
		float broken = smoothstep(-.28,.24,cover+swell.x*1.85+.24*sin(p.x*.61+phase));
		float lace = mix(opaque,.66,smoothstep(.045,.24,width));
		foam = strength*broken*(crest*(.33+.61*lace)+wake*(.10+.67*field.b));
		// Torn, decaying fans of microbubbles along the shore. Break up the
		// foam, but leave the outer edge locked to the sand eraser and wet film.
		if (front < 2.0) {
			float run = smoothstep(-.6,.65,cos(phase));
			float lip = front-.18-.17*cover-.78*swell.x;
			float curl = 1.0-smoothstep(.008,.10+aa,abs(lip));
			float fan = 1.0-smoothstep(.12,.78+.60*run+aa,front);
			float remnant = smoothstep(-.37,.19,cover+.15-lip*.34+swell.y*1.64);
			foam += (.42+.50*run)*(.14+.86*lace)*(.42*curl+.58*fan*remnant);
		}
	}
	vec3 n = normalize(vec3(slope.x,1.0,slope.y));
	vec3 eye = normalize(CAMERA_POSITION_WORLD-p);
	float grazing = 1.0-clamp(dot(eye,n),0.0,1.0);
	float fresnel = .022+.978*(grazing*grazing)*(grazing*grazing)*grazing;
	vec3 sky = cove_reflection(reflect(-eye,n));
	float depth = max(0.0,-inland)*(1.0+1.25*swell.x);
	float shoal = 1.0-smoothstep(2.0,46.0,depth);
	vec3 body = mix(vec3(.005,.062,.125),vec3(.008,.33,.293),shoal);
	vec3 color = mix(vec3(.0015,.008,.015),body,day_mix);
	float direct = moving_direct_mix;
	float ao = 1.0;
	if (inland > -12.0) {
		float light = cove_visibility(ao);
		float shallow = smoothstep(-12.0,-7.0,inland);
		direct *= mix(1.0,light,shallow);
		color *= 1.0-.43*shallow*(1.0-light)*day_mix;
	}
	vec3 bed = color;
	if (inland > -6.0) {
		vec2 bend = slope*.46*smoothstep(.0,1.6,front);
		vec3 scan = textureGrad(beach_micro_color,p.xz*.5+bend,dx*.5,dy*.5).rgb;
		if (OUTPUT_IS_SRGB) scan = decode_srgb(scan);
		float sun = max(0.0,moving_light_direction.y)*direct;
		bed = scan*bed_gain*.46*(moving_ambient_color*ao+moving_sun_color*sun+local_irradiance);
		float pool = smoothstep(-6.0,.45,inland);
		color = mix(color,bed*mix(vec3(.40,.92,.90),vec3(1),pool),pool);
		float light = (1.0-smoothstep(.035,.20,width))*smoothstep(.18,1.42,front);
		color *= 1.0+(.26*field.b-.059)*light*sun*smoothstep(-6.0,-4.0,inland);
	}
	color = mix(color,sky,fresnel*mix(.16,.68,shelf));
	color += vec3(.025,.105,.084)*roller*day_mix;
	vec3 half_ray = normalize(moving_light_direction+eye);
	float gloss = 1.0-max(.0,dot(half_ray,n));
	float lobe = 1.0/(1.0+gloss*mix(245.0,80.0,smoothstep(.04,.6,width)));
	color += moving_sun_color*(1.51*direct*lobe*lobe*shelf)+local_irradiance*.15;
	vec3 white = min(vec3(.98),moving_ambient_color*(.90*ao)+moving_sun_color*(.41*direct));
	color = mix(color,white,clamp(foam,0.0,.95));
	color = mix(bed,color,smoothstep(.0,.055+aa,front));
	ALBEDO = OUTPUT_IS_SRGB ? encode_srgb(color) : color;
}
