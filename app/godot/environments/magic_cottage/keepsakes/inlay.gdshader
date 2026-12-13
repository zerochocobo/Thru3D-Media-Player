shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
// Three affine rows and a colour gain per part. The tray bypasses the palette.
uniform vec4 poses[64];
uniform vec4 ink[48];
uniform vec3 focus = vec3(0.);
uniform vec3 room_light = vec3(1.);

void vertex() {
	if (UV.x > 15.5) {
		vec4 line = ink[int(UV.x - 15.5)];
		vec2 stroke = line.zw - line.xy;
		float d = length(stroke);
		vec2 tangent = stroke / max(0.0001,d);
		float radius = clamp(0.0036 - d * 0.061,0.00165,0.0032);
		vec2 side = vec2(tangent.y,-tangent.x);
		VERTEX.xz = mix(line.xy,line.zw,VERTEX.z) + radius *
			(side*VERTEX.x + tangent*(VERTEX.z-0.5)*1.4);
	} else if (UV.x > 0.5) {
		int base = int(UV.x + 0.5) * 4;
		vec4 p = vec4(VERTEX, 1.);
		VERTEX = vec3(dot(poses[base],p), dot(poses[base+1],p), dot(poses[base+2],p));
		COLOR.rgb *= poses[base+3].xyz;
	}
	if (UV.y > 0.5) {
		COLOR.rgb += vec3(.24,.16,.061) * focus[int(UV.y - 0.5)];
	}
	COLOR.rgb *= room_light;
}

void fragment() {
	ALBEDO = COLOR.rgb;
}
