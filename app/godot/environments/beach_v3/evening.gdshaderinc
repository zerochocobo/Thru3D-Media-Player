// Diffuse return from the two runs of festival lights above the chairs.
// Approximate a continuous source along each cable, evaluated at vertices.
vec3 strand_light(vec3 pos,vec3 n) {
	float x = clamp(pos.x,-5.6,5.7);
	float z = 13.2 + min(0.,x-.3)*.441 - max(0.,x-.3)*.407;
	vec3 d = vec3(x,2.18,z)-pos;
	float falloff = 1./(1.+dot(d,d)*.58);
	return vec3(.47,.22,.095)*falloff*(.28+.72*max(.0,dot(n,normalize(d))));
}
