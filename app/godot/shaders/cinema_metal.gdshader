shader_type spatial;
// Satin metal of the handrails and cappings beside the aisles: the light bake for the body, the room's
// own panorama (cinema_surroundings.png) for the sheen. The vertex colour holds the normal.
render_mode unshaded, cull_back;
#define NEAR_FIELD
#include "res://shaders/cinema_vertex_light.gdshaderinc"

uniform sampler2D light_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D light_off_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D screen_texture : source_color, hint_default_black, filter_linear_mipmap, repeat_disable;
uniform sampler2D surroundings : filter_linear_mipmap, repeat_disable, hint_default_black;
// As in cinema_baked_surface.gdshader: brightness put back with the house lights fully up only.
uniform mediump vec3 house_lift = vec3(0.0);
uniform mediump float house_lift_start = 0.2;
uniform vec3 screen_center = vec3(0.0, 11.9, -4.0);
uniform mediump vec3 metal = vec3(0.048, 0.049, 0.052);
// Which size of the panorama: brushed metal mirrors shapes, not pictures.
uniform mediump float blur = 2.6;
varying vec3 place;
varying mediump vec3 bent;

mediump float mirrored(mediump vec3 d, mediump float level) {
	mediump vec3 a = abs(d);
	mediump vec2 p = d.xz / (a.x + a.y + a.z);
	if (d.y < 0.0) p = (1.0 - abs(p.yx)) * mix(vec2(-1.0), vec2(1.0), step(0.0, p));
	mediump vec3 root = textureLod(surroundings, p * 0.5 + 0.5, level).rgb;
	return dot(root * root, vec3(0.30, 0.59, 0.11)) * 16.0;
}

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	bent = COLOR.rgb * 2.0 - 1.0;
}

void fragment() {
	if (debug_probe == 2) {
		ALBEDO = metal;
	} else {
		bool srgb = OUTPUT_IS_SRGB && debug_probe == 0;
		mediump vec3 n = normalize(bent);
		mediump vec3 v = normalize(CAMERA_POSITION_WORLD - place);
		mediump vec3 r = reflect(-v, n);
		// Seen edge on, metal mirrors more and loses its own colour.
		mediump float edge = 1.0 - clamp(dot(n, v), 0.0, 1.0);
		edge *= edge;
		mediump vec3 tone = mix(metal * 4.0, vec3(0.6), edge * edge * 0.45);
		// As in cinema_baked_surface.gdshader: read only what the present light uses.
		mediump vec3 house = vec3(0.0);
		mediump vec3 shine = vec3(0.0);
		if (cinema_light_mix > 0.0) {
			house = texture(light_texture, UV2).rgb;
			if (srgb) house = decode_srgb(house);
			// Its brightness, with a little of the colour of the lamps here: bluish in a warm room otherwise.
			// Its own colour would not do, the seats it was taken among would dye the rail red.
			mediump vec3 lamp = house / max(dot(house, vec3(0.30, 0.59, 0.11)), 0.004);
			shine = mix(vec3(1.0), lamp, 0.45) * mirrored(r, blur) * (cinema_light_mix * 0.7);
			if (cinema_light_mix > house_lift_start) house += house * house_lift * smoothstep(house_lift_start, 1.0, cinema_light_mix);
		}
		if (cinema_light_mix < 1.0) {
			mediump vec3 off = texture(light_off_texture, UV2).rgb;
			if (srgb) off = decode_srgb(off);
			house = mix(off, house, cinema_light_mix);
		}
		mediump vec3 film = vec3(0.0);
		if (dot(film_left + film_center + film_right, vec3(1.0)) > 0.0) {
			mediump vec3 zones = texture(screen_texture, UV2).rgb;
			if (srgb) zones = decode_srgb(zones);
			film = (zones.r * film_left + zones.g * film_center + zones.b * film_right) * 8.0;
			mediump float glint = max(dot(r, normalize(screen_center - place)), 0.0);
			glint *= glint;
			shine += film * (glint * glint * glint * 0.78);
		}
		mediump vec3 color = metal * (0.20 * 8.0 * house + 0.28 * film) + tone * shine;
		ALBEDO = srgb ? encode_srgb(color) : color;
	}
}
