shader_type spatial;
// What the tree house skin sees from its opening and round windows: the forest canopy at dusk.
// One scene runs across all three panes in metres (w: x across the room, y up from the floor).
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
// A drifting, blinking firefly in every other cell of a grid.
float fireflies(vec2 p,float t) {
	vec2 i=floor(p);
	float seed=hash(i+7.);
	vec2 at=vec2(.5)+.32*vec2(sin(t*.31+seed*40.),cos(t*.23+seed*23.));
	float blink=smoothstep(.2,.9,sin(t*(.7+seed)+seed*90.));
	return step(.55,seed)*blink*(1.-smoothstep(.0,.085,length(fract(p)-at)));
}
// The outline of a rank of tree crowns: round clumps of differing size side by side, 0 … 1.
float crowns(float u,float k) {
	float c=floor(u), top=0.;
	for(int j=-1;j<2;j++) {
		float cell=c+float(j);
		float d=(u-cell-.5-.35*(hash(vec2(cell,k))-.5))/(.55+.35*hash(vec2(cell,k+5.)));
		top=max(top,sqrt(max(1.-d*d,0.))*(.45+.55*hash(vec2(cell,k+11.))));
	}
	return top;
}
vec3 forest(vec2 w,float t) {
	// Dusk sky: amber low between the trunks, teal overhead, the sun gone down to port.
	float up=clamp((w.y+.5)/5.,0.,1.);
	vec3 col=mix(vec3(1.,.55,.17),vec3(.06,.25,.28),smoothstep(.15,.8,up));
	col+=vec3(1.,.6,.2)*exp(-length((w-vec2(-1.4,1.5))*vec2(.45,.9)))*.9;
	float shaft=smoothstep(.5,.78,noise(vec2(w.x*1.2+w.y*.6,3.)))*smoothstep(.3,2.4,w.y);
	// Four ranks of trees, far to near. Each is a sea of round crowns below, with smaller clumps
	// of leaves along every crown, boughs of foliage hanging in from above, and trunks between.
	for(int i=0;i<4;i++) {
		float k=float(i);
		float near=k/3.;
		float scale=.40+k*.22;
		vec2 p=w*scale+vec2(k*13.7,k*5.1);
		float fine=noise(p*9.+k*3.);
		float sway=sin(t*.2+k*2.)*.02;
		// Small clumps ride on the big crowns as scalloped arcs.
		float clump=abs(sin(p.x*7.3+k*1.7+2.*sin(p.x*1.9)))*.16+(fine-.5)*.10;
		float sea=1.38-k*.40+(crowns(p.x*1.5+sway,k)*.62+clump)/scale*.42;
		float roof=4.75-k*.50-(crowns(p.x*1.9+7.+sway,k+40.)*.55+clump)/scale*.55;
		float below=1.-smoothstep(-.012,.012,w.y-sea);
		float above=smoothstep(-.012,.012,w.y-roof);
		float cell=floor(p.x*.8+.5);
		float girth=.045+.10*hash(vec2(cell,k+9.));
		float across=(p.x*.8-cell-.3*(hash(vec2(cell,k))-.5))/girth;
		float trunk=(1.-smoothstep(.9,1.,abs(across)))*step(.4,hash(vec2(cell,k+3.)));
		// Each crown is lit along its top and falls into shade beneath; the last sun gilds the
		// farther ranks, and the nearest is almost a silhouette.
		float depth=below>above?clamp((sea-w.y)*scale*2.6,0.,1.):clamp((w.y-roof)*scale*2.6,0.,1.);
		vec3 leaf=mix(vec3(.20,.42,.34),vec3(.02,.085,.045),near)*(1.25-.85*depth)*(.7+.6*fine);
		leaf+=vec3(.80,.46,.10)*(1.-depth)*(1.-depth)*(1.-.75*near)*.45*below;
		vec3 wood=mix(vec3(.13,.27,.25),vec3(.03,.035,.025),near)*(.75+.35*noise(vec2(across*3.,p.y*7.)));
		wood+=vec3(.85,.45,.10)*(1.-smoothstep(-1.,-.1,across))*(.30-.2*near);
		col=mix(col,wood,trunk);
		col=mix(col,leaf,max(below,above));
		// Haze between the ranks, with slanting shafts of amber light in it.
		col=mix(col,vec3(.22,.40,.34),.09*(1.-near));
		col+=vec3(.95,.52,.14)*shaft*.07*(1.-near);
	}
	// A rope bridge sags from below the railing to the next tree house, whose window is lit.
	vec2 home=vec2(1.55,2.02);
	float span=clamp((w.x+2.9)/(home.x+2.9),0.,1.);
	float deck=mix(.15,home.y-.42,span)-.55*sin(span*3.1416)*(1.-span*.4);
	float thick=mix(.03,.007,span);
	float inside=step(-2.9,w.x)*step(w.x,home.x);
	float rope=(1.-smoothstep(thick,thick*1.8,abs(w.y-deck)))+(1.-smoothstep(thick*.6,thick*1.3,abs(w.y-deck-mix(.36,.07,span))));
	float slat=step(.5,fract(w.x*mix(7.,26.,span)))*step(deck,w.y)*step(w.y,deck+mix(.36,.07,span))*.55;
	col=mix(col,vec3(.03,.035,.02),clamp(rope+slat,0.,1.)*inside);
	vec2 h=w-home;
	float hut=step(abs(h.x),.30)*step(-.42,h.y)*step(h.y,.02);
	hut=max(hut,step(abs(h.x),.44*(1.-(h.y-.02)/.34))*step(.02,h.y)*step(h.y,.36));
	hut=max(hut,step(abs(h.x+.05),.10)*step(h.y,-.3)*step(-2.6,h.y));
	col=mix(col,vec3(.03,.035,.025),hut);
	float lit=step(abs(h.x-.06),.085)*step(abs(h.y+.17),.10);
	col=mix(col,vec3(1.,.72,.26)*(.9+.1*sin(t*5.)),lit);
	col+=vec3(1.,.6,.2)*exp(-length(h+vec2(-.06,.17))*6.)*.35;
	// Vines hang from the top of the opening and sway a little.
	float lane=floor(w.x*1.7+.5);
	float seed=hash(vec2(lane,3.));
	float reach=4.6-(.5+1.7*seed)*step(.4,seed);
	float sway=sin(t*.55+seed*30.)*.05*(4.6-w.y);
	float vine=1.-smoothstep(.012,.03,abs(w.x-(lane+(seed-.5)*.5)/1.7-sway-.03*sin(w.y*5.+seed*9.)));
	float leaflet=1.-smoothstep(.03,.06,length(vec2(w.x-(lane+(seed-.5)*.5)/1.7-sway,fract(w.y*3.)-.5)*vec2(1.,.14)));
	col=mix(col,vec3(.02,.07,.03),max(vine,leaflet)*step(reach,w.y));
	// Fireflies near and far.
	float glow=fireflies(w*1.6+vec2(t*.02,0.),t)+.6*fireflies(w*3.1+vec2(9.,t*.015),t*.8);
	col+=vec3(1.,.86,.32)*glow*1.4;
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.008,.014,.010)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=forest(w,clock)*brightness;
	}
}
