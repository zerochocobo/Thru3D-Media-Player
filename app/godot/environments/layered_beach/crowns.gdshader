shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 moving_light_direction;
uniform vec3 moving_sun_color;
uniform vec3 moving_ambient_color;
uniform float moving_direct_mix;
varying vec3 irradiance;

void vertex() {
    // The offline mesh and the host's sun direction share beach coordinates.
    vec3 n = normalize(NORMAL);
    float facing = dot(n, moving_light_direction);
    float direct = max(0.0, facing) + 0.18 * max(0.0, -facing);
    vec3 sky = moving_ambient_color * (0.43 + 0.20 * n.y);
    irradiance = COLOR.rgb * (sky + moving_sun_color * direct * moving_direct_mix);
    if (OUTPUT_IS_SRGB) irradiance = pow(irradiance, vec3(1.0 / 2.4));
}

void fragment() {
    vec4 leaf = texture(atlas, UV, -0.45);
    if (leaf.a < 0.51) discard;
    // Move the sRGB power to the vertices but keep the black offset at night.
    ALBEDO = OUTPUT_IS_SRGB ? max((leaf.rgb + 0.055) * irradiance - 0.055, vec3(0.0)) : leaf.rgb * irradiance;
}
