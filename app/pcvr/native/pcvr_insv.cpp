#define _USE_MATH_DEFINES
#include "pcvr_insv.h"
#include "pcvr_stereo.h"
#include "insv_lens.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11_4.h>
#include <d3dcompiler.h>
#include <wrl/client.h>
#include <cctype>
extern "C" {
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
}
#pragma comment(lib, "d3dcompiler.lib")
using Microsoft::WRL::ComPtr;
using namespace quest::insv;

struct PcvrInsv::Film {
    Recording file;
    LensNumbers lens[2];
};

namespace {
constexpr const char *SHADER = R"(
cbuffer Recording : register(b0) {
    float4 view[3], turn[6], shape[2], k[2], part[2], inside[2], area[2], size;
};
Texture2D<float> luma[2] : register(t0);
Texture2D<float2> chroma[2] : register(t2);
SamplerState smooth : register(s0);
float4 corners(uint id : SV_VertexID) : SV_Position {
    return float4(id == 1 ? 3 : -1, id == 2 ? -3 : 1, 0, 1);
}
float2 place(uniform int n, float3 v) {
    float3 d = float3(dot(turn[n * 3].xyz, v), dot(turn[n * 3 + 1].xyz, v), dot(turn[n * 3 + 2].xyz, v));
    float2 p;
    if (area[n].w > 0) p = shape[n].zw + area[n].w * acos(clamp(d.z, -1, 1)) / max(length(d.xy), 1e-6) * d.xy;
    else {
        float2 q = d.xy / (d.z + area[n].z);
        float r = dot(q, q);
        p = shape[n].zw + shape[n].xy * (1 + r * (k[n].x + r * (k[n].y + r * (k[n].z + r * k[n].w)))) * q;
    }
    return clamp(p * part[n].xy + part[n].zw, inside[n].xy, inside[n].zw);
}
// The seam is the first lens's 90 degree ring, 3 degrees wide. Outside it only one picture is read.
float direction(float2 at, out float3 v) {
    float longitude = (at.x * 2 - 1) * 3.14159265359, latitude = (0.5 - at.y) * 3.14159265359, level = cos(latitude);
    float3 seen = float3(level * sin(longitude), -sin(latitude), level * cos(longitude));
    v = float3(dot(view[0].xyz, seen), dot(view[1].xyz, seen), dot(view[2].xyz, seen));
    return smoothstep(-0.0261769, 0.0261769, v.z);
}
float draw_luma(float4 at : SV_Position) : SV_Target {
    float3 v;
    float front = direction(at.xy * size.xy, v), sum = 0;
    [branch] if (front > 0) sum += front * luma[0].SampleLevel(smooth, place(0, v) * area[0].xy, 0);
    [branch] if (front < 1) sum += (1 - front) * luma[1].SampleLevel(smooth, place(1, v) * area[1].xy, 0);
    return sum;
}
// Chroma lies on every other column of luma and between its rows, in the lenses' pictures and in this one.
float2 draw_chroma(float4 at : SV_Position) : SV_Target {
    float3 v;
    float front = direction((at.xy * 2 - float2(size.z, 0)) * size.xy, v);
    float2 sum = 0;
    [branch] if (front > 0) sum += front * chroma[0].SampleLevel(smooth, (place(0, v) + float2(size.w, 0)) * area[0].xy, 0);
    [branch] if (front < 1) sum += (1 - front) * chroma[1].SampleLevel(smooth, (place(1, v) + float2(size.w, 0)) * area[1].xy, 0);
    return sum;
}
)";

struct Constants {
    float view[3][4], turn[6][4], shape[2][4], k[2][4], part[2][4], inside[2][4], area[2][4], size[4];
};

struct Lock {
    AVD3D11VADeviceContext *ctx;
    explicit Lock(AVD3D11VADeviceContext *c) : ctx(c) { ctx->lock(ctx->lock_ctx); }
    ~Lock() { ctx->unlock(ctx->lock_ctx); }
};
}

struct PcvrInsv::Gpu {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> pixel[2];
    ComPtr<ID3D11SamplerState> linear;
    ComPtr<ID3D11Buffer> constants;
    // Decoder surfaces cannot be read by a shader: one copy of each lens can.
    struct Copy {
        ComPtr<ID3D11Texture2D> planes;
        ComPtr<ID3D11ShaderResourceView> luma, chroma;
        D3D11_TEXTURE2D_DESC sized{};
    } copies[2];
    AVBufferRef *frames = nullptr;
    std::unique_ptr<PcvrStereo> uploader;

    ~Gpu() { av_buffer_unref(&frames); }

