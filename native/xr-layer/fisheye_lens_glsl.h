// Where a direction of the shown picture lies in a lens frame: one definition for the picture layer's remap
// (video_layer.cpp), the layer copy (layer_copy.cpp), Alpha's mask layer and the focus probe. The same mapping
// as video_coordinates.gdshaderinc: equidistant, a padded circle or (half_eyes 1) the whole eye rectangle.
#pragma once

/** The including shader declares: uniform vec2 source_size; uniform float fov; uniform int frame_layout (0 one
 * picture, 1 side by side, 2 top and bottom); uniform int half_eyes (2: the frame is a VR180 one already).
 * lens_point: the frame point p (whole-frame UV) of (longitude, latitude) as source eye [eye] sees it; false
 * outside the lens. */
#define FISHEYE_LENS_GLSL \
    "bool lens_point(float longitude, float latitude, float eye, out vec2 p) {\n" \
    "  vec2 eye_size = vec2(source_size.x * (frame_layout == 1 ? 0.5 : 1.0), source_size.y * (frame_layout == 2 ? 0.5 : 1.0));\n" \
    "  if (half_eyes == 2) {\n" \
    "    p = vec2(0.5) + vec2(longitude, -latitude) / 3.14159265;\n" \
    "    if (any(lessThan(p, vec2(0.0))) || any(greaterThan(p, vec2(1.0)))) return false;\n" \
    "  } else {\n" \
    "    vec3 d = vec3(cos(latitude) * sin(longitude), sin(latitude), -cos(latitude) * cos(longitude));\n" \
    "    float radial = acos(clamp(-d.z, -1.0, 1.0)) / radians(fov * 0.5);\n" \
    "    p = vec2(0.5);\n" \
    "    if (radial > 1.0) return false;\n" \
    "    float transverse = length(d.xy);\n" \
    "    vec2 axis = transverse > 0.000001 ? vec2(d.x, -d.y) / transverse : vec2(0.0);\n" \
    "    p = half_eyes == 1 ? vec2(0.5) + 0.5 * radial * axis : vec2(0.5) + 0.5 * radial * axis * min(eye_size.x, eye_size.y) / eye_size;\n" \
    "  }\n" \
    "  p = clamp(p, vec2(0.5) / eye_size, vec2(1.0) - vec2(0.5) / eye_size);\n" \
    "  if (frame_layout == 1) { p.x = (p.x + eye) * 0.5; } else if (frame_layout == 2) { p.y = (p.y + eye) * 0.5; }\n" \
    "  return true;\n" \
    "}\n"
