shader_type spatial;
// What the snow cabin sees through its picture window and casements: firs on a moonlit slope in
// falling snow. One scene runs across all three panes in metres (w: x across the room, y up from
// the floor), so the ridge lines up between them.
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
// A row of firs: 1 inside a tree. Each cell holds one, with tiered boughs.
float firs(vec2 w,float spacing,float height,float seed) {
	float cell=floor(w.x/spacing);
	float inside=0.;
	for(float n=-1.;n<=1.;n+=1.) {
		float id=cell+n;
		float tall=height*(.55+.75*hash(vec2(id,seed)));
		float dx=abs(w.x-(id+.5+.6*(hash(vec2(id,seed+9.))-.5))*spacing);
		float up=w.y/tall;
		float bough=(1.-up)*(1.-.42*fract(up*5.5))+.02;
		inside=max(inside,step(dx,tall*.36*bough)*step(0.,up)*step(up,1.));
	}
	return inside;
}
float flakes(vec2 w,float scale,float fall,float t) {
	vec2 q=w*scale+vec2(.35*sin(t*.6+w.y*1.7),t*fall);
	vec2 i=floor(q);
	vec2 f=fract(q)-vec2(.2+.6*hash(i),.2+.6*hash(i+31.));
	return (1.-smoothstep(.02,.06,length(f)))*step(.45,hash(i+5.));
}
vec3 snowfall(vec2 w,float t) {
	float h=w.y+.9;
	vec3 col=mix(vec3(.30,.38,.55),vec3(.035,.06,.15),smoothstep(-.3,5.5,h));
	col+=vec3(.30,.26,.24)*exp(-max(h,0.)*1.1);
	vec2 moon=w-vec2(-1.55,3.55);
	col+=vec3(.95,.93,.82)*(1.-smoothstep(.27,.30,length(moon)))+vec3(.22,.25,.33)*exp(-length(moon)*1.6);
	col+=vec3(.7,.8,1.)*stars(w*9.,t)*smoothstep(1.5,3.,h)*.7;
	float ridge=1.15+1.25*fbm(vec2(w.x*.28+3.,1.))+.25*noise(vec2(w.x*1.7,4.));
	vec3 peak=mix(vec3(.16,.21,.33),vec3(.62,.68,.80),smoothstep(-.35,.25,h-ridge+.55*noise(w*vec2(2.2,3.))));
	col=mix(col,peak,smoothstep(.02,-.02,h-ridge));
	col=mix(col,vec3(.05,.085,.13),firs(vec2(w.x+40.,h-.42),.52,1.25,3.));
	float bank=.42+.10*sin(w.x*.9)+.05*noise(vec2(w.x*2.,9.));
	col=mix(col,vec3(.50,.58,.74)-.10*h,smoothstep(.02,-.02,h-bank));
	col=mix(col,vec3(.022,.045,.065),firs(vec2(w.x+11.,h-.05),1.05,2.9,7.));
	float drift=.10+.07*sin(w.x*1.3+1.)+.04*noise(vec2(w.x*3.,2.));
	col=mix(col,vec3(.70,.77,.90)+.25*h,smoothstep(.02,-.02,h-drift));
	col+=vec3(.85,.9,1.)*(.35*flakes(w,2.3,.45,t)+.6*flakes(w+7.,1.3,.62,t)+.9*flakes(w+19.,.75,.8,t));
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.005,.007,.014)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=snowfall(w,clock)*brightness;
	}
}
