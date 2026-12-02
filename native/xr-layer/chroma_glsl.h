// Shared chroma-key GLSL for the OpenXR picture composition layer (chroma_layer.cpp).
// video_chroma.gdshaderinc holds the exact same YCbCr chroma distance and bounded edge despill arithmetic.
#pragma once

// Normalized YCbCr chroma distance (0.0 at pure screen colour, 1.0 at any neutral black/grey/white)
// so Green (#00FF00) and Blue (#0000FF, as PTMediaServer writes) share the same [0, 1] similarity scale, followed by bounded
// edge despill on pre-grade display-encoded RGB.
#define CHROMA_KEY_GLSL \
    "uniform int chroma_preset; uniform float chroma_similarity; uniform float chroma_smoothness; uniform float chroma_despill;\n" \
    "vec2 chroma_cbcr(vec3 c) {\n" \
    "  return vec2(-0.100644 * c.r - 0.338572 * c.g + 0.439216 * c.b + 0.5,\n" \
    "               0.439216 * c.r - 0.398942 * c.g - 0.040274 * c.b + 0.5);\n" \
    "}\n" \
    "float chroma_distance(vec3 c, int preset) {\n" \
    "  vec3 key_rgb = preset == 1 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);\n" \
    "  vec2 key_uv = chroma_cbcr(key_rgb);\n" \
    "  float radius = max(length(key_uv - vec2(0.5)), 1e-4);\n" \
    "  return length(chroma_cbcr(clamp(c, vec3(0.0), vec3(1.0))) - key_uv) / radius;\n" \
    "}\n" \
    "float chroma_alpha_from_dist(float dist, float similarity, float smoothness) {\n" \
    "  return smoothstep(similarity, similarity + max(smoothness, 0.002), dist);\n" \
    "}\n" \
    "vec3 chroma_apply_despill(vec3 c, int preset, float dist, float similarity, float smoothness, float despill) {\n" \
    "  if (despill <= 0.001) { return c; }\n" \
    "  float edge_end = similarity + max(smoothness, 0.002);\n" \
    "  float halo = max(0.04, 0.28 * despill);\n" \
    "  float strength = despill * (1.0 - smoothstep(edge_end, edge_end + halo, dist));\n" \
    "  if (strength <= 0.001) { return c; }\n" \
    "  float old_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));\n" \
    "  if (preset == 1) {\n" \
    "    float limit = mix(max(c.r, c.g), 0.5 * (c.r + c.g), 0.65);\n" \
    "    c.b -= max(0.0, c.b - limit) * strength;\n" \
    "    float new_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));\n" \
    "    c = clamp(c + vec3(old_luma - new_luma) * 0.5, vec3(0.0), vec3(1.0));\n" \
    "  } else {\n" \
    "    float limit = mix(max(c.r, c.b), 0.5 * (c.r + c.b), 0.65);\n" \
    "    c.g -= max(0.0, c.g - limit) * strength;\n" \
    "    float new_luma = dot(c, vec3(0.2126, 0.7152, 0.0722));\n" \
    "    c = clamp(c + vec3(old_luma - new_luma) * 0.65, vec3(0.0), vec3(1.0));\n" \
    "  }\n" \
    "  return c;\n" \
    "}\n"
