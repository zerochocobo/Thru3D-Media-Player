#include "pcvr_gpu.h"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11_4.h>
#include <wrl/client.h>
#include <gl/GL.h>
#include <cstring>
#include <utility>
extern "C" {
#include <libavutil/frame.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
}

#pragma comment(lib, "opengl32.lib")
using Microsoft::WRL::ComPtr;
#define PCVR_DOLBY_D3D11
#include "pcvr_dolby.h"
#include "pcvr_fel.h"

namespace {
template<typename T> T proc(const char *name) {
    auto ptr = wglGetProcAddress(name);
    auto addr = reinterpret_cast<uintptr_t>(ptr);
    return addr > 3 && addr != UINTPTR_MAX ? reinterpret_cast<T>(ptr) : nullptr;
}
struct ContextLock {
    AVD3D11VADeviceContext *ctx;
    explicit ContextLock(AVD3D11VADeviceContext *c) : ctx(c) { ctx->lock(ctx->lock_ctx); }
    ~ContextLock() { ctx->unlock(ctx->lock_ctx); }
};

// Keep PQ / HLG code values through YUV conversion. The common material
// applies the selected tone curve once per eye, before colour grading.
// True: the picture went through the 709 matrix, which the pixel shader has to invert before EOTF.
bool set_colours(ID3D11VideoContext *commands, ID3D11VideoProcessorEnumerator *formats, ID3D11VideoProcessor *processor,
        const AVFrame *frame, DXGI_FORMAT format) {
    bool matrix709 = false;
    if (frame->color_trc == AVCOL_TRC_SMPTE2084 || frame->color_trc == AVCOL_TRC_ARIB_STD_B67) {
        ComPtr<ID3D11VideoContext1> cx;
        ComPtr<ID3D11VideoProcessorEnumerator1> caps;
        const auto yuv = frame->color_range == AVCOL_RANGE_JPEG ?
            DXGI_COLOR_SPACE_YCBCR_FULL_G22_LEFT_P2020 : DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P2020;
        const auto rgb = DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P2020;
        BOOL ok = FALSE;
        if (SUCCEEDED(commands->QueryInterface(IID_PPV_ARGS(&cx))) && SUCCEEDED(formats->QueryInterface(IID_PPV_ARGS(&caps))) &&
                SUCCEEDED(caps->CheckVideoProcessorFormatConversion(format, yuv, DXGI_FORMAT_R8G8B8A8_UNORM, rgb, &ok)) && ok) {
            cx->VideoProcessorSetStreamColorSpace1(processor, 0, yuv);
            cx->VideoProcessorSetOutputColorSpace1(processor, rgb);
            return false;
        }
        // Drivers that don't advertise an RGB2020 output can still blit P010.
        matrix709 = true;
    }
    D3D11_VIDEO_PROCESSOR_COLOR_SPACE cs{};
    cs.YCbCr_Matrix = matrix709 || frame->colorspace == AVCOL_SPC_BT709 ||
        (frame->colorspace == AVCOL_SPC_UNSPECIFIED && frame->width >= 1280);
    cs.Nominal_Range = frame->color_range == AVCOL_RANGE_JPEG ? 2 : 1;
    commands->VideoProcessorSetStreamColorSpace(processor, 0, &cs);
    cs.Nominal_Range = 2;
    commands->VideoProcessorSetOutputColorSpace(processor, &cs);
    return matrix709;
}
}

bool PcvrGpu::supported() {
    if (!wglGetCurrentContext()) return false;
    auto name = proc<const GLubyte *(APIENTRY *)(GLenum, GLuint)>("glGetStringi");
    GLint count = 0;
    if (!name) return false;
    glGetIntegerv(0x821D, &count); // GL_NUM_EXTENSIONS
    for (GLint i = 0; i < count; i++) {
        auto ext = reinterpret_cast<const char *>(name(GL_EXTENSIONS, i));
        if (ext && !strcmp(ext, "GL_EXT_memory_object_win32")) return true;
    }
    return false;
}

void PcvrGpu::warm_dolby() { PcvrDolbyPass::compiled(); }
void PcvrGpu::warm_fel() { PcvrFelPass::compiled(); }

