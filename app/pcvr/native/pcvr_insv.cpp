#define _USE_MATH_DEFINES
#include "pcvr_insv.h"
#include "pcvr_stereo.h"
#include "osv_format.h"
#include "insv_seam.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11_4.h>
#include <d3dcompiler.h>
#include <wrl/client.h>
#include <cctype>
#include <condition_variable>
#include <mutex>
#include <thread>
extern "C" {
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
}
#pragma comment(lib, "d3dcompiler.lib")
using Microsoft::WRL::ComPtr;
using namespace quest::insv;

namespace {
// Where the lenses meet is worked out beside the decoding thread: some 10 ms for each look at the seam.
class SeamWorker {
    SeamFinder finder;
    std::mutex mutex;
    std::condition_variable wake, done;
    std::vector<uint8_t> strips;
    double seconds = 0;
    bool fresh = false, given = false, busy = false, ended = false, changed = false;
    SeamTable table;
    std::thread thread;

    void run() {
        std::unique_lock<std::mutex> lock(mutex);
        for (;;) {
            wake.wait(lock, [this] { return ended || given; });
            if (ended) return;
            const std::vector<uint8_t> taken = std::move(strips);
            const double since = seconds;
            const bool first = fresh;
            given = fresh = false;
            busy = true;
            lock.unlock();
            const SeamTable found = finder.feed(taken.data(), since, first);
            lock.lock();
            table = found;
            busy = false;
            changed = true;
            done.notify_all();
        }
    }
public:
    explicit SeamWorker(double stick) : finder(stick) { thread = std::thread(&SeamWorker::run, this); }
    ~SeamWorker() {
        { std::lock_guard<std::mutex> lock(mutex); ended = true; }
        wake.notify_all();
        thread.join();
    }
    void give(std::vector<uint8_t> taken, double since, bool first) {
        std::lock_guard<std::mutex> lock(mutex);
        strips = std::move(taken);
        seconds = given ? seconds + since : since;
        fresh = first || (given && fresh);
        given = true;
        wake.notify_all();
    }
    // The newest table, if there is one since the last call. [wait]: for the strips given last.
    bool take(SeamTable &out, bool wait) {
        std::unique_lock<std::mutex> lock(mutex);
        if (wait) done.wait_for(lock, std::chrono::milliseconds(200), [this] { return !given && !busy; });
        if (!changed) return false;
        out = table;
        changed = false;
        return true;
    }
};
}

struct PcvrInsv::Film {
    Recording file;
    LiveAttitude live;
    LensNumbers lens[2];
    std::unique_ptr<SeamWorker> seam;
    int64_t looked_us = INT64_MIN; // film time of the strips on their way, or used last
    double looked_since = 0;
    bool looked_fresh = true;
};

