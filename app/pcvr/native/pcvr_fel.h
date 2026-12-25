#pragma once
// Dolby Vision Profile 7 in full. Its HDR10 picture is shown by itself everywhere else. A second,
// usually half-size HEVC layer (FEL) holds what the 10-bit picture had to leave out, and each frame's
// RPU says how the two become one 12-bit picture. ETSI GS CCM 001, 5.4 and annex B.3, as the headset's
// native/mpv/dovi/fel_gpu.h has it. Anything unexpected leaves the HDR10 picture.
#include "pcvr_dolby.h"
#include "fel_packet.h"
#include <algorithm>
#include <atomic>
#include <deque>
#include <functional>
#include <memory>
#include <set>
#include <utility>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavformat/avformat.h>
}

// The second layer's picture of the same moment travels with the first one's.
inline const AVFrame *pcvr_fel(const AVFrame *frame) {
    return frame && frame->opaque_ref ? reinterpret_cast<const AVFrame *>(frame->opaque_ref->data) : nullptr;
}

// Profile 20 (a film with two eyes) puts a second number into the upper bits of the second layer's depth.
// FFmpeg 6.1 refuses the whole RPU for it, and one eye shown by itself keeps the raw colours. There is no
// second layer in such a film: the field gets a depth FFmpeg takes.
void pcvr_plain_rpu(AVPacket *packet, const AVStream *video);

// Decode thread. Takes the layer out of the film's own packets and gives it a decoder of its own.
class PcvrFel {
public:
    enum { MOST = 6 }; // pictures that wait for the other layer
    enum Kind { UNKNOWN, FULL, MINIMAL }; // MINIMAL: the second layer is there, and empty

    // Whether the stream says it carries both layers.
    static bool listed(const AVStream *video);
    static int profile(const AVStream *video); // 0: not Dolby Vision, as far as the file says
    ~PcvrFel() { drop(); }
    // Follows this decoder of the first layer, or none.
    void follow(const AVCodecContext *base, const AVStream *video);
    void feed(const AVPacket *packet);
    void end();
    void flush();
    // As avcodec_receive_frame.
    int receive(AVCodecContext *base, AVFrame *out);
    // How much earlier than a place to start for both layers to be there. A second layer whose key
    // pictures come at times of their own is late otherwise, and the picture changes under the viewer.
    double lead_ms() const { return apart && first && !failed && kind == FULL ? std::min(3000.0, gap / 1000.0 + 250.0) : 0; }
    std::atomic<int> kind{UNKNOWN};
    std::atomic<bool> failed{false};

private:
    struct Unit : quest::FelPacket { int meta = 0; };
    struct Picture { AVFrame *frame; int64_t at; };
    AVCodecContext *context = nullptr;
    const AVCodecContext *first = nullptr;
    AVRational unit{1, 1000};
    int prefix = 0; // bytes that say how long a NAL is, 0: start codes
    std::deque<AVFrame *> waiting;
    std::deque<Picture> ready;
    std::deque<Unit> start;
    std::set<int64_t> sent;
    std::vector<uint8_t> scratch;
    int64_t previous = INT64_MIN, key = INT64_MIN, gap = 0;
    bool apart = false;
    int empty = 0, damaged = 0;
    bool running = false, reordered = false, over = false;

    int64_t moment(int64_t stamp) const { return stamp == AV_NOPTS_VALUE ? stamp : av_rescale_q(stamp, unit, AV_TIME_BASE_Q); }
    bool extract(const AVPacket *packet, Unit &out);
    bool open();
    void send(const Unit &unit);
    void collect();
    void halt();
    void again();
    void drop();
    void fail(const char *reason);
};

// Demux thread. UHD Blu-ray and some files keep the second layer in a track of its own. Its pictures
// are put into the first one's packets, as the files with one track have them.
class PcvrFelTracks {
public:
    // [best]: the track FFmpeg would show. Null when the file has no such pair.
    static std::unique_ptr<PcvrFelTracks> find(const AVFormatContext *format, int best);
    ~PcvrFelTracks();
    int first() const { return bl->index; }
    int second() const { return el->index; }
    void reset();
    int read(AVPacket *out, const std::function<int(AVPacket *)> &next);

private:
    enum { QUEUE = 48, BYTES = 32 << 20 };
    AVStream *bl = nullptr, *el = nullptr;
    AVBSFContext *annexb = nullptr;
    int prefix = 0;
    bool disc = false;
    int ending = 0; // what the file answered instead of a packet
    std::deque<AVPacket *> base, extra;
    int64_t bytes = 0;
    AVPacket *take(std::deque<AVPacket *> &from, size_t index);
};

