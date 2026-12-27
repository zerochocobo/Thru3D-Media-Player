#pragma once
// Insta360 and DJI originals. Two fisheye pictures of one moment become one ordinary 360 picture on a
// D3D11 surface, in the decoding thread. What follows treats it like any other decoded frame.
// The trailer, the lens model and the attitude are the headset's own: native/mpv/insv.
#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
extern "C" {
#include "libavformat/avformat.h"
#include "libavutil/frame.h"
}

class PcvrInsv {
public:
    using ReadAt = std::function<bool(int64_t at, void *to, size_t bytes)>;
    // [named]: the file calls itself a recording. Otherwise its name only resembles a renamed one.
    // Null with a reason when it is none this can stitch. "one_lens": the other file was not given.
    static std::unique_ptr<PcvrInsv> open(const AVFormatContext *format, int64_t size, const ReadAt &read,
        bool named, bool has_other, std::string &reason);
    ~PcvrInsv();

    int first() const { return tracks[0]; }
    int second() const { return tracks[1]; } // in the same file, or -1
    // DJI: the track with the attitude of each frame, read along with the film; or -1.
    int notes() const { return note_track; }
    void note(const AVPacket *packet, const AVStream *stream);
    bool two_files() const { return pair; }
    bool one_picture() const { return half >= 0; }
    // The other file's only picture has to be the same size. Its track, or -1.
    static int other_track(const AVFormatContext *format, const AVStream *beside);
    int width(bool whole) const;
    bool can_steady() const;
    const std::string &camera() const { return name; }
    const char *attitude() const;
    // Replaces [frame] with the panorama. [whole] false: a smaller one, when it is read back by the processor.
    bool stitch(AVFrame *frame, AVFrame *other, int64_t pts_us, bool whole);

    std::atomic<bool> steady{true};
    std::atomic<int64_t> stitch_us{0};

private:
    PcvrInsv();
    struct Gpu;
    struct Film;
    std::unique_ptr<Gpu> gpu;
    std::unique_ptr<Film> film;
    std::string name;
    int tracks[2] = {-1, -1}, note_track = -1;
    bool level = false;
    int side = 0, half = -1;
    bool pair = false;
};
