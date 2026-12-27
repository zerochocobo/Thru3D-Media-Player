#include "res://environments/galaxy_concert/people/motion.gdshaderinc"

// NORMAL stores each guest's right vector. UV2 holds the (mirrored) offset
// from the elbow, so the left and right hands both follow the crowd direction.
// Identical packed vertex colours drive the body, hand, tube and luminous edge.
vec3 crowd_motion(vec4 data, vec3 axis, vec2 elbow, int layer) {
    vec4 seed = vec4(data.r, data.b, data.b, 0.);
    vec2 move = body_sway(seed, breathing(seed));
    if (layer == 0) {
        move *= data.a * vec2(.94, 1.);
    } else {
        // Height occupies the otherwise unused foot weight on gloves and tubes.
        move += arm_rotation(seed, 1., 1.) * elbow - elbow;
        move *= vec2(.94, .90 + data.a*.20);
    }
    vec3 up = vec3(-axis.x*axis.y,1.,-axis.z*axis.y);
    return axis * move.x + up * move.y;
}
