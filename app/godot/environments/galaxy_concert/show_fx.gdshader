shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, blend_add, depth_draw_never;

// One instanced quad batch per cue. All motion is local to the nozzle, in
// metres. No engine TIME, so leaving the venue can never resume a stray shot.
uniform int cue;
uniform float elapsed = -1.;
uniform vec3 accent = vec3(.13,.85,1.);
uniform sampler2D grain : repeat_enable, filter_linear;
varying vec3 tint;
varying vec2 flow;

void vertex() {
    vec4 data = INSTANCE_CUSTOM;
    float t = elapsed - data.x;
    float h = data.y;
    float lane = data.z;
    float seed = data.w;
    float side = sign(MODEL_MATRIX[3].x);
    vec2 corner = vec2(2.*UV.x-1.,1.-UV.y);
    float power = 0.;
    vec3 point = vec3(0.);
    tint = vec3(0.);
    flow = vec2(0.);
    if (cue == 0) {
        // One parabola per spark with 9.81 m/s² gravity. The tail samples
        // the same trajectory a few milliseconds before the incandescent tip.
        float rise = sqrt(19.62*h);
        float phase = 4.905*t/rise;
        float vx = lane*1.16;
        float vy = rise-9.81*t;
        float trail = mix(.039,.101,seed);
        float a = max(0.,t-trail*(1.-corner.y));
        vec2 normal = vec2(-vy,vx);
        normal *= inversesqrt(.001+dot(normal,normal));
        point.xy = vec2(vx*a,a*(rise-4.905*a)) + normal*corner.x*(.041+.037*seed);
        point.z = a*(fract(seed*39.1)-.5)*.78;
        power = smoothstep(0.,.026,t)*(1.-smoothstep(.51,.92,phase));
        tint = mix(vec3(1.,.73,.26),vec3(1.,.28,.023),phase);
        tint += vec3(.06,.23,.38)*seed*seed;
        power *= .91+.34*sin(32.*t+54.*seed);
    } else if (cue == 1) {
        // At first the pressure drives a narrow column. Then slower parcels
        // billow out, shear sideways and disperse in the stage wash.
        float u = clamp(t/(.85+.39*seed),0.,1.);
        float radius = (.24+1.22*u)*(.79+.46*seed);
        float curl = sin(u*8.9+seed*27.);
        vec2 p = UV*2.-1.;
        point.xy = p*radius*vec2(1.,1.36) + vec2(side*(.38*u+u*u)+u*(lane+.35*curl),
            h*(1.-(1.-u)*(1.-u)));
        point.z = lane*u;
        power = smoothstep(0.,.05,u)*(1.-smoothstep(.43,1.,u));
        flow = vec2(seed*2.+u*.09,seed*9.+u*.19);
        tint = mix(vec3(.77,.92,1.),vec3(.24,.42,.80)+accent*.29,u);
        power *= .33-.265*u;
    } else if (cue == 2) {
        // Short ignition, a bright base and drifting hot tips. The central
        // and side tongues in a nozzle share the same valve envelope.
        float u = clamp(t/(.46+.12*seed),0.,1.);
        float burst = smoothstep(.0,.31,u)*(1.-smoothstep(.49,1.,u));
        float lift = smoothstep(.48,1.,u);
        float y = corner.y;
        float curl = sin(7.*y-16.*t+seed*31.);
        point.x = (.22+.15*seed+.049*h)*corner.x +
            (lane*(.31+.42*y)+.15*curl*y+side*.25*lift)*burst;
        point.y = h*(burst*y*.96+lift*.58);
        point.z = seed*.27;
        power = burst;
        flow = vec2(seed*1.8,u*.54+seed*4.);
        tint = vec3(1.,.55,.15);
    } else {
        // Alternating symmetric banks pivot about the physical lens. Use a
        // constant-width ribbon so the core never separates at the diagonal.
        float u = clamp(t/5.,0.,1.);
        float spread = .70+.38*sin(t*3.52+seed);
        float sweep = .64*sin(t*2.53+seed)+.25*cos(t*4.3);
        float slope = side*(sweep+lane*spread);
        float y = corner.y;
        point.xy = vec2(slope,1.)*h*y + vec2(1.,-slope)*corner.x*.177;
        point.z = y*(5.+11.*lane);
        vec3 palette = .56+.44*cos(vec3(0.,-2.09,2.09)+seed*2.+lane*2.45+t*1.61);
        tint = mix(palette*palette,accent,.30*step(.5,fract(seed+lane*2.)));
        power = smoothstep(0.,.08,u)*(1.-smoothstep(.81,1.,u));
        power *= .85+.15*sin(t*7.+lane*3.);
    }
    if (lane < -2.5) {
        // The continuous pressure jet binds the individual clouds. Its
        // lower end follows the last parcel upward as the valve closes.
        float head = smoothstep(0.,.46,t);
        float tail = smoothstep(.5,.99,t);
        float y = mix(tail,head,corner.y);
        point = vec3(corner.x*.79+side*y*.2,h*y,.06);
        flow = vec2(seed*3.,-2.+t*.31);
        tint = vec3(.60,.77,.94)+accent*.13;
        power = smoothstep(.0,.10,t)*(1.-smoothstep(.46,.96,t));
    } else if (lane < -1.5) {
        // A small bloom at the fixture gives the burst a bright point of origin.
        float u = clamp(t/h,0.,1.);
        power = smoothstep(.0,.13,u)*(1.-smoothstep(.56,1.,u));
        tint = cue == 1 ? vec3(.64,.82,1.) : vec3(1.,.47,.09);
        point = vec3((UV*2.-1.)*1.46,.11);
        flow = vec2(-1.);
    }
    VERTEX = power > .001 ? point : vec3(0.);
    tint *= max(power,0.);
}

void fragment() {
    vec2 p = UV*2.-1.;
    float r = max(0.,1.-dot(p,p));
    vec3 col;
    if (flow.x < -.5) {
        col = tint*(r*r*.35+r*r*r*r*.56);
    } else if (cue == 0) {
        col = tint*(1.-abs(p.x))*(1.-UV.y*UV.y)*2.14;
    } else if (cue == 3) {
        float core = 1.-abs(p.x);
        float narrow = core*core*core;
        col = tint*(1.5*narrow*narrow+.15*core*core)*UV.y;
    } else {
        vec2 coord = UV*vec2(.086,cue == 1 ? .096 : .23) + flow;
        float noise = .64*texture(grain,coord).r+.36*texture(grain,coord*2.43).r;
        if (flow.y < -.5) {
            float line = abs(p.x+.29*(noise-.5));
            float plume = 1.-smoothstep(.01,.26+1.08*(1.-UV.y),line);
            col = tint*plume*smoothstep(0.,.53,UV.y)*(.43+noise*.54);
        } else if (cue == 1) {
            float mist = smoothstep(.37,.96,noise*.62+.69*r);
            col = tint*r*(.24+mist*.87);
        } else {
            float y = 1.-UV.y;
            float hot = 1.-abs(p.x)-y*y*.78 + (noise-.53)*1.30;
            float flame = smoothstep(.04,.56,hot)*smoothstep(0.,.29,UV.y)*smoothstep(0.,.17,y);
            col = tint * flame * vec3(1.12,.21+.74*flame,.05+.77*flame);
        }
    }
    ALBEDO = OUTPUT_IS_SRGB ? col : col*col;
    ALPHA = 1.;
}