#ifdef PCVR_DOLBY_D3D11
class PcvrFelPass {
    struct Step {
        ComPtr<ID3D11Texture2D> texture;
        ComPtr<ID3D11ShaderResourceView> view;
        ComPtr<ID3D11RenderTargetView> target;
        UINT width = 0, height = 0;
        bool make(ID3D11Device *device, UINT w, UINT h, DXGI_FORMAT format) {
            if (target && width == w && height == h) return true;
            target.Reset();
            D3D11_TEXTURE2D_DESC desc{};
            desc.Width = width = w;
            desc.Height = height = h;
            desc.Format = format;
            desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
            desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
            return SUCCEEDED(device->CreateTexture2D(&desc, nullptr, texture.ReleaseAndGetAddressOf())) &&
                SUCCEEDED(device->CreateShaderResourceView(texture.Get(), nullptr, view.ReleaseAndGetAddressOf())) &&
                SUCCEEDED(device->CreateRenderTargetView(texture.Get(), nullptr, target.ReleaseAndGetAddressOf()));
        }
    } rows, colour;
    PcvrPlanes base, layer;
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> steps[3];
    ComPtr<ID3D11SamplerState> linear;
    ComPtr<ID3D11Buffer> constants, more;
    ComPtr<ID3D11RenderTargetView> target;
    ID3D11Texture2D *targeted = nullptr;

    struct Layer {
        float offset[4], slope[4], threshold[4], limit[4];
        int size[4];  // the first layer's and the second one's
        float how[4]; // values per unit in either surface, values a component of the result has, 1: half as large
    };

    static constexpr const char *source = R"(
cbuffer Layer : register(b1) { float4 nlq_offset, nlq_slope, nlq_threshold, nlq_limit; int4 size; float4 how; };
Texture2D<float> el_luma : register(t2);
Texture2D<float2> el_chroma : register(t3);
Texture2D<float> tall : register(t4);
Texture2D<float2> joined : register(t5);
float base_luma(int2 p) { return round(luma.Load(int3(clamp(p, 0, size.xy - 1), 0)) * how.x); }
float2 base_chroma(int2 p) { return round(chroma.Load(int3(clamp(p, 0, size.xy / 2 - 1), 0)) * how.x); }
float layer_luma(int2 p) { return round(el_luma.Load(int3(clamp(p, 0, size.zw - 1), 0)) * how.y); }
float2 layer_chroma(int2 p) { return round(el_chroma.Load(int3(clamp(p, 0, size.zw / 2 - 1), 0)) * how.y); }
static const float WIDE[8] = {22, 94, -524, 2456, 2456, -524, 94, 22};
float3 within(float3 sig) {
    return clamp(sig, float3(range[0].x, range[1].x, range[2].x), float3(range[0].y, range[1].y, range[2].y));
}
float mapped(int c, float3 sig) { return clamp(floor(curve(c, sig[c], sig) * 65536), 0, 65535) / 65536; }
float whole(int c, float value, float second) {
    float q = second - nlq_offset[c];
    float extra = sign(q) * ((abs(q) - 0.5) * nlq_slope[c] + nlq_threshold[c]);
    return clamp(floor((value + clamp(extra, -nlq_limit[c], nlq_limit[c])) * how.z + 0.5), 0, how.z - 1) / how.z;
}
// The second layer's luma, as tall as the first one's.
float rows(float4 at : SV_Position) : SV_Target {
    int2 p = int2(at.xy);
    if (how.w < 0.5) return layer_luma(p);
    int y = p.y >> 1, s = (p.y & 1) ? -1 : 1;
    float v = -3 * layer_luma(int2(p.x, y - 2 * s)) + 29 * layer_luma(int2(p.x, y - s))
        + 111 * layer_luma(int2(p.x, y)) - 9 * layer_luma(int2(p.x, y + s));
    return clamp(floor(v / 128 + 0.5), 0, 1023);
}
float2 column(int x, int row) {
    int y = row >> 1, s = (row & 1) ? -1 : 1;
    return floor((3 * layer_chroma(int2(x, y)) + layer_chroma(int2(x, y - s))) / 4 + 0.5);
}
float row(int2 p) {
    return floor((base_luma(p - int2(1, 0)) + 2 * base_luma(p) + base_luma(p + int2(1, 0)) + 2) * 0.25);
}
// Both layers' chroma, at the size chroma has.
float2 colour(float4 at : SV_Position) : SV_Target {
    int2 p = int2(at.xy), q = p * 2;
    float3 sig = within(float3(floor((row(q) + row(q + int2(0, 1)) + 1) * 0.5), base_chroma(p)) / 1024);
    float2 second = 0;
    if (how.w < 0.5) second = layer_chroma(p);
    else if (!(p.x & 1)) second = column(p.x >> 1, p.y);
    else {
        [unroll] for (int i = 0; i < 8; i++) second += WIDE[i] * column((p.x >> 1) - 3 + i, p.y);
        second = clamp(floor(second / 4096 + 0.5), 0, 1023);
    }
    return float2(whole(1, mapped(1, sig), second.x), whole(2, mapped(2, sig), second.y));
}
float across(int x, int y) { return tall.Load(int3(clamp(x, 0, size.z - 1), y, 0)); }
float4 both(float4 at : SV_Position) : SV_Target {
    int2 p = int2(at.xy);
    float3 sig = within(float3(base_luma(p) / 1024, 0, 0));
    float second = 0;
    if (how.w < 0.5) second = across(p.x, p.y);
    else if (!(p.x & 1)) second = across(p.x >> 1, p.y);
    else {
        [unroll] for (int i = 0; i < 8; i++) second += WIDE[i] * across((p.x >> 1) - 3 + i, p.y);
        second = clamp(floor(second / 4096 + 0.5), 0, 1023);
    }
    float2 c = joined.SampleLevel(smooth, float2(p.x * 0.5 + 0.5, p.y * 0.5 + place.z) * place.xy, 0);
    return shown(float3(whole(0, mapped(0, sig), second), c), p);
}
)";

