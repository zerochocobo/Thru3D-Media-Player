// Per-primitive coordinates are encoded once at room entry.
void animate_rare(int tag, inout vec3 p, inout vec4 tint, vec3 aux) {
	float s = pose.x;
	float u = pose.y;
	float a = aux.x;
	float b = aux.y;
	tint.a *= energy;
	if (tag == 31) {
		float span = abs(p.z-a);
		p.y += span*.42*sin(2.07*s-1.03*span+b)+.13*sin(2.*s+b);
		p.z += .2*sin(s*1.5+b)*smoothstep(1.,2.4,aux.z-p.x);
	} else if (tag==32) {
		p.y += .35*sin(1.31*p.x+s*.76+a)+.16*cos(p.x*2.4-s*.48);
		tint.a *= (.7+.3*cos(p.x*4.-s*.49))*(1.-smoothstep(7.,13.,abs(p.x)));
	} else if (tag==33) {
		p *= 1.37-.62*sin(3.14159*u);
		p += vec3(.41*cos(s+a),.26*sin(1.42*s+a),.36*cos(s*.53+a));
		tint.a *= .56+.44*cos(s*3.13+a);
	} else if (tag==34) {
		tint.a *= .7+.3*cos(s*1.87+a);
	} else if (tag==35) {
		p.x -= 4.25+10.*(1.-smoothstep(.04,.59,u));
		p.y += 1.46*(1.-smoothstep(.07,.38,u));
		tint.rgb *= 1.+.36*smoothstep(.56,.58,u)*(1.-smoothstep(.58,.67,u));
	} else if (tag==36) {
		float f = (u-a)*4.7;
		float angle = aux.z;
		float r = (1.-exp(-3.*max(0.,f)))*(.87+.22*sin(angle*7.));
		p.xy += vec2(cos(angle),sin(angle))*(r*3.2)*(.76+.24*b);
		p.y -= 1.63*f*f;
		tint.a *= smoothstep(0.,.042,f)*(1.-smoothstep(.41,1.,f));
	} else if (tag==43) {
		// First dune from concepts/desert_tent.gd, just in front of the crest.
		float angle = pose.z+a;
		float r = 11.96*(1.+.065*sin(4.*angle));
		float h = .048+.037*sin(5.*angle)+.024*cos(9.*angle+.7)+.013*sin(14.*angle);
		float foot = (1.-smoothstep(0.,.91,p.y))*aux.z;
		p.x += .27*sin(4.65*s+b)*foot;
		p.y += .093*max(0.,cos(4.65*s+b))*foot;
		p.xz = turn(p.xz-vec2(0.,r),-angle);
		p.y += 12.*max(.004,h)-.036;
	} else if (tag==39) {
		float f = fract(s*.63+b);
		p += vec3(cos(a),0.,sin(a))*(.1+f*f*1.63);
		p.y += .31+f*(1.-f)*(8.5+6.1*sin(a)*sin(a));
		p.x += 1.+f*f*.51;
	} else if (tag==40) {
		p.z += a*pose.z*.23;
		p.y += sin(s*17.)*pose.z*.175;
	} else if (tag==41) {
		float radius = fract(.41*s+a);
		p *= .23+radius*3.91;
		tint.a *= sin(radius*3.14159);
	} else if (tag==42) {
		p.z += abs(p.x-a)*sin(8.31*s+b)*1.43;
		p.xy += vec2(sin(s*1.61+b),cos(s*.81+b))*.34;
	}
}
