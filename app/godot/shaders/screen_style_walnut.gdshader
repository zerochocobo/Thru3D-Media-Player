shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque, shadows_disabled, fog_disabled;

// The floating cabinet may sit over the camera with no Godot environment.
// Bake contact shade in cabinet coordinates. The soft highlights follow the eye.
uniform sampler2D veneer : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D markings : repeat_disable, filter_linear_mipmap;
uniform float half_width;
varying vec3 local;
varying vec3 box_normal;
varying vec3 local_view;
varying flat int finish;

void vertex() {
	local = VERTEX;
	box_normal = NORMAL;
	local_view = transpose(mat3(MODELVIEW_MATRIX)) * -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	finish = int(COLOR.a * 15.0 + .5);
}

float rounded_box(vec2 p, vec2 half_size, float radius) {
	vec2 d = abs(p) - half_size + vec2(radius);
	return length(max(d,vec2(0.0))) + min(max(d.x,d.y),0.0) - radius;
}

// Horizontal rails and vertical stiles meet in mitres. On the top and ends
// of the case the grain follows the long dimension of each board.
vec3 walnut(vec3 p, vec3 n, float gloss) {
	vec2 face = vec2(p.x - .166,p.y);
	vec2 inset = vec2(half_width+.315,.646) - abs(face);
	float joint = inset.y - inset.x;
	vec2 st = joint > 0.0 ? vec2(p.y, inset.x) : vec2(p.x, inset.y);
	if (abs(n.z) < .7) {
		st = abs(n.x) > abs(n.y) ? vec2(p.y, -p.z) : vec2(p.x, -p.z);
	} else {
		st.y += .65 + .15 * sign(joint > 0.0 ? face.x : face.y);
	}
	vec3 timber = texture(veneer, st * vec2(.63,1.03)).rgb;
	timber = timber * vec3(1.22,.91,.73) + vec3(.073,.038,.024);
	if (n.z > .7) {
		float bezel = rounded_box(p.xy, vec2(half_width+.095,.595),.141);
		float tuner = rounded_box(p.xy - vec2(half_width+.271,0),vec2(.165,.58),.029);
		float contact = min(bezel, tuner);
		timber *= .5 + .50 * smoothstep(-.004,.024,contact);
		timber *= .75 + .25 * smoothstep(.0,.003,abs(joint));
	}
	return timber + (timber.r+.25) * gloss * .12;
}

void fragment() {
	vec3 n = normalize(box_normal);
	vec3 v = normalize(local_view);
	vec3 r = reflect(-v,n);
	float diffuse = max(dot(n,normalize(vec3(-.39,.86,.60))),0.0);
	float fill = max(dot(n,normalize(vec3(.85,.46,-.42))),0.0);
	float key = .52 + .68*diffuse + .27*fill + .11*local.y;
	float grazing = pow(1.0-clamp(dot(v,n),0.0,1.0),3.0);
	float softbox = 1.0-smoothstep(.0,.46,abs(dot(r,vec3(.42,.88,.26))-.52));
	float strip = 1.0-smoothstep(.035,.17,abs(dot(r,vec3(-.8,.30,.49))-.68));
	float gloss = .38*softbox + .9*strip + .3*grazing + .32*max(r.y,0.0);
	vec3 colour = COLOR.rgb;
	vec2 panel = local.xy - vec2(half_width+.271,0.0);
	if (finish == 2) {
		colour *= walnut(local,n,gloss);
	} else if (finish == 4) {
		// Printed tuner scale on brushed charcoal, with the warm cast shadows of
		// the knurled dials. The numbers are fixed to the faceplate.
		vec2 uv = vec2(.5) + (panel - vec2(0.0,.24)) / vec2(.290,-.58);
		float ink = texture(markings,uv).r;
		float edge = min(.145-abs(panel.x),.56-abs(panel.y));
		float y = panel.y > .2515 ? .386 : .117;
		float ring = length(panel - vec2(.007,y-.012));
		float shadow = (.52+.48*smoothstep(0.0,.016,edge)) * (.51+.49*smoothstep(.071,.107,ring));
		colour = mix(colour+vec3(.044*gloss),vec3(.93,.89,.77),ink) * shadow;
	} else if (finish == 5 || finish == 6) {
		vec2 radial = normalize(panel - vec2(0.0,panel.y > .2515 ? .386 : .117));
		if (finish == 5) {
			// Two opposed fans of light in the lathe finish.
			float a = dot(radial,normalize(vec2(.41,.94)+v.xy*.6));
			colour *= .57 + .47*pow(abs(a),4.0) + .18*pow(abs(a),40.0);
		} else {
			float tooth = atan(radial.y,radial.x)*48.0;
			float band = 1.0-smoothstep(1.3,4.5,fwidth(tooth));
			colour *= .8 + band*.48*sin(tooth);
		}
	} else if (finish == 3 || finish == 10) {
		// Filter the weave and vent slots to prevent moire as the screen recedes.
		vec2 cell = local.xy * (finish == 3 ? vec2(222.0,206.0) : vec2(48.0,9.0));
		vec2 blur = fwidth(cell);
		vec2 grid = abs(fract(cell)-.5);
		float weave = finish == 3 ? length(grid) : grid.x;
		float open = smoothstep(.27,.4,weave);
		colour *= mix(.19 + .74*open,.54,smoothstep(.25,1.0,blur.x+blur.y));
	} else if (finish == 7 || finish == 1) {
		// A wide satin highlight with a narrower reflection on the rolled lip.
		colour *= .50+.27*softbox+.20*max(r.y,0.0);
		colour += vec3(.39,.38,.35) * gloss;
	} else if (finish == 8) {
		colour += vec3(.107*gloss + .028*max(n.y,0.0));
		if (local.z > -.04 && panel.x < -.17) {
			// The deep reveal catches the light on its outer roll. The edge
			// against the rubber seal is in shadow.
			float roll = smoothstep(.005,.038,-local.z);
			colour *= .50 + .50*roll;
			colour += vec3(.045 * roll*roll);
		}
	}
	if (finish != 9) { colour *= key; }
	ALBEDO = OUTPUT_IS_SRGB ? colour : pow(max(colour, vec3(0.0)), vec3(2.2));
}
