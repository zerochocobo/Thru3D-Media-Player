shader_type spatial;
// What the scholar's-studio skin sees through its moon gate and leak windows: a Jiangnan garden on
// a wet morning, drawn like an ink wash. Hills fade into mist beyond a still pond with lotus, a
// hexagonal pavilion and a zigzag bridge stand on the far bank, a Taihu rock and bamboo close the
// left foreground, willow hangs from above, and fine rain falls. One scene runs across all three
// panes in metres (w: x across the room, y up from the floor).
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float clock = 0.0;
uniform float pane = 0.0;
uniform float brightness = 1.0;
uniform bool playing = false;
const float SHORE = 1.52;
const vec3 MIST = vec3(.84,.87,.86);
const vec2 PAVILION = vec2(1.30,1.40);
float hash(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p) {
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.0-2.0*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float crest(float x,float seed) {return noise(vec2(x,seed))*.7+noise(vec2(x*2.7+5.,seed+3.))*.3;}
// The pavilion in its own frame, q.y up from the foot of its terrace: coverage, and its colour.
float pavilion(vec2 q,out vec3 c) {
	float ax=abs(q.x);
	float a=0.;
	c=vec3(.50,.53,.51);
	if(q.y>0. && q.y<.07) {
		a=step(ax,.44);
	} else if(q.y>=.07 && q.y<.47) {
		float post=min(abs(ax-.31),abs(ax-.11));
		if(post<.017) {a=1.; c=vec3(.62,.23,.16);}
		else if(q.y>.41 && ax<.34) {a=1.; c=vec3(.40,.19,.15);}
		else if(q.y<.17 && ax<.31) {a=max(step(.145,q.y),step(abs(fract(ax*18.)-.5),.14)); c=vec3(.52,.24,.18);}
	} else {
		// The roof sags from its finial to the eaves and flies up again at the corners.
		float under=.47+.10*pow(ax/.52,3.);
		float over=.57+.27*pow(max(1.-ax/.52,0.),2.2);
		if(q.y>under && q.y<over && ax<.52) {a=1.; c=mix(vec3(.23,.26,.28),vec3(.37,.40,.41),smoothstep(over-.045,over,q.y));}
		else if(q.y>=.83 && q.y<.97 && ax<.036*(1.-abs(q.y-.88)/.10)) {a=1.; c=vec3(.26,.28,.29);}
	}
	return a;
}
vec3 garden(vec2 w,float t) {
	float lift=w.y-SHORE;
	bool water=lift<0.;
	float depth=max(-lift,0.);
	// The pond mirrors the far bank, shivering a little.
	float shiver=water?(.010+.03*depth)*sin(w.y*52.+t*1.1+sin(w.x*3.)*2.):0.;
	float x=w.x+shiver;
	float m=abs(lift);
	vec3 col=mix(MIST,vec3(.69,.75,.80),smoothstep(.3,3.2,m));
	col=mix(col,vec3(.93,.94,.92),.45*noise(vec2(x*.4+t*.012,m*.9+4.)));
	// Three ranges of hills, each darkest at its crest and dissolving downward into the mist.
	float h=.95+1.05*crest(x*.30+1.3,1.);
	col=mix(col,mix(MIST,vec3(.63,.70,.75),.25+.75*smoothstep(0.,h,m)),smoothstep(h,h-.05,m));
	h=.42+.95*crest(x*.46+7.1,5.);
	col=mix(col,mix(MIST,vec3(.47,.56,.61),.20+.80*smoothstep(0.,h,m)),smoothstep(h,h-.04,m));
	// A pagoda stands faint on a spur of the middle hills.
	vec2 g=vec2(abs(x+.62),m-.30);
	float storey=step(fract(g.y/.10),.24);
	float tower=step(0.,g.y)*step(g.y,.60)*step(g.x,(.040+.034*storey)*(1.-g.y*.85))+step(.60,g.y)*step(g.y,.72)*step(g.x,.007);
	col=mix(col,vec3(.46,.54,.59),tower*.8);
	h=.10+.34*crest(x*.9+2.2,9.)+.012*sin(x*31.)*sin(x*13.+1.);
	col=mix(col,mix(vec3(.62,.69,.66),vec3(.33,.43,.40),.35+.65*smoothstep(0.,h,m)),smoothstep(h,h-.025,m));
	if(water) {
		// Still water: the reflection greys and pales toward the sitter.
		col=mix(col,vec3(.66,.73,.72),.30+.42*smoothstep(0.,1.3,depth));
		col*=.97+.03*sin(w.y*90.+sin(w.x*2.+t*.3)*3.);
		float far=1./(depth+.09);
		vec2 ground=vec2(w.x*far,far*3.3);
		// Rain rings open and fade on the surface.
		vec2 cell=floor(ground*4.);
		float age=fract(t*.55+hash(cell)*7.);
		float ring=length(fract(ground*4.)-.5-(vec2(hash(cell+3.),hash(cell+8.))-.5)*.4);
		col+=vec3(.16)*smoothstep(.05,0.,abs(ring-age*.34))*(1.-age)*smoothstep(.05,.3,depth);
		// Lotus leaves float in drifts, mostly nearer the sitter.
		vec2 pad=ground*3.2+vec2(.3,.0);
		vec2 id=floor(pad);
		float pick=hash(id+17.);
		float drift=step(.38,hash(floor(pad*.34)+41.))*smoothstep(.22,.55,depth);
		vec2 q=fract(pad)-.5-(vec2(hash(id+5.),hash(id+11.))-.5)*.30;
		float leaf=(1.-smoothstep(.20+.12*pick,.24+.12*pick,length(q)))*step(.30,pick)*drift;
		leaf*=step(.035,abs(q.x-q.y*.4)+step(0.,q.y));
		col=mix(col,mix(vec3(.24,.38,.29),vec3(.42,.55,.40),pick+q.x),leaf*.92);
	} else {
		// A band of mist lies along the far bank.
		col=mix(col,MIST,.40*exp(-pow((lift-.10)/.20,2.)));
	}
	// The far bank is a dark line of stone and reeds.
	col=mix(col,vec3(.36,.43,.41),(1.-smoothstep(.0,.035,abs(lift-.012)))*.75);
	// The pavilion on its terrace, and its reflection.
	vec3 pc;
	vec2 pq=w-PAVILION;
	float pa=pavilion(pq,pc);
	col=mix(col,mix(pc,MIST,.22),pa);
	pa=pavilion(vec2(pq.x+shiver*2.,-pq.y*1.1),pc)*step(pq.y,0.);
	col=mix(col,pc*.9,pa*.30);
	// The zigzag bridge comes from the terrace across the pond toward the sitter's left: long
	// reaches and short returns, growing as it nears, with a pier and a rail post at every turn.
	float deck=PAVILION.y+.045-.145*clamp((.86-w.x)/.51,0.,1.)+.07*clamp((.35-w.x)/.40,0.,1.)-.17*clamp((-.05-w.x)/.50,0.,1.)
		+.07*clamp((-.55-w.x)/.30,0.,1.)-.25*clamp((-.85-w.x)/.77,0.,1.);
	float near=clamp((.86-w.x)/2.48,0.,1.);
	float th=mix(.012,.036,near);
	float span=step(-1.62,w.x)*step(w.x,PAVILION.x-.44);
	float knee=min(min(abs(w.x-.35),abs(w.x+.05)),min(abs(w.x+.55),abs(w.x+.85)));
	float plank=step(deck-th,w.y)*step(w.y,deck);
	float side=step(deck-th*1.7,w.y)*step(w.y,deck-th);
	float pier=step(knee,th*.55)*step(w.y,deck-th)*step(deck-th*5.,w.y);
	float rail=(1.-smoothstep(th*.10,th*.26,abs(w.y-deck-th*1.7)))+step(knee,th*.3)*step(deck,w.y)*step(w.y,deck+th*2.1);
	col=mix(col,vec3(.40,.45,.45),span*(1.-smoothstep(0.,th*4.,abs(w.y-deck+th*7.+shiver)))*.30);
	col=mix(col,vec3(.40,.44,.44),span*max(side,pier));
	col=mix(col,mix(vec3(.60,.63,.61),vec3(.70,.72,.69),near),span*max(plank,rail*.9));
	// Lotus buds stand above the leaves.
	for(int i=0;i<5;i++) {
		float k=float(i);
		vec2 b=vec2(-.95+.62*k+.21*sin(k*2.3),.60+.26*sin(k*1.7+1.)+.02*sin(t*.6+k));
		vec2 d=w-b;
		float sway=.015*sin(t*.5+k*1.3)*d.y/.25;
		float stem=(1.-smoothstep(.004,.009,abs(d.x-sway)))*step(-.26,d.y)*step(d.y,0.);
		float bud=1.-smoothstep(.8,1.,length(vec2((d.x-sway)/(.034*(1.-.55*smoothstep(.03,.11,d.y))),(d.y-.045)/.062)));
		col=mix(col,vec3(.30,.44,.32),stem*.9);
		col=mix(col,mix(vec3(.93,.62,.70),vec3(.80,.36,.50),smoothstep(.0,.09,d.y)),bud);
	}
	// Left foreground: a mossy bank, a stand of bamboo and the pierced Taihu rock before it.
	float bank=.16+.34*smoothstep(-.9,-2.5,w.x)+.03*sin(w.x*7.);
	col=mix(col,mix(vec3(.30,.38,.30),vec3(.44,.50,.40),.5+.5*sin(w.x*23.+w.y*31.)*sin(w.x*9.)),1.-smoothstep(bank-.02,bank,w.y));
	float breeze=.02*sin(t*.4)+.008*sin(t*.9+w.y);
	float bx=w.x+(w.y-.3)*breeze;
	float cane=floor(bx*6.5);
	float seed=hash(vec2(cane,2.));
	float off=fract(bx*6.5)-.5-(seed-.5)*.4-(w.y-1.5)*(seed-.5)*.10;
	float grove=step(bx,-1.98)*step(.22,seed)*step(bank-.05,w.y);
	float stalk=grove*(1.-smoothstep(.10,.13,abs(off)));
	float node=smoothstep(.035,.0,abs(fract(w.y*2.6+seed*5.)-.5)-.47);
	col=mix(col,mix(vec3(.28,.44,.31),vec3(.50,.64,.44),off*3.5+.5)*(1.-.45*node),stalk);
	// Leaves hang from the canes in fans of four, on two staggered lattices of knots.
	for(int i=0;i<2;i++) {
		float k=float(i);
		vec2 lp=vec2(bx,w.y)/vec2(.30,.36)+k*vec2(.5,.47);
		vec2 lid=floor(lp);
		float lh=hash(lid+k*31.);
		vec2 o=(fract(lp)-vec2(.5+(lh-.5)*.12,.90))*vec2(.30,.36);
		float here=step(.22,lh)*smoothstep(-1.52,-2.02,bx)*smoothstep(1.15,1.65,w.y);
		for(int j=0;j<4;j++) {
			float a=(float(j)-1.5)*.55+(lh-.5)*.3;
			vec2 dir=vec2(sin(a),-cos(a));
			float s=dot(o,dir)/(.27-.12*abs(dir.x));
			float c=abs(o.x*dir.y-o.y*dir.x);
			float leaf=step(0.,s)*step(s,1.)*(1.-smoothstep(.7,1.,c/(.023*sin(3.1416*clamp(s,0.,1.))+.0006)));
			col=mix(col,mix(vec3(.17,.32,.23),vec3(.37,.53,.34),fract(lh*7.+float(j)*.37)),leaf*here*.95);
		}
	}
	// The rock: a heavy leaning head on a narrow waist over a broad foot, craggy at the edge,
	// furrowed by the rain and pierced right through in four places.
	vec2 rp=w+vec2(.035*sin(w.y*11.)+.018*sin(w.y*29.+w.x*7.),.028*sin(w.x*15.)+.014*sin(w.x*37.-w.y*9.));
	float body=min(min(length((rp-vec2(-1.62,1.52))/vec2(.33,.24)),length((rp-vec2(-1.36,1.66))/vec2(.13,.10))),
		min(min(length((rp-vec2(-1.82,1.10))/vec2(.19,.33)),length((rp-vec2(-2.00,1.30))/vec2(.09,.13))),
		min(length((rp-vec2(-1.72,.60))/vec2(.36,.29)),length((rp-vec2(-1.40,.47))/vec2(.17,.13)))));
	float hole=min(min(length((rp-vec2(-1.60,1.50))/vec2(.12,.075)),length((rp-vec2(-1.85,1.10))/vec2(.05,.11))),
		min(length((rp-vec2(-1.64,.72))/vec2(.11,.07)),length((rp-vec2(-1.90,.52))/vec2(.05,.04))));
	float rock=(1.-smoothstep(.96,1.,body))*smoothstep(.94,1.02,hole);
	vec3 stone=mix(vec3(.70,.73,.71),vec3(.42,.46,.46),smoothstep(-.25,.35,(w.x+1.72)*.8-(w.y-1.05)*.45));
	stone*=.80+.20*smoothstep(.0,.30,abs(sin(w.y*13.+sin(w.x*10.)*2.4+w.x*5.)));
	stone*=mix(.58,1.,smoothstep(1.02,1.40,hole))*mix(.66,1.,smoothstep(1.,.86,body));
	col=mix(col,stone,rock);
	// Willow hangs from above at both sides and stirs slowly.
	float ax=abs(w.x);
	float hang=4.62-w.y;
	float wx=w.x+hang*(.035*sin(t*.45+sign(w.x))+.012*sin(t*1.1+hang*2.));
	float strand=floor(wx*11.);
	float sh=hash(vec2(strand,7.));
	float reach=(.45+1.35*sh)*smoothstep(.55,1.9,ax)+1.25*smoothstep(2.6,3.3,w.x)+.5*smoothstep(-2.6,-3.3,w.x);
	float thread=abs(fract(wx*11.)-.5-(sh-.5)*.5);
	float leafy=.03+.11*step(.45,fract(hang*9.+sh*9.))*smoothstep(reach,reach-.4,hang+.1);
	float willow=(1.-smoothstep(leafy,leafy+.04,thread))*step(hang,reach);
	col=mix(col,mix(vec3(.36,.50,.33),vec3(.50,.62,.40),sh),willow*.88);
	// Swallows cross now and then.
	for(int i=0;i<2;i++) {
		float k=float(i);
		float pass=mod(t*(.42+.09*k)+k*9.,17.+5.*k);
		vec2 s=(w-vec2(-3.4+pass*1.25,2.75+.35*k+.22*sin(pass*1.3+k*2.)))/.085;
		if(k>.5) {s.x=-s.x;}
		float beat=.30+.26*sin(t*7.+k*2.);
		float wing=abs(s.y-abs(s.x)*beat+s.x*s.x*beat*.8);
		float bird=(1.-smoothstep(.05,.12,wing))*step(abs(s.x),1.);
		col=mix(col,vec3(.12,.14,.17),bird*.85);
	}
	// Fine rain falls on a slant.
	float lane=(w.x+w.y*.10)*34.;
	float fall=fract(w.y*.55+t*(1.9+hash(vec2(floor(lane),1.))*.9)+hash(vec2(floor(lane),4.))*9.);
	col+=vec3(.075)*step(abs(fract(lane)-.5),.05)*smoothstep(.24,.0,fall);
	lane=(w.x+w.y*.10)*57.+13.;
	fall=fract(w.y*.8+t*(2.6+hash(vec2(floor(lane),2.)))+hash(vec2(floor(lane),6.))*9.);
	col+=vec3(.05)*step(abs(fract(lane)-.5),.06)*smoothstep(.18,.0,fall);
	return col;
}
void fragment() {
	// The film covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.030,.034,.036)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=garden(w,clock)*brightness;
	}
}
