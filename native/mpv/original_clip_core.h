#pragma once
// Packet-only export shared verbatim by Android JNI and the host integration fixture.
extern "C" {
#include <libavformat/avformat.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/mem.h>
#include <libavutil/spherical.h>
#include <libavutil/stereo3d.h>
}
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cerrno>
#include <deque>
#include <fcntl.h>
#include <memory>
#include <stdexcept>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>
#include "eye_cut.h"
#include "json_quote.h"

namespace quest::capture {
struct Control {
    std::atomic<bool> cancelled{false};
    std::atomic<int> progress{0};
    std::chrono::steady_clock::time_point deadline = std::chrono::steady_clock::now() + std::chrono::minutes(30);
    static int interrupt(void* value) {
        auto* self = static_cast<Control*>(value);
        return self->cancelled.load() || std::chrono::steady_clock::now() >= self->deadline;
    }
};
struct ClipError : std::runtime_error {
    int code;
    explicit ClipError(int result) : std::runtime_error(result == AVERROR(ENOSPC) ?
        "Not enough storage" : "Clip export failed"), code(result) {}
};
inline void check(int result) {
    if (result < 0) throw ClipError(result);
}
inline int64_t micros(int64_t value, AVRational base) {
    return value == AV_NOPTS_VALUE ? AV_NOPTS_VALUE : av_rescale_q(value, base, AV_TIME_BASE_Q);
}
struct Input {
    AVFormatContext* ctx = nullptr;
    std::deque<AVPacket*> queued;
    ~Input() { for (auto* item : queued) av_packet_free(&item); if (ctx) avformat_close_input(&ctx); }
    int read(AVPacket* item) {
        if (queued.empty()) return av_read_frame(ctx, item);
        auto* first = queued.front(); queued.pop_front(); av_packet_move_ref(item, first); av_packet_free(&first); return 0;
    }
    // Matroska omits the first reordered DTS values after a seek. Infer only this bounded prefix
    // backwards from the first real DTS and packet durations; never manufacture a new frame rate.
    void prime_video_timestamps(int video) {
        std::vector<AVPacket*> missing;
        int64_t anchor = AV_NOPTS_VALUE;
        size_t bytes = 0;
        for (int count = 0; count < 256; ++count) {
            AVPacket* item = av_packet_alloc(); if (!item) throw std::bad_alloc();
            const int code = av_read_frame(ctx, item);
            if (code < 0) { av_packet_free(&item); if (code != AVERROR_EOF) check(code); break; }
            queued.push_back(item); bytes += item->size;
            if (bytes > 32 * 1024 * 1024) throw std::runtime_error("Clip timestamps unavailable");
            if (item->stream_index != video) continue;
            if (item->dts != AV_NOPTS_VALUE) { anchor = item->dts; break; }
            missing.push_back(item);
            if (missing.size() >= 64) break;
        }
        if (missing.empty()) return;
        if (anchor == AV_NOPTS_VALUE) {
            int64_t previous = AV_NOPTS_VALUE;
            if (ctx->streams[video]->codecpar->video_delay > 0) throw std::runtime_error("Clip timestamps unavailable");
            for (auto* item : missing) {
                if (item->pts == AV_NOPTS_VALUE || (previous != AV_NOPTS_VALUE && item->pts < previous)) throw std::runtime_error("Clip timestamps unavailable");
                item->dts = previous = item->pts;
            }
            return;
        }
        for (auto it = missing.rbegin(); it != missing.rend(); ++it) {
            if ((*it)->duration <= 0) throw std::runtime_error("Clip timestamps unavailable");
            anchor -= (*it)->duration; (*it)->dts = anchor;
        }
    }
    int64_t origin() const { return ctx->start_time == AV_NOPTS_VALUE ? 0 : ctx->start_time; }
    void open(const std::string& path, const std::string& ca, Control& control, const std::string& proxy = {}) {
        ctx = avformat_alloc_context(); if (!ctx) throw std::bad_alloc();
        ctx->interrupt_callback = {Control::interrupt, &control};
        AVDictionary* options = nullptr;
        if (!proxy.empty()) av_dict_set(&options, "http_proxy", proxy.c_str(), 0);
        av_dict_set(&options, "tls_verify", "1", 0);
        if (!ca.empty()) av_dict_set(&options, "ca_file", ca.c_str(), 0);
        av_dict_set(&options, "rw_timeout", "15000000", 0);
        av_dict_set(&options, "user_agent", "Thru3D (original clip export)", 0);
        const int opened = avformat_open_input(&ctx, path.c_str(), nullptr, &options);
        av_dict_free(&options); check(opened); check(avformat_find_stream_info(ctx, nullptr));
        if (!ctx->pb || !(ctx->pb->seekable & AVIO_SEEKABLE_NORMAL)) throw std::runtime_error("This source cannot export clips");
    }
};
struct Output {
    AVFormatContext* ctx = nullptr;
    ~Output() { if (ctx) { if (ctx->pb) avio_closep(&ctx->pb); avformat_free_context(ctx); } }
};
// MediaStore already opened a fresh, seekable file. Borrow that descriptor for
// the synchronous export, including the muxer's header fixups. Kotlin owns close.
struct ClipOutput {
    AVFormatContext* ctx = nullptr;
    int fd = -1;
    int own = -1;
    ~ClipOutput() {
        free_context();
        if (own >= 0) ::close(own);
    }
    void free_context() {
        if (!ctx) return;
        if (ctx->pb) {
            av_freep(&ctx->pb->buffer);
            avio_context_free(&ctx->pb);
        }
        avformat_free_context(ctx);
    }
    static int write_bytes(void* opaque, const uint8_t* data, int size) {
        const int fd = static_cast<ClipOutput*>(opaque)->fd;
        for (int done = 0; done < size;) {
            const auto n = ::write(fd, data + done, size - done);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) return AVERROR(n == 0 ? EIO : errno);
            done += int(n);
        }
        return size;
    }
    static int64_t seek(void* opaque, int64_t offset, int whence) {
        const int fd = static_cast<ClipOutput*>(opaque)->fd;
        whence &= ~AVSEEK_FORCE;
        if (whence == AVSEEK_SIZE) {
            struct stat info{};
            return fstat(fd, &info) == 0 ? info.st_size : AVERROR(errno);
        }
        const auto position = lseek(fd, offset, whence);
        return position < 0 ? AVERROR(errno) : position;
    }
    void attach(int descriptor) {
        fd = descriptor;
        if (lseek(fd, 0, SEEK_SET) < 0) throw ClipError(AVERROR(errno));
        constexpr int capacity = 128 * 1024;
        auto* bytes = static_cast<uint8_t*>(av_malloc(capacity));
        if (!bytes) throw std::bad_alloc();
        ctx->pb = avio_alloc_context(bytes, capacity, 1, this, nullptr, write_bytes, seek);
        if (!ctx->pb) { av_free(bytes); throw std::bad_alloc(); }
        ctx->flags |= AVFMT_FLAG_CUSTOM_IO;
    }
    /** A file of our own by its path, or the one Kotlin holds open as /proc/self/fd/N. That link is written through
     * the handle itself: opening it asks the system for the file once more, and a PICO Space Pro refuses a recording
     * it has just let the app create. */
    void open(const std::string& path) {
        constexpr char link[] = "/proc/self/fd/";
        if (path.rfind(link, 0) == 0) {
            const int held = std::stoi(path.substr(sizeof(link) - 1));
            struct stat info{};
            // Left by an attempt before this one, which may have been the longer.
            if (fstat(held, &info) == 0 && info.st_size > 0 && ftruncate(held, 0) < 0) throw ClipError(AVERROR(errno));
            attach(held);
            return;
        }
        own = ::open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
        if (own < 0) throw ClipError(AVERROR(errno));
        attach(own);
    }
};
// A loop saved without encoding starts at the keyframe before its A. An MP4 says from where it is shown, so the clip
// begins at A for a player; the pictures before it stay in the file for the decoder. Matroska has no way to say it.
inline bool mp4_holds(const AVOutputFormat* mp4, const AVCodecParameters& video, const AVCodecParameters* audio) {
    return mp4 && avformat_query_codec(mp4, video.codec_id, FF_COMPLIANCE_NORMAL) == 1 &&
        (!audio || (audio->codec_id != AV_CODEC_ID_TRUEHD && avformat_query_codec(mp4, audio->codec_id, FF_COMPLIANCE_NORMAL) == 1));
}
// Where a film holds its eyes and what it is wrapped around, for players that do not know thru3d_mode.
struct Marks {
    int stereo = 0; // 1 side by side, 2 one above the other
    int sphere = 0; // as in video_geometry.gd: 1 the half ahead, 3 all around; the lens of a 2 has no common mark
};
// From the layout as Kotlin and Godot write it, without spaces.
inline Marks marks(const std::string& mode) {
    const auto has = [&](const char* entry) { return mode.find(entry) != std::string::npos; };
    Marks value;
    if (has("\"stereo_sbs\":true") && !has("\"swap_eyes\":true")) value.stereo = has("\"top_bottom\":true") ? 2 : 1; // no mark says right eye first
    value.sphere = has("\"geometry\":1") ? 1 : has("\"geometry\":3") ? 3 : 0;
    return value;
}
// Apple's players open HEVC only as hvc1, which keeps its parameter sets in the header alone. A transport stream repeats
// them in its pictures and may change them on the way: FFmpeg would drop those, so that one keeps its hev1.
inline uint32_t hevc_tag(const AVCodecParameters& par, bool dolby_only) {
    if (par.extradata_size < 1 || par.extradata[0] != 1) return 0;
    return dolby_only ? MKTAG('d', 'v', 'h', '1') : MKTAG('h', 'v', 'c', '1');
}
#if LIBAVFORMAT_VERSION_MAJOR < 62
inline void mark(AVStream& target, const Marks&) { if (target.codecpar->codec_id == AV_CODEC_ID_HEVC) target.codecpar->codec_tag = hevc_tag(*target.codecpar, false); } // the PC
#else
inline void mark(AVStream& target, const Marks& marks) {
    auto& par = *target.codecpar;
    const auto held = [&](AVPacketSideDataType type) { return av_packet_side_data_get(par.coded_side_data, par.nb_coded_side_data, type); };
    const auto add = [&](AVPacketSideDataType type, void* data, size_t size) {
        av_packet_side_data_remove(par.coded_side_data, &par.nb_coded_side_data, type);
        if (!av_packet_side_data_add(&par.coded_side_data, &par.nb_coded_side_data, type, data, size, 0)) { av_free(data); throw std::bad_alloc(); }
    };
    if (par.codec_id == AV_CODEC_ID_HEVC) {
        const auto* found = held(AV_PKT_DATA_DOVI_CONF);
        const auto* dolby = found ? reinterpret_cast<const AVDOVIDecoderConfigurationRecord*>(found->data) : nullptr;
        par.codec_tag = hevc_tag(par, dolby && !dolby->dv_bl_signal_compatibility_id);
    }
    if (marks.stereo && !(target.disposition & AV_DISPOSITION_MULTILAYER)) {
        size_t size = 0;
        auto* eyes = av_stereo3d_alloc_size(&size); if (!eyes) throw std::bad_alloc();
        eyes->type = marks.stereo == 2 ? AV_STEREO3D_TOPBOTTOM : AV_STEREO3D_SIDEBYSIDE;
        add(AV_PKT_DATA_STEREO3D, eyes, size);
    }
    if (const auto* found = held(AV_PKT_DATA_STEREO3D)) {
        // FFmpeg's vexu cannot say how two eyes share one picture, and readers take its "unknown" over what st3d says.
        auto* eyes = reinterpret_cast<AVStereo3D*>(found->data);
        if ((eyes->type == AV_STEREO3D_SIDEBYSIDE || eyes->type == AV_STEREO3D_TOPBOTTOM) && !eyes->flags) {
            eyes->view = AV_STEREO3D_VIEW_UNSPEC; eyes->primary_eye = AV_PRIMARY_EYE_NONE;
        }
    }
    if (marks.sphere && !held(AV_PKT_DATA_SPHERICAL)) {
        size_t size = 0;
        auto* sphere = av_spherical_alloc(&size); if (!sphere) throw std::bad_alloc();
        sphere->projection = marks.sphere == 3 ? AV_SPHERICAL_EQUIRECTANGULAR : AV_SPHERICAL_EQUIRECTANGULAR_TILE;
        if (marks.sphere == 1) sphere->bound_left = sphere->bound_right = 1u << 30; // a quarter of the way round on each side
        add(AV_PKT_DATA_SPHERICAL, sphere, size);
    }
}
#endif
inline constexpr const char* hidden_lead_key = "thru3d_lead";
inline constexpr int64_t longest_lead_us = 10000000;
// Bookmarks are whole milliseconds, which can fall just behind the picture they were set on.
inline constexpr int64_t bookmark_rounding_us = 1000;
// How far behind its picture a film's sound may lie in the file.
inline constexpr int64_t interleave_us = 10000000;
using Packet = std::unique_ptr<AVPacket, void(*)(AVPacket*)>;
inline Packet packet() { return {av_packet_alloc(), [](AVPacket* p) { av_packet_free(&p); }}; }

