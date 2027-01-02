// Frosted glass of the menus (scripts/menu_glass.gd sets these; all zero while the panels are solid).
global uniform vec4 menu_glass; // x: share of the scene in a surface, y: how much a sheet lets the real room through, z: reach
global uniform vec4 menu_glass_panel; // the panel's colour
global uniform mat4 menu_glass_view; // world to the picture of the scene
global uniform sampler2D menu_glass_room : filter_linear, repeat_disable; // that picture: blurred, tones drawn together

vec3 menu_glass_at(vec3 world) {
	vec4 point = menu_glass_view * vec4(world, 1.0);
	return point.xyw;
}

// Colours are display values all through the Compatibility renderer, so this is UiTheme.glass_face.
vec3 menu_glass_face(vec3 own, vec3 at) {
	if (menu_glass.x <= 0.0 || at.z <= 0.0) return own;
	vec3 off = abs(own - menu_glass_panel.rgb);
	float share = menu_glass.x * (1.0 - smoothstep(menu_glass.z, menu_glass.z + 0.06, max(off.r, max(off.g, off.b))));
	vec4 room = texture(menu_glass_room, at.xy / at.z * vec2(0.5, -0.5) + 0.5);
	// Half a step of noise: a soft picture on a dark panel showed its 8-bit steps as contour lines.
	float noise = (fract(52.9829189 * fract(dot(at.xy / at.z, vec2(6711.056, 583.715)))) - 0.5) / 255.0;
	return mix(own, room.rgb, share * room.a) + noise;
}
