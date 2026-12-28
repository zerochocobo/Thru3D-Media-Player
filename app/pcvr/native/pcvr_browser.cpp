// Pull only the off-screen window owned by the dedicated WebView2 child.
// No desktop/monitor capture, picker, border override or file output.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <roapi.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include "pcvr_io.h"
#include "pcvr_share.h"
#pragma comment(lib,"windowsapp.lib")
#pragma comment(lib,"d3d11.lib")
#pragma comment(lib,"d3dcompiler.lib")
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

// One device for every page of this browser. A new one for each address took its time, and so did
// handing OpenGL four new textures: they stay while the page keeps its size.
struct PcvrStorage::Canvas {
    Apartment apt;
    com_ptr<ID3D11Device> device;
    com_ptr<ID3D11DeviceContext> commands;
    Direct3D11::IDirect3DDevice interop{nullptr};
    std::shared_ptr<Share> joined;
    // The permission to capture the window. A busy Windows refuses it for seconds or minutes, and the window stays the
    // same through every address, tab and size, so what was given once is kept.
    GraphicsCaptureItem permit{nullptr};
    HWND permit_hwnd=nullptr;
    DWORD permit_pid=0;
    int width=0,height=0;
    std::array<com_ptr<ID3D11RenderTargetView>,4> targets;
    com_ptr<ID3D11VertexShader> corners;
    com_ptr<ID3D11PixelShader> plain,first,second;
    com_ptr<ID3D11Query> done;
    Canvas() {
        step=6;
        check_hresult(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            nullptr,0,D3D11_SDK_VERSION,device.put(),nullptr,commands.put()));
        check_hresult(CreateDirect3D11DeviceFromDXGIDevice(device.as<IDXGIDevice>().get(),
            reinterpret_cast<IInspectable**>(put_abi(interop))));
    }
    ~Canvas() { leave(); }
    void leave() {
        targets={};
        if(joined)joined->offer({},0,0);
        joined=nullptr;
    }
    // The page drawn for OpenGL, which has no use for a picture with blue first. Windows are opaque.
    void shaders() {
        if(done)return;
        static const char code[]="float4 corners(uint i:SV_VertexID):SV_Position{return float4(i==1?3:-1,i==2?-3:1,0,1);}"
            "Texture2D<float4> page;float4 plain(float4 at:SV_Position):SV_Target{return float4(page.Load(int3(at.xy,0)).rgb,1);}"
            "float4 first(float4 at:SV_Position):SV_Target{uint2 p=uint2(at.xy);"
            "return float4(p.x&255,p.y&255,(p.x>>8)*16+(p.y>>8),255)/255.0;}"
            "float4 second(float4 at:SV_Position):SV_Target{return float4(1-first(at).rgb,1);}";
        com_ptr<ID3DBlob> made;
        check_hresult(D3DCompile(code,sizeof(code)-1,"page",nullptr,nullptr,"corners","vs_5_0",0,0,made.put(),nullptr));
        check_hresult(device->CreateVertexShader(made->GetBufferPointer(),made->GetBufferSize(),nullptr,corners.put()));
        const auto pixel=[&](const char *name,com_ptr<ID3D11PixelShader> &shader) {
            made=nullptr;
            check_hresult(D3DCompile(code,sizeof(code)-1,"page",nullptr,nullptr,name,"ps_5_0",0,0,made.put(),nullptr));
            check_hresult(device->CreatePixelShader(made->GetBufferPointer(),made->GetBufferSize(),nullptr,shader.put()));
        };
        pixel("plain",plain);
        pixel("first",first);
        pixel("second",second);
        D3D11_QUERY_DESC ask{D3D11_QUERY_EVENT,0};
        check_hresult(device->CreateQuery(&ask,done.put()));
    }
    void join(const std::shared_ptr<Share> &share,int w,int h) {
        if(joined==share && width==w && height==h)return;
        leave();
        com_ptr<IDXGIAdapter> card;
        check_hresult(device.as<IDXGIDevice>()->GetAdapter(card.put()));
        DXGI_ADAPTER_DESC about{};
        check_hresult(card->GetDesc(&about));
        if(memcmp(&about.AdapterLuid,&share->card,sizeof(LUID)))throw hresult_not_implemented();
        shaders();
        std::array<Share::Slot,4> fresh;
        for(size_t i=0;i<fresh.size();i++) {
            D3D11_TEXTURE2D_DESC desc{};
            desc.Width=w;desc.Height=h;
            desc.ArraySize=desc.MipLevels=desc.SampleDesc.Count=1;
            desc.Format=DXGI_FORMAT_R8G8B8A8_UNORM;
            desc.BindFlags=D3D11_BIND_RENDER_TARGET|D3D11_BIND_SHADER_RESOURCE;
            desc.MiscFlags=D3D11_RESOURCE_MISC_SHARED;
            check_hresult(device->CreateTexture2D(&desc,nullptr,&fresh[i].surface));
            Microsoft::WRL::ComPtr<IDXGIResource> resource;
            check_hresult(fresh[i].surface.As(&resource));
            check_hresult(resource->GetSharedHandle(&fresh[i].handle));
            check_hresult(device->CreateRenderTargetView(fresh[i].surface.Get(),nullptr,targets[i].put()));
        }
        width=w;height=h;
        share->offer(fresh,w,h);
        joined=share;
    }
    void paint(ID3D11PixelShader *shader,ID3D11Texture2D *source,int index) {
        com_ptr<ID3D11ShaderResourceView> view;
        if(source)check_hresult(device->CreateShaderResourceView(source,nullptr,view.put()));
        ID3D11ShaderResourceView *input=view.get();
        ID3D11RenderTargetView *output=targets[index].get();
        const D3D11_VIEWPORT whole{0,0,float(width),float(height),0,1};
        commands->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        commands->VSSetShader(corners.get(),nullptr,0);
        commands->PSSetShader(shader,nullptr,0);
        commands->PSSetShaderResources(0,1,&input);
        commands->RSSetViewports(1,&whole);
        commands->OMSetRenderTargets(1,&output,nullptr);
        commands->Draw(3,0);
        commands->ClearState();
        commands->End(done.get());
        commands->Flush();
        // This thread has nothing else to do, and OpenGL then needs no wait of its own.
        BOOL ready=FALSE;
        for(int i=0;;i++) {
            const HRESULT state=commands->GetData(done.get(),&ready,sizeof(ready),0);
            check_hresult(state);
            if(state==S_OK)return;
            if(i>500)throw hresult_error(E_FAIL);
            Sleep(i<3?0:1);
        }
    }
    bool proven() {
        const int stage=joined->tried();
        if(stage==0 || stage==2) {
            paint(stage ? second.get() : first.get(),nullptr,0);
            joined->drawn(stage+1);
        }
        return stage==4;
    }
};

