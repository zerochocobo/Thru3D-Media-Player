// The sRGB costume atlas includes a monochrome patch for the short pile.
uniform sampler2D costumes : filter_linear_mipmap, repeat_disable;
#include "motion.gdshaderinc"
uniform float shoulder_wave = 0.;
uniform vec3 screen = vec3(1.,.66,.39);
uniform bool fitting = false;

// Display-referred fabric dyes. Pick once per outfit vertex from the stable
// instance seed. The raised sleeve, collar lining and body share the same dye.
const vec3 FABRIC[8] = vec3[8](
    vec3(.96,.34,.26), vec3(.27,.73,.99), vec3(.99,.71,.24), vec3(.29,.88,.66),
    vec3(.78,.49,.98), vec3(.96,.89,.76), vec3(.99,.39,.64), vec3(.18,.74,.81));

// Trousers are cut separately. Washed blue, black, grey, sand and dark navy.
const vec3 DENIM[5] = vec3[5](
    vec3(.31,.41,.60), vec3(.17,.175,.20), vec3(.37,.375,.40), vec3(.47,.41,.31), vec3(.19,.24,.37));

varying flat vec4 guest;
varying vec3 lighting;
varying vec2 sheen_terms;
varying vec3 modelling;
// Shared interpolator for skin lighting, cloth printing and the band light guide.
varying vec3 fabric_or_light;

