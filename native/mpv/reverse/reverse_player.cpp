#include "reverse_player.h"
#include "reverse_plan.h"
#include "../insv/insv_input.h"
#include "../insv/nal_units.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl31.h>
#include <GLES2/gl2ext.h>
#include <android/data_space.h>
#include <android/hardware_buffer.h>
#include <android/log.h>
#include <media/NdkImageReader.h>
#include <media/NdkMediaCodec.h>
#include <sys/prctl.h>
#include <condition_variable>
#include <cstdio>
#include <deque>
#include <list>
#include <mutex>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/mathematics.h>
}

namespace quest::reverse {
namespace {
using Clock = std::chrono::steady_clock;
constexpr const char* kTag = "QuestReverse";
constexpr int64_t kSecond = 1000000;
constexpr int64_t kShortest = 750000;             // groups of pictures are read together up to this much film
constexpr int64_t kBias = kStamp;                 // MediaCodec times stay positive
constexpr size_t kAhead = size_t(160) << 20;      // compressed film kept read
constexpr size_t kLargest = size_t(420) << 20;    // one group
constexpr int64_t kNever = std::numeric_limits<int64_t>::max();

struct Failure { Fault fault; std::string why; };

int64_t now_ns() { return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now().time_since_epoch()).count(); }

// Memory the system could still hand out, in bytes; 0 when unknown.
double available_memory() {
    double kib = 0;
    if (FILE* file = std::fopen("/proc/meminfo", "re")) {
        char line[128];
        while (std::fgets(line, sizeof line, file)) if (std::sscanf(line, "MemAvailable: %lf", &kib) == 1) break;
        std::fclose(file);
    }
    return kib * 1024;
}

using Packet = std::shared_ptr<AVPacket>;

// Film between two keyframes (or a few short ones), in decoding order, with what its last pictures need.
struct Group {
    uint64_t turn = 0;
    int64_t start = 0, end = 0, from = 0;
    std::vector<Packet> packets;
    std::vector<Picture> pictures;
    size_t bytes = 0;
};

struct Slot {
    GLuint luma = 0, chroma = 0, frames[2] = {0, 0};
    int width = 0, height = 0;
    size_t bytes = 0;
    int64_t pts = 0;
    GLsync written = nullptr, read = nullptr;
};
} // namespace

struct Player::Core {
    ANativeWindow* window;
    const Config config;
    State& state;
    insv::Input input;
    AVStream* stream = nullptr;
    Codec codec_kind = Codec::other;
    const char* mime = nullptr;
    std::vector<uint8_t> parameters; // before every keyframe
    bool prefixed = false, deep = false;
    Film film;
    std::vector<Gear> all;
    double pool_bytes = 400e6;

    std::mutex mutex;
    std::condition_variable changed;
    bool stopping = false, playing;
    uint64_t turn = 1;              // counts the seeks
    int64_t wanted;                 // where the newest one starts
    std::deque<Group> groups;       // read, last of the film first
    size_t group_bytes = 0;
    bool reading = false, read_all = false, decoded_all = false;
    std::deque<Slot*> ready;        // decoded, in the order shown
    std::vector<Slot*> spare;
    std::list<Slot> slots;          // decoder thread
    size_t slot_bytes = 0;          // decoder thread
    uint64_t owed = 1;              // the seek whose first picture is still to be shown, whatever `playing` is
    std::atomic<bool> behind{false};
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLConfig choice = nullptr;
    EGLContext shared = EGL_NO_CONTEXT;
    bool connected = false, refused = false;
    const Clock::time_point began = Clock::now();
    std::thread reader, decoder, screen;

