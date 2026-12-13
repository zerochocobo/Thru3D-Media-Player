// Share the original panorama mapping, solar orbit, stars and lunar scan.
#include "res://shaders/private_beach/time_sky_common.gdshaderinc"

float beach_dusk(float elevation) {
	return (1.0 - smoothstep(.02, .35, abs(elevation))) * smoothstep(-.22, -.04, elevation);
}

// Keep the sky and its reflection on the same horizon. A shallow marine
// haze band falls off more quickly in red than blue at higher elevations.
vec3 beach_sky_air(vec3 d, float daylight, float dusk) {
	float y = max(d.y, 0.0);
	float haze = (1.0 - y) / (1.0 + 2.2 * y);
	vec3 band = haze * (1.0 + (haze - 1.0) * vec3(.85, .15, -.48));
	vec3 day = vec3(.024,.135,.355) + vec3(.536,.595,.475) * band;
	vec3 night = vec3(.00065,.0016,.0058) + vec3(.00535,.0094,.0182) * haze;
	float mu = dot(d, time_sun_direction);
	float aureole = .078 / (1.078 - mu);
	day += vec3(.43,.37,.27) * (aureole * aureole);
	vec3 air = mix(night, day, daylight);
	if (dusk > 0.0) {
		float warm = max(0.0, mu);
		warm *= warm;
		vec3 sunset = mix(vec3(.31,.13,.16), vec3(1.0,.305,.077), warm);
		air = mix(air, sunset, dusk * haze * (.34 + .66 * warm));
	}
	return air;
}

// The original R8 image contains thin, broken cloud around the brightest
// cores. Fade those wisps in along with the weather instead of clipping them.
float beach_cloud_opacity(float raw) {
	float edge = .26 - .23 * cloud_density;
	float body = clamp((raw - edge) / (1.0 - edge), 0.0, 1.0);
	return body * (.83 + .11 * cloud_density) * smoothstep(0.0,.135,cloud_density);
}

float beach_cloud_sample(vec3 d) {
	vec3 ray = vec3(cloud_motion.x*d.x-cloud_motion.y*d.z,d.y,
		cloud_motion.y*d.x+cloud_motion.x*d.z);
	float weight = smoothstep(.04,.35,d.y) * (1.0-.3*max(d.y,0.0));
	ray.xz += vec2(cloud_motion.z-1.0,cloud_motion.w)*(.035*weight);
	// Upper hemisphere of the 2048x1024 coverage field. Fit atan in one
	// octant (in turns) and acos over [0,1] (in half turns). Max errors
	// are .039 and .018 texels. The octant endpoints agree exactly.
	vec2 a = abs(ray.xz);
	float t = min(a.x,a.y)/max(max(a.x,a.y),.000001);
	float t2 = t*t;
	float u = t*(.15902883+t2*(-.05110275+t2*(.02322333-.00614941*t2)));
	u = a.x > a.y ? .25-u : u;
	u = ray.z < 0.0 ? .5-u : u;
	u = ray.x < 0.0 ? .5-u : .5+u;
	float y = max(ray.y,0.0) * inversesqrt(dot(ray,ray));
	float v = sqrt(max(1.0-y,0.0))*(.5+y*(-.06784667+y*(.02468533-.00680983*y)));
	vec2 uv = vec2(u,max(v,.5/1024.0));
	vec2 dx = dFdx(uv), dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return textureGrad(cloud_coverage,uv,dx,dy).r;
}

// Same cube cells and occupancy hash as time_stars. Over 99% of the cells
// are empty. Only reconstruct the direction and radius for actual stars.
float beach_star(vec3 d, float aa) {
	vec3 a = abs(d);
	vec3 ray;
	float face;
	if (a.x >= a.y && a.x >= a.z) {
		ray = vec3(d.zy, a.x);
		face = sign(d.x);
	} else if (a.y >= a.z) {
		ray = vec3(d.xz, a.y);
		face = sign(d.y)*2.0;
	} else {
		ray = vec3(d.xy, a.z);
		face = sign(d.z)*3.0;
	}
	vec2 cell = floor((ray.xy/ray.z + 1.0)*128.0);
	vec2 key = cell + face*vec2(719.0,317.0);
	if (time_hash(key + 49.0) < .993) return 0.0;
	vec2 jitter = .25 + .5*vec2(time_hash(key),time_hash(key+17.0));
	vec3 point = normalize(vec3((cell+jitter)/128.0-1.0,1.0));
	float radius = .00015*(1.0+time_hash(key+23.0));
	float disc = 1.0-smoothstep(radius,radius+aa*.65,length(ray-point));
	return disc * min(1.0,radius*radius/(aa*aa)) * smoothstep(.02,.15,d.y);
}