void vertex() {
    vec4 seed = INSTANCE_CUSTOM;
    int part = int(round(COLOR.a * 255.0));
    guest = vec4(seed.xyz,float(part));
    float phase = seed.r * 6.2831853;
    float foot = smoothstep(.38, 1.5, VERTEX.y);
    float pulse = breathing(seed);
    vec3 p = VERTEX;
    vec3 n = NORMAL;
    float handed = seed.a >= .5 ? -1. : 1.;
    if (part == 0 && p.y < .82 && p.y > .51) {
        // Only exposed fingers and wrists occupy this strip of the skin.
        p.xz += vec2(.005,-.006)*pulse*clamp((.82-p.y)*14.,0.,1.);
    }
    vec3 beat = groove(seed);
    fabric_or_light = part == 1 ? p : MODELVIEW_NORMAL_MATRIX * vec3(-.272,.495,-.825);
    bool plush = part >= 21;
    float occlusion = plush ? 1. : COLOR.b;
    if (plush) {
        vec3 thread = vec3(UV,COLOR.b);
        float tint = smoothstep(.17,.98,seed.g);
        vec3 other = mix(thread.brg,thread.gbr,smoothstep(.32,.68,seed.r));
        fabric_or_light = mix(thread,other,floor(UV2.x)*.125*tint);
        // Hold back the palest pile. Dark and coloured hoods hardly change.
        fabric_or_light *= 1.-.24*fabric_or_light*fabric_or_light;
        // Project the short pile in the unanimated head frame. Its atlas
        // occupies one former hair cell. UVs stay inside the padded region.
        UV = vec2(fract(UV2.x),UV2.y);
    }
    if (COLOR.g > .001) {
        float pause = sin(clock*(.61+.36*seed.y) + phase);
        float glance = sin(clock*(.49+.31*seed.z) + phase);
        float pitch = .031 * pulse - .016 * seed.a + .019*pause + .121*(seed.x-.5);
        glance = (.025+.054*smoothstep(.43,.92,abs(glance)))*glance + .12*(seed.b-.5);
        // Nod with the knees. Tip the hood back towards the standing leg.
        pitch -= .050 * beat.y;
        float tip = .034*beat.z - .026*beat.x*handed;
        vec3 neck = vec3(0., 1.50, -.04);
        vec2 s = vec2(pitch,glance)*COLOR.g;
        // Both head angles are below .15 rad. The small-angle rotation keeps
        // the eye's maximum position error below a tenth of a millimetre.
        vec2 c = 1.-.5*s*s;
        mat2 lift = mat2(vec2(c.x,s.x),vec2(-s.x,c.x));
        mat2 yaw = mat2(vec2(c.y,s.y),vec2(-s.y,c.y));
        p -= neck;
        p.xy += tip * COLOR.g * handed * vec2(-p.y,p.x);
        n.xy += tip * COLOR.g * handed * vec2(-n.y,n.x);
        p.yz = lift * p.yz;
        p.xz = yaw * p.xz;
        n.yz = lift * n.yz;
        n.xz = yaw * n.xz;
        p += neck;
    }
    float stick = 0.;
    if (COLOR.r > .001) {
        // Arm, fingers and the glow tube retain their common rest-space wrist.
        // Sample in this space too. UV2.y is the grip height before waving.
        // The phone has only a small reflection from its wristband.
        float height = p.y - UV2.y;
        if (seed.a > .995) {
            stick = .27 * COLOR.r * (1.-smoothstep(.01,.068,abs(height+.065)));
        } else {
            float up = max(0., dot(n,vec3(.19,.93,-.31)));
            float bounce = .16 * smoothstep(-.21,.035,height);
            float local = smoothstep(-.048,.042,height);
            stick = COLOR.r * (bounce + local * (.19 + 1.48*up));
            // The tube starts above the fist. It catches the thumb and the
            // index finger, and has faded before the heel of the hand.
            if (part == 0) stick = COLOR.r * (.11*smoothstep(-.12,.03,height)
                + smoothstep(-.024,.050,height) * (.15 + .58*up));
            if (part == 6) stick += .91 * smoothstep(.038,.066,height);
        }
        if (part == 17 || part == 18) fabric_or_light = n;
        vec2 pivot = vec2(-.205, UV2.x);
        mat2 flex = arm_rotation(seed, handed, COLOR.r);
        p.xy = pivot + flex * (p.xy - pivot);
        n.xy = flex * n.xy;
    }
    p.x *= handed;
    n.x *= handed;
    if (follow > 0.) {
        foot = max(foot, COLOR.r);
        float roll = cheer_roll(seed, shoulder_wave) * foot;
        p.xy = roll_upper(p.xy - vec2(0.,.84),roll) + vec2(0.,.84);
        n.xy = roll_upper(n.xy,roll);
    }
    n = dance_normal(n, p.y, beat);
    p = dance(p, beat);
    p.xy += foot * body_sway(seed, pulse);
    VERTEX = p;
    NORMAL = n;
    vec3 light = normalize(vec3(-.47, .66, -.82));
    float toward = dot(n,light);
    float direct = clamp(.23 + toward * .77, .0, 1.);
    float crown = max(0., dot(n, vec3(.61,.79,.0)));
    float low = max(.26,smoothstep(-.3,1.4,p.y));
    float facing = max(0., dot(n,normalize(vec3(-.10,.72,-.69))));
    float side = max(0.,dot(n, vec3(.902,.396,.17)));
    modelling = vec3(facing, max(0.,n.y), side*occlusion);
    float glimmer = seed.a > .995 ? 0. : smoothstep(.92,1.64,p.y) * max(0.,-n.z) *
        max(0.,-.60*n.z + .65*n.y - .50*handed*n.x);
    // Keep the pit in shadow. The lit edge of a hood and the bounce from
    // a raised rod should separate adjacent guests more than the house fill.
    vec3 house = vec3(.058,.066,.096) + direct * (vec3(.14,.113,.102) + screen * .234)
        + vec3(.076,.097,.17) * max(0., n.y);
    vec3 glow = fan;
    if (part == 0) {
        // Skin swallows the green and blue of any lamp and hands back its own
        // warmth. Red travels a little past the edge of the shadow.
        house = mix(vec3(dot(house,vec3(.34,.42,.24))), house, vec3(.68,.56,.36));
        house += vec3(.044,.012,.004) * max(0., 1.-2.3*abs(toward+.17));
        glow = fan*vec3(1.,.90,.78) + max(fan.r,max(fan.g,fan.b))*vec3(.20,.02,.0);
    }
    lighting = occlusion * (house + (.34 * stick + .05 * glimmer) * glow) * low;
    sheen_terms = vec2(.67*crown*crown*low,.078*stick+.017*glimmer);
    if (part == 1) {
        // Mix both seeds so the nearest pair and the guest between them
        // wear three distinct colours even when their sway phases match.
        float top = smoothstep(.78,.99,fabric_or_light.y);
        guest.xyz = FABRIC[int(fract(seed.r+2.*seed.g)*8.)];
        // Pack the print style separately so the original ink stays neutral.
        modelling.z = seed.g < .34 || seed.b < .30 ? (seed.g > .18 ? 1. : 2.) : 0.;
        float bounce = max(0.,.77*n.z+.46*n.y-.32*n.x);
        lighting += occlusion * top * (vec3(.085,.079,.073) + .14*bounce);
    }
    if (part == 2) guest.xyz = DENIM[int(fract(seed.b*3.+seed.g)*5.)];
    if (part == 1 || part == 2 || part == 5) {
        // Cool light on the back of the legs, warm from the aisle ahead.
        float sky = max(0.,dot(n,vec3(.57,.64,.51)));
        float floor_light = 1.-smoothstep(.07,.89,p.y);
        if (part == 5) {
            floor_light *= .68 * smoothstep(.005,.047,p.y);
            lighting += floor_light * (vec3(.11,.13,.18) + .16*screen*facing);
        }
        sheen_terms.x += floor_light * (.48 + .53*sky);
    }
}

