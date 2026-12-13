shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
// A ring well outside the viewing envelope. Each triangle carries the same
// centre at all three vertices, with local corners in UV.
uniform float scene_time;
uniform float weather;
uniform int mode;
uniform vec3 tint;
uniform vec3 room_light = vec3(1.);
void vertex() {
	float seed = COLOR.r;
	float swing = COLOR.g;
	float t = scene_time;
	float age = fract(VERTEX.y + t * (.79 + .29 * seed) * (mode == 0 ? .91 : (mode == 3 ? .34 : .118)));
	float fade = smoothstep(0.,.13,age) * (1.-smoothstep(.86,1.,age));
	float scale = smoothstep(.42 + .41*swing,.57 + .43*swing, weather) * fade;
	vec2 right = normalize(vec2(-VERTEX.z,VERTEX.x));
	vec2 base = VERTEX.xz;
	float wave = sin(t*.65 + seed*31.);
	float height = 7.6 - age*8.3;
	vec2 corner = UV * scale * (.68 + seed*.5);
	if (mode == 0) {
		corner *= vec2(.009,.181);
		corner.x -= corner.y*.067;
		base += right*(age*.47 + wave*.056);
	} else if (mode == 1) {
		corner *= vec2(.026,.044);
		base += right*(wave*.44 + .38*age);
	} else if (mode == 2) {
		corner *= vec2(.019,.031);
		base += right*(age*3.9 + .4*wave);
		height = 6.3 - height;
	} else {
		corner *= vec2(.025,.032);
		corner.x += corner.y * 2.;
		base += right*(age*8.3);
		height = swing*5.7 + wave*.15 + age*.61;
	}
	VERTEX = vec3(base.x,height+corner.y,base.y);
	VERTEX.xz += right*corner.x;
	COLOR.rgb = tint * (.72 + .28*seed);
}
void fragment() {
	ALBEDO = COLOR.rgb * room_light;
}
