shader_type spatial;
// A single opaque lens in both eyes. The miniature stays upright and centred when
// seen off-axis, while the reflections follow the windows and floor of the room.
render_mode unshaded, shadows_disabled;
uniform sampler2D scene : source_color, filter_linear_mipmap, repeat_disable;
uniform float room_light = 1.0;
uniform bool home = false;
uniform bool focused = false;
varying vec2 disc;
varying vec3 local_view;
varying vec3 local_normal;

void vertex() {
	mat3 room_to_eye = mat3(MODELVIEW_MATRIX);
	vec3 eye = -MODELVIEW_MATRIX[3].xyz * room_to_eye;
	vec3 right = normalize(vec3(eye.z, 0.0, -eye.x) + vec3(0.00001, 0., 0.));
	vec3 up = normalize(cross(eye, right));
	disc = vec2(dot(NORMAL, right), dot(NORMAL, up));
	local_view = eye - VERTEX;
	local_normal = NORMAL;
}

void fragment() {
	vec3 n = normalize(local_normal);
	vec3 ray = normalize(local_view);
	float facing = clamp(dot(n, ray), 0., 1.);
	// Enlarge the destination at the centre, compressing its edges under the bevel.
	// Published skins are square. The home preview is a landscape still.
	vec2 uv = 0.5 + disc * vec2(home ? 0.3 : 0.5, -0.5) * (0.72 + 0.28 * dot(disc, disc));
	vec3 image = texture(scene, uv).rgb;
	vec3 tone = home ? vec3(1.0, 0.61, 0.23) : vec3(0.31, 0.82, 1.0);
	float rim = 1.0 - facing;
	float bevel = 1.0 - smoothstep(0.03, 0.40, facing);
	float caustic = 1.0 - smoothstep(0., 0.14, abs(facing - 0.42 - 0.09 * disc.x));
	vec3 glass = image * (1.02 - 0.84 * rim * rim);
	glass += tone * (0.12 * rim + 0.56 * bevel + 0.42 * caustic * max(0., -disc.y));
	// A pair of tall panes reflected in the polish. Their highlights are fixed
	// in the workshop, not painted onto the destination or attached to the head.
	vec3 reflection = reflect(-ray, n);
	vec2 panes = vec2(dot(reflection, vec3(.56, 0., -.83)), reflection.y - .58);
	float window = smoothstep(.58, .8, dot(reflection, vec3(-.67, .59, -.45)));
	float lights = (1. - smoothstep(.065, .105, abs(abs(panes.x) - .117)))
			* (1. - smoothstep(.17, .26, abs(panes.y)));
	glass += vec3(.77, .91, 1.) * window * (.36 * lights + .08 * (1. - abs(panes.x)));
	float flame = clamp(dot(reflection, vec3(.08, .69, .72)), 0., 1.);
	glass += vec3(1., .84, .58) * (pow(flame, 180.) * .68 + pow(flame, 18.) * .17);
	if (focused) {
		// Leave the preview legible when the wand points at it.
		float fillet = 1. - smoothstep(.012, .055, abs(facing - .465));
		float sweep = max(dot(disc, vec2(cos(TIME * 1.8), sin(TIME * 1.8))), 0.);
		glass += vec3(1., .69, .27) * (.4 * rim + fillet * (.52 + .75 * sweep * sweep));
	}
	ALBEDO = glass * max(room_light, .35);
}