void fragment() {
    vec3 dye = texture(costumes, UV).rgb;
    int part = int(guest.w);
    vec3 variation = guest.xyz;
    vec3 lit = lighting;
    vec3 reflection = vec3(.11,.14,.24)*sheen_terms.x+fan*sheen_terms.y;
    vec3 shine = reflection;
    float cloth = 1.;
    if (part >= 21) {
        float pile = dye.r-.50;
        dye = fabric_or_light;
        float face = max(0., dot(NORMAL,VIEW));
        float edge = 1.-face;
        edge *= edge;
        if (part == 21) {
            vec3 dusk = vec3(.19,.22,.29);
            vec3 top = mix(vec3(.83,.77,.95),screen,.51);
            float back = modelling.z;
            float rim = edge*(.46+.54*edge);
            lit = (lit*.77+dusk*.34)*(1.+.54*pile);
            shine = reflection*.42 + (.01+.105*rim)*top*modelling.x;
            shine += vec3(.24,.41,.74)*(.09*back*back+rim*(.16+.40*modelling.y));
            shine += .048*rim*fan;
            shine *= 1.+.76*pile;
        } else if (part == 22) {
            lit *= .52;
            shine = .24*reflection+.034*edge*vec3(.76,.84,1.);
        } else {
            lit = .67*lit+vec3(.24,.25,.29);
            shine = .52*reflection+.058*fan + .07*screen*face;
        }
    } else if (part == 0) {
        dye *= mix(vec3(.81,.82,.83), vec3(.945,.98,.98), variation.b);
        // Broad diffuse and narrow specular response on the exposed hands.
        vec3 half_dir = normalize(VIEW + fabric_or_light);
        float nh = clamp(dot(half_dir, NORMAL),0.,1.);
        float skin = smoothstep(.02,.32,dye.r);
        float gloss = pow(nh,16.);
        float glint = gloss * (.036 + .045*gloss*gloss);
        // A broad soft sheen. It breaks up over the pores and creases.
        glint += .028 * pow(nh,5.);
        glint *= .35 + 1.05*dye.r;
        shine = .45 * shine * dye + mix(vec3(.92,.94,1.),screen,.52) * glint * skin;
        lit += skin * (vec3(.062,.036,.032) + vec3(.038,.025,.019) * modelling.x);
    } else if (part == 1 || part == 2) {
        // The clothes' cells hold folds, seams and knit at half grey. See fabric.py.
        cloth = 2. * dye.g;
        dye = guest.xyz * cloth * (part == 1 ? .74 : 1.);
        if (part == 1 && UV.y > .5 && UV.x > .5 && UV.x < .75) {
            // Only a few guests bought the tour shirt. The rest wear plain tees.
            if (modelling.z > .5) {
                // Work in the rest pose so the print follows the fabric.
                bool white_shirt = UV.x > .625 && UV.y < .75;
                bool badge = (UV.x < .625 && UV.y < .75) || modelling.z < 1.5;
                vec2 xy = fabric_or_light.xy;
                vec2 p = badge ? (xy-vec2(-.077,1.302))*3. : (xy-vec2(0.,1.234))*1.22;
                float width = clamp(fwidth(p.x),.001,.012);
                float disk = length(p) - .066;
                float crescent = max(disk, .057 - length(p-vec2(.018,.022)));
                vec2 tilted = vec2(dot(p,vec2(.90,.43)), dot(p,vec2(-.43,.90)));
                float orbit = abs(length(tilted*vec2(1.,2.83))-.107)-.004;
                vec2 spark = abs(p-vec2(.058,.059));
                float mark = min(min(crescent,orbit),dot(spark,vec2(1.,.57))-.011);
                float coverage = (1.-smoothstep(-width,width,mark))*step(.062,-fabric_or_light.z);
                vec3 ink = white_shirt ? vec3(.13,.19,.27) : vec3(.80,.75,.65);
                dye = mix(dye,ink*min(1.,cloth),coverage*.87);
            }
        }
        // The sheen breaks up over the folds. Left smooth it looks like plastic.
        shine *= .42 * cloth * cloth;
    } else if (part == 5) {
        dye = mix(dye, vec3(dot(dye, vec3(.27,.52,.21))), .69) * (.77 + .48*variation.y);
    } else if (part == 9) {
        dye = vec3(.98,.73,.47);
        shine = vec3(.44,.32,.17);
    } else if (part == 17 || part == 18) {
        // Four light sources under a continuous translucent wristband.
        vec2 side = abs(fabric_or_light.xz);
        float diode = smoothstep(.73,1.,max(side.x,side.y));
        float glass = pow(abs(dot(NORMAL,VIEW)), 6.);
        float energy = max(fan.r,max(fan.g,fan.b));
        dye = vec3(.12,.14,.21);
        shine = part == 18 ? (.29 + .38*diode + .11*glass)*fan + energy*(.05 + .22*diode*diode + .13*glass)
                           : .072*fan*(.43 + diode) + .082*glass;
    } else if (part == 15) {
        dye = vec3(.115,.145,.20);
        shine *= .44;
    } else if (part >= 11) {
        dye = part == 14 ? vec3(.36,.40,.45) : vec3(.12,.14,.19);
        shine = .09 * reflection;
        if (part == 12) shine = .57 * screen;
        if (part == 13) {
            dye = vec3(.02,.06,.08);
            shine += vec3(.14,.29,.41) * pow(abs(dot(NORMAL,VIEW)), 13.);
        }
    } else if (part == 6) {
        dye = vec3(.08,.07,.08);
        shine += .42 * pow(max(0., dot(NORMAL,normalize(VIEW + vec3(.5,.75,.6)))), 26.);
    }
    vec3 col = fitting ? dye : dye * lit + shine;
    float ndv = abs(dot(NORMAL,VIEW));
    if (!fitting && (part <= 2 || part == 15)) {
        float rim = max(0.,1.-ndv);
        rim *= rim;
        rim *= rim;
        vec3 warm = mix(vec3(.92,.57,.28), screen, .47);
        vec3 backlight = warm * modelling.x * 1.09 + vec3(.26,.42,.73) * modelling.y;
        if (part == 0) {
            // A thin cool edge at most. The back of an arm stays flesh.
            float side = modelling.z * modelling.z * (.26 + .74*rim);
            col += dye * (backlight * vec3(1.,.90,.74) * rim * .30 + vec3(.44,.46,.55) * side * .30);
        } else {
            // Capped, or a whole sleeve seen edge on turns white.
            col += backlight * min(rim,.45) * .56 * cloth;
        }
    }
    if (part == 7) {
        float h = clamp(ndv,0.,1.);
        float level = max(fan.r,max(fan.g,fan.b));
        vec3 plastic = vec3(.22,.23,.27) * lit + .16 * shine;
        col = fan * (.54 + .56 * h) + level * (.32 * pow(h, 7.) + .27 * pow(h,50.))
            + (1. - level) * plastic;
    }
    ALBEDO = OUTPUT_IS_SRGB ? col : pow(max(col, vec3(0.)),vec3(2.2));
}