// The decoder has cut a surface at its right and bottom only. What a stream hides on the left or above is still there:
// all of the other eye, where one eye of a pair was kept.
static RECT shown(const AVFrame *frame) {
    return {LONG(frame->crop_left), LONG(frame->crop_top), LONG(frame->width), LONG(frame->height)};
}

struct PcvrGpu::Impl {
    HGLRC context = wglGetCurrentContext();
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11VideoDevice> video;
    ComPtr<ID3D11VideoContext> commands;
    ComPtr<ID3D11VideoProcessorEnumerator> formats;
    ComPtr<ID3D11VideoProcessor> processor;
    ComPtr<ID3D11Texture2D> surface;
    ComPtr<ID3D11VideoProcessorOutputView> output;
    ComPtr<ID3D11Texture2D> staging;
    PcvrDolbyPass dolby;
    PcvrFelPass both;
    RECT part{}; // of the decoded surface
    int width = 0, height = 0;
    GLuint shared = 0, memory = 0;
    void (APIENTRY *destroy)(GLsizei, const GLuint *) = proc<decltype(destroy)>("glDeleteMemoryObjectsEXT");
    void (APIENTRY *copy)(GLuint,GLenum,GLint,GLint,GLint,GLint,GLuint,GLenum,GLint,GLint,GLint,GLint,
                          GLsizei,GLsizei,GLsizei) = proc<decltype(copy)>("glCopyImageSubData");
    // D3D11.4 fences share the D3D12 fence handle type with GL_EXT_semaphore_win32.
    // Order the producer and the GL copy on GPU. A GL sync object protects the
    // associated surface until its copy into the player texture completes.
    ComPtr<ID3D11DeviceContext4> dc4;
    ComPtr<ID3D11Fence> ready;
    GLuint semaphore = 0;
    uint64_t serial = 0;
    void *copied = nullptr;
    bool deferred = false;
    void (APIENTRY *remove_sem)(GLsizei,const GLuint *) = proc<decltype(remove_sem)>("glDeleteSemaphoresEXT");
    void (APIENTRY *value)(GLuint,GLenum,const uint64_t *) = proc<decltype(value)>("glSemaphoreParameterui64vEXT");
    void (APIENTRY *wait)(GLuint,GLuint,const GLuint *,GLuint,const GLuint *,const GLenum *) = proc<decltype(wait)>("glWaitSemaphoreEXT");
    void *(APIENTRY *fence)(GLenum,GLbitfield) = proc<decltype(fence)>("glFenceSync");
    GLenum (APIENTRY *poll)(void *,GLbitfield,uint64_t) = proc<decltype(poll)>("glClientWaitSync");
    void (APIENTRY *release)(void *) = proc<decltype(release)>("glDeleteSync");

    void configure_sync(AVD3D11VADeviceContext *hw) {
        char policy[16] = {};
        if (GetEnvironmentVariableA("THRU3D_PCVR_SYNC",policy,sizeof(policy)) >= sizeof(policy)) policy[0] = 0;
        deferred = fence && poll && release && strcmp(policy,"legacy") != 0;
        if (!deferred || !strcmp(policy,"gl")) return;
        auto create = proc<void (APIENTRY *)(GLsizei,GLuint *)>("glGenSemaphoresEXT");
        auto import_sem = proc<void (APIENTRY *)(GLuint,GLenum,void *)>("glImportSemaphoreWin32HandleEXT");
        if (!create || !remove_sem || !value || !wait || !import_sem) return;
        auto name = proc<const GLubyte *(APIENTRY *)(GLenum, GLuint)>("glGetStringi");
        GLint count = 0;
        glGetIntegerv(0x821D, &count);
        bool supported = false;
        for (GLint i = 0; name && i < count; ++i) {
            auto ext = reinterpret_cast<const char *>(name(GL_EXTENSIONS, i));
            if (ext && !strcmp(ext, "GL_EXT_semaphore_win32")) supported = true;
        }
        if (!supported) return;
        ComPtr<ID3D11Device5> device5;
        if (FAILED(device.As(&device5)) || FAILED(hw->device_context->QueryInterface(IID_PPV_ARGS(&dc4))) ||
                FAILED(device5->CreateFence(0, D3D11_FENCE_FLAG_SHARED, IID_PPV_ARGS(&ready)))) return;
        HANDLE handle = nullptr;
        if (FAILED(ready->CreateSharedHandle(nullptr, GENERIC_ALL, nullptr, &handle))) return;
        create(1,&semaphore);
        if (semaphore) import_sem(semaphore,0x9594,handle); // GL_HANDLE_TYPE_D3D12_FENCE_EXT
        CloseHandle(handle);
        if (glGetError()!=GL_NO_ERROR && semaphore) {
            remove_sem(1,&semaphore);
            semaphore=0;
        }
    }

