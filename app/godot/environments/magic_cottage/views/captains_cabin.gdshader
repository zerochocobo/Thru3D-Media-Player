shader_type spatial;
// What the captain's-cabin skin sees through its stern lights: the open sea at sunset, the ship's
// own wake running away to the horizon. One scene runs across all three panes in metres
// (w: x across the room, y up from the floor), so the horizon lines up between them.
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float clock = 0.0;
uniform float pane = 0.0;
uniform float brightness = 1.0;
uniform bool playing = false;
const float HORIZON = 1.45;
const vec2 SUN = vec2(-.75,.26);
float hash(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p) {
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float fbm(vec2 p) {return .5*noise(p)+.25*noise(p*2.03+7.)+.125*noise(p*4.01+19.)+.0625*noise(p*8.1+3.);}
vec3 sky(vec2 p,float t) {
	float h=p.y/3.2;
	vec3 col=mix(vec3(1.,.50,.13),vec3(.86,.30,.20),smoothstep(0.,.22,h));
	col=mix(col,vec3(.36,.22,.40),smoothstep(.12,.55,h));
	col=mix(col,vec3(.07,.11,.28),smoothstep(.40,1.,h));
	float d=length((p-SUN)*vec2(.8,1.2));
	col+=vec3(1.,.60,.20)*exp(-d*1.5)*.75;
	// Long bars of cloud, lit from beneath near the sun and slate-coloured higher up.
	float c=fbm(vec2(p.x*.38+t*.004,p.y*1.9+3.));
	float cloud=smoothstep(.46,.68,c)*smoothstep(.12,.7,p.y);
	vec3 lit=mix(vec3(1.,.50,.22),vec3(.34,.20,.32),smoothstep(.3,1.9,p.y));
	lit+=vec3(.5,.22,.05)*smoothstep(.62,.46,c)*exp(-d*.8);
	col=mix(col,lit,cloud*.9);
	col=mix(col,vec3(1.,.95,.70),1.-smoothstep(.20,.235,length(p-SUN)));
	// A few gulls work across the upper sky.
	for(int i=0;i<3;i++) {
		float k=float(i);
		vec2 q=(p-vec2(-1.9+1.6*k+.7*sin(t*.06+k*2.1),1.55+.42*k+.14*sin(t*.17+k)))/(.085+.02*k);
		float beat=.34+.24*sin(t*2.6+k*1.7);
		float wing=abs(q.y-abs(q.x)*beat+q.x*q.x*beat*.75);
		col=mix(col,vec3(.10,.07,.10),(1.-smoothstep(.04,.11,wing))*step(abs(q.x),1.)*.85);
	}
	return col;
}
vec3 ocean(vec2 p,float t) {
	// Distance over the water grows without bound toward the horizon.
	float fall=-p.y;
	float far=1./(fall+.03);
	vec2 s=vec2(p.x*far,far);
	float calm=smoothstep(0.,.20,fall);
	float swell=noise(vec2(s.x*.55,s.y*2.6+t*.30))*.6+noise(vec2(s.x*1.9+5.,s.y*8.-t*.55))*.4;
	vec3 col=mix(vec3(.62,.27,.11),vec3(.03,.07,.13),smoothstep(0.,.9,fall));
	col*=.72+.56*mix(.5,swell,calm);
	// The sun's road on the water: solid at the horizon, breaking into glints nearer the ship.
	float road=exp(-pow((p.x-SUN.x)/(.10+fall*.62),2.));
	float glint=smoothstep(.50,.78,noise(vec2(s.x*3.2,s.y*16.+t*1.3)));
	col+=vec3(1.,.64,.24)*road*mix(1.,glint*1.5,smoothstep(.02,.30,fall))*.95;
	// The wake spreads from under the stern windows and runs away to the horizon.
	float spread=.10+fall*1.30;
	float across=abs(p.x+.05*sin(s.y*1.5-t*.4)*fall)/spread;
	float inside=1.-smoothstep(.35,1.,across);
	float foam=smoothstep(.34,.64,noise(vec2(s.x*2.6,s.y*7.-t*.9))*.65+noise(vec2(s.x*7.,s.y*19.-t*1.6))*.35+.25*smoothstep(.45,.95,across));
	col=mix(col,vec3(.22,.30,.35),inside*.50*calm);
	col=mix(col,vec3(.78,.64,.56),inside*foam*calm*.75);
	// Its two edges stay as bright lines of broken water.
	col+=vec3(.75,.58,.46)*(1.-smoothstep(.0,.14,abs(across-.80)))*calm*.16;
	return col;
}
vec3 dusk(vec2 w,float t) {
	// The ship rolls a little: the horizon tilts by well under a degree and rises and falls.
	float roll=.011*sin(t*.31)+.004*sin(t*.53+1.);
	vec2 p=w-vec2(0.,HORIZON);
	p=vec2(p.x*cos(roll)-p.y*sin(roll),p.x*sin(roll)+p.y*cos(roll));
	p.y+=.035*sin(t*.23);
	vec3 col;
	if(p.y>0.) {
		col=sky(p,t);
		// A sail stands on the horizon, hull down.
		vec2 q=(p-vec2(1.95,.0))/.10;
		float lean=q.x-q.y*.06;
		float sails=step(abs(fract(lean*.95+.5)-.5),.36*(1.-q.y/1.9))*step(abs(lean),1.5)*step(.12,q.y)*step(q.y,1.55-.3*abs(lean));
		float hull=step(abs(q.x),1.7)*step(q.y,.16);
		col=mix(col,vec3(.13,.08,.10),max(sails,hull)*.9);
	} else {
		col=ocean(p,t);
	}
	return col;
}
void fragment() {
	// The film covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.030,.014,.010)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=dusk(w,clock)*brightness;
	}
}
