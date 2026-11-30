shader_type spatial;
// What the deep-sea skin sees through its great window and portholes: open water at depth. One
// scene runs across all three panes in metres (w: x across the room, y up from the floor).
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
// Marine snow: one soft fleck in some cells of a grid that sinks slowly.
float snow(vec2 p,float t) {
	vec2 i=floor(p), f=fract(p)-vec2(.2+.6*hash(i),.2+.6*hash(i+51.0));
	return (1.0-smoothstep(.02,.11,length(f)))*(.5+.5*sin(t*.7+hash(i+17.0)*6.28))*step(.6,hash(i+3.0));
}
// A shoal: one fish in some cells of a grid that swims along x. dir is +1 or -1.
float shoal(vec2 w,float t,float scale,float speed,float dir,float seed) {
	vec2 q=w*scale+seed;
	// Each rank swims at its own pace, so the fish never line up in columns.
	q.x+=hash(vec2(floor(q.y),seed))*9.-t*speed*dir*(.75+.5*hash(vec2(seed,floor(q.y))));
	vec2 i=floor(q);
	// Fish keep together: whole patches of the grid are empty.
	float crowd=step(.52,noise(i*.31+seed))*step(.35,hash(i+seed));
	vec2 f=fract(q)-.5-(vec2(hash(i+1.),hash(i+9.))-.5)*vec2(.5,.7);
	f.x*=dir;
	f*=.8+.5*hash(i+13.);
	f.y+=.035*sin(t*1.1+hash(i+5.)*6.28)+.05*sin(f.x*9.+t*5.+hash(i)*6.28)*smoothstep(.05,-.3,f.x);
	float body=1.-smoothstep(.75,1.,length(f*vec2(4.6,13.)));
	float tail=step(-.36,f.x)*step(f.x,-.17)*step(abs(f.y),(-.15-f.x)*.6);
	return max(body,tail)*crowd;
}
// Kelp stands thick at the sides of the window and thins toward the middle.
float kelp(vec2 w,float t,float pitch,float seed) {
	float edge=smoothstep(1.3,3.1,abs(w.x));
	float x=w.x/pitch+sin(w.y*1.2+t*.45+seed)*.30*smoothstep(0.,2.5,w.y)+sin(w.y*3.1-t*.3+seed)*.08;
	float i=floor(x), f=fract(x)-.5;
	float top=(.5+3.6*hash(vec2(i,seed)))*edge;
	float blade=.07+.20*abs(sin(w.y*6.5+hash(vec2(i,seed+1.))*6.28+f*2.));
	return step(w.y,top)*(1.-smoothstep(blade*.7,blade,abs(f)))*smoothstep(top,top-.5,w.y);
}
vec3 jelly(vec2 w,vec2 at,float size,float t) {
	vec2 p=(w-at)/size;
	float beat=sin(t*1.3);
	p.x*=1.+.14*beat;
	float bell=(1.-smoothstep(.85,1.,length(p*vec2(1.,1.25))))*step(-.12-.06*beat,p.y);
	float strands=(1.-smoothstep(.0,.10,abs(fract(p.x*2.6+.5+.10*sin(p.y*5.+t*1.4))-.5)))*step(abs(p.x),.75)*smoothstep(-2.6,-.3,p.y)*step(p.y,-.1);
	float halo=exp(-dot(p,p)*.9);
	return vec3(.95,.55,.85)*(bell*(.35+.25*p.y)+strands*.14)+vec3(.55,.35,.75)*halo*.16;
}
vec3 sea(vec2 w,float t) {
	float h=clamp(w.y/4.6,0.,1.);
	vec3 col=mix(vec3(.004,.075,.12),vec3(.03,.38,.43),h);
	col=mix(col,vec3(.20,.66,.60),pow(h,4.)*.6);
	// Shafts of daylight slant down from the surface and fade with depth.
	float a=w.x+(4.6-w.y)*.42;
	float shaft=noise(vec2(a*1.15+t*.03,t*.045))*noise(vec2(a*2.9-t*.02,7.+t*.03));
	col+=vec3(.16,.50,.44)*smoothstep(.10,.50,shaft)*(.15+.85*h)*.9;
	// A whale crosses in the middle distance every two minutes or so, a shade darker than the water.
	vec2 wp=(w-vec2(mod(t*.11+5.8,14.)-7.,2.55+.12*sin(t*.17)))/vec2(1.9,.36);
	float girth=wp.y*(1.+1.5*max(-wp.x,0.)+.5*max(wp.y,0.));
	float whale=min(length(vec2(wp.x,girth))-1.,length((wp-vec2(-1.12,.10*sin(t*.5)))*vec2(2.6,1.2+2.5*abs(wp.x+1.12)))-.34);
	whale=min(whale,length((wp-vec2(.25,-.75))*vec2(2.2,1.6+2.*abs(wp.x-.25)))-.5);
	col=mix(col,col*.38+vec3(.0,.02,.03),(1.-smoothstep(-.08,.05,whale))*.9);
	// Two ridges of the sea floor, the far one lost in haze.
	float far=.95+.75*noise(vec2(w.x*.45+3.,2.))+.12*noise(vec2(w.x*2.3,5.));
	col=mix(col,vec3(.008,.10,.14),(1.-smoothstep(far-.06,far,w.y))*.6);
	col=mix(col,col*.5+vec3(.0,.04,.03),kelp(w,t*.8,.42,11.)*.6);
	col=mix(col,vec3(.004,.09,.12),shoal(w,t,3.6,.10,1.,3.)*.6);
	vec3 glow=jelly(w,vec2(-1.25+.25*sin(t*.09),2.35+.30*sin(t*.06)),.24,t)+jelly(w,vec2(3.42+.10*sin(t*.07),2.02+.22*sin(t*.05+2.)),.15,t+2.)
		+jelly(w,vec2(1.7+.2*sin(t*.05+1.),1.25+.25*sin(t*.045+4.)),.11,t+4.)*.7;
	col+=glow;
	float near=.30+.34*noise(vec2(w.x*.7+9.,4.))+.06*noise(vec2(w.x*4.1,8.));
	col=mix(col,vec3(.002,.022,.030),1.-smoothstep(near-.03,near,w.y));
	col=mix(col,vec3(.004,.060,.045),kelp(w,t,.60,4.)*.92);
	col=mix(col,vec3(.002,.030,.045),shoal(w,t,2.1,.16,-1.,7.)*.9);
	col+=vec3(.45,.75,.70)*(snow(w*5.+vec2(sin(t*.08)*.4,t*.10),t)*.16+snow(w*11.+vec2(3.,t*.16),t)*.08);
	return col;
}
void fragment() {
	// The film covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.002,.014,.020)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=sea(w,clock)*brightness;
	}
}
