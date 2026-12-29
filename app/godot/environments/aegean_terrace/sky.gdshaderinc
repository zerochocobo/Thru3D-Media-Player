uniform sampler2D dome : filter_linear, repeat_enable;

mediump vec3 heaven_at(vec2 at) {               // radians: bearing from the screen, elevation
	return textureLod(dome, vec2(at.x / TAU + 0.5, clamp((0.5 - at.y / PI) * 1.9541985, 0.002, 0.972)), 0.0).rgb;
}

mediump vec3 heaven(vec3 d) {
	return heaven_at(vec2(atan(d.x, -d.z), arc_sine(clamp(d.y, -1.0, 1.0))));
}
