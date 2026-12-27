// Godot's Compatibility base pass sends every ALBEDO through two approximate curves before the write,
//   L = a * (a * (a * 0.305306 + 0.682171) + 0.012523),  out = max(1.055 * L^(1/2.4) - 0.055, 0),
// which return anything below 7/255 as 0. Harmless for encoded colours, but QIYU pictures are written
// decoded: every grey below about 45/255 went black (QIYU user's PC stream, 2026-12-20; the dark hair of
// 2026-11-21). Both functions return the ALBEDO that comes out as the wanted value, to a tenth of a level.
// They run for every pixel of a film in the eye buffer, on headsets that hold 24 fps in 2D to 3D with nothing
// to spare: plain fits, no pow (tests/render_page_dither.gd checks every grey).

// From the decoded value that should reach the eye buffer.
vec3 keep_dark_levels(vec3 wanted) {
	return (0.0267834 + wanted * (0.8405702 + wanted * (3.8670006 - 0.1357573 * wanted))) / (1.0 + 3.5982071 * wanted);
}

// From the encoded colour: its sRGB decode and keep_dark_levels in one step. dither is noise for the decoded
// value; the second factor is the slope between the two, and the floor is black.
vec3 decode_dark_levels(vec3 c, float dither) {
	c = max(c, vec3(0.0));
	vec3 a = 0.026974 + c * (0.0400325 + c * (0.248088 + c * (1.0271675 - 0.3424341 * c)));
	return max(a + dither * (0.73 + 0.27 * c), vec3(0.026974));
}
