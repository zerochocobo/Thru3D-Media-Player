#pragma once
// One picture kept for playing backwards: a surface on the graphics card, or the finished pixels.
#include "pcvr_reverse.h"
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <d3d11.h>
#include <wrl/client.h>
extern "C" {
#include <libavutil/frame.h>
}
#undef near
#undef far

struct PcvrReverse::Picture {
    struct Free { void operator()(AVFrame *frame) const { av_frame_free(&frame); } };
    int64_t pts = 0; // microseconds of the film
    uint64_t turn = 0;
    bool first = false;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    std::unique_ptr<AVFrame, Free> frame; // names the surface for pcvr_gpu.h; nothing in it is counted but the card itself
    godot::PackedByteArray pixels;
    int width = 0, height = 0;
    AVColorTransferCharacteristic hdr = AVCOL_TRC_UNSPECIFIED;
};