namespace {
constexpr const char *SHADER = R"(
cbuffer Recording : register(b0) {
    float4 view[3], turn[6], shape[2], k[2], part[2], inside[2], area[2], size;
    float4 to_rgb[3], to_yuv[3], strip; // strip: rows of a lens, its middle row, radians for a row and for a column
    float4 meet;                        // x: the lenses are pulled together at the seam
    float4 bent[2], prism[2], fifth;    // the lenses' other bends; fifth: x for the first lens, y for the second
};
Texture2D<float> luma[2] : register(t0);
Texture2D<float2> chroma[2] : register(t2);
Texture2D<float4> seam : register(t4);
SamplerState smooth : register(s0);
SamplerState ring : register(s1);
float4 corners(uint id : SV_VertexID) : SV_Position {
    return float4(id == 1 ? 3 : -1, id == 2 ? -3 : 1, 0, 1);
}
float2 place(uniform int n, float3 v) {
    float3 d = float3(dot(turn[n * 3].xyz, v), dot(turn[n * 3 + 1].xyz, v), dot(turn[n * 3 + 2].xyz, v));
    float across = length(d.xy);
    bool angular = area[n].w > 0;
    float2 q = angular ? atan2(across, d.z) / max(across, 1e-6) * d.xy : d.xy / (d.z + area[n].z);
    float r = dot(q, q);
    float2 p = (1 + r * (k[n].x + r * (k[n].y + r * (k[n].z + r * (k[n].w + r * fifth[n]))))) * q;
    if (angular) { q = p; r = dot(q, q); }
    float2 t = bent[n].xy + bent[n].zw * r;
    p += (r + 2 * q * q) * t + 2 * q.x * q.y * t.yx + r * (prism[n].xy + prism[n].zw * r);
    p = shape[n].zw + shape[n].xy * p;
    return clamp(p * part[n].xy + part[n].zw, inside[n].xy, inside[n].zw);
}
// The seam is the first lens's 90 degree ring, 2 degrees wide. Outside it only one picture is read.
// Towards it each picture is pulled across by half of what the lenses are apart there, fading out over 30
// degrees, and both are brought to one brightness. The numbers come from SeamFinder, as on the headset.
struct Spot { float2 at[2]; float front, near; float3 dim, haze; };
Spot spot(float2 at) {
    Spot s;
    float longitude = (at.x * 2 - 1) * 3.14159265359, latitude = (0.5 - at.y) * 3.14159265359, level = cos(latitude);
    float3 looks = float3(level * sin(longitude), -sin(latitude), level * cos(longitude));
    float3 v = float3(dot(view[0].xyz, looks), dot(view[1].xyz, looks), dot(view[2].xyz, looks)), one = v, two = v;
    s.front = smoothstep(-0.0174524, 0.0174524, v.z);
    s.near = meet.x > 0 ? smoothstep(0, 1, 1 - abs(v.z) * 2) : 0;
    s.dim = 1;
    s.haze = 0;
    [branch] if (s.near > 0) {
        float around = atan2(v.y, v.x) / 6.28318530718, across = length(v.xy);
        float4 found = seam.SampleLevel(ring, float2(around, 0.25), 0);
        const float4 rest = seam.SampleLevel(ring, float2(around, 0.75), 0);
        s.haze = rest.rgb * s.near * 0.5;
        s.front = smoothstep(-0.0174524, 0.0174524, v.z / max(rest.a, 1.0));
        s.dim = exp(found.gba * s.near * -0.5);
        float a = (v.z > 0 ? s.near : 1) * found.r * 0.00872664626, b = (v.z < 0 ? s.near : 1) * found.r * -0.00872664626;
        one = float3(v.xy * (cos(a) + v.z / across * sin(a)), v.z * cos(a) - across * sin(a));
        two = float3(v.xy * (cos(b) + v.z / across * sin(b)), v.z * cos(b) - across * sin(b));
    }
    s.at[0] = place(0, one);
    s.at[1] = place(1, two);
    return s;
}
float3 read(uniform int n, float2 at) {
    return float3(luma[n].SampleLevel(smooth, at * area[n].xy, 0), chroma[n].SampleLevel(smooth, (at + float2(size.w, 0)) * area[n].xy, 0));
}
float3 turned(float4 by[3], float3 c) {
    return float3(dot(by[0], float4(c, 1)), dot(by[1], float4(c, 1)), dot(by[2], float4(c, 1)));
}
// White stays white.
float3 lit(uniform int n, Spot s) {
    float3 yuv = read(n, s.at[n]), c = turned(to_rgb, yuv), square = saturate(c) * saturate(c);
    float3 by = n == 0 ? s.dim : 1 / s.dim;
    return turned(to_yuv, c + (by - 1) * c * (1 - square * square) + (n == 0 ? -s.haze : s.haze));
}
float draw_luma(float4 at : SV_Position) : SV_Target {
    Spot s = spot(at.xy * size.xy);
    float sum = 0;
    [branch] if (s.near > 0) {
        [branch] if (s.front > 0) sum += s.front * lit(0, s).x;
        [branch] if (s.front < 1) sum += (1 - s.front) * lit(1, s).x;
        return sum;
    }
    [branch] if (s.front > 0) sum += s.front * luma[0].SampleLevel(smooth, s.at[0] * area[0].xy, 0);
    [branch] if (s.front < 1) sum += (1 - s.front) * luma[1].SampleLevel(smooth, s.at[1] * area[1].xy, 0);
    return sum;
}
// Chroma lies on every other column of luma and between its rows, in the lenses' pictures and in this one.
float2 draw_chroma(float4 at : SV_Position) : SV_Target {
    Spot s = spot((at.xy * 2 - float2(size.z, 0)) * size.xy);
    float2 sum = 0;
    [branch] if (s.near > 0) {
        [branch] if (s.front > 0) sum += s.front * lit(0, s).yz;
        [branch] if (s.front < 1) sum += (1 - s.front) * lit(1, s).yz;
        return sum;
    }
    [branch] if (s.front > 0) sum += s.front * chroma[0].SampleLevel(smooth, (s.at[0] + float2(size.w, 0)) * area[0].xy, 0);
    [branch] if (s.front < 1) sum += (1 - s.front) * chroma[1].SampleLevel(smooth, (s.at[1] + float2(size.w, 0)) * area[1].xy, 0);
    return sum;
}
// What each lens sees around the seam, for SeamFinder: the first lens's strip above the second's.
float4 draw_strip(float4 at : SV_Position) : SV_Target {
    int n = at.y < strip.x ? 0 : 1;
    float a = 1.57079632679 + (floor(at.y) - n * strip.x - strip.y) * strip.z;
    float3 sum = 0;
    for (int i = 0; i < 4; ++i) {
        float b = (at.x + i * 0.25 - 0.375) * strip.w;
        float3 v = float3(sin(a) * cos(b), sin(a) * sin(b), cos(a));
        [branch] if (n == 0) sum += read(0, place(0, v)); else sum += read(1, place(1, v));
    }
    return float4(saturate(turned(to_rgb, sum * 0.25)), 1);
}
)";

