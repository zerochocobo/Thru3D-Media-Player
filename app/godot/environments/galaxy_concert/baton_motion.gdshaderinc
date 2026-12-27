// Common trajectory for the sleeve, grip and light. The tangent has a consistent
// projection along the +X axis on both sides of the stage.
// Everybody sways at a quarter of the drum rate in performers.gdshader, like the
// closer guests in people/motion.gdshaderinc. seed.a grows with the distance, so
// the sway reaches the far blocks a little later instead of the whole arena at once.
uniform float loose = 1.9;
vec3 move_wrist(vec3 p, float lever, vec4 seed) {
    float solo = sin(clock*2.455+loose*(seed.g-.5)-9.1*seed.a+.98);
    float stroke = mix(solo,wave,follow)*(.86+.21*seed.g);
    float motion = stroke*.53+(seed.b-.5)*.53*(1.-follow*.8);
    vec2 axis = normalize(vec2(p.z-38.,-p.x));
    vec2 right = mix(vec2(1.,0.),axis*sign(axis.x),.52);
    vec3 swing = vec3(right.x, -.47*motion, right.y);
    return swing*motion*lever;
}
