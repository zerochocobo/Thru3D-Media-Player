// Pull only the off-screen window owned by the dedicated WebView2 child.
// No desktop/monitor capture, picker, border override or file output.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <roapi.h>
#include <d3d11.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include "pcvr_io.h"
#pragma comment(lib,"windowsapp.lib")
#pragma comment(lib,"d3d11.lib")
using namespace winrt;
using namespace winrt::Windows::Graphics::Capture;
using namespace winrt::Windows::Graphics::DirectX;
using godot::PackedByteArray;

namespace {
thread_local int step;
struct Apartment {
    HRESULT initialized = RoInitialize(RO_INIT_MULTITHREADED);
    Apartment() { if (initialized!=RPC_E_CHANGED_MODE) check_hresult(initialized); }
    ~Apartment() { if (SUCCEEDED(initialized)) RoUninitialize(); }
};
bool web_window(HWND hwnd,DWORD pid,int w,int h) {
    DWORD owner=0;
    RECT area{};
    step=12;
    if (!pid || !hwnd || GetAncestor(hwnd,GA_ROOT)!=hwnd) return false;
    step=13;
    if (!GetWindowThreadProcessId(hwnd,&owner) || owner!=pid) return false;
    step=14;
    if (!GetClientRect(hwnd,&area) || area.right!=w || area.bottom!=h) return false;
    step=15;
    if (MonitorFromWindow(hwnd,MONITOR_DEFAULTTONULL)!=nullptr) return false;
    step=16;
    // Only the embedded browser sets this marker. Login and system browsers do not.
    return GetPropW(hwnd,L"Thru3D.VRBrowser.Surface")==reinterpret_cast<HANDLE>(uintptr_t(pid));
}
}

struct PcvrStorage::Capture {
    Apartment apt;
    HWND hwnd;
    DWORD pid;
    int width,height;
    int64_t epoch;
    com_ptr<ID3D11Device> device;
    com_ptr<ID3D11DeviceContext> commands;
    com_ptr<ID3D11Texture2D> readback;
    Direct3D11CaptureFramePool pool{nullptr};
    GraphicsCaptureSession session{nullptr};
    Capture(HWND window,DWORD child,int w,int h,int64_t tag)
        :hwnd(window),pid(child),width(w),height(h),epoch(tag) {
        step=3;
        if (!GraphicsCaptureSession::IsSupported()) throw hresult_not_implemented();
        auto factory=get_activation_factory<GraphicsCaptureItem,IGraphicsCaptureItemInterop>();
        GraphicsCaptureItem item{nullptr};
        step=4;
        check_hresult(factory->CreateForWindow(hwnd,guid_of<GraphicsCaptureItem>(),put_abi(item)));
        step=5;
        // An occluded WebView may not have a compositor size until the
        // first frame. Use the validated client size to allocate the pool.
        winrt::Windows::Graphics::SizeInt32 size{w,h};
        if (!web_window(hwnd,pid,w,h)) throw hresult_invalid_argument();
        step=6;
        check_hresult(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            nullptr,0,D3D11_SDK_VERSION,device.put(),nullptr,commands.put()));
        Direct3D11::IDirect3DDevice interop{nullptr};
        check_hresult(CreateDirect3D11DeviceFromDXGIDevice(device.as<IDXGIDevice>().get(),
            reinterpret_cast<IInspectable**>(put_abi(interop))));
        step=7;
        pool=Direct3D11CaptureFramePool::CreateFreeThreaded(interop,DirectXPixelFormat::B8G8R8A8UIntNormalized,2,size);
        session=pool.CreateCaptureSession(item);
        step=8;
        session.StartCapture();
    }
    ~Capture(){
        try { if(session) session.Close(); } catch(...) {}
        try { if(pool) pool.Close(); } catch(...) {}
    }
    PackedByteArray next() {
        step=9;
        auto frame=pool.TryGetNextFrame();
        if (!frame) return {};
        if (auto latest=pool.TryGetNextFrame()) {frame.Close();frame=latest;}
        auto size=frame.ContentSize();
        if(size.Width!=width || size.Height!=height) {
            PackedByteArray mismatch;
            mismatch.resize(9);
            mismatch.set(0,9);
            mismatch.encode_s32(1,size.Width);
            mismatch.encode_s32(5,size.Height);
            return mismatch;
        }
        step=10;
        auto access=frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
        com_ptr<ID3D11Texture2D> source;
        check_hresult(access->GetInterface(__uuidof(ID3D11Texture2D),source.put_void()));
        D3D11_TEXTURE2D_DESC desc{};
        source->GetDesc(&desc);
        if (desc.Width!=unsigned(width) || desc.Height!=unsigned(height) || desc.Format!=DXGI_FORMAT_B8G8R8A8_UNORM)
            throw hresult_invalid_argument();
        if(!readback) {
            desc.Usage=D3D11_USAGE_STAGING;
            desc.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
            desc.BindFlags=desc.MiscFlags=0;
            check_hresult(device->CreateTexture2D(&desc,nullptr,readback.put()));
        }
        step=11;
        PackedByteArray pixels;
        if (pixels.resize(width*height*4)!=godot::OK) throw std::bad_alloc();
        auto dest=reinterpret_cast<uint32_t*>(pixels.ptrw());
        commands->CopyResource(readback.get(),source.get());
        D3D11_MAPPED_SUBRESOURCE data{};
        check_hresult(commands->Map(readback.get(),0,D3D11_MAP_READ,0,&data));
        for(int y=0;y<height;y++) {
            auto row=reinterpret_cast<const uint32_t*>(static_cast<const uint8_t*>(data.pData)+data.RowPitch*y);
            for(int x=0;x<width;x++) {
                uint32_t p=row[x];
                dest[x]=0xff000000u|(p&0xff00u)|((p&0xffu)<<16)|((p>>16)&0xffu);
            }
            dest+=width;
        }
        commands->Unmap(readback.get(),0);
        frame.Close();
        return pixels;
    }
};

PackedByteArray PcvrStorage::browser_pixels(int64_t window,int64_t child,int w,int h,int64_t epoch) {
    HWND hwnd=reinterpret_cast<HWND>(window);
    if(!window){ capture.reset(); return {}; }
    try {
        step=1;
        if(child<=0 || child>UINT32_MAX || w<120 || h<120 || w>3200 || h>3200 || w*h>3600000 ||
           !web_window(hwnd,DWORD(child),w,h)) throw hresult_invalid_argument();
        if(!capture || hwnd!=capture->hwnd || child!=capture->pid || epoch!=capture->epoch ||
                w!=capture->width || h!=capture->height) {
            capture.reset();
            step=2;
            capture=std::make_shared<Capture>(hwnd,DWORD(child),w,h,epoch);
        }
        return capture->next();
    } catch(...) {
        capture.reset();
        PackedByteArray failed;
        failed.push_back(uint8_t(step));
        return failed;
    }
}
