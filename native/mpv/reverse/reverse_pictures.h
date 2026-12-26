#pragma once
// Where the film is not on a surface of the compositor: the player draws into this queue instead, and the thread that
// makes the pictures Godot shows copies each into one of its usual slots. Made when the viewer plays backwards and gone
// afterwards. The queue belongs to whoever holds it; everything below `render thread` to that thread and its context.
#include "reverse_player.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl31.h>
#include <GLES2/gl2ext.h>
#include <android/hardware_buffer.h>
#include <media/NdkImageReader.h>

namespace quest::reverse {
class Pictures {
    static constexpr int kImages = 3; // one on show, one the GPU may still read, one arriving
    struct Held { AImage* image = nullptr; GLsync read = nullptr; };
    AImageReader* reader_ = nullptr;
    ANativeWindow* window_ = nullptr; // the reader's own
    Held shown_, before_;
    GLuint texture_ = 0, frame_ = 0;
    static void drop(Held& held) {
        if (held.read) { glClientWaitSync(held.read, GL_SYNC_FLUSH_COMMANDS_BIT, 100000000); glDeleteSync(held.read); }
        if (held.image) AImage_delete(held.image);
        held = {};
    }
public:
    std::atomic<bool> failed{false};
    Pictures(int width, int height) {
        // The producer names its own size and format.
        if (AImageReader_newWithUsage(width, height, AIMAGE_FORMAT_PRIVATE, AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE, kImages, &reader_) != AMEDIA_OK)
            reader_ = nullptr;
        if (reader_ && AImageReader_getWindow(reader_, &window_) != AMEDIA_OK) window_ = nullptr;
    }
    ~Pictures() { if (reader_) AImageReader_delete(reader_); }
    Pictures(const Pictures&) = delete;
    Pictures& operator=(const Pictures&) = delete;
    /** With a reference of its own for the player, or null. */
    ANativeWindow* window() const { if (window_) ANativeWindow_acquire(window_); return window_; }

    // ---- render thread
    /** The newest picture becomes the one on show; false when there is none since the last. */
    bool take() {
        AImage* image = nullptr;
        if (!reader_ || AImageReader_acquireLatestImage(reader_, &image) != AMEDIA_OK || !image) return false;
        drop(before_);
        before_ = shown_;
        shown_ = {image, nullptr};
        return true;
    }
    /** Gives the picture before back as soon as the GPU is done with it: at 4K each is 32 MB. */
    void tidy() {
        if (before_.image && (!before_.read || glClientWaitSync(before_.read, 0, 0) != GL_TIMEOUT_EXPIRED)) drop(before_);
    }
    bool showing() const { return shown_.image != nullptr; }
    int64_t position_us() const {
        int64_t stamp = 0;
        return shown_.image && AImage_getTimestamp(shown_.image, &stamp) == AMEDIA_OK ? stamp / 1000 - kStamp : -1;
    }
    /** Draws it over all of `target`, first row first, as MPV leaves its own. */
    bool copy(EGLDisplay display, GLuint target, int width, int height) {
        static const auto client = reinterpret_cast<PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC>(eglGetProcAddress("eglGetNativeClientBufferANDROID"));
        static const auto create = reinterpret_cast<PFNEGLCREATEIMAGEKHRPROC>(eglGetProcAddress("eglCreateImageKHR"));
        static const auto destroy = reinterpret_cast<PFNEGLDESTROYIMAGEKHRPROC>(eglGetProcAddress("eglDestroyImageKHR"));
        static const auto attach = reinterpret_cast<PFNGLEGLIMAGETARGETTEXTURE2DOESPROC>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
        AHardwareBuffer* buffer = nullptr;
        if (!client || !create || !destroy || !attach || !shown_.image || AImage_getHardwareBuffer(shown_.image, &buffer) != AMEDIA_OK || !buffer) return false;
        AHardwareBuffer_Desc size{};
        AHardwareBuffer_describe(buffer, &size);
        const EGLint attributes[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
        const EGLImageKHR picture = create(display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(buffer), attributes);
        if (picture == EGL_NO_IMAGE_KHR) return false;
        if (!texture_) { glGenTextures(1, &texture_); glGenFramebuffers(1, &frame_); }
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, texture_);
        attach(GL_TEXTURE_2D, picture);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, frame_);
        glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture_, 0);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, target);
        const bool complete = glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        if (complete) {
            const GLenum whole = GL_COLOR_ATTACHMENT0;
            const int from_w = static_cast<int>(size.width), from_h = static_cast<int>(size.height);
            glInvalidateFramebuffer(GL_DRAW_FRAMEBUFFER, 1, &whole);
            glDisable(GL_SCISSOR_TEST);
            glBlitFramebuffer(0, 0, from_w, from_h, 0, 0, width, height, GL_COLOR_BUFFER_BIT, from_w == width && from_h == height ? GL_NEAREST : GL_LINEAR);
            if (shown_.read) glDeleteSync(shown_.read);
            shown_.read = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
        }
        glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glBindTexture(GL_TEXTURE_2D, 0);
        destroy(display, picture); // the texture keeps the buffer until it gets the next one
        return complete && glGetError() == GL_NO_ERROR;
    }
    /** Before the last holder lets go. */
    void release() {
        if (texture_) { glDeleteFramebuffers(1, &frame_); glDeleteTextures(1, &texture_); texture_ = frame_ = 0; }
        drop(before_); drop(shown_);
    }
};
} // namespace quest::reverse
