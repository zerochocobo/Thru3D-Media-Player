shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform float cycle;
uniform float response;
uniform vec3 accent : source_color;
varying vec3 stellar;
void vertex() {
	float phase=floor((float(VERTEX_ID)+.01)*.25);
	float variation=mod(phase*13.,79.);
	float twinkle=.61+.21*sin((60.+variation)*cycle+phase);
	stellar=mix(vec3(.56,.77,.98),vec3(.98,.82,.67),step(40.,variation))*twinkle;
	stellar+=response*accent*step(62.,variation);
}
void fragment() {
	float r=dot(UV,UV);
	float v=max(0.,1.-r);
	float aa=max(length(fwidth(UV))*.42,.14);
	float disc=1.-smoothstep(.0,.028+aa*aa,r);
	ALBEDO=stellar;
	ALPHA=disc*.68+v*v*.11;
}
