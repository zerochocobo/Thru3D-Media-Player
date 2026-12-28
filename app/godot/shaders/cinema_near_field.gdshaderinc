// Things within arm's reach: the viewer's own chair and its neighbours, everything on the lounge's
// table and console. The vertices still carry the baked light; here every fold, seam and knurl is
// lit by its own slope and mirrors the room, so highlights move as the head does.
// Colour map: base colour with crevice shadow. Detail map: world normal, and in alpha the kind of
// surface. See docs/CINEMA_NEAR_FIELD_20261228_CN.md for both.
#define NEAR_FIELD
#include "res://shaders/cinema_vertex_light.gdshaderinc"

uniform sampler2D detail_texture : filter_linear_mipmap, repeat_disable;
// Slopes finer than the maps hold: leather's pebble in RG, pile and cast plastic in BA.
uniform sampler2D grain_texture : filter_linear_mipmap, repeat_enable;
uniform vec2 grain_scale = vec2(21.5);
// 0 for things that carry their own fine relief: wood and plastic would wear a leather pebble.
uniform mediump float grain_depth = 1.0;
// The room in all directions from the seat, straight up in the middle, sqrt(radiance / 16).
uniform sampler2D surroundings : filter_linear_mipmap, repeat_disable;
uniform vec3 screen_center = vec3(0.0, 11.9, -4.0);
uniform vec2 screen_half = vec2(13.0, 9.0);
// A small room's reflections shift with the place they are seen in. Zero size: far walls.
uniform vec3 room_low = vec3(0.0);
uniform vec3 room_high = vec3(0.0);
uniform vec3 room_eye = vec3(0.0);
// This chair's light relative to the one that was baked.
uniform mediump vec3 house_gain = vec3(1.0);
uniform mediump vec3 safety_gain = vec3(1.0);
uniform mediump vec3 screen_gain = vec3(1.0);
// Light reaching an open, upward surface here; less than that means something shades it.
uniform mediump float open_light = 0.6;
// Pores of the veneer, running towards the screen, where the hall's boards are wood.
uniform mediump float veneer = 0.0;
// The maps keep metal dark for the chairs drawn without reflections; this takes that back out.
uniform mediump float metal_gain = 1.0;
// 1 for an old leather chair under a bare lamp.
uniform mediump float worn = 0.0;
// Extra blur for the lounge's varnish, plastic and bright metal: polish that has been handled for
// years. Glazes keep most of theirs.
uniform mediump float haze = 0.0;
// 1 where polished boards (0.70 to 0.88 on the scale) have all their shape in the mesh.
uniform mediump float plain_boards = 0.0;

varying mediump vec3 house_light;
varying mediump vec3 film_light;
varying vec3 near_point;
varying mediump vec3 near_normal;
// 1 where the maps are drawn left for right.
varying mediump float turned_over;
// Repeats of the grain across the map. Parts drawn smaller on it need more for the same pebble.
varying float grain_repeat;
// How much of the picture a place still sees, 0 to 1: nothing down in a cup or behind a cushion.
varying mediump float screen_open;

// House lamps and safety lights; the film's light below is kept apart because it comes from elsewhere.
vec3 near_house(vec4 light_on, vec2 light_off) {
	vec3 on = light_on.rgb;
	vec3 off = vec3(light_off, light_on.a);
	return mix(off * off * safety_gain, on * on * house_gain, cinema_light_mix) * 8.0;
}

// The hall's own faint glow reaches a place about as freely as the house lamps do.
vec3 near_film(vec3 screen_light, vec4 light_on) {
	float reached = clamp(dot(light_on.rgb * light_on.rgb * house_gain, vec3(0.30, 0.59, 0.11)) * 8.0 / open_light, 0.0, 1.0);
	vec3 zones = screen_light * screen_light * screen_gain + ROOM_GLOW * (0.15 + 0.85 * reached);
	return (zones.x * film_left + zones.y * film_center + zones.z * film_right) * 8.0;
}

// What the bake let through against what an unshaded surface here would get from the whole screen.
float near_screen_open(vec3 screen_light, vec3 at, vec3 normal) {
	vec3 to_screen = screen_center - at;
	float square = dot(to_screen, to_screen);
	float reach = sqrt(square);
	float whole = 4.0 * screen_half.x * screen_half.y * max(-to_screen.z, 0.02) / (3.1416 * square * reach);
	float facing = 0.16 + max(dot(normal, to_screen) / reach * 0.75 + 0.25, 0.0);
	return smoothstep(0.05, 0.90, dot(screen_light * screen_light * screen_gain, vec3(8.0)) / (whole * facing));
}

mediump vec3 mirrored_room(mediump vec3 direction, mediump float level) {
	mediump vec3 a = abs(direction);
	mediump vec2 p = direction.xz / (a.x + a.y + a.z);
	if (direction.y < 0.0) p = (1.0 - abs(p.yx)) * mix(vec2(-1.0), vec2(1.0), step(0.0, p));
	mediump vec3 root = textureLod(surroundings, p * 0.5 + 0.5, level).rgb;
	return root * root * 16.0;
}

