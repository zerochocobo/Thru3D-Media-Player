shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;

// The panes, apertures and both light shafts share the original booth surface.
uniform vec3 lens_center;
uniform vec3 screen_center;
uniform float projection : hint_range(0.0, 1.0) = 0.0;
varying vec2 offset_m;
varying float intensity;
varying flat float shaft;

void vertex() {
	vec3 lens = vec3(sign(VERTEX.x) * lens_center.x, lens_center.yz);
	vec3 axis = normalize(screen_center - lens);
	// Use the head centre for both eyes so each sees the same world-space ribbon.
	vec3 eye = transpose(mat3(MODEL_MATRIX)) * (CAMERA_POSITION_WORLD - MODEL_MATRIX[3].xyz);
	vec3 to_eye = eye - lens;
	// The two ribbons exported by projection_ports start 4 cm in front of the glass.
	shaft = step(0.02, lens.z - VERTEX.z);
	if (shaft > 0.5) {
		// Keep the entire shaft behind the viewer. Collapse it completely when
		// watching the screen, paused, or standing directly under the ports.
		float length_m = clamp(-to_eye.z - 0.5, 0.0, 10.0);
		intensity = projection * (1.0 - smoothstep(0.1, 0.65, MODELVIEW_MATRIX[2].z));
		float t = step(1.0, lens.z - VERTEX.z);
		float width = sign(VERTEX.y - lens.y) * mix(0.06, 1.8, t);
		vec3 across = normalize(cross(axis, to_eye));
		offset_m = vec2(width, t);
		VERTEX = lens;
		if (intensity > 0.0 && length_m > 0.1) {
			VERTEX += axis * mix(0.04, length_m, t) + across * width * (length_m * 0.1);
		}
	} else {
		// The 7 cm disc carries the inner glow across the 10 cm bezel when lit.
		offset_m = vec2(abs(VERTEX.x), VERTEX.y) - lens_center.xy;
		if (dot(offset_m, offset_m) < 0.01) {
			vec2 spread = offset_m * (0.52 * projection);
			VERTEX.xy += vec2(sign(VERTEX.x), 1.0) * spread;
			offset_m += spread;
		}
		intensity = projection * mix(0.24, 1.0, smoothstep(0.45, 0.85, dot(axis, normalize(to_eye))));
	}
}

vec3 glass_color() {
	float r2 = dot(offset_m, offset_m);
	float pupil = 1.0 - smoothstep(0.0008, 0.0060, r2);
	// Dark coated glass: seen from the hall a booth at rest is nearly black.
	vec3 glass = vec3(0.052, 0.054, 0.058) * (1.0 + offset_m.y);
	glass *= 1.0 - 0.65 * pupil;
	// Bound the bloom to the port, leaving the inspection window dark.
	float halo = (1.0 - smoothstep(0.0, 0.075, r2)) / (1.0 + 110.0 * r2);
	float glint = (1.0 - smoothstep(0.0, 0.15, r2)) / (1.0 + 3600.0 * offset_m.y * offset_m.y);
	vec3 lamp = vec3(0.74, 0.84, 1.0) * (halo + 0.18 * glint) + vec3(0.75, 0.66, 0.52) * pupil;
	return clamp(glass + intensity * lamp, 0.0, 1.0);
}

void fragment() {
	vec3 color;
	if (shaft > 0.5) {
		// Interpolate metres, then divide by the local width. Interpolating
		// normalised UVs directly produces a seam across the tapered quad.
		float t = offset_m.y;
		float u = abs(offset_m.x) / mix(0.06, 1.8, t);
		float scatter = (1.0 - smoothstep(0.12, 1.0, u)) * (1.0 - t) * (1.0 - t);
		// Keep the launch point white even when a strip overlaps its bright lens.
		color = mix(vec3(1.0), vec3(0.73, 0.84, 1.0), smoothstep(0.0, 0.10, t));
		ALPHA = intensity * scatter * 0.27;
	} else {
		color = glass_color();
		ALPHA = 1.0;
	}
	ALBEDO = OUTPUT_IS_SRGB ? color : color * color;
}