struct Constants {
    float view[3][4], turn[6][4], shape[2][4], k[2][4], part[2][4], inside[2][4], area[2][4], size[4];
    float to_rgb[3][4], to_yuv[3][4], strip[4], meet[4];
    float bent[2][4], prism[2][4], fifth[4];
};

// From the numbers in the picture to red, green and blue from 0 to 1, and back.
void colours(const AVFrame *frame, bool ten, Constants &out) {
    double red = 0.2126, blue = 0.0722;
    if (frame->colorspace == AVCOL_SPC_BT470BG || frame->colorspace == AVCOL_SPC_SMPTE170M) red = 0.299, blue = 0.114;
    if (frame->colorspace == AVCOL_SPC_BT2020_NCL) red = 0.2627, blue = 0.0593;
    const double green = 1 - red - blue, unit = ten ? 65535.0 / (64 * 1023) : 1, top = ten ? 1023 : 255, one = ten ? 4 : 1;
    const bool full = frame->color_range == AVCOL_RANGE_JPEG;
    const double grey = full ? unit : unit * top / (219 * one), black = full ? 0 : -16.0 / 219;
    const double tone = full ? unit : unit * top / (224 * one), even = -128.0 * one / top * (full ? 1 : top / (224 * one));
    // Rows for what a unit of luma and of either chroma adds, then what is there without them.
    const double rows[3][3] = {{1, 0, 2 * (1 - red)}, {1, -2 * blue * (1 - blue) / green, -2 * red * (1 - red) / green}, {1, 2 * (1 - blue), 0}};
    const double back[3][3] = {{red, green, blue}, {-red / (2 * (1 - blue)), -green / (2 * (1 - blue)), 0.5}, {0.5, -green / (2 * (1 - red)), -blue / (2 * (1 - red))}};
    for (int i = 0; i < 3; ++i) {
        out.to_rgb[i][0] = float(rows[i][0] * grey);
        out.to_rgb[i][1] = float(rows[i][1] * tone);
        out.to_rgb[i][2] = float(rows[i][2] * tone);
        out.to_rgb[i][3] = float(rows[i][0] * black + (rows[i][1] + rows[i][2]) * even);
        const double by = i ? tone : grey;
        for (int k = 0; k < 3; ++k) out.to_yuv[i][k] = float(back[i][k] / by);
        out.to_yuv[i][3] = float(-(i ? even : black) / by);
    }
}

