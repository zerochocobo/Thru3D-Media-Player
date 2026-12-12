shader_type spatial;
render_mode unshaded, fog_disabled;

uniform sampler2D timber : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 room_tint = vec3(1.0);

void fragment() {
    vec3 wood = texture(timber, UV).rgb;
    // The alpha channel stores the fixed-seat hearth reflection. Modulating
    // the finish with the same grain keeps it within individual floorboards.
    float grain = dot(wood, vec3(0.46, 0.40, 0.14));
    float sheen = COLOR.a * (0.16 + 0.65 * grain);
    ALBEDO = wood * COLOR.rgb + vec3(1.0, 0.64, 0.29) * sheen;
	ALBEDO *= room_tint;
}
