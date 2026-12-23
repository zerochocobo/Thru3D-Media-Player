#pragma once
// One open Insta360 recording: where its lenses are, the second lens's decoder and the drawing of both into a
// panorama. Used by one drawing thread (the layer copy, or the source's own renderer) at a time.
#include <cstdint>
#include <memory>
#include <string>
struct AHardwareBuffer;

namespace quest::insv {
// How far ahead both readers go over a network, each with `mib` to fill. They have to agree: the bytes of a film with
// both lenses in one file are fetched once only while the two are close together.
inline int network_ahead_seconds(int mib) { return mib >= 256 ? 20 : 10; }
enum class Seek { exact, keyframe, next_keyframe }; // where MPV will land: the time, the keyframe before it or after it
class Film {
public:
    virtual ~Film() = default;
    virtual int panorama_width() const = 0;                    // full detail, before any output cap; twice the height
    // `first`: the picture MPV decoded (width x height visible) of time `pts_us`. Needs a current GL context.
    virtual bool draw(AHardwareBuffer* first, int64_t pts_us, int width, int height,
                      unsigned framebuffer, int out_width, int out_height, bool flip) = 0;
    virtual void release_gl() = 0;                             // on the drawing context
    virtual void hint(int64_t pts_us, Seek kind) = 0;          // a seek is on its way
    virtual void steady(bool enabled) = 0;
    virtual void cancel() = 0;                                 // the film is closing: end every wait
    // The second lens has run out of what its own reader brings over the network: hold the film as for MPV's cache.
    virtual bool short_of_data() = 0;
    virtual void beside(int64_t us) = 0;                       // how far MPV has read the file, over a network
    virtual std::string stats() const = 0;
};
std::shared_ptr<Film> find_film(int64_t handle);               // null when closed or 0
} // namespace quest::insv