    Core(ANativeWindow* target, const Config& wish, State& out) : window(target), config(wish), state(out), playing(wish.playing), wanted(std::max<int64_t>(wish.from_us, 0)) {
        state.phase = static_cast<int>(Phase::starting); state.fault = 0; state.position_us = wanted;
        state.shown = state.late = 0; state.stalled_us = 0; state.first_ms = 0; state.gear = 0; state.width = state.height = state.millifps = 0;
        ++state.serial;
        decoder = std::thread([this] { run("reverse-decode", [this] { decode(); }); });
        screen = std::thread([this] { run("reverse-show", [this] { show(); }); });
        reader = std::thread([this] { run("reverse-read", [this] { read(); }); });
    }
    ~Core() {
        { std::lock_guard<std::mutex> lock(mutex); stopping = true; }
        input.stop = true;
        changed.notify_all();
        for (auto* thread : {&reader, &screen, &decoder}) if (thread->joinable()) thread->join();
        // The next user of this surface starts with one as it was: neither the size, the format nor the colours stay.
        ANativeWindow_setBuffersGeometry(window, 0, 0, 0);
        if (config.data_space) ANativeWindow_setBuffersDataSpace(window, ADATASPACE_UNKNOWN);
        ANativeWindow_release(window);
        state.phase = static_cast<int>(Phase::off);
    }
    template <class Work> void run(const char* name, Work work) {
        prctl(PR_SET_NAME, name);
        try { work(); }
        catch (const Failure& failure) { fail(failure.fault, failure.why); }
        catch (const std::bad_alloc&) { fail(Fault::memory, "memory"); }
        catch (const std::exception& failure) { fail(Fault::open, failure.what()); }
    }
    void fail(Fault fault, const std::string& why) {
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (stopping) return;
            stopping = true;
            state.fault = static_cast<int>(fault);
            state.phase = static_cast<int>(Phase::failed);
        }
        input.stop = true;
        __android_log_print(ANDROID_LOG_WARN, kTag, "Playing backwards stopped: fault %d, %s", static_cast<int>(fault), why.c_str());
        changed.notify_all();
    }
    void seek(int64_t position) {
        std::lock_guard<std::mutex> lock(mutex);
        if (stopping) return;
        wanted = std::max<int64_t>(position, 0);
        owed = ++turn;
        groups.clear(); group_bytes = 0;
        read_all = decoded_all = false;
        spare.insert(spare.end(), ready.begin(), ready.end()); ready.clear();
        input.yield = true;
        state.phase = static_cast<int>(Phase::starting); // until its first picture is on show
        changed.notify_all();
    }
    void play(bool wish) {
        std::lock_guard<std::mutex> lock(mutex);
        playing = wish;
        changed.notify_all();
    }

    // ---- the file
    int64_t micros(int64_t time) const { return av_rescale_q(time, stream->time_base, AV_TIME_BASE_Q) - config.zero_us; }
    void open() {
        try { input.open(config.path, config.authorities, config.proxy); }
        catch (const std::exception& failure) { throw Failure{Fault::open, failure.what()}; }
        auto* format = input.format;
        int index = av_find_best_stream(format, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
        const auto unknown = [&] { return index < 0 || format->streams[index]->codecpar->width <= 0 || format->streams[index]->codecpar->codec_id == AV_CODEC_ID_NONE; };
        if (unknown()) { // transport streams say what they hold only in their packets
            format->probesize = 8 << 20;
            if (avformat_find_stream_info(format, nullptr) >= 0) index = av_find_best_stream(format, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
            if (unknown()) throw Failure{Fault::format, "no video"};
        }
        stream = format->streams[index];
        for (unsigned i = 0; i < format->nb_streams; ++i) format->streams[i]->discard = static_cast<int>(i) == index ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
        const auto* coded = stream->codecpar;
        const auto extra = static_cast<size_t>(std::max(coded->extradata_size, 0));
        const bool box = extra > 6 && coded->extradata[0] == 1;
        switch (coded->codec_id) {
            case AV_CODEC_ID_H264: codec_kind = Codec::h264; mime = "video/avc"; if (box) parameters = insv::avc_parameter_sets(coded->extradata, extra); break;
            case AV_CODEC_ID_HEVC: codec_kind = Codec::hevc; mime = "video/hevc"; if (box) parameters = insv::hevc_parameter_sets(coded->extradata, extra); break;
            case AV_CODEC_ID_AV1: mime = "video/av01"; break;
            case AV_CODEC_ID_VP9: mime = "video/x-vnd.on2.vp9"; break;
            default: throw Failure{Fault::format, avcodec_get_name(coded->codec_id)};
        }
        if (codec_kind != Codec::other) {
            prefixed = box;
            if (box && parameters.empty()) throw Failure{Fault::format, "parameter sets"};
            if (!box && extra) parameters.assign(coded->extradata, coded->extradata + extra);
        }
        deep = config.data_space != 0 || config.tone != Tone::none;
        film.width = coded->width; film.height = coded->height;
        const double average = stream->avg_frame_rate.den ? av_q2d(stream->avg_frame_rate) : 0;
        film.fps = config.fps >= 1 && config.fps <= 240 ? config.fps : average >= 1 && average <= 240 ? average : 30;
        // How far apart the keyframes are, where the container has a list of them.
        int64_t first = kNever, last = 0; int keys = 0;
        for (int i = 0, count = avformat_index_get_entries_count(stream); i < count; ++i) {
            const auto* entry = avformat_index_get_entry(stream, i);
            if (!entry || !(entry->flags & AVINDEX_KEYFRAME)) continue;
            const int64_t time = micros(entry->timestamp);
            first = std::min(first, time); last = std::max(last, time); ++keys;
        }
        film.group_seconds = keys > 2 ? std::max(static_cast<double>(last - first) / (keys - 1), static_cast<double>(kShortest)) / kSecond : 0;
        const double memory = available_memory();
        pool_bytes = memory > 0 ? std::clamp(memory * 0.22, 150e6, 400e6) : 300e6;
    }
    bool moved(uint64_t mine) { std::lock_guard<std::mutex> lock(mutex); return stopping || turn != mine; }
    void read() {
        open();
        uint64_t mine = 0;
        int64_t end = kNever, from = 0;
        std::vector<Packet> tail; // the keyframe at `end` and the pictures stored behind it but shown before it
        int64_t reach = 0;
        while (true) {
            {
                std::unique_lock<std::mutex> lock(mutex);
                reading = false;
                changed.wait(lock, [&] { return stopping || turn != mine || (!read_all && (groups.empty() || (groups.size() < 2 && group_bytes < kAhead / 2))); });
                if (stopping) return;
                if (turn != mine) { mine = turn; from = wanted; end = kNever; tail.clear(); reach = 0; input.yield = false; }
                reading = true;
            }
            std::vector<Group> found = gather(mine, end, from, tail, reach);
            std::lock_guard<std::mutex> lock(mutex);
            if (stopping) return;
            if (turn != mine) continue;
            if (found.empty()) read_all = true;
            for (auto& group : found) { group_bytes += group.bytes; groups.push_back(std::move(group)); }
            changed.notify_all();
        }
    }
    // The film before `end`, at least one group of it unless there is none, last first.
    std::vector<Group> gather(uint64_t mine, int64_t& end, int64_t& from, std::vector<Packet>& tail, int64_t& reach) {
        const bool opening = end == kNever;
        size_t passed = 0;
        for (int64_t back = reach;;) {
            const int64_t boundary = opening ? from + 1 : end;
            const int64_t target = boundary - 1 - back;
            const bool lowest = target <= 0;
            input.clear();
            const int64_t raw = av_rescale_q(std::max<int64_t>(target, 0) + config.zero_us, AV_TIME_BASE_Q, stream->time_base);
            if (av_seek_frame(input.format, stream->index, raw, AVSEEK_FLAG_BACKWARD) < 0 &&
                (!lowest || av_seek_frame(input.format, -1, 0, AVSEEK_FLAG_BYTE) < 0)) {
                if (moved(mine)) return {};
                if (lowest) throw Failure{Fault::read, "seek"};
                back = std::max(back * 2, kSecond);
                continue;
            }
            std::vector<Packet> got;
            std::vector<size_t> keys;
            size_t bytes = 0;
            int64_t closing = kNever; // the first keyframe past an opening read
            while (true) {
                Packet packet(av_packet_alloc(), [](AVPacket* used) { av_packet_free(&used); });
                if (!packet) throw std::bad_alloc();
                const int status = av_read_frame(input.format, packet.get());
                if (moved(mine)) return {};
                if (status == AVERROR_EOF) break;
                if (status < 0) throw Failure{Fault::read, "read " + std::to_string(status)};
                if (packet->stream_index != stream->index || packet->size <= 0) continue;
                if (packet->pts == AV_NOPTS_VALUE) packet->pts = packet->dts;
                if (packet->pts == AV_NOPTS_VALUE) continue;
                const int64_t pts = micros(packet->pts);
                const bool key = packet->flags & AV_PKT_FLAG_KEY;
                if (keys.empty()) {
                    if (!key) { if (pts >= boundary + 2 * kSecond) break; continue; }
                    if (pts >= boundary) {
                        if (!lowest || !opening) break;
                        from = pts; // asked for a moment before the first picture
                    }
                }
                if (!opening) { if (key && pts >= end) break; }
                else {
                    if (packet->dts != AV_NOPTS_VALUE && micros(packet->dts) > from) break;
                    if (closing != kNever && pts > closing) break;
                    if (key && pts > from && closing == kNever) closing = pts;
                }
                if (key) keys.push_back(got.size());
                got.push_back(packet);
                bytes += static_cast<size_t>(packet->size);
                // Landed far back: what is nearest to `end` is what is needed.
                while (bytes > kAhead && keys.size() > 1) {
                    const size_t cut = keys[1];
                    for (size_t i = 0; i < cut; ++i) { bytes -= static_cast<size_t>(got[i]->size); passed += static_cast<size_t>(got[i]->size); }
                    got.erase(got.begin(), got.begin() + static_cast<std::ptrdiff_t>(cut));
                    keys.erase(keys.begin());
                    for (auto& at : keys) at -= cut;
                    if (passed > size_t(2) << 30) throw Failure{Fault::read, "no index"};
                }
                if (bytes > kLargest) throw Failure{Fault::memory, "group"};
            }
            if (keys.empty()) {
                if (lowest) return {};
                back = std::max(back * 2, kSecond);
                continue;
            }
            std::vector<Group> out;
            const auto time = [&](size_t i) { return micros(got[i]->pts); };
            // Leading pictures: stored behind the keyframe at `at`, shown before it.
            const auto leading = [&](size_t at, size_t stop) {
                std::vector<Packet> found;
                for (size_t i = at + 1; i < stop; ++i) if (time(i) < time(at)) found.push_back(got[i]);
                if (!found.empty()) found.insert(found.begin(), got[at]);
                return found;
            };
            size_t stop = got.size();
            int64_t until = opening ? from + 1 : end;
            std::vector<Packet> rest = tail;
            for (size_t n = keys.size(); n-- > 0;) {
                const size_t at = keys[n];
                const int64_t start = time(at);
                if (start >= until) { // an opening read's next keyframe
                    rest = leading(at, stop); stop = at;
                    continue;
                }
                if (until - start < kShortest && n > 0) continue; // together with the one before
                Group group;
                group.turn = mine; group.start = start; group.end = until; group.from = from;
                for (size_t i = at; i < stop; ++i) if (time(i) >= start) group.packets.push_back(got[i]);
                group.packets.insert(group.packets.end(), rest.begin(), rest.end());
                for (const auto& packet : group.packets) {
                    Picture picture = inspect(codec_kind, packet->data, static_cast<size_t>(packet->size), prefixed);
                    picture.pts = micros(packet->pts);
                    group.pictures.push_back(picture);
                    group.bytes += static_cast<size_t>(packet->size);
                }
                settle(group.pictures);
                rest = leading(at, stop); stop = at; until = start;
                out.push_back(std::move(group));
            }
            if (out.empty()) { // only a keyframe past the place: further back
                if (lowest) return {};
                back = std::max(back * 2, kSecond);
                continue;
            }
            reach = out.back().end - out.back().start < kShortest ? kShortest : 0;
            end = until; tail = std::move(rest);
            return out;
        }
    }

    // ---- the decoder
    struct Decoder {
        AMediaCodec* codec = nullptr;
        AImageReader* reader = nullptr;
        ~Decoder() {
            if (codec) { AMediaCodec_stop(codec); AMediaCodec_delete(codec); }
            if (reader) AImageReader_delete(reader);
        }
        void open(const char* mime, const AVCodecParameters* coded) {
            ANativeWindow* target = nullptr;
            if (AImageReader_newWithUsage(coded->width, coded->height, AIMAGE_FORMAT_PRIVATE, AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE, 4, &reader) != AMEDIA_OK ||
                AImageReader_getWindow(reader, &target) != AMEDIA_OK) throw Failure{Fault::decoder, "image reader"};
            codec = AMediaCodec_createDecoderByType(mime);
            std::unique_ptr<AMediaFormat, decltype(&AMediaFormat_delete)> format(AMediaFormat_new(), AMediaFormat_delete);
            if (!codec || !format) throw Failure{Fault::decoder, "no decoder"};
            AMediaFormat_setString(format.get(), AMEDIAFORMAT_KEY_MIME, mime);
            AMediaFormat_setInt32(format.get(), AMEDIAFORMAT_KEY_WIDTH, coded->width);
            AMediaFormat_setInt32(format.get(), AMEDIAFORMAT_KEY_HEIGHT, coded->height);
            AMediaFormat_setInt32(format.get(), AMEDIAFORMAT_KEY_MAX_INPUT_SIZE, 8 * 1024 * 1024);
            AMediaFormat_setInt32(format.get(), "allow-frame-drop", 0);
            AMediaFormat_setInt32(format.get(), "priority", 0);
            AMediaFormat_setInt32(format.get(), "operating-rate", std::numeric_limits<int16_t>::max());
            if (coded->codec_id == AV_CODEC_ID_AV1 && coded->extradata_size > 4)
                AMediaFormat_setBuffer(format.get(), "csd-0", coded->extradata, static_cast<size_t>(coded->extradata_size));
            if (AMediaCodec_configure(codec, format.get(), target, nullptr, 0) != AMEDIA_OK || AMediaCodec_start(codec) != AMEDIA_OK)
                throw Failure{Fault::decoder, "decoder start"};
        }
    };
    static constexpr const char* kCorners = R"(#version 310 es
out highp vec2 at;
void main() { vec2 p = vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2.0; at = p; gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); })";
    static constexpr const char* kPicture = R"(#version 310 es
