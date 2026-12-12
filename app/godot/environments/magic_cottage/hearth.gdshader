shader_type spatial;
render_mode unshaded, shadows_disabled, cull_disabled;
uniform vec3 room_light = vec3(1.);
uniform bool flame;
varying vec3 local;

void vertex() {
	local = VERTEX;
	if (flame) {
		float lift = smoothstep(-.16,.17,VERTEX.y);
		float phase = dot(VERTEX.xz,vec2(15.7,21.3));
		VERTEX.y += lift*(.039*sin(7.*TIME+phase)+.022*cos(13.*TIME-phase));
		VERTEX.xz += lift*.026*vec2(sin(6.1*TIME+phase),cos(9.*TIME+phase));
	}
}

void fragment() {
	vec3 color;
	if (flame) {
		float rise = smoothstep(-.16,.15,local.y);
		color = mix(vec3(1.38,.82,.22),vec3(.81,.095,.014),rise);
		color *= .68+.46*abs(dot(VIEW,NORMAL));
	} else {
		vec2 p=local.xz;
		float r=length(p);
		float a=atan(p.y,p.x+.0001);
		float swirl=sin(36.*r+sin(3.*a+TIME*1.13)*1.4-2.8*TIME);
		float wave=cos(58.*r+2.*sin(2.*a-1.7*TIME)+TIME);
		color=mix(vec3(.016,.18,.23),vec3(.08,.94,.68),.43+.24*swirl+.17*wave);
		color+=vec3(.63,1.,.74)*pow(.5+.5*wave,8.)*(.35+.33*swirl);
		color*=1.-.58*smoothstep(.249,.309,r);
	}
	ALBEDO=color*room_light;
}
