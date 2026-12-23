// The 2D picture makes way for its new 3D one from the left, led by a thin light line, so that the switch
// itself is seen (user, 2026-12-23). uv: the screen's; along: the world's right in it (a turned screen
// still sweeps left to right). x: how much of the old picture is left here, y: the line's light.
vec2 picture_sweep(vec2 uv, vec2 along, float progress) {
	float across = dot(uv - vec2(0.5), along) / max(abs(along.x) + abs(along.y), 0.0001) + 0.5;
	float ahead = across - mix(-0.06, 1.06, progress);
	float light = ahead > 0.0 ? 1.0 - smoothstep(0.0, 0.006, ahead) : 1.0 - smoothstep(0.004, 0.07, -ahead);
	return vec2(smoothstep(-0.003, 0.003, ahead), light * light * 0.9);
}