void fragment() {
	bool srgb = OUTPUT_IS_SRGB;
	mediump vec3 surface = texture(surface_texture, UV).rgb;
	if (srgb) surface = decode_srgb(surface);
	mediump vec4 detail = texture(detail_texture, UV);
	mediump float kind = detail.a;
	mediump float board = smoothstep(0.63, 0.67, kind);
	mediump float metal = smoothstep(0.88, 0.93, kind);
	mediump float wood = veneer * board * (1.0 - metal);
	mediump vec4 grain = texture(grain_texture, mix(UV * grain_scale * grain_repeat, vec2((near_point.x + near_point.y) * 9.766, near_point.z * 0.42), step(0.5, wood))) - 128.0 / 255.0;
	// Dressing gathers in the pebble of old hide, so the grain shows even where nothing shines.
	surface *= 1.0 - min(worn, 1.0) * smoothstep(0.42, 0.50, kind) * (1.0 - board) * 0.30 * smoothstep(0.05, 0.40, length(grain.xy));
	surface *= 1.0 - wood * (0.42 * smoothstep(0.06, 0.24, grain.z) + 0.5 * grain.w);
	mediump vec3 smooth_normal = normalize(near_normal);
	detail.x = mix(detail.x, 1.0 - detail.x, step(0.5, turned_over));
	// Texture compression leaves the map's slopes in small steps. On boards and bright metal, whose
	// shape is all in the mesh, they alone would break every reflection into blocks.
	mediump vec3 drawn = detail.xyz * 2.0 - 1.0;
	// Slopes too small for this distance average out to a shorter normal, which stands for roughness.
	mediump float mixed_slopes = max(0.96 - length(drawn), 0.0);
	mediump vec3 relief = normalize(drawn) - smooth_normal;
	mediump float trusted = mix(smoothstep(0.010, 0.040, length(relief)), smoothstep(0.03, 0.10, length(relief)), board);
	trusted *= 1.0 - plain_boards * smoothstep(0.69, 0.71, kind) * (1.0 - metal);
	// Light comes through thin paper as well as off it, which fills its folds. Their shape is in the
	// mesh; what the map adds is the texture of a finger mark, and tissues must look clean.
	mediump float paper = smoothstep(0.27, 0.28, kind) * (1.0 - smoothstep(0.300, 0.312, kind));
	trusted *= 1.0 - max(0.94 * paper, 0.6 * smoothstep(0.300, 0.312, kind) * (1.0 - smoothstep(0.33, 0.38, kind)));
	mediump vec3 normal = normalize(smooth_normal + relief * trusted);

	mediump float pile = 1.0 - smoothstep(0.15, 0.30, kind);
	// How far up the scale from dull to polished.
	mediump float polish = clamp((kind - 0.40) / 0.45, 0.0, 1.0);
	mediump float hide = smoothstep(0.42, 0.50, kind) * (1.0 - smoothstep(0.62, 0.68, kind));
	mediump float cast_ = smoothstep(0.30, 0.40, kind) * (1.0 - smoothstep(0.46, 0.52, kind));
	mediump float roughness = metal > 0.5 ? mix(0.46, 0.07, clamp((kind - 0.92) / 0.08, 0.0, 1.0)) : 0.05 + 0.75 * (1.0 - polish) * mix(1.0, 1.0 - polish, 0.8);
	mediump vec2 slope = (grain.xy * hide * 2.0 + grain.zw * (pile * 1.1 + cast_ * 0.35)) * grain_depth;
	mediump vec3 aside = normalize(cross(vec3(0.17, 0.31, 0.94), normal));
	normal = normalize(normal - aside * slope.x - cross(normal, aside) * slope.y);

	// Places and distances in metres are the only full-precision values here; half does for the rest
	// and is far cheaper on the headset.
	vec3 to_eye = CAMERA_POSITION_WORLD - near_point;
	float away = length(to_eye);
	mediump vec3 view = to_eye / away;
	mediump float facing = dot(normal, view);
	mediump float graze = 1.0 - clamp(facing, 0.0, 1.0);

	// The baked light belongs to the smooth form. Redistribute it over the slopes the maps add:
	// house light falls mostly from above, the film's from the picture.
	mediump vec2 up = vec2(normal.y, smooth_normal.y) * 0.5 + 0.5;
	up = 0.30 + 0.70 * up * (0.36 + 0.64 * up);
	mediump vec3 to_screen = normalize(screen_center - near_point);
	mediump float ahead = 0.16 + max(dot(normal, to_screen) * 0.75 + 0.25, 0.0);
	mediump float ahead_smooth = 0.16 + max(dot(smooth_normal, to_screen) * 0.75 + 0.25, 0.0);
	mediump vec3 house = house_light * clamp(up.x / up.y, 0.25, 1.9);
	// A sheet or two of tissue lets half the light through. It must not outshine the picture.
	mediump vec3 film = film_light * clamp(ahead / ahead_smooth, 0.20, 2.2) * (1.0 - 0.45 * paper);
	mediump vec3 light = house + film;
	mediump vec3 color = surface * light * (1.0 - 0.95 * metal);
	// Short pile glows where it is seen along its fibres and swallows light seen head on.
	mediump float edge = graze * graze;
	color *= 1.0 + pile * (1.9 * edge * graze - 0.22);
	color += pile * light * edge * edge * (surface * 0.8 + 0.008);

	// Reflections. A place the lamps cannot reach mirrors little either.
	mediump float open = clamp(dot(house_light, vec3(0.30, 0.59, 0.11)) / (open_light * max(cinema_light_mix, 0.02)), 0.0, 1.0);
	mediump float shade = smoothstep(0.0, 0.55, open);
	// The ordinary chairs further out mirror nothing, so a chair keeps its sheen only near the viewer.
	shade *= 1.0 - 0.85 * smoothstep(1.15, 2.25, away);
	mediump vec3 mirror = reflect(-view, normal);
	// Nothing reflects from under its own surface.
	mirror = normalize(mirror + smooth_normal * max(0.0, 0.12 - dot(mirror, smooth_normal)));
	mediump vec3 base = mix(vec3(0.045), surface * metal_gain, metal);
	mediump float rim = graze * graze; rim = rim * rim * graze;
	mediump vec3 fresnel = base + (max(vec3(1.0 - roughness), base) - base) * rim;
	// At the outline a sample may fall just past the edge, where everything would turn mirror.
	// Paper and chalk scatter everything they get.
	fresnel = min(fresnel, max(vec3(mix(0.42, 0.16, hide)), base)) * (1.0 - pile) * smoothstep(0.32, 0.46, kind);
	vec3 look = mirror;
	if (room_high.x > room_low.x) {
		vec3 far = max((room_high - near_point) / mirror, (room_low - near_point) / mirror);
		look = near_point + mirror * max(0.0, min(far.x, min(far.y, far.z))) - room_eye;
	}
	// A tight roll squeezes the whole room into a line thinner than a pixel, which breaks up into
	// dots. Blur by as much of the room as one pixel takes in; the map holds 1.4 degrees a texel.
	// Bright metal does the same where a narrow edge is drawn in the map alone.
	mediump float handled = haze * smoothstep(0.42, 0.50, kind) * (1.0 - 0.7 * smoothstep(0.80, 0.84, kind) * (1.0 - metal));
	mediump float squeezed = log2(1.0 + 80.0 * max(length(fwidth(smooth_normal)), max(metal * 1.6, min(handled, 1.0)) * length(fwidth(relief))));
	squeezed = max(squeezed, 9.0 * sqrt(mixed_slopes) * max(board, metal));
	mediump vec3 room = mirrored_room(look, clamp(max(8.2 * sqrt(roughness) - 1.4, squeezed) + worn * hide + handled, 0.0, 7.0)) * house_gain;
	// Old leather has a broken-up finish: a lamp on it is a wide sheen, never a white patch.
	room /= 1.0 + worn * hide * 0.6 * dot(room, vec3(0.30, 0.59, 0.11));
	// Brushed metal keeps its own colour: a red chair in it turned the set's keys into little wooden blocks.
	room = mix(room, vec3(dot(room, vec3(0.30, 0.59, 0.11))), metal * min(haze * 2.0, 1.0));
	color += fresnel * room * (shade * mix(0.02, 1.0, cinema_light_mix));

	// Bright metal in the dark hall mirrors the room the film lights: pale towards the screen, dark
	// behind the viewer. An even share of the film's light would make it grey plastic.
	mediump float forward = dot(mirror, to_screen) * 0.5 + 0.5;
	color += fresnel * (film_left + film_center + film_right) * metal * mix(0.15, 1.0, screen_open) * (0.008 + 0.11 * forward * forward * forward);

	// The picture itself, mirrored: a rectangle that blurs with the surface.
	vec2 hit = (near_point.xy + mirror.xy * ((screen_center.z - near_point.z) / min(mirror.z, -0.02)) - screen_center.xy) / screen_half;
	mediump float spread = 0.05 + roughness * 2.4;
	mediump vec2 inside = vec2(1.0) - smoothstep(vec2(1.0) - min(spread, 1.0), vec2(1.0 + spread), abs(hit));
	mediump float side = clamp(hit.x * 1.5, -1.0, 1.0);
	mediump vec3 picture = film_center * (1.0 - abs(side)) + film_left * max(-side, 0.0) + film_right * max(side, 0.0);
	color += fresnel * picture * (inside.x * inside.y * step(mirror.z, -0.02) * smoothstep(0.0, 0.004, near_point.z - screen_center.z) * screen_open * mix(0.9, 0.35, clamp(roughness * 1.6, 0.0, 1.0))
		* (1.0 - 0.6 * smoothstep(1.15, 2.25, away)));
	// White things right under a lamp keep their folds: the last stretch before pure white bends over.
	color = min(color, 0.55 + 0.40 * (1.0 - exp(-1.8 * max(color - 0.55, 0.0))));
	ALBEDO = srgb ? encode_srgb(color) : color;
}
