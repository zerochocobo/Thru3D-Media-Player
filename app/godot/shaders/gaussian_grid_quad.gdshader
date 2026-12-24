// Same selection and opacity as gaussian_grid, without the square
// point-sprite fill cost and hardware diameter cap for close ellipses.
shader_type spatial;
#define GS_COMPACT
#define GS_GRID
#include "res://shaders/gaussian_project.gdshaderinc"
