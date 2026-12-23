// One PDF, drawn by Windows' own renderer in a process of its own. The player asks over
// private pipes: a length and JSON each way, and a page's JPEG straight after its reply.
// The document is read in pieces as pages need them. Nothing is written to disk, and
// neither the address nor its headers are ever printed.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winhttp.h>
#include <shlwapi.h>
#include <shcore.h>
#include <wincodec.h>
#include <d2d1_1.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <windows.data.pdf.interop.h>
#include <windows.storage.streams.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <list>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>
#include "../inference/pipe.h"
#include "source.h"

namespace pdf = winrt::Windows::Data::Pdf;
namespace js = winrt::Windows::Data::Json;
namespace streams = winrt::Windows::Storage::Streams;

class Reader : public IStream {
    std::atomic<ULONG> count{1};
    std::shared_ptr<Source> source;
    int64_t cursor = 0;
public:
    explicit Reader(std::shared_ptr<Source> from, int64_t at = 0) : source(std::move(from)), cursor(at) {}
    HRESULT __stdcall QueryInterface(REFIID id, void **out) override {
        if (id != __uuidof(IUnknown) && id != __uuidof(ISequentialStream) && id != __uuidof(IStream)) { *out = nullptr; return E_NOINTERFACE; }
        *out = this; AddRef(); return S_OK;
    }
    ULONG __stdcall AddRef() override { return ++count; }
    ULONG __stdcall Release() override { const ULONG left = --count; if (!left) delete this; return left; }
    HRESULT __stdcall Read(void *to, ULONG wanted, ULONG *got) override {
        const auto part = ULONG(std::min<int64_t>(wanted, std::max<int64_t>(0, source->size - cursor)));
        if (got) *got = 0;
        if (part && !source->read(cursor, static_cast<uint8_t *>(to), part)) return STG_E_READFAULT;
        cursor += part;
        if (got) *got = part;
        return part == wanted ? S_OK : S_FALSE;
    }
    HRESULT __stdcall Seek(LARGE_INTEGER move, DWORD whence, ULARGE_INTEGER *now) override {
        const int64_t base = whence == STREAM_SEEK_SET ? 0 : whence == STREAM_SEEK_CUR ? cursor : whence == STREAM_SEEK_END ? source->size : -1;
        if (base < 0 || move.QuadPart < -base) return STG_E_INVALIDFUNCTION;
        cursor = base + move.QuadPart;
        if (now) now->QuadPart = uint64_t(cursor);
        return S_OK;
    }
    HRESULT __stdcall Stat(STATSTG *info, DWORD) override {
        *info = {};
        info->type = STGTY_STREAM;
        info->cbSize.QuadPart = uint64_t(source->size);
        info->grfMode = STGM_READ;
        return S_OK;
    }
    HRESULT __stdcall Clone(IStream **out) override { *out = new Reader(source, cursor); return S_OK; }
    HRESULT __stdcall Write(const void *, ULONG, ULONG *) override { return STG_E_ACCESSDENIED; }
    HRESULT __stdcall SetSize(ULARGE_INTEGER) override { return STG_E_ACCESSDENIED; }
    HRESULT __stdcall CopyTo(IStream *, ULARGE_INTEGER, ULARGE_INTEGER *, ULARGE_INTEGER *) override { return E_NOTIMPL; }
    HRESULT __stdcall Commit(DWORD) override { return S_OK; }
    HRESULT __stdcall Revert() override { return E_NOTIMPL; }
    HRESULT __stdcall LockRegion(ULARGE_INTEGER, ULARGE_INTEGER, DWORD) override { return E_NOTIMPL; }
    HRESULT __stdcall UnlockRegion(ULARGE_INTEGER, ULARGE_INTEGER, DWORD) override { return E_NOTIMPL; }
};

static bool answer(const js::JsonObject &reply, const std::vector<uint8_t> &bytes = {}) {
    const HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
    auto header = winrt::to_string(reply.Stringify());
    auto length = uint32_t(header.size());
    return transfer(out, &length, 4, true) && transfer(out, header.data(), length, true) &&
           (bytes.empty() || transfer(out, const_cast<uint8_t *>(bytes.data()), DWORD(bytes.size()), true));
}

