shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

// One opaque surface. UV2 carries the button number and part, UV addresses
// the printed key face or a segment of the charge gauge.
uniform sampler2D legends : filter_linear_mipmap, repeat_disable;
uniform vec4 focus = vec4(0.);
uniform vec4 travel = vec4(0.);
uniform vec4 remaining = vec4(0.);
varying vec3 paint;
varying vec3 light;
varying vec2 print_uv;
varying float lens;

void vertex() {
    vec3 n = NORMAL;
    vec3 eye = normalize((-MODELVIEW_MATRIX[3].xyz) * mat3(MODELVIEW_MATRIX) - VERTEX);
    vec3 r = reflect(-eye, n);
    float rim = 1. - abs(dot(eye, n));
    float line = 1. - smoothstep(.01, .36, abs(r.x - .21 * r.y - .44));
    float sky = smoothstep(-.18, .95, r.y);
    vec3 tint = COLOR.rgb;
    float glint = 1. - smoothstep(.0,.15,abs(r.y-.78+.12*r.x));
    paint = tint * (.42 + .45 * sky + .18 * line + .41 * rim + .14*n.y);
    paint += vec3(.28, .47, .64) * tint.b * line * line;
    paint += vec3(.64,.51,.41) * tint.r * glint;
    light = vec3(0.);
    print_uv = UV;
    lens = 0.;
    if (UV2.x >= 0.) {
        int key = int(UV2.x + .5);
        int part = int(UV2.y + .5);
        float hover = focus[key];
        float push = travel[key];
        float left = remaining[key];
        float ready = 1. - smoothstep(.0, .06, left);
        float on = .29 + .71 * ready + .42 * hover + push * .92;
        if (part == 1) {
            // Light pipe around the recess. The rim stays still under a press.
            paint = tint * (.15 + on * .49) + vec3(.34 * hover + .23 * push);
        } else if (part == 2 || part == 3) {
            VERTEX.z += .002 * hover - .007 * push;
            paint = vec3(.04, .052, .075) + tint * (.035 + .057 * on + .098 * hover);
            paint += vec3(.023, .037, .058) * (sky + line);
            if (part == 2) {
                paint += tint * (.05 + .31 * hover + .086 * n.y);
                paint += vec3(.34,.38,.45)*glint + vec3(.10,.16,.21)*line*line;
            } else {
                print_uv.x = (UV.x + float(key)) * .25;
                lens = 1. + .58*r.x - .18*r.y;
                light = mix(tint, vec3(1.), .085 + hover * .25 + push * .34) * (.44 + .63 * on);
            }
        } else if (part == 4) {
            float lit = smoothstep(UV.x - .045, UV.x + .045, 1. - left);
            float row = (VERTEX.y+.05)*200.;
            paint = vec3(.05, .065, .088) + tint * (lit * (.75 + .32 * row + .27 * hover) + .71 * push);
        }
    }
}

void fragment() {
    vec3 c = paint;
    if (lens > .0) {
        // Tinted frosted keycap with a narrow highlight where it rolls
        // into the bevel, and a reflection that shifts with the eye.
        vec2 p = UV - .5;
        float crown = max(0.,1.-3.3*dot(p,p));
        float glint = 1. - smoothstep(.0,.18,abs(p.x-.31*p.y-lens+1.53));
        float lip = smoothstep(.455,.5,max(abs(p.x),abs(p.y)));
        c *= .77 - .43*p.y + .42*lip;
        c += light * (.072*crown*crown + .059*lip);
        vec4 ink = texture(legends, print_uv);
        c = mix(c, light * ink.rgb, ink.a);
        c += vec3(.071,.081,.1)*glint*glint;
    }
    ALBEDO = OUTPUT_IS_SRGB ? c : c*c;
}