struct Lock {
    AVD3D11VADeviceContext *ctx;
    explicit Lock(AVD3D11VADeviceContext *c) : ctx(c) { ctx->lock(ctx->lock_ctx); }
    ~Lock() { ctx->unlock(ctx->lock_ctx); }
};
}

struct PcvrInsv::Gpu {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> pixel[2], strips;
    ComPtr<ID3D11SamplerState> samplers[2];
    ComPtr<ID3D11Texture2D> strip, strip_read, table;
    ComPtr<ID3D11RenderTargetView> strip_target;
    ComPtr<ID3D11ShaderResourceView> table_view;
    bool looking = false, meets = false;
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
        looking = meets = false;
        av_buffer_unref(&frames);
        const auto compile = [](const char *entry, const char *model, ComPtr<ID3DBlob> &code) {
            ComPtr<ID3DBlob> errors;
            const bool ok = SUCCEEDED(D3DCompile(SHADER, strlen(SHADER), "insv", nullptr, nullptr, entry, model,
                D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &code, &errors));
            if (!ok) fprintf(stderr, "PCVR lens shader: %s\n", errors ? static_cast<const char *>(errors->GetBufferPointer()) : "unavailable");
            return ok;
        };
        ComPtr<ID3DBlob> corners, planes[3];
        if (!compile("corners", "vs_5_0", corners) || !compile("draw_luma", "ps_5_0", planes[0]) || !compile("draw_chroma", "ps_5_0", planes[1]) ||
                !compile("draw_strip", "ps_5_0", planes[2])) return false;
        D3D11_SAMPLER_DESC sampling{};
        sampling.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        sampling.AddressU = sampling.AddressV = sampling.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        D3D11_BUFFER_DESC buffer{};
        buffer.ByteWidth = sizeof(Constants);
        buffer.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        if (FAILED(on->CreateVertexShader(corners->GetBufferPointer(), corners->GetBufferSize(), nullptr, vertex.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateSamplerState(&sampling, samplers[0].ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateBuffer(&buffer, nullptr, constants.ReleaseAndGetAddressOf()))) return false;
        sampling.AddressU = D3D11_TEXTURE_ADDRESS_WRAP;
        D3D11_TEXTURE2D_DESC seen{};
        seen.Width = SeamFinder::kColumns;
        seen.Height = SeamFinder::kRows * 2;
        seen.MipLevels = seen.ArraySize = seen.SampleDesc.Count = 1;
        seen.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        seen.BindFlags = D3D11_BIND_RENDER_TARGET;
        D3D11_TEXTURE2D_DESC read = seen, rows = seen;
        read.Usage = D3D11_USAGE_STAGING;
        read.BindFlags = 0;
        read.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        rows.Height = 2;
        rows.Format = DXGI_FORMAT_R32G32B32A32_FLOAT;
        rows.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(on->CreateSamplerState(&sampling, samplers[1].ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateTexture2D(&seen, nullptr, strip.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateRenderTargetView(strip.Get(), nullptr, strip_target.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateTexture2D(&read, nullptr, strip_read.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateTexture2D(&rows, nullptr, table.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreateShaderResourceView(table.Get(), nullptr, table_view.ReleaseAndGetAddressOf())) ||
                FAILED(on->CreatePixelShader(planes[2]->GetBufferPointer(), planes[2]->GetBufferSize(), nullptr, strips.ReleaseAndGetAddressOf()))) return false;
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

    // What both passes read. The context is the decoder's own: everything is set anew each time.
    void begin(ID3D11DeviceContext *context, const Constants &values, ID3D11ShaderResourceView *const views[5]) {
        context->UpdateSubresource(constants.Get(), 0, nullptr, &values, 0, 0);
        context->ClearState();
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        context->VSSetShader(vertex.Get(), nullptr, 0);
        context->PSSetConstantBuffers(0, 1, constants.GetAddressOf());
        context->PSSetShaderResources(0, 5, views);
        ID3D11SamplerState *both[2] = {samplers[0].Get(), samplers[1].Get()};
        context->PSSetSamplers(0, 2, both);
    }

    // Starts reading back what both lenses see around the seam.
    void look(ID3D11DeviceContext *context, const Constants &values, ID3D11ShaderResourceView *const views[5]) {
        ID3D11ShaderResourceView *const lenses[5] = {views[0], views[1], views[2], views[3], nullptr};
        begin(context, values, lenses);
        const D3D11_VIEWPORT all{0, 0, float(SeamFinder::kColumns), float(SeamFinder::kRows * 2), 0, 1};
        context->PSSetShader(strips.Get(), nullptr, 0);
        context->RSSetViewports(1, &all);
        context->OMSetRenderTargets(1, strip_target.GetAddressOf(), nullptr);
        context->Draw(3, 0);
        context->ClearState();
        context->CopyResource(strip_read.Get(), strip.Get());
        context->Flush();
        looking = true;
    }

    // The strips started last, once the graphics card has them. [wait]: now.
    bool looked(ID3D11DeviceContext *context, std::vector<uint8_t> &out, bool wait) {
        if (!looking) return false;
        D3D11_MAPPED_SUBRESOURCE mapped{};
        const HRESULT got = context->Map(strip_read.Get(), 0, D3D11_MAP_READ, wait ? 0 : D3D11_MAP_FLAG_DO_NOT_WAIT, &mapped);
        if (got == DXGI_ERROR_WAS_STILL_DRAWING) return false;
        looking = false;
        if (FAILED(got)) return false;
        constexpr size_t row = SeamFinder::kColumns * 4;
        out.resize(SeamFinder::kStrip);
        for (int y = 0; y < SeamFinder::kRows * 2; ++y) memcpy(out.data() + y * row, static_cast<const uint8_t *>(mapped.pData) + size_t(y) * mapped.RowPitch, row);
        context->Unmap(strip_read.Get(), 0);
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
bool PcvrInsv::can_steady() const { return level; }
void PcvrInsv::note(const AVPacket *packet, const AVStream *stream) {
    if (!film->live.follows() || packet->pts == AV_NOPTS_VALUE || packet->size <= 0) return;
    const int64_t from = stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time;
    film->live.add(&film->file, av_rescale_q(packet->pts - from, stream->time_base, AV_TIME_BASE_Q), packet->data, size_t(packet->size));
}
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
    // DJI: the calibration is in the first of the notes that go with the frames.
    for (unsigned i = 0; b && i < format->nb_streams && made->note_track < 0; ++i)
        if (format->streams[i]->codecpar->codec_tag == MKTAG('d', 'j', 'm', 'd') && avformat_index_get_entry(format->streams[i], 0)) made->note_track = int(i);
    if (made->note_track >= 0) {
        const auto *entry = avformat_index_get_entry(format->streams[made->note_track], 0);
        std::vector<uint8_t> first(size_t(std::clamp(int(entry->size), 0, 1 << 20)));
        if (!read(entry->pos, first.data(), first.size()) || !parse_osv(first.data(), first.size(), a->width, &made->film->file, &made->film->live.motion, &why))
            return refuse("calibration");
    } else if (!parse(size, read, &made->film->file, &why)) return refuse("calibration");
    made->level = !made->film->file.attitude.empty();
    // The 5.7K cameras write the first lens on the left. The preview of one with two tracks has it on the right.
    if (wide) made->half = made->film->file.two_tracks ? 1 : 0;
    made->side = wide ? a->width / 2 : a->width;
    for (int i = 0; i < 2; ++i) made->film->lens[i] = lens_numbers(made->film->file, i);
    const char *seam = std::getenv("THRU3D_PCVR_INSV_SEAM"); // 0: both cut at 90 degrees, to compare
    if (!seam || *seam != '0') made->film->seam = std::make_unique<SeamWorker>(stick_direction(made->film->file));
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
    if (!out) return give_up();
    auto *context = hw->device_context;
    Constants values{};
    ID3D11ShaderResourceView *views[5] = {};
    DXGI_FORMAT format = DXGI_FORMAT_UNKNOWN;
    std::vector<uint8_t> strips;
    bool fresh = false;
    Film &seen = *film;
    {
        Lock guard(hw);
        if (!gpu->build(hw->device)) return give_up();
        const Matrix view = steady ? film->live.view(film->file, pts_us) : Matrix{};
        for (int i = 0; i < 9; ++i) values.view[i / 3][i % 3] = float(view.m[i]);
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
                {float(sources[n]->width) / copy.sized.Width, float(sources[n]->height) / copy.sized.Height, lens.xi, lens.by_angle}};
            memcpy(values.shape[n], rows[0], 16); memcpy(values.k[n], rows[1], 16); memcpy(values.part[n], rows[2], 16);
            memcpy(values.inside[n], rows[3], 16); memcpy(values.area[n], rows[4], 16);
            memcpy(values.bent[n], lens.bent, 16); memcpy(values.prism[n], lens.prism, 16);
            values.fifth[n] = lens.fifth;
        }
        const bool aside = frame->chroma_location != AVCHROMA_LOC_CENTER;
        const float size[4] = {1.0f / wide, 1.0f / high, aside ? 0.5f : 0.0f, aside ? 0.5f / frame->width : 0.0f};
        memcpy(values.size, size, sizeof(size));
        colours(frame, Gpu::ten(format), values);
        const float strip[4] = {float(SeamFinder::kRows), float(SeamFinder::kRows / 2), float(SeamFinder::kStep * M_PI / 180), float(2 * M_PI / SeamFinder::kColumns)};
        memcpy(values.strip, strip, sizeof(strip));
        // The strips are taken some 15 times a second; the table follows a frame or two behind. After a seek the
        // picture waits for its own, or it would be seen moving into place.
        if (seen.seam) {
            if (gpu->looked(context, strips, false)) seen.seam->give(std::move(strips), seen.looked_since, seen.looked_fresh);
            const int64_t since = seen.looked_us == INT64_MIN ? -1 : pts_us - seen.looked_us;
            fresh = since < 0 || since > 1000000;
            if (fresh || (since >= 60000 && !gpu->looking)) {
                gpu->look(context, values, views);
                seen.looked_us = pts_us;
                seen.looked_since = fresh ? 0 : since / 1e6;
                seen.looked_fresh = fresh;
                if (fresh && gpu->looked(context, strips, true)) seen.seam->give(std::move(strips), 0, true);
            }
        }
    }
    SeamTable table;
    const bool found = seen.seam && seen.seam->take(table, fresh);
    {
        Lock guard(hw);
        if (found) {
            context->UpdateSubresource(gpu->table.Get(), 0, nullptr, table.values.data(), SeamTable::kColumns * 16, 0);
            gpu->meets = true;
        }
        values.meet[0] = seen.seam && gpu->meets ? 1.0f : 0.0f;
        views[4] = gpu->table_view.Get();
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
        gpu->begin(context, values, views);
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
