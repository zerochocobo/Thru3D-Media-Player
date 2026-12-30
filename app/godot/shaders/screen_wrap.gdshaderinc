// Shared by the two overlapping outer meshes. Both eyes use the same
// screen-centred depth. Moving sideways never drags the surround along.
uniform vec2 wrap_view = vec2(0.0); // extra half-angle in radians, depth in screen heights

// The native passthrough aperture writes depth before its feather. Its quad
// and the overlapping triangles interpolate slightly different depths when
// tilted. Bias only clip Z towards the viewer (reversed Z), leaving the
// projected edge and both eyes' parallax exactly where the movie put them.
//
// In a scene with houses beyond the screen the light belongs to the air behind them: with
// `surround_beyond` metres it takes the depth of that distance. Its place in either eye stays.
uniform float surround_beyond = 0.0;

vec4 surround_position(vec4 clip, bool over_aperture, mat4 projection) {
	if (over_aperture) { clip.z += 0.000002 * clip.w; }
	if (surround_beyond > 0.0) {
		vec4 far = projection * vec4(0.0, 0.0, -surround_beyond, 1.0);
		clip.z = min(clip.z, far.z / far.w * clip.w);
	}
	return clip;
}

// VERTEX is the anchor on the original screen. UV2 holds the distance
// out along the spoke and the forward component of its starting tangent.
vec3 wrapped_vertex(vec3 anchor, vec2 spoke, vec2 uv, vec2 half_extent) {
	if (spoke.x <= 0.0) { return anchor; }
	float radius = max(length(anchor.xy), 0.00001);
	vec2 ray = vec2(radius, wrap_view.y - anchor.z);
	float slope = ray.y <= 0.0 ? 1.0 : spoke.y;
	ray += spoke.x * vec2(sqrt(max(0.0, 1.0 - slope*slope)), -slope);
	// Turn gradually after leaving the seam. Near the back of the viewer
	// reserve a gap so opposing edges can never fold over one another.
	float angle = atan(ray.x, ray.y);
	float room = clamp((0.94 * PI - angle) / (0.5 * PI), 0.0, 1.0);
	float span = 0.70 * min(half_extent.x, half_extent.y);
	vec2 beyond = max(abs(uv) - half_extent, vec2(0.0));
	float s2 = dot(beyond, beyond);
	float turn = wrap_view.x * room * s2 / (s2 + span*span);
	float c = cos(turn);
	float s = sin(turn);
	return vec3(anchor.xy * ((c * ray.x + s * ray.y) / radius),
		wrap_view.y - (c * ray.y - s * ray.x));
}