public:
    bool refused = false; // no room for the steps in between
    struct Code { ComPtr<ID3DBlob> corners, steps[3]; };

    static const Code &compiled() {
        static const Code all = [] {
            Code made;
            static constexpr const char *names[] = {"rows", "colour", "both"};
            bool ok = PcvrDolbyPass::compile(source, "corners", "vs_5_0", made.corners);
            for (int i = 0; ok && i < 3; ++i) ok = PcvrDolbyPass::compile(source, names[i], "ps_5_0", made.steps[i]);
            if (!ok) made = {};
            return made;
        }();
        return all;
    }

    // False before anything was drawn into [output]: the first layer stands for itself.
    bool draw(ID3D11Device *device, ID3D11DeviceContext *context, ID3D11Texture2D *from, UINT slice,
              const D3D11_TEXTURE2D_DESC &surface, const AVFrame *frame, const AVFrame *second, ID3D11Texture2D *output) {
        const AVFrameSideData *side = av_frame_get_side_data(frame, AV_FRAME_DATA_DOVI_METADATA);
        if (refused || !side || !second || second->format != AV_PIX_FMT_D3D11) return false;
        const auto data = reinterpret_cast<const AVDOVIMetadata *>(side->data);
        const AVDOVIRpuDataHeader *header = av_dovi_get_header(data);
        const AVDOVIDataMapping *mapping = av_dovi_get_mapping(data);
        auto beside = reinterpret_cast<ID3D11Texture2D *>(second->data[0]);
        D3D11_TEXTURE2D_DESC other{};
        beside->GetDesc(&other);
        const int w = frame->width, h = frame->height;
        const bool half = second->width * 2 == w && second->height * 2 == h;
        if ((w | h | second->width | second->height) & 1 || (!half && (second->width != w || second->height != h)) ||
            surface.Format != DXGI_FORMAT_P010 || other.Format != DXGI_FORMAT_P010 || header->bl_bit_depth != 10 ||
            header->el_bit_depth != 10 || header->vdr_bit_depth < 10 || header->vdr_bit_depth > 16 ||
            header->coef_log2_denom > 32) return false;
        if (!prepare(device) || !base.readable(device, surface) || !layer.readable(device, other) ||
            !rows.make(device, second->width, h, DXGI_FORMAT_R16_FLOAT) || !colour.make(device, w / 2, h / 2, DXGI_FORMAT_R16G16_UNORM) ||
            (targeted != output && FAILED(device->CreateRenderTargetView(output, nullptr, target.ReleaseAndGetAddressOf())))) {
            refused = true;
            return false;
        }
        targeted = output;
        PcvrDolbyPass::Constants values{};
        PcvrDolbyPass::fill(values, data, 1 << header->bl_bit_depth);
        values.place[0] = 2.0f / w;
        values.place[1] = 2.0f / h;
        values.place[2] = frame->chroma_location == AVCHROMA_LOC_TOPLEFT ? 0.5f : 0.25f;
        Layer extra{};
        const float scale = 1.0f / (1ll << header->coef_log2_denom);
        if (!header->disable_residual_flag && mapping->nlq_method_idc == AV_DOVI_NLQ_LINEAR_DZ) for (int c = 0; c < 3; ++c) {
            extra.offset[c] = mapping->nlq[c].nlq_offset;
            extra.slope[c] = scale * mapping->nlq[c].linear_deadzone_slope;
            extra.threshold[c] = scale * mapping->nlq[c].linear_deadzone_threshold;
            extra.limit[c] = scale * mapping->nlq[c].vdr_in_max;
        }
        extra.size[0] = w;
        extra.size[1] = h;
        extra.size[2] = second->width;
        extra.size[3] = second->height;
        extra.how[0] = extra.how[1] = 65535.0f / 64;
        extra.how[2] = static_cast<float>(1 << header->vdr_bit_depth);
        extra.how[3] = half;
        context->ClearState();
        context->UpdateSubresource(constants.Get(), 0, nullptr, &values, 0, 0);
        context->UpdateSubresource(more.Get(), 0, nullptr, &extra, 0, 0);
        context->CopySubresourceRegion(base.planes.Get(), 0, 0, 0, 0, from, slice, nullptr);
        context->CopySubresourceRegion(layer.planes.Get(), 0, 0, 0, 0, beside,
            static_cast<UINT>(reinterpret_cast<uintptr_t>(second->data[1])), nullptr);
        ID3D11Buffer *buffers[] = {constants.Get(), more.Get()};
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        context->VSSetShader(vertex.Get(), nullptr, 0);
        context->PSSetConstantBuffers(0, 2, buffers);
        context->PSSetSamplers(0, 1, linear.GetAddressOf());
        ID3D11RenderTargetView *targets[] = {rows.target.Get(), colour.target.Get(), target.Get()};
        const float sizes[][2] = {{float(second->width), float(h)}, {float(w / 2), float(h / 2)}, {float(w), float(h)}};
        for (int i = 0; i < 3; ++i) {
            const D3D11_VIEWPORT area{0, 0, sizes[i][0], sizes[i][1], 0, 1};
            ID3D11ShaderResourceView *views[] = {base.luma.Get(), base.chroma.Get(), layer.luma.Get(), layer.chroma.Get(),
                i == 2 ? rows.view.Get() : nullptr, i == 2 ? colour.view.Get() : nullptr};
            context->OMSetRenderTargets(1, &targets[i], nullptr);
            context->PSSetShaderResources(0, 6, views);
            context->PSSetShader(steps[i].Get(), nullptr, 0);
            context->RSSetViewports(1, &area);
            context->Draw(3, 0);
        }
        context->ClearState(); // the output is about to be read, the planes written
        return true;
    }

private:
    bool prepare(ID3D11Device *device) {
        if (more) return true;
        const Code &code = compiled();
        if (!code.steps[2] ||
            FAILED(device->CreateVertexShader(code.corners->GetBufferPointer(), code.corners->GetBufferSize(), nullptr, &vertex))) return false;
        for (int i = 0; i < 3; ++i) if (FAILED(device->CreatePixelShader(code.steps[i]->GetBufferPointer(),
                code.steps[i]->GetBufferSize(), nullptr, &steps[i]))) return false;
        D3D11_SAMPLER_DESC sampling{};
        sampling.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        sampling.AddressU = sampling.AddressV = sampling.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        D3D11_BUFFER_DESC buffer{};
        buffer.ByteWidth = sizeof(PcvrDolbyPass::Constants);
        buffer.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        if (FAILED(device->CreateSamplerState(&sampling, &linear)) || FAILED(device->CreateBuffer(&buffer, nullptr, &constants))) return false;
        buffer.ByteWidth = sizeof(Layer);
        return SUCCEEDED(device->CreateBuffer(&buffer, nullptr, &more));
    }
};
#endif
