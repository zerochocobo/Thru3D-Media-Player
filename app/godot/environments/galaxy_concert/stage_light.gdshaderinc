// Colour of the part of the film lighting a particular stage fixture. A mat3 carries
// three independent sRGB samples as columns. This is not a transform or a PBR light.
// Meshes share arena coordinates. The near corner screens repeat the horizontal ramp.
uniform mat3 film_zones;
vec3 stage_colour(vec3 p) {
	float x = p.x/17.;
	if (abs(p.x)>24. && p.y>5. && abs(p.z)<10.) {
		x = (p.x-sign(p.x)*34.55)/6.8;
	}
	float ramp = clamp(x,-1.,1.);
	return film_zones[1] + max(-ramp,0.) * (film_zones[0]-film_zones[1])
		+ max(ramp,0.) * (film_zones[2]-film_zones[1]);
}
