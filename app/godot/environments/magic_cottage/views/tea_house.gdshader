shader_type spatial;
// What the tea house sees from its open wall and moon windows: the veranda boards, a moss garden with
// a pond that holds the moon, stepping stones to a lit stone lantern, a plastered garden wall, bamboo
// swaying in front of the night sky, and a few fireflies.
// One scene runs across all three panes in metres (w: x across the room, y up from the floor).
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float clock = 0.0;
uniform float pane = 0.0;
uniform float brightness = 1.0;
uniform bool playing = false;
const vec2 MOON = vec2(-1.35, 2.70);
const vec2 LANTERN = vec2(1.80, 0.60);
float hash(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p) {
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float fbm(vec2 p) {return .5*noise(p)+.25*noise(p*2.03+7.)+.125*noise(p*4.01+19.);}
// One row of bamboo culms over the running colour; they thin out toward the moon.
vec3 bamboo(vec3 col,vec2 w,float pitch,float seed,float thick,float foot,vec3 shade,vec3 moonlit,float t) {
	float plot=w.x/pitch+seed*7.3;
	float id=floor(plot);
	float home=(id+.5-seed*7.3)*pitch;
	float grows=step(1.-clamp(abs(home-MOON.x)*.42-.22,0.,.88),hash(vec2(id,seed)));
	float rise=max(w.y-foot,0.);
	float sway=sin(t*.45+id*1.7)*.006*rise*rise+sin(t*.83+id)*.004*rise;
	float lean=(hash(vec2(id,seed+2.))-.5)*.05*rise;
	float cx=(id+.32+.36*hash(vec2(id,seed+1.))-seed*7.3)*pitch+lean+sway;
	float across=(w.x-cx)/thick;
	float culm=step(abs(across),1.)*grows*step(foot,w.y);
	float joint=smoothstep(.035,.0,abs(fract(w.y/.31+hash(vec2(id,seed+4.)))-.5));
	vec3 c=mix(moonlit,shade,smoothstep(-.9,.5,across))*(1.-.55*joint);
	return mix(col,c,culm);
}
// The stone lantern: foot, post, table, fire box with a lit window, a wide cap and a finial.
vec3 lantern(vec3 col,vec2 w,float t) {
	vec2 p=w-LANTERN;
	float half_width=0.;
	if(p.y<0.) half_width=0.;
	else if(p.y<.06) half_width=.21;
	else if(p.y<.50) half_width=.060+.03*smoothstep(.20,.06,p.y);
	else if(p.y<.57) half_width=.20;
	else if(p.y<.80) half_width=.125;
	else if(p.y<.97) half_width=.34-(p.y-.80)*1.60+.04*smoothstep(.85,.80,p.y);
	else if(p.y<1.07) half_width=.045*sqrt(max(1.-(p.y-1.02)*(p.y-1.02)/.0025,0.));
	float stone=step(abs(p.x),half_width);
	vec3 c=vec3(.050,.058,.066)*(.65+.7*noise(p*34.))+vec3(.09,.11,.15)*smoothstep(.02,-.9,p.x/max(half_width,.01));
	float flame=.82+.18*noise(vec2(t*2.6,3.));
	float window=step(abs(p.x),.066)*step(.615,p.y)*step(p.y,.755);
	c=mix(c,vec3(1.,.62,.24)*flame,window);
	col=mix(col,c,stone);
	vec2 d=p-vec2(0.,.685);
	col+=vec3(1.,.55,.20)*flame*(.10*exp(-dot(d,d)*9.)+.05*exp(-dot(d,d)*1.6))*(1.-stone);
	return col;
}
vec3 garden(vec2 w,float t) {
	// Sky, the moon in thin cloud, stars.
	vec3 col=mix(vec3(.050,.078,.150),vec3(.008,.014,.042),smoothstep(1.2,4.4,w.y));
	vec2 m=w-MOON;
	float md=length(m);
	col+=vec3(.26,.32,.44)*(.30*exp(-md*1.5)+.22*exp(-md*md*5.));
	float cloud=smoothstep(.40,.85,fbm(vec2(w.x*.5+t*.008,w.y*1.4+2.)));
	col+=cloud*vec3(.060,.075,.110)*(.35+1.6*exp(-md*.9));
	vec2 sky=w*8.;
	vec2 si=floor(sky), sf=fract(sky)-vec2(hash(si),hash(si+51.));
	col+=vec3(.75,.85,1.)*(1.-smoothstep(.02,.07,length(sf)))*step(.80,hash(si+3.))*(.5+.5*sin(t*.9+hash(si)*6.28))*(1.-cloud)*smoothstep(.35,.9,md);
	if(md<.20) col=vec3(.96,.95,.86)*(.86+.14*noise(m*11.+4.))*(1.-.25*smoothstep(.12,.20,md));
	// Trees beyond the garden wall, then the far bamboo and its leaves.
	float treeline=1.72+.55*fbm(vec2(w.x*.8,3.))+.10*noise(vec2(w.x*5.,1.));
	col=mix(col,vec3(.007,.017,.020)+vec3(.02,.03,.04)*smoothstep(.25,.0,treeline-w.y),step(w.y,treeline));
	col=bamboo(col,w,.21,1.,.014,1.30,vec3(.012,.028,.020),vec3(.07,.12,.10),t);
	float drift=sin(t*.40+w.y*1.3)*.05*max(w.y-1.4,0.);
	float leaves=fbm(vec2((w.x+drift)*1.6,w.y*1.2+5.))+.22*noise(vec2((w.x+drift)*13.+w.y*8.,w.y*7.));
	float crown=smoothstep(.56,.62,leaves+(w.y-2.9)*.22+clamp(abs(w.x-MOON.x)*.10-.14,-.2,.16));
	col=mix(col,vec3(.010,.026,.018)+vec3(.04,.07,.06)*noise(w*vec2(21.,9.)+3.),crown*step(1.5,w.y));
	// The garden wall: moonlit plaster under a tiled coping.
	if(w.y<1.44) {
		float tile=abs(fract(w.x*5.5)-.5);
		col=w.y>1.35-.03*tile?vec3(.016,.020,.032)+vec3(.05,.06,.08)*smoothstep(.40,.50,tile):vec3(.115,.140,.190)*(.78+.3*fbm(w*vec2(2.,5.)));
	}
	// Moss falling toward the veranda, the pond with the moon in it, stepping stones.
	if(w.y<1.04) {
		float near=(1.04-w.y)/.64;
		vec3 moss=mix(vec3(.030,.058,.044),vec3(.012,.034,.020),noise(w*vec2(4.,22.)))*(1.15-.55*near);
		col=moss+vec3(.03,.04,.05)*smoothstep(.10,.0,1.04-w.y);
		vec2 q=(w-vec2(-1.25,.70))/vec2(1.75,.135);
		float bank=dot(q,q)+.10*noise(w*vec2(3.,18.));
		if(bank<1.) {
			col=vec3(.012,.026,.060)+vec3(.02,.03,.05)*q.y;
			float ripple=noise(vec2(w.x*9.,w.y*130.-t*.7));
			col+=vec3(.90,.92,.82)*smoothstep(.50,.90,ripple)*exp(-(w.x-MOON.x)*(w.x-MOON.x)*25.)*.85;
			col+=vec3(.30,.36,.48)*smoothstep(.80,.95,ripple)*.25;
		} else if(bank<1.22) {
			col=mix(vec3(.022,.026,.030),vec3(.075,.085,.100),step(.5,noise(w*vec2(9.,40.))));
		}
		for(int i=0;i<4;i++) {
			float k=float(i);
			vec2 s=(w-vec2(.35+k*.34,.455+k*.052))/vec2(.17-.022*k,.030-.004*k);
			if(dot(s,s)<1.) col=vec3(.085,.095,.115)*(.75+.4*noise(w*40.))*(1.-.4*s.y);
		}
	}
	col=bamboo(col,w,.34,2.,.024,.93-.03*sin(w.x*3.),vec3(.016,.040,.022),vec3(.13,.20,.14),t);
	col=lantern(col,w,t);
	// The veranda: boards running along the house, warm from the room, cool at the outer edge.
	if(w.y<.40) {
		float depth=(.40-w.y)/.31;
		float run=1./(1.18-depth);
		float board=fract(run*3.4);
		vec3 wood=vec3(.150,.086,.046)*(.72+.5*noise(vec2(w.x*2.5,run*60.)));
		col=wood*(.45+.95*depth)+vec3(.060,.085,.130)*(1.-depth)*(1.-depth);
		col*=1.-.55*smoothstep(.07,.0,board);
		col+=vec3(.14,.18,.24)*smoothstep(.012,.0,.40-w.y);
	}
	// Fireflies wander over the moss.
	for(int i=0;i<6;i++) {
		float k=float(i);
		vec2 home=vec2(-3.4+6.8*hash(vec2(k,1.)),.62+.95*hash(vec2(k,2.)));
		vec2 fly=home+vec2(sin(t*.31+k*2.1)*.45+sin(t*.13+k)*.30,sin(t*.27+k*1.3)*.16+sin(t*.61+k*.7)*.05);
		vec2 d=w-fly;
		float pulse=smoothstep(.1,1.,sin(t*1.3+k*1.9));
		col+=vec3(.72,1.,.30)*pulse*(exp(-dot(d,d)*2600.)*1.3+exp(-dot(d,d)*160.)*.10);
	}
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.006,.008,.014)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=garden(w,clock)*brightness;
	}
}
