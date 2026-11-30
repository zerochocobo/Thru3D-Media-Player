shader_type spatial;
// What the crystal cave skin sees from its mouth: a hidden valley by moonlight, behind the thin
// waterfall that drops across the opening. One scene runs across all three panes in metres
// (w: x across the room, y up from the floor).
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
float fbm(vec2 p) {return .5*noise(p)+.25*noise(p*2.03+7.)+.125*noise(p*4.01+19.);}
float stars(vec2 p,float t) {
	vec2 i=floor(p), f=fract(p)-vec2(hash(i),hash(i+51.0));
	return (1.0-smoothstep(.02,.09,length(f)))*(.6+.4*sin(t+hash(i+17.0)*6.28))*step(.7,hash(i+3.0));
}
vec3 valley(vec2 w,float t) {
	const float SHORE=1.32;
	vec2 moon=vec2(-1.25,2.95);
	// Night sky with a low moon and its halo.
	vec3 col=mix(vec3(.05,.10,.20),vec3(.006,.012,.04),smoothstep(1.2,4.6,w.y));
	col+=vec3(.8,.88,1.)*stars(w*6.,t)*smoothstep(1.8,3.,w.y);
	float md=length(w-moon);
	col+=vec3(.35,.48,.75)*exp(-md*1.5)*.6;
	col=mix(col,vec3(.93,.95,.88)*(.86+.14*noise(w*9.)),1.-smoothstep(.25,.27,md));
	// Three mountain ranges, one behind the other: the farthest pale in the moon haze, the nearest
	// dark. Each crest is rimmed where the moonlight grazes it.
	for(int i=0;i<3;i++) {
		float k=float(i);
		float crest=SHORE+1.05-.36*k+(1.15-.3*k)*(fbm(vec2(w.x*(.42+.25*k)+k*7.3,k*3.1))-.4);
		vec3 range=mix(vec3(.17,.23,.38),vec3(.02,.04,.08),k*.5);
		range+=vec3(.20,.26,.40)*exp(-max(crest-w.y,0.)*(5.+3.*k))*(1.-.3*k);
		col=mix(col,range,1.-smoothstep(-.012,.012,w.y-crest));
		col=mix(col,vec3(.10,.14,.25),.10*(1.-smoothstep(SHORE,SHORE+1.6,w.y)));
	}
	// The lake: the sky upside down, a glittering road under the moon.
	if(w.y<SHORE) {
		float depth=(SHORE-w.y)/SHORE;
		vec3 lake=mix(vec3(.05,.10,.19),vec3(.008,.02,.05),depth);
		float ripple=noise(vec2(w.x*5.,w.y*42.+t*.7));
		float road=exp(-abs(w.x-moon.x+(ripple-.5)*.5)*(2.6-1.6*depth))*smoothstep(.45,.75,ripple);
		col=lake+vec3(.75,.85,1.)*road*.75;
	}
	// Slow fog lies on the water and creeps along the far shore.
	float fog=fbm(vec2(w.x*.9+t*.025,w.y*2.4-t*.008));
	col=mix(col,vec3(.20,.27,.40),smoothstep(.25,.85,fog)*exp(-abs(w.y-SHORE-.1)*1.8)*.55);
	// The near bank: black rock with glowing mushrooms and reeds of cold light.
	float bank=.42+.36*fbm(vec2(w.x*.8+11.,3.))+.04*noise(vec2(w.x*11.,4.));
	float lane=floor(w.x*2.3);
	float seed=hash(vec2(lane,5.));
	vec2 cap=vec2((lane+.2+.6*seed)/2.3,.42+.36*fbm(vec2((lane+.2+.6*seed)/2.3*.8+11.,3.))+.05+.10*seed);
	float pulse=.7+.3*sin(t*.8+seed*20.);
	vec3 light=mix(vec3(.2,1.,.75),vec3(.45,.6,1.),step(.55,seed));
	float dome=(1.-smoothstep(.04,.055,length((w-cap)*vec2(1.,1.9))))*step(cap.y-.012,w.y);
	float stalk=(1.-smoothstep(.006,.012,abs(w.x-cap.x)))*step(w.y,cap.y)*step(cap.y-.14,w.y);
	float blade=(1.-smoothstep(.004,.012,abs(fract(w.x*7.+.2*sin(w.y*9.))-.5)/7.*2.))*step(w.y,bank+.05+.16*hash(vec2(floor(w.x*7.),8.)))*step(.5,hash(vec2(floor(w.x*7.),2.)));
	col=mix(col,vec3(.006,.012,.02),1.-smoothstep(-.008,.008,w.y-bank));
	col=mix(col,vec3(.05,.20,.22)*pulse,blade*step(bank-.02,w.y));
	col=mix(col,light*.5*pulse,stalk*.6);
	col=mix(col,light*pulse,dome);
	col+=light*exp(-length(w-cap)*7.)*.30*pulse;
	// The waterfall: a thin veil over everything, thick streaks at the top and down the sides.
	float streak=noise(vec2(w.x*11.,w.y*.8+t*2.4))*.6+noise(vec2(w.x*27.,w.y*1.7+t*3.6))*.4;
	float heavy=max(smoothstep(3.2,4.4,w.y),smoothstep(1.7,2.6,abs(w.x)));
	float veil=smoothstep(.52,.85,streak)*(.10+.75*heavy);
	col=mix(col,vec3(.55,.70,.92),veil);
	// Spray drifts where the water lands.
	col=mix(col,vec3(.30,.40,.56),(1.-smoothstep(.0,.9,w.y))*(.25+.35*fbm(vec2(w.x*1.4+t*.05,w.y*2.-t*.15))));
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.004,.007,.016)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=valley(w,clock)*brightness;
	}
}