struct PcvrStorage::Capture {
    std::shared_ptr<Canvas> canvas;
    HWND hwnd;
    DWORD pid;
    int width,height;
    int64_t epoch;
    com_ptr<ID3D11Texture2D> readback;
    Direct3D11CaptureFramePool pool{nullptr};
    GraphicsCaptureSession session{nullptr};
    bool shared=false; // has given at least one picture to OpenGL
    bool painted=false; // any picture at all
    Capture(std::shared_ptr<Canvas> with,const std::shared_ptr<Share> &share,HWND window,DWORD child,int w,int h,int64_t tag)
        :canvas(with),hwnd(window),pid(child),width(w),height(h),epoch(tag) {
        step=3;
        if (!GraphicsCaptureSession::IsSupported()) throw hresult_not_implemented();
        step=4;
        if(!canvas->permit || canvas->permit_hwnd!=hwnd || canvas->permit_pid!=pid) {
            auto factory=get_activation_factory<GraphicsCaptureItem,IGraphicsCaptureItemInterop>();
            GraphicsCaptureItem fresh{nullptr};
            check_hresult(factory->CreateForWindow(hwnd,guid_of<GraphicsCaptureItem>(),put_abi(fresh)));
            canvas->permit=fresh;
            canvas->permit_hwnd=hwnd;
            canvas->permit_pid=pid;
        }
        const GraphicsCaptureItem item=canvas->permit;
        step=5;
        // An occluded WebView may not have a compositor size until the
        // first frame. Use the validated client size to allocate the pool.
        winrt::Windows::Graphics::SizeInt32 size{w,h};
        if (!web_window(hwnd,pid,w,h)) throw hresult_invalid_argument();
        step=6;
        // Before the first picture: with the pool full, Windows drops the pictures that come meanwhile,
        // and the last one of a page that then comes to rest would be missing.
        if(share && !share->unable) {
            try { canvas->join(share,w,h); } catch(...) { share->unable=true; }
        }
        if(!share || share->unable)canvas->leave();
        step=7;
        pool=Direct3D11CaptureFramePool::CreateFreeThreaded(canvas->interop,DirectXPixelFormat::B8G8R8A8UIntNormalized,2,size);
        session=pool.CreateCaptureSession(item);
        step=8;
        session.StartCapture();
    }
    ~Capture(){
        try { if(session) session.Close(); } catch(...) {}
        try { if(pool) pool.Close(); } catch(...) {}
        if(!painted)canvas->permit=nullptr; // it may have gone bad: ask anew
    }
    PackedByteArray next(bool sharing) {
        step=9;
        const auto share=canvas->joined;
        auto &device=canvas->device;
        auto &commands=canvas->commands;
        bool stays=false;
        if(share && share->unable) {
            // OpenGL could not take the last picture, and a page at rest sends no other. Start over with pixels.
            if(shared) throw hresult_error(E_FAIL);
            canvas->leave();
        } else if(share && GetTickCount64()>=share->rest) {
            try { stays=canvas->proven() && sharing; } catch(...) { share->strike(); }
        }
        if(stays && !share->room()) return {};
        auto frame=pool.TryGetNextFrame();
        if (!frame) return {};
        if (auto latest=pool.TryGetNextFrame()) {frame.Close();frame=latest;}
        painted=true;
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
        const int index=stays ? share->begin() : -1;
        if(index>=0) {
            try { canvas->paint(canvas->plain.get(),source.get(),index); }
            catch(...) {
                share->finish(index,false);
                share->strike();
                throw;
            }
            frame.Close();
            shared=true;
            PackedByteArray ticket;
            ticket.resize(10);
            ticket.fill(0);
            ticket.encode_s64(2,share->finish(index,true));
            return ticket;
        }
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
    if(!window) {
        capture.reset();
        if(child<0)canvas.reset(); // no page for a while: give the memory back
        return {};
    }
    try {
        step=1;
        if(child<=0 || child>UINT32_MAX || w<120 || h<120 || w>3200 || h>3200 || w*h>3600000 ||
           !web_window(hwnd,DWORD(child),w,h)) throw hresult_invalid_argument();
        if(!capture || hwnd!=capture->hwnd || child!=capture->pid || epoch!=capture->epoch ||
                w!=capture->width || h!=capture->height) {
            capture.reset();
            step=2;
            if(!canvas)canvas=std::make_shared<Canvas>();
            capture=std::make_shared<Capture>(canvas,share,hwnd,DWORD(child),w,h,epoch);
        }
        return capture->next(sharing);
    } catch(...) {
        capture.reset();
        if(step>=6 && step<12)canvas.reset(); // the device itself may be at fault
        PackedByteArray failed;
        failed.push_back(uint8_t(step));
        return failed;
    }
}
