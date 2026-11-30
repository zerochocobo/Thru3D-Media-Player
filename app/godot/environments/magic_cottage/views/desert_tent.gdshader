shader_type spatial;
// What the desert tent sees through its mouth: moonlit dunes under the Milky Way, a camel train on
// a ridge, a far campfire and sand blowing off the nearest crest. One scene runs across all three
// panes in metres (w: x across the room, y up from the floor); the horizon sits at eye height.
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
	return (1.0-smoothstep(.02,.09,length(f)))*(.6+.4*sin(t+hash(i+17.0)*6.28))*step(.55,hash(i+3.0));
}
float limb(vec2 p,vec2 a,vec2 b,float r) {
	vec2 pa=p-a, ba=b-a;
	return length(pa-ba*clamp(dot(pa,ba)/dot(ba,ba),0.,1.))-r;
}
// Ridgelines, far to near: each dune rises to a sharp crest.
float crest(float n) {return 1.-abs(2.*n-1.);}
float far_ridge(float x) {return 1.28+.34*crest(noise(vec2(x*.60+3.,1.)))+.03*noise(vec2(x*2.1,7.));}
float mid_ridge(float x) {return .96+.50*crest(noise(vec2(x*.46+17.3,4.)))+.03*noise(vec2(x*1.5+2.,9.));}
float near_ridge(float x) {return .36+.62*crest(noise(vec2(x*.36+41.5,2.)));}
// A camel standing on the origin, about one unit tall, walking toward +x.
float camel(vec2 p,float stride) {
	float d=length((p-vec2(0.,.62))/vec2(.36,.16))-1.;
	d=min(d,length((p-vec2(-.03,.80))/vec2(.17,.15))-1.);
	d=min(d*.16,limb(p,vec2(.30,.64),vec2(.47,.98),.05));
	d=min(d,limb(p,vec2(.47,.99),vec2(.62,.96),.045));
	d=min(d,limb(p,vec2(-.26,.56),vec2(-.27+stride,.0),.028));
	d=min(d,limb(p,vec2(-.19,.56),vec2(-.18-stride,.0),.028));
	d=min(d,limb(p,vec2(.21,.56),vec2(.20+stride,.0),.028));
	d=min(d,limb(p,vec2(.27,.56),vec2(.29-stride,.0),.028));
	d=min(d,limb(p,vec2(-.35,.66),vec2(-.40,.42),.014));
	return d;
}
vec3 dunes(vec2 w,float t) {
	float up=clamp((w.y-1.3)/3.3,0.,1.);
	vec3 col=mix(vec3(.060,.105,.21),vec3(.010,.018,.055),pow(up,.65));
	vec2 sky=w+vec2(t*.003,0.);
	// The Milky Way climbs from the right-hand horizon across the mouth.
	float lane=(w.y-2.75)-w.x*.42;
	float milk=exp(-lane*lane*1.5);
	float dust=fbm(sky*1.25+vec2(4.,1.));
	col+=vec3(.15,.18,.29)*milk*(.25+1.4*dust);
	col*=1.-milk*.55*smoothstep(.46,.66,fbm(sky*vec2(1.9,2.6)+11.));
	vec2 m=w-vec2(-1.10,3.12);
	float md=length(m);
	float disc=1.-smoothstep(.205,.22,md);
	float bite=1.-smoothstep(.19,.205,length(m-vec2(.085,.04)));
	float s=stars(sky*8.,t*1.3)+.7*stars(sky*15.+5.,t)+.5*stars(sky*27.+9.,t*.8)*(.3+milk*1.6);
	col+=vec3(.86,.90,1.)*s*(1.-disc);
	col+=vec3(.98,.95,.82)*disc*(1.-bite)+vec3(.05,.06,.10)*disc*bite+vec3(.22,.28,.44)*(exp(-md*2.6)*.45+exp(-md*9.)*.5);
	// Haze where the sky meets the sand.
	col+=vec3(.05,.08,.14)*exp(-max(w.y-1.3,0.)*2.4);
	float h=far_ridge(w.x);
	if(w.y<h) {
		// The moon stands to the left: faces rising toward the right are lit, the slip faces beyond
		// each crest are in shadow, and the line between them runs down the dune at a slant.
		float d=h-w.y;
		float xs=w.x+d*.6;
		float lit=smoothstep(-.003,.003,far_ridge(xs+.03)-far_ridge(xs-.03));
		col=mix(vec3(.07,.11,.24),vec3(.30,.42,.66),lit)*(1.-.25*smoothstep(0.,.5,d));
		col+=vec3(.20,.25,.34)*lit*exp(-d*90.);
	}
	// A campfire in the far dunes, with a thread of lit smoke.
	vec2 f=w-vec2(1.72,far_ridge(1.72)-.07);
	float flick=.70+.30*noise(vec2(t*7.,3.))*noise(vec2(t*2.3,8.))*2.;
	col+=vec3(1.,.50,.14)*flick*(exp(-dot(f,f)*2600.)*1.6+exp(-length(f*vec2(1.,1.6))*11.)*.22);
	h=mid_ridge(w.x);
	if(w.y<h+.3 && w.y>h-.05 && abs(w.x+.35)<1.9) {
		// Five camels in line, creeping along the crest.
		float d=1.;
		for(int i=0;i<5;i++) {
			float cx=-1.55+float(i)*.52+sin(t*.05)*.25;
			vec2 p=(w-vec2(cx,mid_ridge(cx)-.012))/.20;
			if(abs(p.x)<.8) d=min(d,camel(p,.07*sin(t*1.6+float(i)*1.9)));
		}
		col=mix(vec3(.012,.020,.045),col,smoothstep(-.01,.02,d));
	}
	if(w.y<h) {
		float d=h-w.y;
		float xs=w.x+d*.6;
		float lit=smoothstep(-.003,.003,mid_ridge(xs+.03)-mid_ridge(xs-.03));
		float fall=smoothstep(0.,.8,d);
		col=mix(vec3(.040,.065,.16),vec3(.27,.38,.62),lit*(1.-.3*fall))*(1.-.2*fall);
		col+=vec3(.22,.27,.36)*lit*exp(-d*80.);
	}
	h=near_ridge(w.x);
	// Sand streams off the nearest crest in the wind.
	float above=w.y-h;
	float plume=fbm(vec2((w.x-t*.32)*2.2,above*7.-w.x*1.4))*smoothstep(-.6,1.2,w.x);
	col+=vec3(.10,.14,.22)*smoothstep(.42,.9,plume)*exp(-max(above,0.)*4.5)*step(0.,above)*1.6;
	if(above<0.) {
		float xs=w.x-above*.6;
		float lit=smoothstep(-.003,.003,near_ridge(xs+.03)-near_ridge(xs-.03));
		float fall=smoothstep(0.,.7,-above);
		float ripple=.5+.5*sin((w.y*38.+noise(w*vec2(2.,6.))*5.+w.x*3.));
		col=mix(vec3(.025,.040,.10),vec3(.24,.34,.55),lit*(1.-.25*fall));
		col*=.88+.12*ripple*lit;
		col=mix(col,vec3(.13,.17,.25),smoothstep(.35,.9,-above)*.6);
		col+=vec3(.24,.29,.38)*lit*exp(above*70.);
	}
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.008,.012,.026)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=dunes(w,clock)*brightness;
	}
}