    bool await_conversion() {
        if (!semaphore || FAILED(dc4->Signal(ready.Get(),++serial))) return false;
        dc4->Flush();
        const GLenum layout=0x958D; // GL_LAYOUT_GENERAL_EXT
        value(semaphore,0x9595,&serial); // GL_D3D12_FENCE_VALUE_EXT
        if (glGetError()!=GL_NO_ERROR) return false;
        wait(semaphore,0,nullptr,1,&shared,&layout);
        return glGetError()==GL_NO_ERROR;
    }

    bool available() const {
        if (!copied) return true;
        const GLenum result = poll(copied,0,0);
        return result==0x911A || result==0x911C;
    }

    bool await_reuse() {
        if (!copied) return true;
        // Wait only up to this producer's copy. A normal timeout must never
        // stall on unrelated scene draws or the next OpenXR submission.
        GLenum result = poll(copied,1,0);
        for (int i=0; result==0x911B && i<50; ++i) result=poll(copied,0,2000000);
        const bool ok = result==0x911A || result==0x911C;
        if (!ok) glFinish(); // failed GL sync, never overwrite a live surface
        release(copied);
        copied=nullptr;
        return ok;
    }

    ~Impl() {
        if (context != wglGetCurrentContext()) return;
        await_reuse();
        if (semaphore) remove_sem(1,&semaphore);
        if (shared) glDeleteTextures(1, &shared);
        if (memory) destroy(1, &memory);
    }

    const char *init(AVD3D11VADeviceContext *hw, AVFrame *frame, D3D11_TEXTURE2D_DESC source) {
        part = shown(frame);
        width = part.right - part.left;
        height = part.bottom - part.top;
        device = hw->device;
        if (FAILED(device.As(&video)) ||
                FAILED(hw->device_context->QueryInterface(IID_PPV_ARGS(&commands)))) return "video_device";
        D3D11_VIDEO_PROCESSOR_CONTENT_DESC info{};
        info.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
        info.InputWidth = source.Width;
        info.InputHeight = source.Height;
        info.InputFrameRate = {60, 1};
        info.OutputWidth = width;
        info.OutputHeight = height;
        info.OutputFrameRate = {60, 1};
        info.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
        if (FAILED(video->CreateVideoProcessorEnumerator(&info, &formats)) ||
                FAILED(video->CreateVideoProcessor(formats.Get(), 0, &processor))) return "processor";
        D3D11_TEXTURE2D_DESC desc{};
        desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        desc.Width = width;
        desc.Height = height;
        desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(device->CreateTexture2D(&desc, nullptr, &surface))) return "rgba";
        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC view{};
        view.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
        if (FAILED(video->CreateVideoProcessorOutputView(surface.Get(), formats.Get(), &view, &output))) return "view";
        commands->VideoProcessorSetStreamAutoProcessingMode(processor.Get(), 0, FALSE);
        commands->VideoProcessorSetStreamFrameFormat(processor.Get(), 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
        RECT whole = {0, 0, width, height};
        commands->VideoProcessorSetStreamSourceRect(processor.Get(), 0, TRUE, &part);
        commands->VideoProcessorSetStreamDestRect(processor.Get(), 0, TRUE, &whole);
        // GL_EXT_memory_object_win32. A KMT handle belongs to the D3D texture.
        auto create = proc<void (APIENTRY *)(GLsizei, GLuint *)>("glCreateMemoryObjectsEXT");
        auto param = proc<void (APIENTRY *)(GLuint, GLenum, const GLint *)>("glMemoryObjectParameterivEXT");
        auto import_handle = proc<void (APIENTRY *)(GLuint, uint64_t, GLenum, void *)>("glImportMemoryWin32HandleEXT");
        auto allocate = proc<void (APIENTRY *)(GLenum, GLsizei, GLenum, GLsizei, GLsizei, GLuint, uint64_t)>("glTexStorageMem2DEXT");
        if (!create || !param || !import_handle || !allocate || !destroy || !copy) return "gl_api";
        HANDLE handle = nullptr;
        ComPtr<IDXGIResource> resource;
        if (FAILED(surface.As(&resource)) || FAILED(resource->GetSharedHandle(&handle))) return "share";
        create(1, &memory);
        GLint dedicated = GL_TRUE;
        param(memory, 0x9581, &dedicated);
        import_handle(memory, 0, 0x958C, handle);
        if (glGetError() != GL_NO_ERROR) return "import";
        GLint bound;
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
        glGenTextures(1, &shared);
        glBindTexture(GL_TEXTURE_2D, shared);
        allocate(GL_TEXTURE_2D, 1, GL_RGBA8, width, height, memory, 0);
        glBindTexture(GL_TEXTURE_2D, bound);
        if (glGetError() != GL_NO_ERROR) return "allocate";
        configure_sync(hw);
        desc.MiscFlags = 0;
        desc.Width = desc.Height = 1;
        desc.Usage = D3D11_USAGE_STAGING;
        desc.BindFlags = 0;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        return SUCCEEDED(device->CreateTexture2D(&desc, nullptr, &staging)) ? nullptr : "staging";
    }
};

