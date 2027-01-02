#pragma once
#include <GLES3/gl32.h>

namespace chroma_layer {

// Draws a decoded video frame (GL_TEXTURE_2D or GL_TEXTURE_EXTERNAL_OES) into an acquired OpenXR
// picture swapchain texture with YCbCr chroma keying, bounded edge despill, colour grading, and
// linear-light premultiplied alpha for XR_COMPOSITION_LAYER_BLEND_TEXTURE_SOURCE_ALPHA_BIT.
//
// params (17 floats):
//   [0]  mode: 0 = direct frame (quad / cylinder / equirect), 1 = fisheye -> equirect remap
//   [1]  frame_layout: 0 = mono, 1 = side-by-side, 2 = top-bottom
//   [2]  half_eyes: 1 when fisheye half-width stereo, 0 otherwise
//   [3]  fov: fisheye lens field of view in degrees (mode 1)
//   [4]  span_x: fisheye equirect span across in radians (mode 1)
//   [5]  span_y: fisheye equirect span high in radians (mode 1)
//   [6]  source_width
//   [7]  source_height
//   [8]  uv_scale_x (visible picture inside padded decoder buffer)
//   [9]  uv_scale_y
//   [10] preset: 0 = green screen, 1 = blue screen, 2 = the colour in [14..16]
//   [11] similarity: [0.01 .. 0.95]; below 0 nothing is keyed (the whole picture, for the eyedropper)
//   [12] smoothness: [0.002 .. 0.50]
//   [13] despill: [0.0 .. 1.0]
//   [14] key red, [15] key green, [16] key blue: display-encoded, 0..1 (preset 2)
// grade: kGradeAll floats (from picture_glsl.h) or nullptr when ungraded.
bool draw(GLuint target_texture, int target_width, int target_height,
          GLuint source_texture, bool external, const float params[17], const float* grade);

} // namespace chroma_layer