// Opening is one call to Windows, so nothing else writes to the pipe meanwhile.
static void opening(int64_t received, int64_t total) {
    js::JsonObject note;
    note.Insert(L"received", js::JsonValue::CreateNumberValue(double(std::min(received, total))));
    note.Insert(L"total", js::JsonValue::CreateNumberValue(double(total)));
    answer(note);
}

struct Document {
    std::shared_ptr<Source> source;
    pdf::PdfDocument file{nullptr};
    winrt::com_ptr<IWICImagingFactory> imaging;
    winrt::com_ptr<ID3D11Device> device;
    winrt::com_ptr<ID3D11DeviceContext> commands;
    winrt::com_ptr<ID2D1Device> painter;
    winrt::com_ptr<ID2D1DeviceContext> canvas;
    winrt::com_ptr<IPdfRendererNative> renderer;

    // The other way to draw a page follows the desktop's scaling and cuts the page off at 300 %.
    // Drawn by the processor: the graphics card belongs to the headset.
    void prepare() {
        const UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        winrt::check_hresult(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags, nullptr, 0, D3D11_SDK_VERSION,
                                               device.put(), nullptr, commands.put()));
        const auto shared = device.as<IDXGIDevice>();
        const D2D1_CREATION_PROPERTIES how{D2D1_THREADING_MODE_SINGLE_THREADED, D2D1_DEBUG_LEVEL_NONE, D2D1_DEVICE_CONTEXT_OPTIONS_NONE};
        winrt::check_hresult(D2D1CreateDevice(shared.get(), how, painter.put()));
        winrt::check_hresult(painter->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, canvas.put()));
        canvas->SetDpi(96, 96);
        winrt::check_hresult(PdfCreateRenderer(shared.get(), renderer.put()));
        winrt::check_hresult(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(imaging.put())));
    }

    void open(const js::JsonObject &q) {
        if (q.HasKey(L"file")) source = std::make_shared<Disk>(wstring(q.GetNamedString(L"file")));
        else {
            auto web = std::make_shared<Web>(wstring(q.GetNamedString(L"url")), wstring(q.GetNamedString(L"headers", L"")),
                                             wstring(q.GetNamedString(L"proxy", L"")));
            web->told = Web::now();
            web->progress = opening;
            source = web;
        }
        if (source->size <= 0) throw Failure{L"PDF_UNAVAILABLE"};
        winrt::com_ptr<IStream> raw;
        raw.attach(new Reader(source));
        streams::IRandomAccessStream stream{nullptr};
        winrt::check_hresult(CreateRandomAccessStreamOverStream(raw.get(), BSOS_DEFAULT,
            winrt::guid_of<streams::IRandomAccessStream>(), winrt::put_abi(stream)));
        try { file = pdf::PdfDocument::LoadFromStreamAsync(stream).get(); }
        catch (const winrt::hresult_error &error) {
            if (source->failed) throw Failure{L"PDF_NETWORK_UNAVAILABLE"};
            throw Failure{error.code() == HRESULT_FROM_WIN32(ERROR_WRONG_PASSWORD) ? L"PDF_PASSWORD_UNSUPPORTED" : L"PDF_UNAVAILABLE"};
        }
        if (auto web = dynamic_cast<Web *>(source.get())) web->progress = nullptr;
        if (!file.PageCount()) throw Failure{L"PDF_UNAVAILABLE"};
        if (file.PageCount() > 20000) throw Failure{L"PDF_PAGE_LIMIT"};
        if (!renderer) prepare();
    }

    std::vector<uint8_t> page(uint32_t index, uint32_t edge, uint32_t &width, uint32_t &height) {
        if (!file || index >= file.PageCount()) throw Failure{L"PDF_UNAVAILABLE"};
        edge = std::clamp<uint32_t>(edge, 256, 6144);
        source->failed = false;
        winrt::com_ptr<ID3D11Texture2D> drawn, copy;
        {
            pdf::PdfPage sheet = file.GetPage(index);
            const auto size = sheet.Size();
            if (!(size.Width > 0) || !(size.Height > 0)) throw Failure{L"PDF_UNAVAILABLE"};
            const double scale = double(edge) / std::max(size.Width, size.Height);
            width = std::max(1u, uint32_t(size.Width * scale + 0.5));
            height = std::max(1u, uint32_t(size.Height * scale + 0.5));
            D3D11_TEXTURE2D_DESC shape{width, height, 1, 1, DXGI_FORMAT_B8G8R8A8_UNORM, {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_RENDER_TARGET, 0, 0};
            winrt::check_hresult(device->CreateTexture2D(&shape, nullptr, drawn.put()));
            shape.Usage = D3D11_USAGE_STAGING;
            shape.BindFlags = 0;
            shape.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            winrt::check_hresult(device->CreateTexture2D(&shape, nullptr, copy.put()));
            winrt::com_ptr<ID2D1Bitmap1> target;
            const auto kind = D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
                                                      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE), 96, 96);
            winrt::check_hresult(canvas->CreateBitmapFromDxgiSurface(drawn.as<IDXGISurface>().get(), &kind, target.put()));
            canvas->SetTarget(target.get());
            canvas->BeginDraw();
            canvas->Clear(D2D1::ColorF(D2D1::ColorF::White));
            auto options = PdfRenderParams(D2D1::RectF(), width, height, D2D1::ColorF(D2D1::ColorF::White), TRUE);
            const HRESULT done = renderer->RenderPageToDeviceContext(winrt::get_unknown(sheet), canvas.get(), &options);
            const HRESULT ended = canvas->EndDraw();
            canvas->SetTarget(nullptr);
            sheet.Close();
            // Black boxes where the file could not be read are not a page.
            if (source->failed) throw Failure{L"PDF_NETWORK_UNAVAILABLE"};
            winrt::check_hresult(done);
            winrt::check_hresult(ended);
        }
        commands->CopyResource(copy.get(), drawn.get());
        drawn = nullptr;
        D3D11_MAPPED_SUBRESOURCE pixels{};
        winrt::check_hresult(commands->Map(copy.get(), 0, D3D11_MAP_READ, 0, &pixels));
        winrt::com_ptr<IWICBitmap> frame;
        winrt::check_hresult(imaging->CreateBitmapFromMemory(width, height, GUID_WICPixelFormat32bppBGR, pixels.RowPitch,
                                                             pixels.RowPitch * height, static_cast<BYTE *>(pixels.pData), frame.put()));
        commands->Unmap(copy.get(), 0);
        commands->ClearState();
        commands->Flush();
        painter->ClearResources(0);
        copy = nullptr;
        winrt::com_ptr<IStream> output;
        winrt::check_hresult(CreateStreamOnHGlobal(nullptr, TRUE, output.put()));
        winrt::com_ptr<IWICBitmapEncoder> encoder;
        winrt::check_hresult(imaging->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, encoder.put()));
        winrt::check_hresult(encoder->Initialize(output.get(), WICBitmapEncoderNoCache));
        winrt::com_ptr<IWICBitmapFrameEncode> target;
        winrt::com_ptr<IPropertyBag2> bag;
        winrt::check_hresult(encoder->CreateNewFrame(target.put(), bag.put()));
        // Lettering keeps its edges: full colour resolution, and little compression.
        PROPBAG2 names[2]{};
        VARIANT values[2]{};
        names[0].pstrName = const_cast<LPOLESTR>(L"ImageQuality");
        values[0].vt = VT_R4; values[0].fltVal = 0.95f;
        names[1].pstrName = const_cast<LPOLESTR>(L"JpegYCrCbSubsampling");
        values[1].vt = VT_UI1; values[1].bVal = WICJpegYCrCbSubsampling444;
        winrt::check_hresult(bag->Write(2, names, values));
        winrt::check_hresult(target->Initialize(bag.get()));
        winrt::check_hresult(target->SetSize(width, height));
        WICPixelFormatGUID format = GUID_WICPixelFormat24bppBGR;
        winrt::check_hresult(target->SetPixelFormat(&format));
        winrt::com_ptr<IWICFormatConverter> plain;
        winrt::check_hresult(imaging->CreateFormatConverter(plain.put()));
        winrt::check_hresult(plain->Initialize(frame.get(), format, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom));
        winrt::check_hresult(target->WriteSource(plain.get(), nullptr));
        winrt::check_hresult(target->Commit());
        winrt::check_hresult(encoder->Commit());
        STATSTG info{};
        winrt::check_hresult(output->Stat(&info, STATFLAG_NONAME));
        HGLOBAL memory = nullptr;
        winrt::check_hresult(GetHGlobalFromStream(output.get(), &memory));
        const auto *bytes = static_cast<const uint8_t *>(GlobalLock(memory));
        std::vector<uint8_t> result(bytes, bytes + size_t(info.cbSize.QuadPart));
        GlobalUnlock(memory);
        return result;
    }
};