    static bool ten(DXGI_FORMAT format) { return format == DXGI_FORMAT_P010 || format == DXGI_FORMAT_P016; }

    bool build(ID3D11Device *on) {
        if (device.Get() == on && pixel[1]) return true;
        device = on;
        for (auto &copy : copies) copy = {};
        av_buffer_unref(&frames);
        const auto compile = [](const char *entry, const char *model, ComPtr<ID3DBlob> &code) {
            ComPtr<ID3DBlob> errors;
            const bool ok = SUCCEEDED(D3DCompile(SHADER, strlen(SHADER), "insv", nullptr, nullptr, entry, model,
                D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &code, &errors));
            if (!ok) fprintf(stderr, "PCVR lens shader: %s\n", errors ? static_cast<const char *>(errors->GetBufferPointer()) : "unavailable");
            return ok;
        };
        ComPtr<ID3DBlob> corners, planes[2];
        if (!compile("corners", "vs_5_0", corners) || !compile("draw_luma", "ps_5_0", planes[0]) || !compile("draw_chroma", "ps_5_0", planes[1])) return false;
        D3D11_SAMPLER_DESC sampling{};
        sampling.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        sampling.AddressU = sampling.AddressV = sampling.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        D3D11_BUFFER_DESC buffer{};
        buffer.ByteWidth = sizeof(Constants);
        buffer.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        if (FAILED(on->CreateVertexShader(corners->GetBufferPointer(), corners->GetBufferSize(), nullptr, vertex.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateSamplerState(&sampling, linear.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateBuffer(&buffer, nullptr, constants.ReleaseAndGetAddressOf()))) return false;
        for (int i = 0; i < 2; ++i)
            if (FAILED(on->CreatePixelShader(planes[i]->GetBufferPointer(), planes[i]->GetBufferSize(), nullptr, pixel[i].ReleaseAndGetAddressOf()))) return false;
        return true;
    }

    bool readable(Copy &copy, const D3D11_TEXTURE2D_DESC &surface) {
        if (copy.planes && copy.sized.Width == surface.Width && copy.sized.Height == surface.Height && copy.sized.Format == surface.Format) return true;
        if (!ten(surface.Format) && surface.Format != DXGI_FORMAT_NV12) return false;
        D3D11_TEXTURE2D_DESC own = surface;
        own.ArraySize = own.MipLevels = 1;
        own.Usage = D3D11_USAGE_DEFAULT;
        own.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        own.CPUAccessFlags = own.MiscFlags = 0;
        D3D11_SHADER_RESOURCE_VIEW_DESC view{};
        view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
        view.Texture2D.MipLevels = 1;
        view.Format = ten(surface.Format) ? DXGI_FORMAT_R16_UNORM : DXGI_FORMAT_R8_UNORM;
        if (FAILED(device->CreateTexture2D(&own, nullptr, copy.planes.ReleaseAndGetAddressOf())) ||
                FAILED(device->CreateShaderResourceView(copy.planes.Get(), &view, copy.luma.ReleaseAndGetAddressOf()))) return false;
        view.Format = ten(surface.Format) ? DXGI_FORMAT_R16G16_UNORM : DXGI_FORMAT_R8G8_UNORM;
        if (FAILED(device->CreateShaderResourceView(copy.planes.Get(), &view, copy.chroma.ReleaseAndGetAddressOf()))) return false;
        copy.sized = surface;
        return true;
    }

    bool pool(AVBufferRef *owner, int width, int height, AVPixelFormat format) {
        if (frames) {
            const auto *have = reinterpret_cast<const AVHWFramesContext *>(frames->data);
            if (have->width == width && have->height == height && have->sw_format == format) return true;
            av_buffer_unref(&frames);
        }
        frames = av_hwframe_ctx_alloc(owner);
        if (!frames) return false;
        auto *want = reinterpret_cast<AVHWFramesContext *>(frames->data);
        want->format = AV_PIX_FMT_D3D11;
        want->sw_format = format;
        want->width = width;
        want->height = height;
        static_cast<AVD3D11VAFramesContext *>(want->hwctx)->BindFlags = D3D11_BIND_RENDER_TARGET;
        if (av_hwframe_ctx_init(frames) >= 0) return true;
        av_buffer_unref(&frames);
        return false;
    }
};

PcvrInsv::PcvrInsv() : gpu(new Gpu), film(new Film) {}
PcvrInsv::~PcvrInsv() = default;

int PcvrInsv::width(bool whole) const { return whole ? side * 2 : std::min(side * 2, 3840); }
bool PcvrInsv::can_steady() const { return !film->file.attitude.empty(); }
const char *PcvrInsv::attitude() const { return film->file.attitude_from; }

static int picture_tracks(const AVFormatContext *format, int found[2]) {
    int count = 0;
    for (unsigned i = 0; i < format->nb_streams; ++i) {
        const AVStream *stream = format->streams[i];
        if (stream->codecpar->codec_type != AVMEDIA_TYPE_VIDEO || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        if (count < 2) found[count] = int(i);
        ++count;
    }
    return count;
}

int PcvrInsv::other_track(const AVFormatContext *format, const AVStream *beside) {
    int found[2] = {-1, -1};
    if (picture_tracks(format, found) != 1) return -1;
    const auto *there = format->streams[found[0]]->codecpar, *here = beside->codecpar;
    return there->width == here->width && there->height == here->height && there->codec_id == here->codec_id ? found[0] : -1;
}

std::unique_ptr<PcvrInsv> PcvrInsv::open(const AVFormatContext *format, int64_t size, const ReadAt &read,
        bool named, bool has_other, std::string &reason) {
    std::unique_ptr<PcvrInsv> made(new PcvrInsv);
    const auto refuse = [&](const char *why) { reason = why; return std::unique_ptr<PcvrInsv>(); };
    const int count = picture_tracks(format, made->tracks);
    if (count < 1 || count > 2) return refuse("layout");
    const auto *a = format->streams[made->tracks[0]]->codecpar;
    const auto *b = count == 2 ? format->streams[made->tracks[1]]->codecpar : nullptr;
    if (a->width < 256 || a->height < 256 || a->width > 8192 || a->height > 8192) return refuse("layout");
    const bool square = a->width == a->height, wide = a->width == a->height * 2;
    // An exported panorama has the shape of a picture holding both lenses: a renamed file is not taken for one.
    if (b ? !square || a->width != b->width || a->height != b->height || a->codec_id != b->codec_id : !square && (!wide || !named)) return refuse("layout");
    made->pair = !b && square;
    std::string why;
    if (made->pair && !has_other) return refuse("one_lens");
    if (!parse(size, read, &made->film->file, &why)) return refuse("calibration");
    // The 5.7K cameras write the first lens on the left. The preview of one with two tracks has it on the right.
    if (wide) made->half = made->film->file.two_tracks ? 1 : 0;
    made->side = wide ? a->width / 2 : a->width;
    for (int i = 0; i < 2; ++i) made->film->lens[i] = lens_numbers(made->film->file, i);
    for (const char c : made->film->file.camera) if (std::isalnum(static_cast<unsigned char>(c)) || c == ' ' || c == '-') made->name += c;
    return made;
}

bool PcvrInsv::stitch(AVFrame *frame, AVFrame *other, int64_t pts_us, bool whole) {
    AVFrame *const sources[2] = {frame, half >= 0 ? frame : other};
    if (!sources[1]) return false;
    const auto began = std::chrono::steady_clock::now();
    for (int n = 0; n < (half >= 0 ? 1 : 2); ++n) {
        if (sources[n]->format == AV_PIX_FMT_D3D11) continue;
        if (!gpu->uploader) gpu->uploader = PcvrStereo::uploading();
        gpu->uploader->upload(sources[n]);
        if (sources[n]->format != AV_PIX_FMT_D3D11) return false;
    }
    if (!frame->hw_frames_ctx || !sources[1]->hw_frames_ctx) return false;
    auto *source = reinterpret_cast<AVHWFramesContext *>(frame->hw_frames_ctx->data);
    auto *hw = static_cast<AVD3D11VADeviceContext *>(source->device_ctx->hwctx);
    if (static_cast<AVD3D11VADeviceContext *>(reinterpret_cast<AVHWFramesContext *>(sources[1]->hw_frames_ctx->data)->device_ctx->hwctx)->device != hw->device) return false;
    const int wide = width(whole), high = wide / 2;
    AVFrame *out = av_frame_alloc();
    const auto give_up = [&] { av_frame_free(&out); return false; };
    {
        Lock guard(hw);
        if (!out || !gpu->build(hw->device)) return give_up();
        auto *context = hw->device_context;
        Constants values{};
        const Matrix view = steady ? steady_view(film->file, pts_us) : Matrix{};
        for (int i = 0; i < 9; ++i) values.view[i / 3][i % 3] = float(view.m[i]);
        ID3D11ShaderResourceView *views[4] = {};
        DXGI_FORMAT format = DXGI_FORMAT_UNKNOWN;
        for (int n = 0; n < 2; ++n) {
            const LensNumbers &lens = film->lens[n];
            auto &copy = gpu->copies[half >= 0 ? 0 : n];
            if (n == 0 || half < 0) {
                auto *input = reinterpret_cast<ID3D11Texture2D *>(sources[n]->data[0]);
                D3D11_TEXTURE2D_DESC desc{};
                input->GetDesc(&desc);
                if (!gpu->readable(copy, desc)) return give_up();
                context->CopySubresourceRegion(copy.planes.Get(), 0, 0, 0, 0, input, UINT(reinterpret_cast<uintptr_t>(sources[n]->data[1])), nullptr);
                format = desc.Format;
            }
            views[n] = copy.luma.Get();
            views[n + 2] = copy.chroma.Get();
            for (int i = 0; i < 9; ++i) values.turn[n * 3 + i / 3][i % 3] = lens.turn[i];
            const float columns = half >= 0 ? 0.5f : 1.0f, left = half >= 0 && half != n ? 0.5f : 0.0f;
            const float x = 0.5f / sources[n]->width, y = 0.5f / sources[n]->height;
            const float rows[5][4] = {{lens.focal[0], lens.focal[1], lens.centre[0], lens.centre[1]}, {lens.k[0], lens.k[1], lens.k[2], lens.k[3]},
                {columns, 1, left, 0}, {left + x, y, left + columns - x, 1 - y},
                {float(sources[n]->width) / copy.sized.Width, float(sources[n]->height) / copy.sized.Height, lens.xi, lens.radius}};
            memcpy(values.shape[n], rows[0], 16); memcpy(values.k[n], rows[1], 16); memcpy(values.part[n], rows[2], 16);
            memcpy(values.inside[n], rows[3], 16); memcpy(values.area[n], rows[4], 16);
        }
        const bool aside = frame->chroma_location != AVCHROMA_LOC_CENTER;
        const float size[4] = {1.0f / wide, 1.0f / high, aside ? 0.5f : 0.0f, aside ? 0.5f / frame->width : 0.0f};
        memcpy(values.size, size, sizeof(size));
        const bool ten = Gpu::ten(format);
        if (!gpu->pool(source->device_ref, wide, high, ten ? AV_PIX_FMT_P010 : AV_PIX_FMT_NV12)) return give_up();
        if (av_hwframe_get_buffer(gpu->frames, out, 0) < 0) return give_up();
        auto *drawn = reinterpret_cast<ID3D11Texture2D *>(out->data[0]);
        const UINT slice = UINT(reinterpret_cast<uintptr_t>(out->data[1]));
        ComPtr<ID3D11RenderTargetView> targets[2];
        D3D11_RENDER_TARGET_VIEW_DESC target{};
        target.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2DARRAY;
        target.Texture2DArray.FirstArraySlice = slice;
        target.Texture2DArray.ArraySize = 1;
        target.Format = ten ? DXGI_FORMAT_R16_UNORM : DXGI_FORMAT_R8_UNORM;
        if (FAILED(gpu->device->CreateRenderTargetView(drawn, &target, &targets[0]))) return give_up();
        target.Format = ten ? DXGI_FORMAT_R16G16_UNORM : DXGI_FORMAT_R8G8_UNORM;
        if (FAILED(gpu->device->CreateRenderTargetView(drawn, &target, &targets[1]))) return give_up();
        context->UpdateSubresource(gpu->constants.Get(), 0, nullptr, &values, 0, 0);
        context->ClearState();
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        context->VSSetShader(gpu->vertex.Get(), nullptr, 0);
        context->PSSetConstantBuffers(0, 1, gpu->constants.GetAddressOf());
        context->PSSetShaderResources(0, 4, views);
        context->PSSetSamplers(0, 1, gpu->linear.GetAddressOf());
        for (int plane = 0; plane < 2; ++plane) {
            const D3D11_VIEWPORT all{0, 0, float(wide >> plane), float(high >> plane), 0, 1};
            context->PSSetShader(gpu->pixel[plane].Get(), nullptr, 0);
            context->RSSetViewports(1, &all);
            context->OMSetRenderTargets(1, targets[plane].GetAddressOf(), nullptr);
            context->Draw(3, 0);
        }
        context->ClearState();
        context->Flush();
    }
    if (av_frame_copy_props(out, frame) < 0) return give_up();
    out->crop_left = out->crop_top = out->crop_right = out->crop_bottom = 0;
    out->sample_aspect_ratio = {1, 1};
    av_frame_unref(frame);
    av_frame_move_ref(frame, out);
    av_frame_free(&out);
    stitch_us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - began).count();
    return true;
}
