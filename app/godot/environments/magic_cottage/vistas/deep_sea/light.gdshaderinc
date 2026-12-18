// A pair of cross-currents over the same refracted irradiance field.
// Coordinates are metres in the saloon, after skinning and before projection.
uniform sampler2D focus_map : filter_linear_mipmap, repeat_enable;
uniform float scene_time;
uniform float activity = 1.;
uniform mat4 world_to_sea;
varying vec3 sea_pos;

float caustic(vec3 p) {
	vec2 q = (p.xz + vec2(.41,-.64)*p.y)*.204;
	vec2 travel = scene_time*vec2(.023,-.017);
	vec2 a = q+travel;
	vec2 b = vec2(q.x*.66+q.y*.84,q.y*.66-q.x*.84)-travel.yx;
	float c = texture(focus_map,a).r;
	float s = texture(focus_map,b).r;
	return (c*.52+s*.36+c*s*.45-.13)*activity;
}
