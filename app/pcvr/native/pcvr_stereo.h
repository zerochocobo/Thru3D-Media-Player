#pragma once
// Files whose two eyes are coded as separate views or alternate frames. Thru3D-Stereo.dll
// reads and decodes them; this side dresses it up as one more demuxer and decoder of the
// player's own FFmpeg. The library is loaded only for a file that looks like one of these.
#include <memory>
#include <string>
extern "C" {
#include "libavcodec/avcodec.h"
#include "libavformat/avformat.h"
#include "libavutil/stereo3d.h"
#include "libswscale/swscale.h"
}
#include "stereo_api.h"

class PcvrStereo {
public:
    // The number a stream carries in its "pcvr_stereo" meta.
    enum Request { AUTO = 0, FLAT = 1, LEFT = 2, RIGHT = 3, DISC = 4, LOOK = 5, TITLE = 6 };
    struct Source {
        void *opaque;
        int (*read)(void *, uint8_t *, int);
        int64_t (*seek)(void *, int64_t, int);
        int (*stopping)(void *);
    };
    // From what the ordinary demuxer already knows. Reads nothing.
    static bool candidate(const AVFormatContext *context);
    static std::unique_ptr<PcvrStereo> open(const Source &source, int request, int playlist, std::string &reason);
    // Reads nothing: only for upload().
    static std::unique_ptr<PcvrStereo> uploading() { return std::unique_ptr<PcvrStereo>(new PcvrStereo); }
    ~PcvrStereo();

    AVFormatContext *context(); // owned by the caller, closed before this object
    AVCodecContext *placeholder(const AVStream *stream) const; // sizes and colours, never opened
    int send(const AVPacket *packet);
    int receive(AVFrame *frame);
    void flush();
    static bool attach(AVFrame *frame, const T3Dolby &in);
    void upload(AVFrame *frame); // to a D3D11 surface; unchanged when this PC cannot
    const char *kind() const;
    bool single() const { return info.kind == T3_KIND_TITLE; } // read here, decoded by the player
    int video() const { return info.video; }
    const T3Info &details() const { return info; }

    int read_header(AVFormatContext *context);
    int read_packet(AVFormatContext *context, AVPacket *packet);
    int read_seek(int stream, int64_t time, int flags);

private:
    PcvrStereo() = default;
    bool surfaces(int width, int height, AVPixelFormat format);
    T3Stereo *session = nullptr;
    T3Info info{};
    Source source{};
    AVBufferRef *device = nullptr, *frames = nullptr;
    AVFrame *staged = nullptr;
    SwsContext *packer = nullptr;
    bool refused = false;
};
