// Pictures Windows and Godot cannot open or play by themselves: moving GIF, WebP, APNG and AVIF, camera RAW,
// HEIC with both eyes of a spatial photo, Insta360 photos of both lenses, and stills beyond the texture limit, shrunk or packed for the graphics
// card at their own size. Uses the headset's own decoders.
// A private process, like the model workers: it never receives names or addresses, and a damaged file cannot
// take the player down.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <atomic>
#include <cmath>
#include <cstring>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
#include <webp/decode.h>
#include "image_core.h"
#include "heif.h"
#include "bc7.h"
// The Windows SDK defines near as an empty macro. The shared seam code uses it as a pixel offset.
#undef near
#include "insv_jpeg.h"
#include "../inference/pipe.h"

namespace thru::pc { void use(const uint8_t* data, size_t size); }
namespace thru::image { void orient_frame(Frame& frame, int orientation); }
using Bytes = std::vector<uint8_t>;
using Microsoft::WRL::ComPtr;
using thru::image::Frame;
static const uint64_t WORKING = 1536ull * 1024 * 1024, OUTPUT = 128ull * 1024 * 1024;
static std::atomic<uint64_t> deadline{0};

static void require(bool valid) { if (!valid) throw std::runtime_error("PHOTO_FORMAT_UNSUPPORTED"); }
static void ok(HRESULT result) {
    if (result == E_OUTOFMEMORY || result == WINCODEC_ERR_OUTOFMEMORY) throw std::bad_alloc();
    require(SUCCEEDED(result));
}

static Frame webp(const Bytes& data, size_t at, int width, int height) {
    WebPDecoderConfig config;
    require(WebPInitDecoderConfig(&config));
    Frame out;
    out.width = width; out.height = height;
    out.rgba.resize(size_t(width) * height * 4);
    config.options.use_scaling = 1;
    config.options.scaled_width = width; config.options.scaled_height = height;
    config.options.use_threads = 1;
    config.output.colorspace = MODE_RGBA;
    config.output.is_external_memory = 1;
    config.output.u.RGBA = {out.rgba.data(), width * 4, out.rgba.size()};
    require(WebPDecode(data.data() + at, data.size() - at, &config) == VP8_STATUS_OK);
    return out;
}

/** One still, no larger than the asked edge and area. Turning it upright is left to the player.
 * With [packed], as BC7 with its smaller levels, read a band at a time. Only a WebP has all its pixels at once. */
static Frame fit(const Bytes& data, size_t at, uint32_t edge, uint32_t area, bool packed = false) {
    require(edge >= 64 && edge <= 16384 && area >= 4096 && area <= (packed ? 16384u * 16384u : 8192u * 8192u) && data.size() > at + 16);
    auto size = [&](UINT w, UINT h) {
        require(w && h && w <= 65535 && h <= 65535);
        const double ratio = std::min({1., double(edge) / std::max(w, h), std::sqrt(double(area) / w / h)});
        return std::pair<int,int>{std::max(1, int(w * ratio)), std::max(1, int(h * ratio))};
    };
    int w = 0, h = 0;
    if (WebPGetInfo(data.data() + at, data.size() - at, &w, &h)) {
        auto target = size(w, h);
        Frame whole = webp(data, at, target.first, target.second);
        if (!packed) return whole;
        Frame out;
        out.width = whole.width; out.height = whole.height;
        out.rgba = thru::pc::bc7::picture(out.width, out.height, [&](int y, int rows, uint8_t* to) {
            std::memcpy(to, whole.rgba.data() + size_t(y) * whole.width * 4, size_t(rows) * whole.width * 4);
        });
        return out;
    }
    ComPtr<IWICImagingFactory> factory;
    ok(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)));
    ComPtr<IWICStream> stream;
    ok(factory->CreateStream(&stream));
    ok(stream->InitializeFromMemory(const_cast<BYTE*>(data.data() + at), DWORD(data.size() - at)));
    ComPtr<IWICBitmapDecoder> decoder;
    ok(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder));
    ComPtr<IWICBitmapFrameDecode> frame;
    ok(decoder->GetFrame(0, &frame));
    UINT width = 0, height = 0;
    ok(frame->GetSize(&width, &height));
    auto target = size(width, height);
    ComPtr<IWICBitmapSource> source = frame;
    if (target.first != int(width) || target.second != int(height)) {
        ComPtr<IWICBitmapScaler> scaler;
        ok(factory->CreateBitmapScaler(&scaler));
        ok(scaler->Initialize(frame.Get(), target.first, target.second, WICBitmapInterpolationModeFant));
        source = scaler;
    }
    ComPtr<IWICFormatConverter> converter;
    ok(factory->CreateFormatConverter(&converter));
    ok(converter->Initialize(source.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom));
    Frame out;
    out.width = target.first; out.height = target.second;
    if (packed) {
        out.rgba = thru::pc::bc7::picture(out.width, out.height, [&](int y, int rows, uint8_t* to) {
            const WICRect part{0, y, out.width, rows};
            ok(converter->CopyPixels(&part, out.width * 4, UINT(size_t(out.width) * rows * 4), to));
        });
        return out;
    }
    out.rgba.resize(size_t(out.width) * out.height * 4);
    ok(converter->CopyPixels(nullptr, out.width * 4, UINT(out.rgba.size()), out.rgba.data()));
    return out;
}

