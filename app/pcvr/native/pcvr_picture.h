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
