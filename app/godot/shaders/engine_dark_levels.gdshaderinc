// Godot's Compatibility base pass sends every ALBEDO through two approximate curves before the write,
//   L = a * (a * (a * 0.305306 + 0.682171) + 0.012523),  out = max(1.055 * L^(1/2.4) - 0.055, 0),
// which return anything below 7/255 as 0. Harmless for encoded colours, but QIYU pictures are written
// decoded: every grey below about 45/255 went black (QIYU user's PC stream, 2026-12-20; the dark hair of
// 2026-11-21). This returns the ALBEDO that comes out as the wanted value, to a tenth of a level.
vec3 keep_dark_levels(vec3 wanted) {
	vec3 l = pow((wanted + 0.055) / 1.055, vec3(2.4));
	vec3 a = (sqrt(0.000156822 + 2.728684452 * l) - 0.012522878) / 1.364342222;
	for (int i = 0; i < 2; i++) {
		a -= (a * (a * (a * 0.305306011 + 0.682171111) + 0.012522878) - l) / (a * (a * 0.915918033 + 1.364342222) + 0.012522878);
	}
	return a;
}
