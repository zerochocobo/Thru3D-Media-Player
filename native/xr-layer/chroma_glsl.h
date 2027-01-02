// Shared chroma-key GLSL for the OpenXR picture composition layer (chroma_layer.cpp).
// video_chroma.gdshaderinc holds the exact same YCbCr chroma distance and bounded edge despill arithmetic.
#pragma once

// Normalized YCbCr chroma distance (0.0 at pure screen colour, 1.0 at any neutral black/grey/white)
// so Green (#00FF00) and Blue (#0000FF, as PTMediaServer writes) share the same [0, 1] similarity scale, followed by bounded
// edge despill on pre-grade display-encoded RGB.
//
// Preset 2 keys the colour in chroma_key instead (black backdrop, eyedropper): by hue and, the greyer that
// colour is, by brightness too. key_outline keeps the backdrop out of the person's outline. What each of the
// key_ functions is for is written in video_chroma.gdshaderinc; test_chroma_key.gd compares the two copies.
#define CHROMA_KEY_GLSL \
    "uniform int chroma_preset; uniform float chroma_similarity; uniform float chroma_smoothness; uniform float chroma_despill;\n" \
    "uniform vec3 chroma_key;\n" \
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
    "}\n" \
    "float key_greyness(vec2 key_uv) {\n" \
    "  return 1.0 - smoothstep(0.05, 0.15, length(key_uv - vec2(0.5)));\n" \
    "}\n" \
    "float key_distance(vec3 c) {\n" \
    "  vec2 key_uv = chroma_cbcr(chroma_key);\n" \
    "  float grey = key_greyness(key_uv);\n" \
    "  c = clamp(c, vec3(0.0), vec3(1.0));\n" \
    "  float hue = length(chroma_cbcr(c) - key_uv) / mix(length(key_uv - vec2(0.5)), 0.25, grey);\n" \
    "  float light = 2.0 * dot(c - chroma_key, vec3(0.2126, 0.7152, 0.0722));\n" \
    "  return sqrt(hue * hue + grey * light * light);\n" \
    "}\n" \
    "vec4 key_outline(vec3 c, float dist, float least, float most, float alpha) {\n" \
    "  float beside = chroma_despill * (1.0 - chroma_alpha_from_dist(least, chroma_similarity, chroma_smoothness));\n" \
    "  float share = clamp(dist / max(most, 0.001), 0.0, 1.0);\n" \
    "  vec3 own = clamp((c - (1.0 - share) * chroma_key) / max(share, 0.02), vec3(0.0), vec3(1.0));\n" \
    "  return vec4(mix(c, own, beside), alpha * mix(1.0, share, beside));\n" \
    "}\n" \
    "vec3 key_despill(vec3 c, float dist) {\n" \
    "  vec2 key_uv = chroma_cbcr(chroma_key);\n" \
    "  float edge_end = chroma_similarity + max(chroma_smoothness, 0.002);\n" \
    "  float strength = chroma_despill * (1.0 - key_greyness(key_uv)) * (1.0 - smoothstep(edge_end, edge_end + max(0.04, 0.28 * chroma_despill), dist));\n" \
    "  if (strength <= 0.001) { return c; }\n" \
    "  vec2 along = normalize(key_uv - vec2(0.5));\n" \
    "  vec2 spill = along * max(0.0, dot(chroma_cbcr(c) - vec2(0.5), along)) * strength;\n" \
    "  return clamp(c - vec3(1.792742 * spill.y, -0.213249 * spill.x - 0.532909 * spill.y, 2.112402 * spill.x), vec3(0.0), vec3(1.0));\n" \
    "}\n" \
    "float key_reach(float eye_width) {\n" \
    "  return clamp(eye_width / 1000.0, 2.0, 4.0);\n" \
    "}\n"
