shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
uniform sampler2D charts : source_color, filter_linear_mipmap, repeat_disable;
uniform float clock = 0.0;
uniform int spell = -2;
uniform float age = 0.0;
uniform float pane = 0.0;
uniform float brightness = 1.0;
uniform bool playing = false;
float hash(vec2 p) {return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
mat2 turn(float a){return mat2(vec2(cos(a),sin(a)),vec2(-sin(a),cos(a)));}
float stars(vec2 p,float t) {
	vec2 i=floor(p), f=fract(p)-vec2(hash(i),hash(i+51.0));
	return (1.0-smoothstep(.018,.083,length(f)))*(.55+.45*sin(t+hash(i+17.0)*6.28))*step(.68,hash(i+3.0));
}
vec3 chart(float index,vec2 uv) {
	float k=mod(index*17.0,64.0);
	return texture(charts,(vec2(mod(k,8.0),floor(k/8.0))+clamp(uv,.002,.998))/8.0).rgb;
}
void fragment() {
	// The movie covers the arch: skip the stars and chart lookups behind it.
	if(playing && pane==0.0) {
		ALBEDO=vec3(0.0);
		ALPHA=0.;
	} else {
		vec2 p=UV-.5;
		float t=clock;
		vec2 sky=p*vec2(pane==0.0?1.2:.55,1.0)+vec2(pane*.37,.0);
		float f=stars(sky*61.0,t*1.1)+.45*stars(sky*103.0,t*.7);
		vec3 col=vec3(.011,.020,.063)+vec3(.65,.79,1.)*f;
		if(pane==0.0) {
			float ct=t/8.0;
			vec2 q=UV;
			if(spell==7){q=turn(-age*.34)*p+.5;ct=(t-age*3.7)/8.;}
			vec2 main_uv=(q-.5+vec2(.055,.015))*1.70+.5;
			float edge=1.-smoothstep(.45,.57,max(abs(main_uv.x-.5),abs(main_uv.y-.5)));
			col+=mix(chart(floor(ct),main_uv),chart(floor(ct)+1.,main_uv),smoothstep(.72,1.,fract(ct)))*1.70*edge;
		} else {
			col+=vec3(.026,.032,.09)*(.5+.5*sin(4.*sky.x+5.*sky.y+.45*sin(7.*sky.y)));
		}
		float env=smoothstep(0.,.8,age)*(1.-smoothstep(6.,8.,age));
		vec3 effect=col;
		// Only the solid centre of a spell occludes the town. Keep the
		// glazing outside the spell transparent, even above the brass arch.
		float occlusion=0.;
		if(spell==1 && pane==0.0) {
			float shadow=1.-smoothstep(-.2,.27,abs(p.x-.45*sin(age*.86))-.19);
			effect=col*(1.-.86*shadow);
			occlusion=.78*shadow*(1.-smoothstep(.17,.49,length(p)));
		}
		if(spell==1 && pane!=0.0) {
			// The lids blink over the moving iris. The arched reflection stays on the cornea.
			vec2 q=p*vec2(1.,1.84);
			occlusion=1.-smoothstep(.55,.90,length(q*vec2(1.36,1.)));
			float blink=(age-4.6)*6.;
			float lid=.625*(1.-.97*exp(-blink*blink));
			float seam=abs(q.y+.022*sin(q.x*6.))-lid*(1.-pow(min(abs(q.x)*1.55,1.),1.55));
			float eye=1.-smoothstep(-.013,.007,seam);
			vec2 offset=q-vec2(.112*sin(age*.86),.04*sin(age*.67));
			float iris=length(offset);
			float a=atan(offset.y,offset.x+.00001);
			float lashes=sin(75.*a+iris*27.+2.*sin(a*29.-iris*22.));
			float rays=sin(39.*a-iris*29.)*.16+lashes*.19+sin(138.*a+iris*33.)*.092;
			float pupil=.118+.019*sin(age*1.34);
			float rim=exp(-abs(iris-.342)*93.);
			float ember=exp(-abs(iris-pupil-.049-.012*lashes)*27.);
			vec3 detail=mix(vec3(.115,.495,.482),vec3(.064,.127,.181),smoothstep(.254,.353,iris))*(1.+rays);
			detail+=vec3(1.,.58,.12)*(ember*.81+rim*.43);
			detail=mix(vec3(.002,.006,.018),detail,smoothstep(pupil,pupil+.008,iris));
			vec3 sclera=mix(vec3(.51,.27,.145),vec3(.105,.049,.076),smoothstep(.29,.65,iris));
			detail=mix(detail,sclera,smoothstep(.353,.369,iris));
			detail*=.31+.69*smoothstep(.0,.237,-seam);
			vec2 gl=q+vec2(.121,.126);
			float reflection=1.-smoothstep(.042,.071,length(gl*vec2(.87,1.13)));
			reflection+=.76*(1.-smoothstep(.010,.022,length(gl+vec2(.060,.063))));
			reflection+=.27*exp(-abs(length(q+vec2(.0,.018))-.276)*93.)*smoothstep(.04,.22,q.y);
			detail+=vec3(.84,.94,1.)*reflection+vec3(.13,.23,.26)*exp(-dot(gl,gl)*18.);
			vec3 folds=vec3(.115,.049,.052)*(.76+.22*cos(52.*seam+2.*sin(q.x*9.)));
			folds+=vec3(.42,.22,.068)*exp(-abs(seam-.011)*48.);
			effect=mix(folds,detail,eye);
		}
		if(spell==2){
			vec2 q=turn(-.19)*(p*vec2(pane==0.?1.2:.6,1.));
			float r=length(q);
			float swell=smoothstep(.15,2.6,age);
			float disk=(pane==0.0?.236:.118)*swell;
			occlusion=1.-smoothstep(disk+.01,pane==0.0?.48:.30,r);
			float a=atan(q.y,q.x+.00001);
			float distance_to_rim=r-disk;
			float spiral=3.*a+17.*log(max(r,.015))-age*2.7;
			float bands=.45+.27*sin(spiral)+.17*sin(spiral*2.+a*3.)+.11*sin(spiral*6.+r*44.);
			float halo=exp(-abs(distance_to_rim)*16.);
			float ring=exp(-abs(distance_to_rim-.005)*167.);
			float plume=exp(-abs(q.y+.023*sin(q.x*9.-age))*71.);
			float horizon=exp(-abs(distance_to_rim-.014-.011*sin(a*2.+age))*39.);
			float vanish=smoothstep(-.002,.008,distance_to_rim);
			vec3 vapour=mix(vec3(.26,.11,.65),vec3(1.,.37,.11),smoothstep(.27,.90,bands));
			effect=(col*.47+swell*vapour*(halo*(.34+bands*1.18)+horizon*.37))*vanish;
			effect+=swell*vec3(1.,.65,.31)*(plume*(.38+bands)+ring*1.27)*(.70+.29*sin(a+.92));
			effect+=swell*halo*vec3(.21,.071,.095)+vec3(.91,.65,.32)*exp(-abs(r-age*.52)*55.);
		}
		if(spell==3){
			float fold=p.y-.06-.082*sin(p.x*8.+age*.6)-.035*sin(p.x*24.-age);
			float shine=.76+.24*sin(p.x*98.+3.*sin(p.x*31.-age*.48));
			effect+=shine*exp(-abs(fold)*11.)*mix(vec3(.035,.52,.39),vec3(.38,.10,.62),.5+.5*sin(p.x*7.+age));
		}
		if(spell==5){
			vec2 cells=UV*vec2(pane==0.?8.:3.,7.)+vec2(.07,.24);
			vec2 tile=floor(cells);
			float seed=hash(tile);
			vec2 shift=.33*(vec2(seed,hash(tile+19.))-.5);
			vec2 q=turn(seed*2.+.23)*(fract(cells)-.5-shift);
			float radius=length(q);
			float arm=mod(atan(q.y,q.x+.00001)+.524,1.0472)-.524;
			vec2 local=radius*vec2(cos(arm),abs(sin(arm)));
			float branches=abs(fract((local.x-local.y*.73)*11.)-.5)*.09;
			float crystal=exp(-min(local.y,branches+max(local.y-.083,0.))*156.);
			float edge=smoothstep(.21,.47,max(abs(p.x),abs(p.y))+.10*seed);
			float frost=1.-smoothstep(.12,.218+.12*seed,radius);
			effect+=vec3(.42,.78,1.)*edge*((crystal+.16)*frost*(.46+.54*seed)+.061);
		}
		if(spell==6){
			vec2 q=turn(.62)*p*vec2(13.,2.1);
			float k=hash(vec2(floor(q.x),pane));
			float u=abs(fract(q.x)-mix(.10,.90,k));
			float v=fract(q.y-age*(.50+.65*k)+k*12.);
			float trail=(1.-smoothstep(.005,.028,u))*exp(-v*8.);
			float head=exp(-length(vec2(u,4.*min(v,1.-v)))*17.);
			effect+=(vec3(.44,.74,1.)*trail*1.62+vec3(1.,.83,.59)*head*1.66)*(.43+.57*k);
		}
		if(spell==7 && pane!=0.) effect+=.7*stars((turn(-age*.30)*sky)*43.,t)*vec3(.65,.40,.88);
		col=mix(col,effect,env);
		// Only the ink and transient light are on the glazing. The roof line
		// and the moon behind it have their own binocular depth.
		float intensity = max(max(col.r,col.g),col.b);
		float ink = smoothstep(.22,.85,intensity);
		float fill = env*occlusion;
		float border = 1.-smoothstep(.43,.5,max(abs(p.x),abs(p.y)));
		ALPHA = max(ink,fill)*border;
		// Put dim starlight in the coverage, so stars do not draw dark
		// rings over the brighter moon and sunset. Preserve the eyelids.
		ALBEDO = mix(col / clamp(intensity,.22,1.),col,fill)*brightness;
	}
}
