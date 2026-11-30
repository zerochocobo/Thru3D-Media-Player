shader_type spatial;
// What the city loft sees through its glass wall and slot windows: a night skyline in three rows of
// towers under a deep blue sky with a low sodium haze, an elevated road with slow traffic, and blinking aviation lights.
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
// Share of a pixel of width e that lies under an edge at d (positive inside). The skyline is all small
// bright shapes with hard edges; drawn unfiltered they flicker with every movement of the head.
float cover(float d,float e) {return clamp(d/e+.5,0.,1.);}
// One row of towers over the running colour. px: size of a pixel in metres. pitch: width of a plot; base and rise: roof heights;
// win: size of a window bay; share: how many windows are lit; body: the unlit wall colour.
vec3 towers(vec3 col,vec2 w,float pitch,float base,float rise,float seed,vec2 win,float share,vec3 body,float glow,float t,vec2 px) {
	float plot=w.x/pitch+seed*13.7;
	float id=floor(plot), fx=fract(plot)-.5;
	float tall=hash(vec2(id,seed)), build=hash(vec2(id,seed+7.));
	float top=base+rise*tall*tall*tall+.25*rise*build;
	float half_width=.30+.19*build;
	// A narrower crown steps back from the top quarter of the taller towers.
	float crown=top-rise*.16*step(.55,tall);
	float reach=cover((half_width*mix(1.,.55,cover(w.y-crown,px.y))-abs(fx))*pitch,px.x);
	float inside=reach*cover(top-w.y,px.y);
	vec2 bay=vec2(fx*pitch,w.y)/win;
	vec2 cell=floor(bay), f=fract(bay);
	float pick=hash(cell+vec2(id*17.,seed*5.));
	float lit=step(1.-share*(.45+build),pick+.05*sin(t*.11+pick*40.));
	vec2 e=px/win;
	float glass=cover(f.x-.20,e.x)*cover(.80-f.x,e.x)*cover(f.y-.28,e.y)*cover(.78-f.y,e.y);
	// Bays smaller than a few pixels settle to their average light.
	glass=mix(glass,.30,smoothstep(.3,.9,max(e.x,e.y)));
	vec3 lamp=mix(vec3(1.,.70,.36),vec3(.62,.82,1.),step(.74,hash(cell+id+3.)));
	// Whole floors of office light on some towers.
	lit=max(lit,step(.86,hash(vec2(cell.y,id+seed)))*step(.5,build));
	vec3 face=body*(.75+.5*hash(vec2(id,3.)))+lamp*lit*glass*glow*(.55+.45*pick);
	col=mix(col,face,inside);
	// A red aviation light blinks on the tallest roofs.
	vec2 mast=vec2(fx*pitch,w.y-top-.035);
	float blink=.25+.75*smoothstep(.2,.9,sin(t*1.7+id*2.4));
	col+=vec3(1.,.08,.04)*step(.80,tall)*blink*exp(-dot(mast,mast)*(2600./(pitch+.3)))*1.4;
	return col;
}
vec3 city(vec2 w,float t) {
	vec2 px=max(fwidth(w),vec2(.0005));
	float horizon=1.02;
	float up=max(w.y-horizon,0.);
	// Sky: night blue above, the city's own haze glowing over the roofs, low cloud lit from below.
	vec3 col=mix(vec3(.040,.060,.130),vec3(.006,.012,.040),smoothstep(0.,2.4,up));
	col+=vec3(.36,.16,.07)*exp(-up*4.2)+vec3(.05,.04,.07)*exp(-up*1.4);
	float cloud=smoothstep(.42,.80,fbm(vec2(w.x*.35+t*.006,w.y*.9+3.)));
	col+=cloud*mix(vec3(.070,.050,.060),vec3(.018,.026,.055),smoothstep(.1,1.2,up))*.9;
	vec2 sky=w*9.;
	vec2 si=floor(sky), sf=fract(sky)-vec2(hash(si),hash(si+51.));
	// A star is never drawn smaller than a pixel; it dims as it spreads.
	float star=.07+9.*px.y;
	col+=vec3(.7,.8,1.)*(1.-smoothstep(.02,star,length(sf)))*(.07/star)*step(.86,hash(si+3.))*smoothstep(1.2,3.2,up)*(1.-cloud)*.6;
	col=towers(col,w,.24,1.12,.75,1.,vec2(.030,.042),.42,vec3(.085,.060,.060),.55,t,px);
	col=towers(col,w,.52,.92,1.55,2.,vec2(.058,.076),.40,vec3(.030,.030,.044),.85,t,px);
	// The elevated road between the middle and the near row.
	float deck=.80+.012*sin(w.x*.9);
	float road=smoothstep(.030,.022,abs(w.y-deck));
	col=mix(col,vec3(.012,.012,.016),smoothstep(.05,.04,abs(w.y-deck+.02)));
	float lane=w.x*3.2;
	float away=fract(lane-t*.085), toward=fract(lane*.8+t*.11+.37);
	float gate_a=step(.45,hash(vec2(floor(lane-t*.085),1.))), gate_b=step(.40,hash(vec2(floor(lane*.8+t*.11+.37),2.)));
	col+=vec3(1.,.10,.05)*road*gate_a*smoothstep(.10,.0,abs(away-.5))*smoothstep(.014+px.y,.0,abs(w.y-deck-.008))*1.2*(.014/(.014+px.y));
	col+=vec3(1.,.92,.75)*road*gate_b*smoothstep(.10,.0,abs(toward-.5))*smoothstep(.014+px.y,.0,abs(w.y-deck+.010))*1.4*(.014/(.014+px.y));
	// Street lamps along the deck.
	col+=vec3(1.,.62,.25)*smoothstep(.05,.0,abs(fract(w.x*1.6)-.5))*smoothstep(.016+px.y,.0,abs(w.y-deck-.045))*.7*(.016/(.016+px.y));
	col=towers(col,w,1.18,.30,2.55,3.,vec2(.105,.135),.34,vec3(.012,.013,.020),1.,t,px);
	return col;
}
void fragment() {
	// The movie covers the centre pane: nothing to draw behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(.006,.007,.012)*brightness;
	} else {
		vec2 size=pane==0.0?vec2(5.32,4.46):vec2(1.26,2.60);
		vec2 w=vec2(pane*3.5,pane==0.0?2.325:1.99)+(UV-.5)*vec2(size.x,-size.y);
		ALBEDO=city(w,clock)*brightness;
	}
}