const char *PcvrGpu::sync_mode() const {
    if (!state || !state->deferred) return "legacy";
    return state->semaphore ? "gpu" : "gl";
}

PcvrGpu::~PcvrGpu() { delete spare; delete state; }

const char *PcvrGpu::present(AVFrame *frame, uint64_t texture) {
    if (!frame || !frame->hw_frames_ctx || !frame->data[0] || frame->format != AV_PIX_FMT_D3D11 ||
            !texture || texture > UINT32_MAX || !wglGetCurrentContext() || !glIsTexture((GLuint)texture))
        return "gl_target";
    auto frames = reinterpret_cast<AVHWFramesContext *>(frame->hw_frames_ctx->data);
    auto hw = static_cast<AVD3D11VADeviceContext *>(frames->device_ctx->hwctx);
    auto input = reinterpret_cast<ID3D11Texture2D *>(frame->data[0]);
    D3D11_TEXTURE2D_DESC desc{};
    input->GetDesc(&desc);
    reuse_us = 0;
    if (state && state->context == wglGetCurrentContext()) {
        const auto begin = pcvr_ticks();
        if (!state->available()) {
            ++busy;
            // Allocate the other slot on demand. Most streams never need it.
            // Each owns its own D3D view, timeline, GL texture and copy fence.
            if (!single && !spare) {
                ContextLock setup(hw);
                auto candidate = new Impl;
                if (candidate->init(hw,frame,desc)) {
                    delete candidate;
                    single = true; // insufficient VRAM or no second import
                    glGetError();
                } else spare = candidate;
            }
            if (spare) {
                std::swap(state,spare); // oldest outstanding copy
                ++switches;
            }
        }
        if (!state->await_reuse()) ++drains;
        reuse_us = pcvr_ticks()-begin;
        if (reuse_us>reuse_max_us) reuse_max_us=reuse_us;
    }
    ContextLock guard(hw);
    if (!state) {
        state = new Impl;
        if (auto reason = state->init(hw, frame, desc)) return reason;
        char policy[16]={};
        single = GetEnvironmentVariableA("THRU3D_PCVR_SINGLE_SURFACE",policy,sizeof(policy))==1 && policy[0]=='1';
    }
    auto &s = *state;
    const RECT part = shown(frame);
    if (!s.staging || s.device.Get() != hw->device || s.context != wglGetCurrentContext() ||
            !EqualRect(&part, &s.part)) return "changed";
    auto dc = hw->device_context;
    const auto slice = static_cast<UINT>(reinterpret_cast<uintptr_t>(frame->data[1]));
    const auto rpu = pcvr_dolby(frame);
    const AVFrame *second = rpu ? nullptr : pcvr_fel(frame);
    fel = second && !fel_refused && s.both.draw(s.device.Get(), dc, input, slice, desc, frame, second, s.surface.Get());
    if (s.both.refused) fel_refused = true; // for the other slot too: the picture must not change back and forth
    if (fel) matrix709 = false;
    else if (rpu) {
        matrix709 = false;
        if (!s.dolby.draw(s.device.Get(), dc, input, slice, desc, frame, rpu, s.surface.Get())) return "dolby";
    } else {
    D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC view{};
    view.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
    view.Texture2D.ArraySlice = slice;
    ComPtr<ID3D11VideoProcessorInputView> source;
    if (FAILED(s.video->CreateVideoProcessorInputView(input, s.formats.Get(), &view, &source))) return "input";
    matrix709 = set_colours(s.commands.Get(), s.formats.Get(), s.processor.Get(), frame, desc.Format);
    D3D11_VIDEO_PROCESSOR_STREAM stream{};
    stream.Enable = TRUE;
    stream.pInputSurface = source.Get();
    if (FAILED(s.commands->VideoProcessorBlt(s.processor.Get(), s.output.Get(), 0, 1, &stream))) return "blt";
    }
    if (!s.await_conversion()) {
        if (s.semaphore) {
            s.remove_sem(1,&s.semaphore);
            s.semaphore = 0;
        }
        // Compatibility path for devices without shared fences.
        D3D11_BOX pixel{0,0,0,1,1,1};
        dc->CopySubresourceRegion(s.staging.Get(), 0, 0, 0, 0, s.surface.Get(), 0, &pixel);
        D3D11_MAPPED_SUBRESOURCE sync{};
        if (FAILED(dc->Map(s.staging.Get(), 0, D3D11_MAP_READ, 0, &sync))) return "map";
        dc->Unmap(s.staging.Get(), 0);
    }
    s.copy(s.shared, GL_TEXTURE_2D, 0, 0, 0, 0, GLuint(texture), GL_TEXTURE_2D, 0, 0, 0, 0, s.width, s.height, 1);
    if (s.deferred) s.copied = s.fence(0x9117,0); // GL_SYNC_GPU_COMMANDS_COMPLETE
    if (!s.copied) glFinish();
    return glGetError() == GL_NO_ERROR ? nullptr : "gl_copy";
}

