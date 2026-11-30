shader_type spatial;
// What the sun temple sees through its pylon doorway: the river at dusk. The sun sinks behind the
// far cliffs and their pyramids, its path lies on the water, a sail drifts by, palms stand on the
// near bank and the first stars are out. One scene runs across all three panes in metres
// (w: x across the room, y up from the floor); the far waterline sits a little above eye height.
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float clock = 0.0;
uniform float pane = 0.0;
uniform float brightness = 1.0;
uniform bool playing = false;
const float SHORE = 1.24;
const vec2 SUN = vec2(-.80,1.53);
float hash(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p) {
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float fbm(vec2 p) {return .5*noise(p)+.25*noise(p*2.03+7.)+.125*noise(p*4.01+19.);}
float stars(vec2 p,float t) {
	vec2 i=floor(p), f=fract(p)-vec2(hash(i),hash(i+51.0));
	return (1.0-smoothstep(.02,.09,length(f)))*(.55+.45*sin(t+hash(i+17.0)*6.28))*step(.6,hash(i+3.0));
}
float limb(vec2 p,vec2 a,vec2 b,float r) {
	vec2 pa=p-a, ba=b-a;
	return length(pa-ba*clamp(dot(pa,ba)/dot(ba,ba),0.,1.))-r;
}
// Dusk from the horizon (0) to the top of the doorway (1).
vec3 dusk(float up) {
	vec3 col=mix(vec3(1.,.50,.13),vec3(.90,.32,.24),smoothstep(0.,.20,up));
	col=mix(col,vec3(.50,.22,.42),smoothstep(.12,.50,up));
	return mix(col,vec3(.09,.08,.27),smoothstep(.40,1.,up));
}
// A date palm rooted at the foot point, its crown at the head point.
float palm(vec2 w,vec2 foot,vec2 head) {
	vec2 bend=mix(foot,head,.5)+vec2((head.y-foot.y)*.06,0.);
	float d=min(limb(w,foot,bend,.045),limb(w,bend,head,.036));
	vec2 p=w-head;
	if(dot(p,p)<1.2) {
		for(int i=0;i<7;i++) {
			float a=-.55+float(i)*.71;
			vec2 out_=vec2(cos(a),sin(a));
			vec2 knee=out_*.34+vec2(0.,.05);
			vec2 tip=out_*.74+vec2(0.,-.30-.18*abs(cos(a)));
			float along=clamp(length(p)/.8,0.,1.);
			float leaf=.012+.050*sin(along*3.14)*(.55+.45*sin(length(p)*85.));
			d=min(d,min(limb(p,vec2(0.),knee,leaf),limb(p,knee,tip,leaf)));
		}
		d=min(d,length(p-vec2(0.,-.07))-.085);
	}
	return d;
}
vec3 river(vec2 w,float t) {
	float up=clamp((w.y-SHORE)/3.3,0.,1.);
	vec3 col=dusk(up);
	float sd=length(w-SUN);
	// Long thin clouds catch the last light from below.
	float streak=fbm(vec2(w.x*.55+t*.004,w.y*4.2+3.));
	col=mix(col,mix(vec3(1.,.44,.20),vec3(.34,.16,.34),smoothstep(.1,.6,up)),smoothstep(.50,.72,streak)*smoothstep(.06,.22,up)*(1.-smoothstep(.55,.9,up))*.75);
	col+=vec3(1.,.55,.20)*exp(-sd*1.25)*.50+vec3(1.,.80,.45)*exp(-sd*4.5)*.55;
	col=mix(col,vec3(1.,.95,.72),1.-smoothstep(.215,.235,sd));
	col+=vec3(.92,.92,1.)*(stars(w*6.5,t*1.2)+.6*stars(w*12.+4.,t))*smoothstep(.42,.85,up);
	// The far bank: cliffs, three pyramids, a fringe of palms at the water.
	float cliff=SHORE+.17+.12*noise(vec2(w.x*.75+5.,2.))+.035*noise(vec2(w.x*3.1,7.));
	vec3 tomb=vec3(abs(w.x-1.30)*.92-.86,abs(w.x-2.12)*.92-.60,abs(w.x-.52)*.92-.46);
	float peak=SHORE-min(tomb.x,min(tomb.y,tomb.z));
	float land=max(cliff,peak);
	if(w.y<land) {
		float haze=smoothstep(0.,.9,w.y-SHORE);
		col=mix(vec3(.34,.13,.20),vec3(.50,.20,.22),haze);
		// The faces turned to the sun hold a rim of its colour.
		if(w.y>cliff) {
			float apex=tomb.x<tomb.y?(tomb.x<tomb.z?1.30:.52):(tomb.y<tomb.z?2.12:.52);
			col=w.x<apex?vec3(.66,.28,.20):vec3(.30,.12,.20);
		}
		col+=vec3(.9,.4,.15)*exp(-sd*2.2)*.35;
	}
	float fringe=SHORE+.035+.07*pow(noise(vec2(w.x*7.,1.)),2.)*step(.35,noise(vec2(w.x*1.1,9.)));
	if(w.y<fringe) col=vec3(.16,.06,.10);
	if(w.y<SHORE) {
		// The river mirrors the sky; the sun's path breaks into glints toward the near bank.
		float depth=(SHORE-w.y)/SHORE;
		float wave=noise(vec2(w.x*3.+t*.10,w.y*42.-t*.5));
		vec3 water=dusk(clamp((SHORE-w.y)*1.25/3.3+(wave-.5)*.05,0.,1.))*(.80-.30*depth);
		water=mix(water,vec3(.20,.08,.14),(1.-smoothstep(0.,.07+.03*wave,SHORE-w.y))*.75);
		float path=exp(-abs(w.x-SUN.x+(wave-.5)*.25)*(4.2-2.6*depth));
		water+=vec3(1.,.66,.26)*path*(.25+1.1*smoothstep(.42,.70,noise(vec2(w.x*5.,w.y*55.-t*.9))));
		water+=vec3(.25,.12,.10)*smoothstep(.62,.80,wave)*.5;
		col=water;
	}
	// A boat under a tall sail drifts downstream.
	vec2 b=w-vec2(mod(t*.02+3.9,7.)-3.5,SHORE-.19);
	if(abs(b.x)<.5 && abs(b.y-.2)<.5) {
		float hull=max(length(b*vec2(1.,3.2)-vec2(0.,.06))-.30,b.y-.012);
		float mast=limb(b,vec2(.02,0.),vec2(.02,.52),.006);
		float sail=max(-(b.x-.035),max(-(b.y-.07),b.y-.50+(b.x-.035)*1.5));
		col=mix(vec3(.72,.34,.20),col,smoothstep(-.004,.006,sail));
		col=mix(vec3(.12,.05,.08),col,smoothstep(-.004,.006,min(hull,mast)));
	}
	// The near bank: reeds along the quay and palms either side of the doorway.
	float d=min(palm(w,vec2(-2.42,.30),vec2(-2.05,3.25)),min(palm(w,vec2(2.48,.30),vec2(2.22,2.80)),palm(w,vec2(1.80,.30),vec2(1.86,2.02))));
	float reed=.40+.34*pow(noise(vec2(w.x*11.,3.)),2.)*smoothstep(.40,.62,noise(vec2(w.x*.9+2.,5.)));
	d=min(d,w.y-reed);
	col=mix(vec3(.085,.040,.070),col,smoothstep(-.006,.008,d));
	if(w.y<.36) col=mix(vec3(.40,.24,.19),vec3(.20,.12,.12),smoothstep(.36,.14,w.y))*(.88+.12*step(.5,fract(w.x*.9)));
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.030,.016,.028)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=river(w,clock)*brightness;
	}
}