#extension GL_OES_EGL_image_external_essl3 : require
precision highp float;
in vec2 at;
uniform highp samplerExternalOES picture;
uniform vec4 part, inside; // where the picture lies in its buffer, and how far reads may go
uniform vec2 spread;       // four reads this far around the middle where the picture gets smaller
out vec4 value;
const vec3 weight = vec3(0.2126, 0.7152, 0.0722);
vec3 one(vec2 p) { return texture(picture, clamp(p, inside.xy, inside.zw)).rgb; }
void main() {
    vec2 p = part.xy + at * part.zw;
    vec3 c = spread.x > 0.0 ? 0.25 * (one(p - spread) + one(p + spread) + one(p + vec2(spread.x, -spread.y)) + one(p + vec2(-spread.x, spread.y))) : one(p);
    float y = dot(c, weight);
#ifdef CHROMA
    value = vec4((c.b - y) / 1.8556 + 0.5, (c.r - y) / 1.5748 + 0.5, 0.0, 1.0);
#else
    value = vec4(y);
#endif
})";
    static constexpr const char* kScreen = R"(
precision highp float;
in vec2 at;
uniform highp sampler2D luma, chroma;
uniform float peak; // of the film, SDR white being 1
out vec4 colour;
void main() {
    vec2 p = vec2(at.x, 1.0 - at.y); // a surface's first row is its top
    float y = texture(luma, p).r;
    vec2 tint = texture(chroma, p).rg - 0.5;
    float r = y + 1.5748 * tint.y, b = y + 1.8556 * tint.x;
    vec3 c = vec3(r, (y - 0.2126 * r - 0.0722 * b) / 0.7152, b);
#ifdef PQ
    c = pow(clamp(c, 0.0, 1.0), vec3(1.0 / 78.84375));
    c = pow(max(c - 0.8359375, 0.0) / (18.8515625 - 18.6875 * c), vec3(1.0 / 0.1593017578125)) * (10000.0 / 203.0);
#endif
#ifdef HLG
    c = clamp(c, 0.0, 1.0);
    c = mix(c * c * 4.0, exp((c - 0.55991073) / 0.17883277) + 0.28466892, greaterThan(c, vec3(0.5))) / 12.0;
    c *= pow(max(dot(c, vec3(0.2627, 0.6780, 0.0593)), 1e-6), 0.2) * (1000.0 / 203.0);
#endif
#ifdef SDR
    // MPV's mobius on the brightest component, which keeps the hue; then BT.2020 to BT.709 and gamma 2.2.
    float m = max(max(c.r, c.g), max(c.b, 1e-6));
    const float j = 0.6;
    if (m > j && peak > 1.0) {
        float a = -j * j * (peak - 1.0) / (j * j - 2.0 * j + peak), k = (j * j - 2.0 * j * peak + peak) / (peak - 1.0);
        float top = min(m, peak);
        c *= min((k * k + 2.0 * k * j + j * j) / (k - a) * (top + a) / (top + k), 1.0) / m;
    }
    c = mat3(1.660491, -0.124550, -0.018151, -0.587641, 1.132900, -0.100579, -0.072850, -0.008349, 1.118730) * c;
    c = pow(clamp(c, 0.0, 1.0), vec3(1.0 / 2.2));
#endif
    colour = vec4(c, 1.0);
})";
    static GLuint program(const std::string& fragment) {
        const GLuint out = glCreateProgram();
        const char* texts[2] = {kCorners, fragment.c_str()};
        for (int n = 0; n < 2; ++n) {
            const GLuint shader = glCreateShader(n ? GL_FRAGMENT_SHADER : GL_VERTEX_SHADER);
            glShaderSource(shader, 1, &texts[n], nullptr);
            glCompileShader(shader);
            GLint ok = 0;
            glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
            if (!ok) { char text[512]{}; glGetShaderInfoLog(shader, sizeof text, nullptr, text); throw Failure{Fault::surface, text}; }
            glAttachShader(out, shader); glDeleteShader(shader);
        }
        glLinkProgram(out);
        GLint ok = 0;
        glGetProgramiv(out, GL_LINK_STATUS, &ok);
        if (!ok) throw Failure{Fault::surface, "shader link"};
        return out;
    }
    EGLSurface small() const {
        const EGLint size[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
        return eglCreatePbufferSurface(display, choice, size);
    }
    // The decoder's context comes first; the screen's shares its textures.
    void contexts() {
        display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (!eglInitialize(display, nullptr, nullptr)) throw Failure{Fault::surface, "egl"};
        const auto pick = [&](int bits, int alpha) {
            const EGLint wish[] = {EGL_RED_SIZE, bits, EGL_GREEN_SIZE, bits, EGL_BLUE_SIZE, bits, EGL_ALPHA_SIZE, alpha,
                EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT_KHR, EGL_SURFACE_TYPE, EGL_WINDOW_BIT | EGL_PBUFFER_BIT, EGL_NONE};
            EGLint count = 0;
            return eglChooseConfig(display, wish, &choice, 1, &count) && count > 0;
        };
        if (deep && !pick(10, 2)) deep = false;
        if (!deep && !pick(8, 8)) throw Failure{Fault::surface, "egl config"};
        const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
        shared = eglCreateContext(display, choice, EGL_NO_CONTEXT, version);
        if (shared == EGL_NO_CONTEXT) throw Failure{Fault::surface, "egl context"};
    }
    void discard(Slot& slot) {
        glDeleteFramebuffers(2, slot.frames);
        const GLuint textures[2] = {slot.luma, slot.chroma};
        glDeleteTextures(2, textures);
        if (slot.written) glDeleteSync(slot.written);
        if (slot.read) glDeleteSync(slot.read);
        slot_bytes -= slot.bytes;
    }
    Slot* allocate(const Store& size) {
        slots.emplace_back();
        Slot& slot = slots.back();
        slot.width = size.width; slot.height = size.height;
        slot.bytes = static_cast<size_t>(size.width) * static_cast<size_t>(size.height) * 3 / 2 * (deep ? 2 : 1);
        slot_bytes += slot.bytes;
        glGenFramebuffers(2, slot.frames);
        for (int n = 0; n < 2; ++n) {
            GLuint& texture = n ? slot.chroma : slot.luma;
            glGenTextures(1, &texture);
            glBindTexture(GL_TEXTURE_2D, texture);
            glTexStorage2D(GL_TEXTURE_2D, 1, n ? (deep ? GL_RG16F : GL_RG8) : (deep ? GL_R16F : GL_R8), n ? size.width / 2 : size.width, n ? size.height / 2 : size.height);
            for (const GLenum key : {GL_TEXTURE_MIN_FILTER, GL_TEXTURE_MAG_FILTER}) glTexParameteri(GL_TEXTURE_2D, key, GL_LINEAR);
            for (const GLenum key : {GL_TEXTURE_WRAP_S, GL_TEXTURE_WRAP_T}) glTexParameteri(GL_TEXTURE_2D, key, GL_CLAMP_TO_EDGE);
            glBindFramebuffer(GL_FRAMEBUFFER, slot.frames[n]);
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
            if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) throw Failure{Fault::memory, "picture store"};
        }
        return &slot;
    }
    // A place for one more picture; null when the viewer has moved on. Counts the time spent waiting for the screen.
    Slot* place(uint64_t mine, const Store& size, double* waited) {
        const auto since = Clock::now();
        while (true) {
            Slot* slot = nullptr;
            const bool room = slots.size() < size.slots;
            {
                std::unique_lock<std::mutex> lock(mutex);
                changed.wait(lock, [&] { return stopping || turn != mine || room || !spare.empty(); });
                if (stopping || turn != mine) return nullptr;
                if (!spare.empty()) { slot = spare.back(); spare.pop_back(); }
            }
            if (slot && (slot->width != size.width || slot->height != size.height)) {
                discard(*slot);
                slots.remove_if([slot](const Slot& each) { return &each == slot; });
                continue;
            }
            if (!slot) { if (slot_bytes > pool_bytes * 1.1) { std::this_thread::sleep_for(std::chrono::milliseconds(2)); continue; } slot = allocate(size); }
            *waited += std::chrono::duration<double>(Clock::now() - since).count();
            if (slot->read) { glWaitSync(slot->read, 0, GL_TIMEOUT_IGNORED); glDeleteSync(slot->read); slot->read = nullptr; }
            return slot;
        }
    }
    void decode() {
        // The file says what the decoder has to be.
        Group group;
        if (!next(&group)) return;
        contexts();
        const EGLSurface surface = small();
        if (!eglMakeCurrent(display, surface, surface, shared)) throw Failure{Fault::surface, "egl current"};
        struct Leave {
            Core& core; EGLSurface surface;
            ~Leave() {
                { // the screen's context reads these textures
                    std::unique_lock<std::mutex> lock(core.mutex);
                    core.refused = true; core.changed.notify_all();
                    core.changed.wait(lock, [this] { return !core.connected; });
                }
                for (auto& slot : core.slots) core.discard(slot);
                eglMakeCurrent(core.display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
                eglDestroySurface(core.display, surface);
                eglDestroyContext(core.display, core.shared);
            }
        } leave{*this, surface};
        const std::string body = kPicture;
        const size_t head = body.find('\n') + 1;
        const GLuint programs[2] = {program(body), program(body.substr(0, head) + "#define CHROMA\n" + body.substr(head))};
        GLuint external = 0;
        glGenTextures(1, &external);
        { std::lock_guard<std::mutex> lock(mutex); connected = !refused && !stopping; changed.notify_all(); }
        const auto client = reinterpret_cast<PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC>(eglGetProcAddress("eglGetNativeClientBufferANDROID"));
        const auto create = reinterpret_cast<PFNEGLCREATEIMAGEKHRPROC>(eglGetProcAddress("eglCreateImageKHR"));
        const auto destroy = reinterpret_cast<PFNEGLDESTROYIMAGEKHRPROC>(eglGetProcAddress("eglDestroyImageKHR"));
        const auto attach = reinterpret_cast<PFNGLEGLIMAGETARGETTEXTURE2DOESPROC>(eglGetProcAddress("glEGLImageTargetTexture2DOES"));
        if (!client || !create || !destroy || !attach) throw Failure{Fault::surface, "egl images"};
        Decoder decoder;
        decoder.open(mime, stream->codecpar);

        size_t needed = 0;
        for (const auto& picture : group.pictures) needed += picture.needed;
        film.needed = group.pictures.empty() ? 1 : static_cast<double>(needed) / static_cast<double>(group.pictures.size());
        if (film.group_seconds <= 0) film.group_seconds = std::max(2.0, static_cast<double>(group.end - group.start) / kSecond);
        all = gears(film);
        double speed = capacity(film, codec_kind); // pixels a second; the real one once seen
        size_t gear = choose(film, all, 0, speed, pool_bytes, deep);
        const auto report = [&] {
            const auto size = store(film, all[gear], pool_bytes, deep);
            state.gear = static_cast<int>(gear); state.width = size.width; state.height = size.height;
            state.millifps = static_cast<int>(film.fps * 1000 / all[gear].every);
            __android_log_print(ANDROID_LOG_INFO, kTag, "%s %dx%d %.2f fps, a keyframe every %.1f s: %dx%d, one picture in %d, %zu kept, decoder %.2f Gpx/s",
                mime, film.width, film.height, film.fps, film.group_seconds, size.width, size.height, all[gear].every, size.slots, speed / 1e9);
        };
        report();
        uint64_t started = 0; // the seek these groups belong to
        int groups_in = 0;
        for (bool more = true; more; more = next(&group)) {
            if (started != group.turn) { started = group.turn; groups_in = 0; }
            ++groups_in;
            int64_t below = group.from;
            for (bool again = true; again;) {
                again = false;
                const auto size = store(film, all[gear], pool_bytes, deep);
                for (const auto& pass : plan(group.pictures, group.start, group.end, below, all[gear].every, size.longest())) {
                    double waited = 0;
                    const auto since = Clock::now();
                    std::vector<Slot*> kept;
                    const bool whole = decode_pass(decoder, group, pass, size, programs, external, client, create, destroy, attach, &kept, &waited);
                    const double spent = std::chrono::duration<double>(Clock::now() - since).count() - waited;
                    if (AMediaCodec_flush(decoder.codec) != AMEDIA_OK) throw Failure{Fault::decoder, "flush"};
                    {
                        std::lock_guard<std::mutex> lock(mutex);
                        const bool current = whole && !stopping && turn == group.turn;
                        if (current) ready.insert(ready.end(), kept.rbegin(), kept.rend());
                        else spare.insert(spare.end(), kept.begin(), kept.end());
                        changed.notify_all();
                        if (!current) break;
                    }
                    below = pass.show.front() - 1;
                    // Slower than thought (another headset, a hot one, a busy one): less of the picture, never more.
                    // A start shortly after a keyframe leaves little to show while the whole group before it is decoded:
                    // that wait says nothing about what comes after it.
                    const bool stalled = behind.exchange(false) && groups_in > 2, seen = pass.feed.size() >= 24 && spent > 0;
                    if (seen) speed = static_cast<double>(pass.feed.size()) * film.pixels() / spent;
                    if (gear + 1 >= all.size()) continue;
                    size_t wanted_gear = gear;
                    if (seen && load(film, all[gear], size.longest()) * film.pixels() * 1.02 > speed)
                        wanted_gear = std::max(gear + 1, choose(film, all, gear, speed * kRoom / 1.12, pool_bytes, deep));
                    else if (stalled) wanted_gear = gear + 1;
                    if (wanted_gear != gear) { gear = wanted_gear; report(); again = true; break; }
                }
            }
        }
    }
    // The next group of the newest seek; false: stopping.
    bool next(Group* group) {
        *group = {};
        std::unique_lock<std::mutex> lock(mutex);
        while (true) {
            changed.wait(lock, [&] { return stopping || !groups.empty() || (read_all && !decoded_all); });
            if (stopping) return false;
            if (!groups.empty()) {
                *group = std::move(groups.front()); groups.pop_front();
                group_bytes -= group->bytes;
                changed.notify_all();
                return true;
            }
            decoded_all = true;
            changed.notify_all();
        }
    }
    struct Shown { AImage* image; EGLImageKHR picture; GLsync done; };
    bool decode_pass(Decoder& decoder, const Group& group, const Pass& pass, const Store& size, const GLuint programs[2], GLuint external,
                     PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client, PFNEGLCREATEIMAGEKHRPROC create, PFNEGLDESTROYIMAGEKHRPROC destroy,
                     PFNGLEGLIMAGETARGETTEXTURE2DOESPROC attach, std::vector<Slot*>* kept, double* waited) {
        std::deque<Shown> reading; // pictures the GPU still reads
        struct Release {
            std::deque<Shown>& reading; EGLDisplay display; PFNEGLDESTROYIMAGEKHRPROC destroy;
            void one() {
                auto& first = reading.front();
                glClientWaitSync(first.done, GL_SYNC_FLUSH_COMMANDS_BIT, 1000000000ull);
                glDeleteSync(first.done); destroy(display, first.picture); AImage_delete(first.image);
                reading.pop_front();
            }
            ~Release() { while (!reading.empty()) one(); }
        } release{reading, display, destroy};
        size_t at = 0;
        bool ended = false;
        auto progress = Clock::now();
        while (!ended) {
            if (moved(group.turn)) return false;
            while (at <= pass.feed.size()) {
                const auto slot = AMediaCodec_dequeueInputBuffer(decoder.codec, 0);
                if (slot == AMEDIACODEC_INFO_TRY_AGAIN_LATER) break;
                if (slot < 0) throw Failure{Fault::decoder, "input slot"};
                if (at == pass.feed.size()) {
                    if (AMediaCodec_queueInputBuffer(decoder.codec, slot, 0, 0, 0, AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) != AMEDIA_OK) throw Failure{Fault::decoder, "end"};
                } else {
                    const AVPacket& packet = *group.packets[pass.feed[at]];
                    size_t capacity = 0;
                    uint8_t* to = AMediaCodec_getInputBuffer(decoder.codec, slot, &capacity);
                    const auto count = static_cast<size_t>(packet.size);
                    const std::vector<uint8_t>* before = packet.flags & AV_PKT_FLAG_KEY && !parameters.empty() ? &parameters : nullptr;
                    size_t written = 0;
                    if (to && prefixed) written = insv::start_codes(before, packet.data, count, to, capacity);
                    else if (to) {
                        const size_t first = before ? before->size() : 0;
                        if (first + count <= capacity) {
                            if (first) std::memcpy(to, before->data(), first);
                            std::memcpy(to + first, packet.data, count);
                            written = first + count;
                        }
                    }
                    if (!written) throw Failure{Fault::format, "sample"};
                    if (AMediaCodec_queueInputBuffer(decoder.codec, slot, 0, written, static_cast<uint64_t>(micros(packet.pts) + kBias), 0) != AMEDIA_OK)
                        throw Failure{Fault::decoder, "input"};
                }
                ++at; progress = Clock::now();
            }
            AMediaCodecBufferInfo info{};
            const auto slot = AMediaCodec_dequeueOutputBuffer(decoder.codec, &info, 3000);
            if (slot < 0) {
                if (slot != AMEDIACODEC_INFO_TRY_AGAIN_LATER && slot != AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED && slot != AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED)
                    throw Failure{Fault::decoder, "output"};
                if (Clock::now() - progress > std::chrono::seconds(5)) throw Failure{Fault::decoder, "no pictures"};
                continue;
            }
            progress = Clock::now();
            ended = info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM;
            const int64_t pts = info.presentationTimeUs - kBias;
            if ((ended && info.size == 0) || !std::binary_search(pass.show.begin(), pass.show.end(), pts)) {
                AMediaCodec_releaseOutputBuffer(decoder.codec, slot, false);
                continue;
            }
            Slot* to = place(group.turn, size, waited);
            if (!to) { AMediaCodec_releaseOutputBuffer(decoder.codec, slot, false); return false; }
            kept->push_back(to);
            to->pts = pts;
            while (reading.size() > 1) release.one();
            if (AMediaCodec_releaseOutputBuffer(decoder.codec, slot, true) != AMEDIA_OK) throw Failure{Fault::decoder, "picture"};
            AImage* image = nullptr;
            for (int tries = 0; !image && tries < 20000; ++tries) {
                const auto status = AImageReader_acquireNextImage(decoder.reader, &image);
                if (status != AMEDIA_OK && status != AMEDIA_IMGREADER_NO_BUFFER_AVAILABLE) break;
                if (!image) std::this_thread::sleep_for(std::chrono::microseconds(100));
            }
            AHardwareBuffer* buffer = nullptr;
            if (!image) throw Failure{Fault::decoder, "no image"};
            if (AImage_getHardwareBuffer(image, &buffer) != AMEDIA_OK || !buffer) { AImage_delete(image); throw Failure{Fault::decoder, "image buffer"}; }
            store_picture(*to, image, buffer, programs, external, client, create, attach, reading);
            progress = Clock::now();
        }
        return true;
    }
    void store_picture(Slot& to, AImage* image, AHardwareBuffer* buffer, const GLuint programs[2], GLuint external, PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client,
                       PFNEGLCREATEIMAGEKHRPROC create, PFNGLEGLIMAGETARGETTEXTURE2DOESPROC attach, std::deque<Shown>& reading) {
        AHardwareBuffer_Desc desc{};
        AHardwareBuffer_describe(buffer, &desc);
        AImageCropRect crop{0, 0, 0, 0};
        AImage_getCropRect(image, &crop);
        if (crop.right <= crop.left || crop.bottom <= crop.top) crop = {0, 0, film.width, film.height};
        const float w = static_cast<float>(std::max(desc.width, 1u)), h = static_cast<float>(std::max(desc.height, 1u));
        const float across = static_cast<float>(crop.right - crop.left), down = static_cast<float>(crop.bottom - crop.top);
        const EGLint attributes[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
        const EGLImageKHR picture = create(display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client(buffer), attributes);
        if (picture == EGL_NO_IMAGE_KHR) { AImage_delete(image); throw Failure{Fault::surface, "egl image"}; }
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_EXTERNAL_OES, external);
        attach(GL_TEXTURE_EXTERNAL_OES, picture);
        for (const GLenum key : {GL_TEXTURE_MIN_FILTER, GL_TEXTURE_MAG_FILTER}) glTexParameteri(GL_TEXTURE_EXTERNAL_OES, key, GL_LINEAR);
        for (const GLenum key : {GL_TEXTURE_WRAP_S, GL_TEXTURE_WRAP_T}) glTexParameteri(GL_TEXTURE_EXTERNAL_OES, key, GL_CLAMP_TO_EDGE);
        glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE); glDisable(GL_SCISSOR_TEST); glDisable(GL_DITHER);
        const GLenum whole = GL_COLOR_ATTACHMENT0;
        for (int n = 0; n < 2; ++n) {
            const int columns = n ? to.width / 2 : to.width, rows = n ? to.height / 2 : to.height;
            glUseProgram(programs[n]);
            glUniform4f(glGetUniformLocation(programs[n], "part"), static_cast<float>(crop.left) / w, static_cast<float>(crop.top) / h, across / w, down / h);
            glUniform4f(glGetUniformLocation(programs[n], "inside"), (static_cast<float>(crop.left) + 0.5f) / w, (static_cast<float>(crop.top) + 0.5f) / h,
                        (static_cast<float>(crop.right) - 0.5f) / w, (static_cast<float>(crop.bottom) - 0.5f) / h);
            // At full size a read in the middle of a pixel is that pixel.
            const float x = across / static_cast<float>(columns), y = down / static_cast<float>(rows);
            glUniform2f(glGetUniformLocation(programs[n], "spread"), x > 1.05f ? 0.25f * x / w : 0.0f, y > 1.05f ? 0.25f * y / h : 0.0f);
            glBindFramebuffer(GL_FRAMEBUFFER, to.frames[n]);
            glInvalidateFramebuffer(GL_FRAMEBUFFER, 1, &whole);
            glViewport(0, 0, columns, rows);
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        if (to.written) glDeleteSync(to.written);
        to.written = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
        reading.push_back({image, picture, glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0)});
        glFlush();
        if (glGetError() != GL_NO_ERROR) throw Failure{Fault::surface, "store picture"};
    }

    // ---- the screen
    void show() {
        {
            std::unique_lock<std::mutex> lock(mutex);
            changed.wait(lock, [&] { return stopping || refused || connected; });
            if (!connected) return;
        }
        const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
        struct Screen {
            Core& core;
            EGLContext context = EGL_NO_CONTEXT;
            EGLSurface surface = EGL_NO_SURFACE;
            void leave() {
                if (surface == EGL_NO_SURFACE) return;
                eglMakeCurrent(core.display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
                eglDestroySurface(core.display, surface);
                surface = EGL_NO_SURFACE;
            }
            ~Screen() {
                leave();
                if (context != EGL_NO_CONTEXT) eglDestroyContext(core.display, context);
                eglReleaseThread();
                std::lock_guard<std::mutex> lock(core.mutex);
                core.connected = false;
                core.changed.notify_all();
            }
        } out{*this};
        out.context = eglCreateContext(display, choice, shared, version);
        if (out.context == EGL_NO_CONTEXT) throw Failure{Fault::surface, "egl context"};
        const auto stamp = reinterpret_cast<PFNEGLPRESENTATIONTIMEANDROIDPROC>(eglGetProcAddress("eglPresentationTimeANDROID"));
        GLuint used = 0;
        int width = 0, height = 0;
        Pace pace;
        uint64_t drawn = 0; // the seek the clock belongs to
        while (true) {
            Slot* slot = nullptr;
            bool first = false;
            {
                std::unique_lock<std::mutex> lock(mutex);
                while (true) {
                    if (stopping || refused) return;
                    if (!playing || drawn != turn) pace.restart();
                    first = owed == turn;
                    if (ready.empty()) {
                        if (decoded_all && !first && drawn == turn) state.phase = static_cast<int>(Phase::beginning);
                        changed.wait(lock);
                        continue;
                    }
                    if (!first && !playing) { changed.wait(lock); continue; }
                    if (!first) {
                        const int64_t wait = pace.wait(ready.front()->pts, now_ns());
                        if (wait > 0) { changed.wait_for(lock, std::chrono::nanoseconds(wait)); continue; }
                    }
                    slot = ready.front(); ready.pop_front();
                    if (first) { owed = 0; drawn = turn; pace.restart(); }
                    const int64_t stalled = pace.take();
                    if (stalled) {
                        state.stalled_us += stalled / 1000; state.late = static_cast<uint32_t>(pace.late);
                        // Waiting for the file is not the decoder's fault.
                        if (stalled > 60000000 && !(reading && groups.empty())) behind = true;
                    }
                    break;
                }
            }
            if (out.surface == EGL_NO_SURFACE || slot->width != width || slot->height != height) {
                out.leave();
                width = slot->width; height = slot->height;
                // MPV's decoder lets go of the surface a moment after it is told to.
                const auto until = Clock::now() + std::chrono::milliseconds(2500);
                while (true) {
                    ANativeWindow_setBuffersGeometry(window, width, height, deep ? AHARDWAREBUFFER_FORMAT_R10G10B10A2_UNORM : AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM);
                    out.surface = eglCreateWindowSurface(display, choice, window, nullptr);
                    if (out.surface != EGL_NO_SURFACE) break;
                    if (Clock::now() > until) throw Failure{Fault::surface, "surface " + std::to_string(eglGetError())};
                    std::unique_lock<std::mutex> lock(mutex);
                    if (changed.wait_for(lock, std::chrono::milliseconds(15), [&] { return stopping; })) return;
                }
                if (!eglMakeCurrent(display, out.surface, out.surface, out.context)) throw Failure{Fault::surface, "surface context"};
                eglSwapInterval(display, 0);
                if (config.data_space) ANativeWindow_setBuffersDataSpace(window, config.data_space);
                if (!used) {
                    const char* tone = config.tone == Tone::pq ? "#define SDR\n#define PQ\n" : config.tone == Tone::hlg ? "#define SDR\n#define HLG\n" : "";
                    used = program(std::string("#version 310 es\n") + tone + kScreen);
                    glUseProgram(used);
                    const double peak = config.peak_nits > 0 ? config.peak_nits : config.tone == Tone::hlg ? 1000.0 : 10000.0;
                    glUniform1f(glGetUniformLocation(used, "peak"), static_cast<float>(peak / 203.0));
                    glUniform1i(glGetUniformLocation(used, "luma"), 0); glUniform1i(glGetUniformLocation(used, "chroma"), 1);
                }
            }
            glWaitSync(slot->written, 0, GL_TIMEOUT_IGNORED);
            glBindFramebuffer(GL_FRAMEBUFFER, 0);
            glViewport(0, 0, width, height);
            glDisable(GL_BLEND); glDisable(GL_DEPTH_TEST); glDisable(GL_CULL_FACE); glDisable(GL_SCISSOR_TEST);
            glUseProgram(used);
            glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D, slot->luma);
            glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D, slot->chroma);
            glDrawArrays(GL_TRIANGLES, 0, 3);
            slot->read = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
            // The film's own time, as the decoder stamps its pictures: falling times also keep the layer copy's
            // interpolation out of it.
            if (stamp) stamp(display, out.surface, (slot->pts + kBias) * 1000);
            if (!eglSwapBuffers(display, out.surface)) throw Failure{Fault::surface, "swap " + std::to_string(eglGetError())};
            std::lock_guard<std::mutex> lock(mutex);
            if (drawn == turn) state.position_us = std::max<int64_t>(slot->pts, 0);
            if (state.shown++ == 0) state.first_ms = static_cast<int>(std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - began).count());
            if (!stopping && drawn == turn) state.phase = static_cast<int>(Phase::showing);
            spare.push_back(slot);
            changed.notify_all();
        }
    }
};

Player::Player(ANativeWindow* window, const Config& config, State& state) : core(std::make_unique<Core>(window, config, state)) {}
Player::~Player() = default;
void Player::play(bool playing) { core->play(playing); }
void Player::seek(int64_t position_us) { core->seek(position_us); }
} // namespace quest::reverse
