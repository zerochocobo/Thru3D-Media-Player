// Shared by everything on the terrace: how pictures are stored, how the evening is exposed, and where far things are drawn.
uniform mediump vec3 dusk = vec3(1.0);          // what is left of the sky's light
uniform mediump float exposure = 0.62;
uniform float clock = 0.0;
const mediump vec3 WARM = vec3(1.0, 0.57, 0.235);
const mediump vec3 AQUA = vec3(0.10, 0.78, 0.82);

// Pictures hold sqrt(c / (1 + c)): a lamp's glare and a dusk shadow in the same eight bits.
mediump vec3 decode(mediump vec3 e) {
	e *= e;
	return e / max(1.0 - e, 0.004);
}

// The curve the renders were judged with. The last line is the sRGB encoding and the way back through the
// Compatibility renderer's own curves in one fit, or all below 7/255 would be black (engine_dark_levels.gdshaderinc).
mediump vec3 tone(mediump vec3 c) {
	c = min(c, 60.0) * exposure;            // the squares below have to fit in sixteen bits
	c = clamp(c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14), 0.0, 1.0);
	mediump vec3 r = sqrt(c);
	return (0.02978544 + r * (0.2175467 + r * (79.28103 - 12.131768 * r))) / (1.0 + 66.62345 * r);
}

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

// The bay is a hundred kilometres deep and the player's camera ends at four. Seen in its true place,
// a point is given the depth of a nearer one; what lies behind stays behind.
vec4 far_place(mat4 projection, vec4 view) {
	float d = length(view.xyz);
	vec4 c = projection * view;
	vec4 n = projection * vec4(view.xyz * (0.98 / (1.0 + d / 900.0)), 1.0);
	return vec4(c.xy, n.z / n.w * c.w, c.w);
}

// A card standing in the water: its lower part is what the water mirrors. It lies behind the sea, so it is given
// the depth the sea has along the same ray, a little less; its place in either eye stays as it is.
vec4 mirror_place(mat4 projection, mat4 to_view, vec3 world, float waterline, vec3 eye) {
	vec4 view = to_view * vec4(world, 1.0);
	vec4 c = far_place(projection, view);
	if (world.y > waterline - 0.01) { return c; }
	vec4 n = far_place(projection, vec4(view.xyz * (0.97 * (eye.y - waterline) / (eye.y - world.y)), 1.0));
	return vec4(c.xy, n.z / n.w * c.w, c.w);
}

// Angles without the slow functions: good to a hundredth of a degree.
float arc_sine(float x) {
	float a = abs(x);
	float r = 1.5707963 - sqrt(1.0 - a) * (1.5707288 + a * (-0.2121144 + a * (0.0742610 - 0.0187293 * a)));
	return x < 0.0 ? -r : r;
}

float arc_tangent(float t) {                    // -1.2 .. 1.2
	float s = t * t;
	return t * (0.9999993 + s * (-0.3332986 + s * (0.1994654 + s * (-0.1390853 + s * (0.0964200 + s * (-0.0559099 + s * (0.0218612 - s * 0.0040541)))))));
}