inline std::string clip(const std::string& path, int output_fd, int64_t start, int64_t end,
                        int selected_audio, const std::string& audio_path, const std::string& ca,
                        const std::string& mode, Control& control,
                        const std::string& proxy = {}, const std::string& audio_proxy = {}, const EyeCut& cut = {}, const Marks& shown_as = {}, bool allow_mp4 = true) {
    const char* stage = "input";
    const char* container = "";
    try {
        if (start < 0 || end <= start) throw std::runtime_error("Recording is empty");
        Input input, extra;
        input.open(path, ca, control, proxy);
        const int video = av_find_best_stream(input.ctx, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0); check(video);
        Input* audio_source = &input;
        int audio = selected_audio;
        if (!audio_path.empty()) {
            extra.open(audio_path, ca, control, audio_proxy); audio_source = &extra;
            audio = av_find_best_stream(extra.ctx, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0); check(audio);
        } else if (audio == -2) {
            audio = av_find_best_stream(input.ctx, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
            if (audio == AVERROR_STREAM_NOT_FOUND) audio = -1;
            else check(audio);
        }
        if (audio >= static_cast<int>(audio_source->ctx->nb_streams) || (audio >= 0 &&
            audio_source->ctx->streams[audio]->codecpar->codec_type != AVMEDIA_TYPE_AUDIO))
            throw std::runtime_error("Audio track unavailable for export");
        std::unique_ptr<EyeFilter> eye;
        if (cut) {
            stage = "eye";
            check(av_seek_frame(input.ctx, video, av_rescale_q(start + input.origin(), AV_TIME_BASE_Q,
                input.ctx->streams[video]->time_base), AVSEEK_FLAG_BACKWARD));
            auto key = packet(); if (!key) throw std::bad_alloc();
            int code = 0;
            while ((code = av_read_frame(input.ctx, key.get())) >= 0 && (key->stream_index != video || !(key->flags & AV_PKT_FLAG_KEY))) {
                if (Control::interrupt(&control)) throw std::runtime_error("Clip export cancelled");
                av_packet_unref(key.get());
            }
            check(code);
            eye = std::make_unique<EyeFilter>(cut, *input.ctx->streams[video], *key);
        }
        const bool use_mp4 = allow_mp4 && mp4_holds(av_guess_format("mp4", nullptr, nullptr), *input.ctx->streams[video]->codecpar,
            audio < 0 ? nullptr : audio_source->ctx->streams[audio]->codecpar);
        container = use_mp4 ? "mp4" : "mkv";
        stage = "output";
        ClipOutput output;
        check(avformat_alloc_output_context2(&output.ctx, nullptr, use_mp4 ? "mp4" : "matroska", nullptr));
        if (!output.ctx) throw std::runtime_error("Lossless container unavailable");
        output.ctx->interrupt_callback = {Control::interrupt, &control};
        output.ctx->avoid_negative_ts = use_mp4 ? 0 : AVFMT_AVOID_NEG_TS_MAKE_NON_NEGATIVE;
        auto add_stream = [&](const AVStream* source) {
            auto* target = avformat_new_stream(output.ctx, nullptr); if (!target) throw std::bad_alloc();
            check(avcodec_parameters_copy(target->codecpar, source->codecpar));
            target->codecpar->codec_tag = 0; target->time_base = source->time_base;
            target->avg_frame_rate = source->avg_frame_rate; target->disposition = source->disposition;
            check(av_dict_copy(&target->metadata, source->metadata, 0));
            return target->index;
        };
        const int out_video = add_stream(input.ctx->streams[video]);
        if (eye) eye->describe(*output.ctx->streams[out_video]);
        if (use_mp4) {
            mark(*output.ctx->streams[out_video], shown_as);
            output.ctx->strict_std_compliance = FF_COMPLIANCE_UNOFFICIAL; // else FFmpeg leaves out the marks and Dolby Vision's record
        }
        const int out_audio = audio < 0 ? -1 : add_stream(audio_source->ctx->streams[audio]);
        av_dict_set(&output.ctx->metadata, "thru3d_mode", mode.c_str(), 0);
        const auto base = input.ctx->streams[video]->time_base;
        auto seek = [](Input& source, int stream, int64_t position) {
            return av_seek_frame(source.ctx, stream, av_rescale_q(position + source.origin(), AV_TIME_BASE_Q,
                source.ctx->streams[stream]->time_base), AVSEEK_FLAG_BACKWARD);
        };
        stage = "seek";
        auto main_packet = packet(), audio_packet = packet();
        if (!main_packet || !audio_packet) throw std::bad_alloc();
        // The last key picture not after A. A transport stream has no list of them: a jump lands on any picture, and the
        // next key one is then too late. So look from further and further back, as far as a clip may begin before its A;
        // and from before the film's zero, which is its sound's where that begins ahead of the first picture.
        int64_t first = AV_NOPTS_VALUE, from = start;
        for (int64_t back = 0;; back = back ? back * 2 : 1250000) {
            const int64_t position = std::max<int64_t>(-1000000, start - back);
            const int moved = seek(input, video, position);
            if (moved < 0 && back) break; // what was found nearer stays
            check(moved);
            int64_t found = AV_NOPTS_VALUE;
            int read = 0;
            while ((read = av_read_frame(input.ctx, main_packet.get())) >= 0) {
                if (Control::interrupt(&control)) throw std::runtime_error("Clip export cancelled");
                const bool key = main_packet->stream_index == video && (main_packet->flags & AV_PKT_FLAG_KEY) && main_packet->pts != AV_NOPTS_VALUE;
                const auto time = key ? micros(main_packet->pts, base) - input.origin() : 0;
                av_packet_unref(main_packet.get());
                if (!key) continue;
                if (found == AV_NOPTS_VALUE || time <= start) found = time;
                if (!back || time > start) break;
            }
            if (read < 0 && read != AVERROR_EOF) check(read);
            if (found != AV_NOPTS_VALUE && (first == AV_NOPTS_VALUE || found < first)) { first = found; from = position; }
            if ((first != AV_NOPTS_VALUE && first <= start) || position < 0 || back >= longest_lead_us) break;
        }
        if (first == AV_NOPTS_VALUE || first >= end) throw std::runtime_error("Recording is too short");
        if (start - first > longest_lead_us) throw std::runtime_error("Keyframe too far from recording start");
        // The clip's own zero, and where its last picture ends.
        const int64_t zero = use_mp4 ? std::max(first, start - bookmark_rounding_us) : first;
        const int64_t shown_end = use_mp4 ? end - bookmark_rounding_us : end;
        if (zero > first) av_dict_set(&output.ctx->metadata, hidden_lead_key, std::to_string((zero - first + 999) / 1000).c_str(), 0);
        output.attach(output_fd);
        stage = "header";
        AVDictionary* options = nullptr;
        if (use_mp4) { av_dict_set(&options, "movflags", "+use_metadata_tags", 0); av_dict_set(&options, "write_tmcd", "0", 0); }
        const int header = avformat_write_header(output.ctx, &options); av_dict_free(&options); check(header);
        // Read the start again: interleaved audio before the first key packet may belong after its PTS.
        check(seek(input, video, from));
        if (extra.ctx) check(seek(extra, audio, first));
        input.prime_video_timestamps(video);
        bool video_done = false, audio_done = audio < 0, video_started = false;
        bool have_main = false, have_audio = false;
        int video_packets = 0;
        int shown = 0;
        int64_t last_video = AV_NOPTS_VALUE, last_shown = AV_NOPTS_VALUE;
        auto timestamp = [](Input& source, AVPacket* item, bool decode) {
            const auto value = decode && item->dts != AV_NOPTS_VALUE ? item->dts : item->pts;
            const auto time = micros(value, source.ctx->streams[item->stream_index]->time_base);
            if (time == AV_NOPTS_VALUE) throw std::runtime_error("Clip timestamps unavailable");
            return time - source.origin();
        };
        auto fetch = [&](Input& source, AVPacket* item, bool main) {
            while ((main ? !(video_done && (extra.ctx || audio_done)) : !audio_done)) {
                if (Control::interrupt(&control)) throw std::runtime_error("Clip export cancelled");
                const int code = source.read(item);
                if (code == AVERROR_EOF) { if (main) { video_done = true; if (!extra.ctx) audio_done = true; } else audio_done = true; return false; }
                check(code);
                const bool is_video = main && item->stream_index == video;
                const bool is_audio = item->stream_index == audio && ((!main && extra.ctx) || (main && !extra.ctx));
                // Sound that ended early must not send the export on through the rest of the film.
                if (is_video && video_done && (item->dts != AV_NOPTS_VALUE || item->pts != AV_NOPTS_VALUE) &&
                    timestamp(source, item, true) >= end + interleave_us) audio_done = true;
                if ((!is_video && !is_audio) || (is_video && video_done) || (is_audio && audio_done)) { av_packet_unref(item); continue; }
                const auto time = timestamp(source, item, true);
                if (time >= end) { if (is_video) video_done = true; else audio_done = true; av_packet_unref(item); continue; }
                if (is_video && !video_started) {
                    if (!(item->flags & AV_PKT_FLAG_KEY) || timestamp(source, item, false) != first) { av_packet_unref(item); continue; }
                    video_started = true;
                }
                if (is_audio && timestamp(source, item, false) < first) { av_packet_unref(item); continue; }
                return true;
            }
            return false;
        };
        while (true) {
            stage = "read";
            if (!have_main) have_main = fetch(input, main_packet.get(), true);
            if (extra.ctx && !have_audio) have_audio = fetch(extra, audio_packet.get(), false);
            if (!have_main && !have_audio) break;
            const bool from_audio = have_audio && (!have_main || timestamp(extra, audio_packet.get(), true) < timestamp(input, main_packet.get(), true));
            auto& source = from_audio ? extra : input;
            auto* item = from_audio ? audio_packet.get() : main_packet.get();
            const bool is_video = !from_audio && item->stream_index == video;
            const auto source_base = source.ctx->streams[item->stream_index]->time_base;
            if (is_video) {
                const auto time = timestamp(source, item, false);
                ++video_packets; last_video = std::max(last_video, time);
                if (time >= zero && time < shown_end) { ++shown; last_shown = std::max(last_shown, time); }
                else if (use_mp4 && time >= shown_end) item->flags |= AV_PKT_FLAG_DISCARD; // only there for pictures before it
                control.progress.store(int(std::clamp<int64_t>((last_video - first) * 98 / (end - first), 0, 98)));
            }
            if (is_video && eye) eye->apply(item);
            const auto offset = av_rescale_q(zero + source.origin(), AV_TIME_BASE_Q, source_base);
            if (item->pts != AV_NOPTS_VALUE) item->pts -= offset;
            if (item->dts != AV_NOPTS_VALUE) item->dts -= offset;
            const int index = is_video ? out_video : out_audio;
            av_packet_rescale_ts(item, source_base, output.ctx->streams[index]->time_base);
            item->stream_index = index; item->pos = -1;
            stage = "write";
            check(av_interleaved_write_frame(output.ctx, item)); av_packet_unref(item);
            if (from_audio) have_audio = false; else have_main = false;
        }
        if (Control::interrupt(&control)) throw std::runtime_error("Clip export cancelled");
        if (shown < 2) throw std::runtime_error("Recording is too short");
        stage = "trailer";
        check(av_write_trailer(output.ctx)); avio_flush(output.ctx->pb); check(output.ctx->pb->error);
        control.progress.store(99); // Publication, not packet copying, owns completion.
        return "{\"state\":\"saved\",\"extension\":\"" + std::string(container) +
            "\",\"start_us\":" + std::to_string(zero) + ",\"end_us\":" + std::to_string(last_shown) +
            ",\"lead_us\":" + std::to_string(std::max<int64_t>(0, start - zero)) + ",\"hidden_us\":" + std::to_string(zero - first) +
            ",\"video_packets\":" + std::to_string(video_packets) + "}";
    } catch (const std::exception& error) {
        const auto* failure = dynamic_cast<const ClipError*>(&error);
        return "{\"state\":\"error\",\"error\":" + json_quote(error.what()) +
            ",\"stage\":" + json_quote(stage) + ",\"container\":" + json_quote(container) + ",\"code\":" + std::to_string(failure ? failure->code : 0) + "}";
    }
}
/** Why a recording was not saved, as Kotlin logs it: the step, and the system's or FFmpeg's own number. */
inline std::string save_failure(const std::exception& error, const char* stage) {
    const auto* failure = dynamic_cast<const ClipError*>(&error);
    return "{\"state\":\"error\",\"error\":" + json_quote(error.what()) + ",\"stage\":" + json_quote(stage) +
        ",\"code\":" + std::to_string(failure ? failure->code : 0) + "}";
}
// Writing failed, and not for want of room: the film's own side had been read well enough to begin.
inline bool mp4_refused(const std::string& report) {
    return report.find("\"container\":\"mp4\"") != std::string::npos && report.find("\"state\":\"error\"") != std::string::npos &&
        report.find("Not enough storage") == std::string::npos && (report.find("\"stage\":\"header\"") != std::string::npos ||
        report.find("\"stage\":\"write\"") != std::string::npos || report.find("\"stage\":\"trailer\"") != std::string::npos);
}
}
