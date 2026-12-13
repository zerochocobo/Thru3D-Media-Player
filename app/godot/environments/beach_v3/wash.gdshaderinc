// Match BeachSurface.wash_profile. The same channels drive the clear film,
// the trailing damp band and the CPU eraser. Run-up stays inside the 2 m mesh.
vec2 wash_profile(float x) {
	float bank = sin(1.78*x+.54*sin(.61*x));
	float fingers = sin(4.3*x)+.5*sin(8.74*x);
	return vec2(.17*bank+.073*fingers,.91+.058*bank+.021*fingers);
}

vec2 wash_levels(float x,float phase,float reach) {
	vec2 profile = wash_profile(x);
	float angle = phase + profile.x;
	float crest = sin(angle);
	return (.5+.5*vec2(crest,max(crest,sin(angle-.9))))*(reach*profile.y);
}
