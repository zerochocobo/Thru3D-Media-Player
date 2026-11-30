shader_type spatial;
// What the starship skin sees through its viewport and portholes. One scene runs across all three
// panes in metres (w: x across the room, y up from the floor), so the horizon lines up between them.
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float clock = 0.0;
uniform float pane = 0.0;
uniform float brightness = 1.0;
uniform bool playing = false;
float hash(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p) {
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float fbm(vec2 p) {return .5*noise(p)+.25*noise(p*2.03+7.)+.125*noise(p*4.01+19.)+.0625*noise(p*8.1+3.);}
float stars(vec2 p,float t) {
	vec2 i=floor(p), f=fract(p)-vec2(hash(i),hash(i+51.0));
	return (1.0-smoothstep(.018,.083,length(f)))*(.55+.45*sin(t+hash(i+17.0)*6.28))*step(.68,hash(i+3.0));
}
vec3 orbit(vec2 w,float t) {
	vec2 sky=w+vec2(t*.012,0.);
	vec3 col=vec3(.004,.006,.016)+vec3(.75,.85,1.)*(stars(sky*7.,t)+.5*stars(sky*13.+5.,t*.7));
	float cloud=fbm(sky*.55+vec2(2.,5.));
	col+=mix(vec3(.10,.02,.16),vec3(.01,.11,.14),fbm(sky*.4+9.))*smoothstep(.42,.75,cloud)*1.1;
	// A banded giant fills the lower right; its limb crosses the arch.
	vec2 c=w-vec2(3.2,-5.4);
	float r=length(c)/7.2;
	if(r<1.) {
		vec3 n=vec3(c/7.2,sqrt(1.-r*r));
		float lat=n.y*5.+.22*fbm(vec2(n.x*3.+t*.01,n.y*9.));
		vec3 band=mix(vec3(.62,.42,.27),vec3(.86,.74,.56),.5+.5*sin(lat*6.));
		band=mix(band,vec3(.34,.24,.26),smoothstep(.5,.9,fbm(vec2(n.x*2.-t*.006,lat*2.))));
		float lit=clamp(dot(n,normalize(vec3(-.55,.62,.45))),0.,1.);
		col=band*band*(.02+.62*lit)+vec3(.10,.25,.45)*pow(r,9.)*(.2+lit);
	}
	col+=vec3(.20,.42,.75)*exp(-max(r-1.,0.)*26.)*.5;
	vec2 m=w-vec2(-2.6,3.1);
	float mr=length(m)/.34;
	if(mr<1.) col=vec3(.62,.64,.68)*(.04+clamp(dot(vec3(m/.34,sqrt(1.-mr*mr)),normalize(vec3(-.55,.62,.45))),0.,1.))*(.8+.3*noise(m*14.));
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.005,.007,.014)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=orbit(w,clock)*brightness;
	}
}
