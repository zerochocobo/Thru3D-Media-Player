shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;
// Bilinear interpolation of one 32 x 32 byte field supplies the two
// scales of turbulence for every tongue, without per-pixel random hashes.
uniform sampler2D flow : filter_linear_mipmap, repeat_enable;
uniform float flame_time = 0.0;
uniform float flame_seed = 0.0;
uniform float intensity : hint_range(0,1) = 1.0;
float flame_noise(vec2 p) {
	return texture(flow,(p+.5)/32.).r;
}
void vertex() {
	// Face the camera around the vertical axis; flames stay upright.
	vec3 to_camera=CAMERA_POSITION_WORLD-(MODEL_MATRIX*vec4(0,0,0,1)).xyz;
	vec3 forward=normalize(vec3(to_camera.x,0.0,to_camera.z));
	vec3 right=vec3(forward.z,0.0,-forward.x);
	vec3 world=(MODEL_MATRIX*vec4(0,0,0,1)).xyz+right*VERTEX.x*.78*length(MODEL_MATRIX[0].xyz)+vec3(0,1,0)*VERTEX.y*length(MODEL_MATRIX[1].xyz);
	POSITION=PROJECTION_MATRIX*VIEW_MATRIX*vec4(world,1.0);
}
void fragment() {
	vec2 q = vec2((UV.x-.5)*.78,1.-UV.y);
	float t = flame_time*1.52+flame_seed*5.;
	float gust = flame_noise(vec2(q.x*5.+flame_seed,q.y*3.-1.4*t));
	float curl = flame_noise(vec2(q.x*14.+gust*1.3,q.y*6.-t*2.4));
	float h = q.y+.46*abs(q.x)+(curl-.5)*.115;
	float axis = q.x + (gust-.44)*(.16+.34*q.y)+.055*sin(t+q.y*4.);
	float width = .235-.20*q.y;
	float edge = abs(axis)+.085*(curl-.56);
	float root = smoothstep(.015,.18,q.y+.044*gust-.45*abs(axis));
	float plume = 1.-smoothstep(.35,.87,h+.27*(gust-.4));
	float tongue = 1.-smoothstep(.16*width,width,edge);
	float heat = root*plume*tongue;
	float halo = (1.-smoothstep(.03,.43,abs(axis)))*root*(1.-smoothstep(.05,.60,h));
	float core = smoothstep(.28,.93,heat)*(.40+.60*curl);
	vec3 hot = mix(vec3(1.,.19,.019),vec3(1.,.74,.23),core);
	ALBEDO = hot*(.49+.39*core);
	ALPHA = intensity*min(.90,heat+.17*halo)*(1.-smoothstep(.33,.39,abs(q.x)));
}
