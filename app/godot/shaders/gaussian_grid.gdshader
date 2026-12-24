// Dense two-layer camera images. One vertex per sample, with a bounded
// footprint in the source camera's image plane.
shader_type spatial;
#define GS_COMPACT
#define GS_POINTS
#define GS_GRID
#include "res://shaders/gaussian_project.gdshaderinc"