static int serve();

int wmain() {
    // The player is gone or has closed the document. Nothing here needs putting away.
    TerminateProcess(GetCurrentProcess(), UINT(serve()));
}

static int serve() {
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX | SEM_NOOPENFILEERRORBOX);
    // A document is somebody else's file. The program that reads it starts nothing and loads nothing remote.
    PROCESS_MITIGATION_CHILD_PROCESS_POLICY alone{};
    alone.NoChildProcessCreation = 1;
    SetProcessMitigationPolicy(ProcessChildProcessPolicy, &alone, sizeof(alone));
    PROCESS_MITIGATION_IMAGE_LOAD_POLICY images{};
    images.NoRemoteImages = 1;
    SetProcessMitigationPolicy(ProcessImageLoadPolicy, &images, sizeof(images));
    winrt::init_apartment();
    const HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
    Document document;
    for (;;) {
        uint32_t length = 0;
        if (!transfer(in, &length, 4, false) || !length || length > 1048576) return 0;
        std::string text(length, '\0');
        if (!transfer(in, text.data(), length, false)) return 0;
        js::JsonObject reply;
        std::vector<uint8_t> bytes;
        const wchar_t *error = nullptr;
        try {
            const auto q = js::JsonObject::Parse(winrt::to_hstring(text));
            SecureZeroMemory(text.data(), text.size());
            if (q.GetNamedString(L"op") == L"open") {
                document.open(q);
                reply.Insert(L"pages", js::JsonValue::CreateNumberValue(document.file.PageCount()));
            } else {
                uint32_t width = 0, height = 0;
                // Pages drawn before the reader gets there leave the processor to the headset.
                SetPriorityClass(GetCurrentProcess(), q.GetNamedBoolean(L"ahead", false) ? BELOW_NORMAL_PRIORITY_CLASS : NORMAL_PRIORITY_CLASS);
                bytes = document.page(uint32_t(q.GetNamedNumber(L"index")), uint32_t(q.GetNamedNumber(L"edge")), width, height);
                reply.Insert(L"width", js::JsonValue::CreateNumberValue(width));
                reply.Insert(L"height", js::JsonValue::CreateNumberValue(height));
                reply.Insert(L"bytes", js::JsonValue::CreateNumberValue(double(bytes.size())));
            }
        } catch (const Failure &failure) { error = failure.code; }
        catch (const winrt::hresult_error &) { error = document.source && document.source->failed ? L"PDF_NETWORK_UNAVAILABLE" : L"PDF_UNAVAILABLE"; }
        catch (const std::exception &) { error = L"PDF_UNAVAILABLE"; }
        if (error) {
            reply = js::JsonObject();
            reply.Insert(L"error", js::JsonValue::CreateStringValue(error));
            bytes.clear();
        }
        if (document.source) document.source->rest();
        if (!answer(reply, bytes)) return 0;
    }
}
