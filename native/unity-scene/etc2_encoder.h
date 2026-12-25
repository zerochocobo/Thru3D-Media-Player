// ETC2 texture encoder for imported scenes: decoded glTF textures are four times the size of
// GPU-compressed ones, and the engine cannot compress at run time on a headset.
// Fast and plain: ETC1-compatible colour blocks (individual / differential), ETC2 planar blocks
// for smooth shading, and EAC alpha.
#pragma once
#include <cstddef>
#include <cstdint>

#ifdef __cplusplus
extern "C" {
#endif

// What `alpha` can be: 0 opaque (ETC2 RGB8), 1 with alpha (ETC2 RGBA8), or a normal map, whose red
// and green each get a block of their own (EAC RG11): colour blocks step on a smooth curve, and a
// reflection shows every step.
enum { THRU3D_ETC2_NORMAL = 2 };

// Bytes needed for one level: 8 per 4x4 block, 16 with alpha or for a normal map.
size_t thru3d_etc2_level_size(int width, int height, int alpha);

// Bytes of a full chain from width x height down to 1x1 (levels halve, never below 1).
size_t thru3d_etc2_chain_size(int width, int height, int alpha);
size_t thru3d_rgba_chain_size(int width, int height);

// Encodes tightly packed RGBA8 pixels. With `chain` non-zero the input holds every level down
// to 1x1 back to back and the output holds every encoded level the same way.
// Returns 0 on success; nothing is written past `out_size`.
int thru3d_etc2_encode(const uint8_t* rgba, size_t rgba_size, int width, int height, int alpha, int chain,
                       uint8_t* out, size_t out_size, int threads);

// Large photos for the compositor (PhotoDetail.kt): a picture part is encoded in horizontal bands as it is
// decoded, every band with its share of the smaller levels, so neither the whole picture nor a whole level
// is ever in memory. Levels are halved in linear light, as the GPU's own mipmaps of an sRGB picture are.
enum { THRU3D_ETC2_BAND = 1024, THRU3D_ETC2_BAND_LEVELS = 9 };

// Levels a part can have: 1 to THRU3D_ETC2_BAND_LEVELS, the smallest at least 4 pixels a side. 0: size unusable.
int thru3d_etc2_band_levels(int width, int height);

// Bytes of the first `levels` levels back to back.
size_t thru3d_etc2_levels_size(int width, int height, int levels);

// Encodes rows [y, y + rows) of an opaque width x height part into `out`, which holds the whole part.
// `rgba` points at the band's first pixel, `stride` bytes from row to row. y is a multiple of
// THRU3D_ETC2_BAND, and so is `rows` except in the last band. Returns 0 on success.
int thru3d_etc2_encode_band(const uint8_t* rgba, size_t stride, int width, int height, int y, int rows, int levels,
                            uint8_t* out, size_t out_size, int threads);

#ifdef __cplusplus
}
#endif