vec3 beach_sky_linear(vec3 d) {
	float elevation = time_sun_direction.y;
	float mu = dot(d,time_sun_direction);
	float raw = cloud_density > 0.0 ? beach_cloud_sample(d) : 0.0;
	float cloud = beach_cloud_opacity(raw);
	// Leave headroom in the cloud cores for forward scattering and the sun.
	vec3 lit = vec3(.30,.395,.515) + vec3(.52,.475,.40)*raw;
	lit += vec3(.088,.067,.037)*max(mu,0.0);
	// At full daylight the sky and cloud ramps reach their endpoints.
	// Skip twilight, stars and lunar shading. A scalar derivative works
	// directly on 1-cos(angle), avoiding two directional distance tests.
	if (elevation >= .35) {
		vec3 day = mix(beach_sky_air(d,1.0,0.0),lit,cloud);
		float aa_sun = max(.5*fwidth(mu),.0000001);
		if (time_bodies_enabled && mu > .992) {
			float r = .5*.01395*.01395;
			float disc = smoothstep(1.0-r-aa_sun,1.0-r+aa_sun,mu);
			float cover = clamp((raw-(1.0-cloud_density))/max(cloud_density,.0001),0.0,1.0);
			float veil = 1.0-.85*cover*smoothstep(0.0,.2,cloud_density);
			day += vec3(1.0,.94,.79)*(disc*3.0+.25*exp((mu-1.0)*1000.0))*veil;
		}
		return day;
	}
	float daylight = smoothstep(-.10,.22,elevation);
	float dusk = beach_dusk(elevation);
	vec3 sky = beach_sky_air(d,daylight,dusk);
	if (dusk > 0.0) {
		float warm = max(0.0,mu);
		lit = mix(lit,vec3(1.0,.34,.125)*(.35+.65*raw),dusk*(.42+.58*warm));
	}
	vec3 shade = vec3(.004,.007,.015) + vec3(.006,.008,.012)*raw;
	sky = mix(sky,mix(shade,lit,daylight),cloud);
	float aa = max(length(fwidth(d)),.000001);
	if (daylight < 1.0 && d.y > .02) {
		sky += vec3(beach_star(d,aa)*.65*(1.0-daylight)*(1.0-cloud));
	}
	// Only evaluate the distance to the body that lies in this hemisphere.
	// Keep the original solar and lunar radii for the drag hit targets.
	if (time_bodies_enabled && abs(mu) > .965) {
		float horizon = smoothstep(-.006,.006,d.y);
		// Wisps scatter skylight, but keep the direct beam on the same
		// transmission curve that the host uses for terrain illumination.
		float cover = clamp((raw-(1.0-cloud_density))/max(cloud_density,.0001),0.0,1.0);
		float veil = horizon*(1.0-.85*cover*smoothstep(0.0,.2,cloud_density));
		if (mu > 0.0) {
			float sd = length(d-time_sun_direction);
			float disc = 1.0-smoothstep(.01395-aa*.5,.01395+aa*.5,sd);
			vec3 sun = mix(vec3(1.0,.20,.045),vec3(1.0,.94,.79),smoothstep(0.0,.35,elevation));
			sky += sun*(disc*3.0+.25*exp(-sd*sd/.002))*veil*smoothstep(-.02,.01,elevation);
		} else if (daylight < 1.0) {
			float md = length(d-time_moon_direction);
			float disc = 1.0-smoothstep(MOON_RADIUS-aa*.5,MOON_RADIUS+aa*.5,md);
			sky += vec3(.013,.022,.039)*exp(-md*md/.006)*veil*(1.0-daylight);
			if (disc > 0.0) sky += time_moon_surface(d,aa)*disc*veil*(1.0-daylight);
		}
	}
	return sky;
}

vec3 beach_sky_encode(vec3 light) {
	return mix(light*12.92,1.055*pow(light,vec3(1.0/2.4))-.055,step(vec3(.0031308),light));
}
