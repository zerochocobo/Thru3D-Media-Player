// A broad window and a narrow brass highlight evaluated at mesh vertices.
vec3 glaze(vec3 normal, vec3 p, float amount, mat4 mv) {
	vec3 view = -normalize((mv*vec4(p,1.)).xyz);
	vec3 n = mat3(mv)*normal;
	n *= inversesqrt(max(.00001,dot(n,n)));
	vec3 window = mat3(mv)*vec3(-.548,.702,.455);
	float key = max(0.,dot(reflect(-view,n),window));
	float rim = 1.-clamp(abs(dot(n,view)),0.,1.);
	return amount*(vec3(.65,.81,.93)*(.29*rim*rim)+vec3(.94,.86,.72)*(.75*pow(key,12.)));
}
