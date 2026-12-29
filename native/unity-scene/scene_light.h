#pragma once
#include <cstddef>

// Works out how light falls in an imported scene, once, while it is read: model files bring shapes and
// colours but hardly ever the light their maker saw them in. Reads what scene_light.gd wrote about the
// scene and writes three things for its shader: soft light with its shadows and colour in a coarse block
// of cells, how far the sun reaches, and what the room looks like from where it is entered, for glossy
// surfaces to mirror. 0 on success; otherwise a short reason goes into `error`.
int thru3d_scene_light(const char* input, const char* output, int threads, char* error, size_t error_size);
