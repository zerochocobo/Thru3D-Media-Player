#pragma once
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>

// The headset's frame interpolation and Anime4K (native/xr-layer) on Godot's own GL context.
// Every texture is Godot's, named by its native handle; use it on the render thread only.
class PcvrPicture : public godot::RefCounted {
    GDCLASS(PcvrPicture, godot::RefCounted);
protected:
    static void _bind_methods();
public:
    ~PcvrPicture();
    bool supported();
    // Keeps [texture] as frame [id] and estimates the motion from frame [before] (-1: none) to it.
    bool interpolate_push(int64_t texture, godot::Vector2i size, int64_t id, int64_t before, int eyes);
    // Draws the picture [phase] of the way between two kept frames. Returns the phase drawn, or -1.
    double interpolate_draw(int64_t into, int64_t before, int64_t after, double phase);
    void interpolate_release();
    // Runs a mode (native/xr-layer/anime4k.h) on [texture] into [into], as large as the mode makes it.
    // "ready", "linking" (call again with a later frame) or "refused".
    godot::String anime4k(int64_t texture, godot::Vector2i size, int64_t into, godot::Vector2i enlarged, godot::Vector3i mode);
    void anime4k_release();
    // Smoothed GPU milliseconds: a frame's motion, a picture in between, a frame's networks.
    godot::Vector3 gpu_ms();
};

// The engine's class of the same name, which this binding is too old to have; only the one call used here.
namespace godot {
class OpenXRExtensionWrapper : public Object {
    GDEXTENSION_CLASS(OpenXRExtensionWrapper, Object)
public:
    virtual void _on_post_draw_viewport(const RID&) {}
protected:
    template <typename T, typename B>
    static void register_virtuals() {
        Object::register_virtuals<T, B>();
        if constexpr (!std::is_same_v<decltype(&B::_on_post_draw_viewport), decltype(&T::_on_post_draw_viewport)>) {
            BIND_VIRTUAL_METHOD(T, _on_post_draw_viewport);
        }
    }
};
}

// Called when both eyes are drawn and not yet handed to the runtime.
class PcvrEyes : public godot::OpenXRExtensionWrapper {
    GDCLASS(PcvrEyes, godot::OpenXRExtensionWrapper);
protected:
    static void _bind_methods() {}
public:
    static void start();
    static void finish();
    void _on_post_draw_viewport(const godot::RID& viewport) override;
};

// Paints what the eye buffers leave clear in the colour the streaming app shows the room through.
class PcvrKey : public godot::RefCounted {
    GDCLASS(PcvrKey, godot::RefCounted);
    unsigned int program = 0, scratch = 0, buffers[2] = {};
    int color = -1;
    godot::Vector2i size;
    void release();
protected:
    static void _bind_methods();
public:
    ~PcvrKey();
    bool supported();
    // [views] 2: an array texture with a layer for each eye.
    bool fill(int64_t texture, int views, godot::Color color);
    double gpu_ms();
    // What to call each frame before the eye buffers are handed over. An empty call for nothing.
    void set_before_submit(const godot::Callable& call);
};
