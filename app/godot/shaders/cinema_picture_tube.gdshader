shader_type spatial;
// The lounge's television while nothing plays, and the bars round a film: grey-green glass, slightly
// domed, with the lit room in it. The sheet itself is flat; the dome is only in the reflection.
render_mode unshaded, cull_back, depth_draw_opaque;

#define NEAR_FIELD
#include "res://shaders/cinema_vertex_light.gdshaderinc"

uniform sampler2D surroundings : filter_linear_mipmap, repeat_disable, hint_default_black;
uniform vec3 room_low = vec3(0.0);
uniform vec3 room_high = vec3(0.0);
uniform vec3 room_eye = vec3(0.0);
uniform vec3 screen_center = vec3(0.0, 1.12, 0.0);
uniform vec2 screen_half = vec2(0.52, 0.39);
// 1 while a picture is on: next to it the eye no longer sees the room in the glass.
uniform float picture_on = 0.0;
varying vec3 at;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = (at.xy - screen_center.xy) / screen_half;
	vec3 normal = normalize(vec3(p * vec2(0.24, 0.20), 1.0));
	vec3 view = normalize(CAMERA_POSITION_WORLD - at);
	vec3 mirror = reflect(-view, normal);
	vec3 far = max((room_high - at) / mirror, (room_low - at) / mirror);
	vec3 look = at + mirror * max(0.0, min(far.x, min(far.y, far.z))) - room_eye;
	vec3 a = abs(look);
	vec2 q = look.xz / max(a.x + a.y + a.z, 0.001);
	if (look.y < 0.0) q = (1.0 - abs(q.yx)) * mix(vec2(-1.0), vec2(1.0), step(0.0, q));
	vec3 root = textureLod(surroundings, q * 0.5 + 0.5, 1.2).rgb;
	float graze = 1.0 - clamp(dot(normal, view), 0.0, 1.0);
	float rim = graze * graze; rim = rim * rim * graze;
	// Phosphor and tinted glass, darkest in the corners where the dome falls away behind the bezel.
	vec3 tube = vec3(0.021, 0.024, 0.022) * (1.0 - 0.45 * smoothstep(0.35, 1.25, dot(p, p)));
	// Beside a film the glass stays a shade above black: a sudden black bar is what gives a model away.
	vec3 color = tube * max(cinema_light_mix, 0.14) + root * root * 16.0 * (0.055 + 0.5 * rim) * cinema_light_mix * (1.0 - picture_on);
	ALBEDO = OUTPUT_IS_SRGB ? encode_srgb(color) : color;
}
