// What the picture throws on the terrace: its left, middle and right, as the player measures them.
uniform mediump vec3 film_left = vec3(0.0);
uniform mediump vec3 film_centre = vec3(0.0);
uniform mediump vec3 film_right = vec3(0.0);
uniform bool film_on = false;

mediump vec3 thrown(mediump vec3 zones) {
	return zones.r * film_left + zones.g * film_centre + zones.b * film_right;
}