struct PcvrAhead::Impl {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11VideoContext> commands;
    ComPtr<ID3D11VideoProcessorEnumerator> formats;
    ComPtr<ID3D11VideoProcessor> processor;
    ComPtr<ID3D11VideoDevice> video;
    ComPtr<ID3D11Texture2D> reduced, staging;
    ComPtr<ID3D11VideoProcessorOutputView> output;
    AVBufferRef *owner = nullptr; // keeps the device and its lock
    D3D11_TEXTURE2D_DESC source{};
    int width = 0, height = 0;

    ~Impl() { av_buffer_unref(&owner); }

    bool init(AVD3D11VADeviceContext *hw, AVBufferRef *ref, const D3D11_TEXTURE2D_DESC &from, int w, int h) {
        source = from;
        width = w;
        height = h;
        device = hw->device;
        owner = av_buffer_ref(ref);
        if (!owner || FAILED(device.As(&video)) || FAILED(hw->device_context->QueryInterface(IID_PPV_ARGS(&commands)))) return false;
        D3D11_VIDEO_PROCESSOR_CONTENT_DESC info{};
        info.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
        info.InputWidth = from.Width;
        info.InputHeight = from.Height;
        info.InputFrameRate = info.OutputFrameRate = {60, 1};
        info.OutputWidth = w;
        info.OutputHeight = h;
        info.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
        if (FAILED(video->CreateVideoProcessorEnumerator(&info, &formats)) ||
                FAILED(video->CreateVideoProcessor(formats.Get(), 0, &processor))) return false;
        D3D11_TEXTURE2D_DESC desc{};
        desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        desc.Width = w;
        desc.Height = h;
        desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;
        if (FAILED(device->CreateTexture2D(&desc, nullptr, &reduced))) return false;
        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC view{};
        view.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
        if (FAILED(video->CreateVideoProcessorOutputView(reduced.Get(), formats.Get(), &view, &output))) return false;
        desc.Usage = D3D11_USAGE_STAGING;
        desc.BindFlags = 0;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        if (FAILED(device->CreateTexture2D(&desc, nullptr, &staging))) return false;
        commands->VideoProcessorSetStreamAutoProcessingMode(processor.Get(), 0, FALSE);
        commands->VideoProcessorSetStreamFrameFormat(processor.Get(), 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
        return true;
    }

    AVD3D11VADeviceContext *hw() const {
        return static_cast<AVD3D11VADeviceContext *>(reinterpret_cast<AVHWDeviceContext *>(owner->data)->hwctx);
    }
};

PcvrAhead::~PcvrAhead() { delete state; }

bool PcvrAhead::grab(AVFrame *frame, int w, int h, int as) {
    pending = false;
    width = w;
    height = h;
    layout = as;
    if (unable || !frame || !frame->hw_frames_ctx || !frame->data[0] || frame->format != AV_PIX_FMT_D3D11 || pcvr_dolby(frame) ||
            width < 1 || height < 1 || width > 2048 || height > 2048) return false;
    auto frames = reinterpret_cast<AVHWFramesContext *>(frame->hw_frames_ctx->data);
    auto hw = static_cast<AVD3D11VADeviceContext *>(frames->device_ctx->hwctx);
    auto input = reinterpret_cast<ID3D11Texture2D *>(frame->data[0]);
    D3D11_TEXTURE2D_DESC desc{};
    input->GetDesc(&desc);
    ContextLock guard(hw);
    if (state && (state->device.Get() != hw->device || state->width != width || state->height != height ||
            state->source.Width != desc.Width || state->source.Height != desc.Height || state->source.Format != desc.Format)) {
        delete state;
        state = nullptr;
    }
    if (!state) {
        state = new Impl;
        if (!state->init(hw, frames->device_ref, desc, width, height)) {
            unable = true;
            return false;
        }
    }
    auto &s = *state;
    D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC view{};
    view.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
    view.Texture2D.ArraySlice = static_cast<UINT>(reinterpret_cast<uintptr_t>(frame->data[1]));
    ComPtr<ID3D11VideoProcessorInputView> source;
    if (FAILED(s.video->CreateVideoProcessorInputView(input, s.formats.Get(), &view, &source))) return false;
    set_colours(s.commands.Get(), s.formats.Get(), s.processor.Get(), frame, desc.Format);
    const int parts = layout == 2 ? 2 : 1;
    const RECT part = shown(frame);
    const LONG rows = part.bottom - part.top;
    for (int i = 0; i < parts; ++i) {
        const RECT from = {part.left, part.top + rows * i / parts, part.right, part.top + rows * (i + 1) / parts};
        const RECT to = {width * i / parts, 0, width * (i + 1) / parts, height};
        s.commands->VideoProcessorSetStreamSourceRect(s.processor.Get(), 0, TRUE, &from);
        s.commands->VideoProcessorSetStreamDestRect(s.processor.Get(), 0, TRUE, &to);
        s.commands->VideoProcessorSetOutputTargetRect(s.processor.Get(), TRUE, &to);
        D3D11_VIDEO_PROCESSOR_STREAM stream{};
        stream.Enable = TRUE;
        stream.pInputSurface = source.Get();
        if (FAILED(s.commands->VideoProcessorBlt(s.processor.Get(), s.output.Get(), 0, 1, &stream))) return false;
    }
    hw->device_context->CopyResource(s.staging.Get(), s.reduced.Get());
    hw->device_context->Flush();
    pending = true;
    return true;
}

int PcvrAhead::read(uint8_t *out) {
    if (!pending || !state) return -1;
    auto hw = state->hw();
    ContextLock guard(hw);
    D3D11_MAPPED_SUBRESOURCE map{};
    HRESULT result = DXGI_ERROR_WAS_STILL_DRAWING;
    // The first question only makes the driver look. Its answer is out of date.
    for (int i = 0; i < 4 && result == DXGI_ERROR_WAS_STILL_DRAWING; ++i)
        result = hw->device_context->Map(state->staging.Get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &map);
    if (result == DXGI_ERROR_WAS_STILL_DRAWING) return 0;
    pending = false;
    if (FAILED(result)) return -1;
    for (int y = 0; y < state->height; ++y)
        memcpy(out + size_t(y) * state->width * 4, static_cast<const uint8_t *>(map.pData) + size_t(y) * map.RowPitch, size_t(state->width) * 4);
    hw->device_context->Unmap(state->staging.Get(), 0);
    return 1;
}