int wmain() {
    HANDLE input = GetStdHandle(STD_INPUT_HANDLE), output = GetStdHandle(STD_OUTPUT_HANDLE), pipe;
    if (!DuplicateHandle(GetCurrentProcess(), output, GetCurrentProcess(), &pipe, 0, FALSE, DUPLICATE_SAME_ACCESS)) return 1;
    FILE* sink = nullptr;
    freopen_s(&sink, "NUL", "w", stdout);
    freopen_s(&sink, "NUL", "w", stderr);
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32 | LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
    if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return 1;
    // The player may be waiting on this pipe, or gone. No picture is worth more than this.
    std::thread([] { for (;;) { Sleep(500); const auto limit = deadline.load(); if (limit && GetTickCount64() > limit) TerminateProcess(GetCurrentProcess(), 4); } }).detach();
    enum { OPEN = 1, NEXT = 2, RESET = 3, FIT = 4, HEIF = 5, PACK = 6, INSV = 7 };
    Bytes source;
    std::unique_ptr<thru::image::Decoder> decoder;
    for (;;) {
        uint32_t header[2], reply[2] = {0, 1};
        if (!transfer(input, header, sizeof(header), false)) break;
        deadline = GetTickCount64() + (header[1] == PACK ? 240000 : 60000);
        Bytes body;
        Frame frame;
        int32_t shape[4] = {}, told = 0;
        bool picture = false;
        try {
            if (header[0] > 512u * 1024 * 1024 + 8 || header[1] < OPEN || header[1] > INSV) return 3;
            Bytes request(header[0]);
            if (!transfer(input, request.data(), header[0], false)) break;
            uint32_t params[2] = {};
            if (header[1] == OPEN || header[1] == FIT || header[1] == HEIF || header[1] == PACK || header[1] == INSV) {
                require(request.size() > sizeof(params));
                std::memcpy(params, request.data(), sizeof(params));
            }
            if (header[1] == OPEN) {
                decoder.reset();
                source = std::move(request);
                thru::pc::use(source.data() + sizeof(params), source.size() - sizeof(params));
                decoder = thru::image::open("", int(params[0]), false, {}, WORKING, OUTPUT);
                const auto& info = decoder->info;
                const int64_t fields[] = {int64_t(info.kind), info.width, info.height, info.frames, info.plays};
                body.resize(sizeof(fields));
                std::memcpy(body.data(), fields, sizeof(fields));
            } else if (header[1] == FIT) {
                frame = fit(request, sizeof(params), params[0], params[1]);
                picture = true;
            } else if (header[1] == PACK) {
                // Beside a film or a room this is the least urgent work there is.
                SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
                SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS);
                frame = fit(request, sizeof(params), params[0], params[1], true);
                told = thru::pc::bc7::levels(frame.width, frame.height);
                picture = true;
            } else if (header[1] == INSV) {
                body = thru::image::insv_panorama(request.data() + sizeof(params), request.size() - sizeof(params), int(params[0]), WORKING, {});
            } else if (header[1] == HEIF) {
                const thru::pc::Heif file(request.data() + sizeof(params), request.size() - sizeof(params));
                const bool both = params[1] != 0;
                frame = file.picture(both, params[0], 8192u * 8192u);
                const auto [w, h] = file.eye(); // as the camera made it, whatever size was asked for
                told = int32_t(uint32_t(std::min(h, 65535)) << 16 | uint32_t(std::min(w, 32767)) << 1 | uint32_t(both && file.stereo));
                shape[3] = int32_t(uint32_t(std::lround(file.view * 100)) << 16 | uint16_t(int16_t(std::lround(file.disparity * 10000))));
                picture = true;
            } else {
                require(decoder != nullptr);
                if (header[1] == RESET) decoder->reset();
                else if (decoder->next(frame, {})) {
                    if (decoder->info.kind == thru::image::Kind::Raw) thru::image::orient_frame(frame, decoder->info.orientation);
                    picture = true;
                }
            }
            if (picture) {
                shape[0] = frame.width; shape[1] = frame.height;
                shape[2] = told ? told : int32_t(std::min<int64_t>(frame.duration_us, INT32_MAX));
                reply[0] = uint32_t(sizeof(shape) + frame.rgba.size());
            } else reply[0] = uint32_t(body.size());
        } catch (const std::bad_alloc&) {
            reply[0] = 0; reply[1] = 2; picture = false; body.clear();
        } catch (const std::exception& failure) {
            reply[0] = 0; reply[1] = std::strcmp(failure.what(), "PHOTO_OUT_OF_MEMORY") ? 3 : 2; picture = false; body.clear();
        }
        deadline = 0;
        if (!transfer(pipe, reply, sizeof(reply), true)) break;
        if (picture ? !transfer(pipe, shape, sizeof(shape), true) || !transfer(pipe, frame.rgba.data(), DWORD(frame.rgba.size()), true)
                    : !transfer(pipe, body.data(), DWORD(body.size()), true)) break;
    }
    decoder.reset();
    ExitProcess(0); // the watchdog is still sleeping
}
