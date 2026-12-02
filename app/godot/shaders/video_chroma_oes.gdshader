shader_type spatial;
#include "res://shaders/color_grade.gdshaderinc"
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

// Standalone Android external-OES eye-buffer shader for ChromaKey passthrough fallback / 3D scene retention.
// Loaded on demand only when ChromaKey renders in the eye buffers; never touches video.material.
uniform samplerExternalOES color_texture;
uniform vec2 color_uv_scale = vec2(1.0);
#define CHROMA_SAMPLE_COLOR(q) texture(color_texture, (q) * color_uv_scale).rgb
#include "res://shaders/video_chroma.gdshaderinc"
