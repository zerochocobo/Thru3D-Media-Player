#include "pcvr_fel.h"
#include <cstring>
#include <godot_cpp/variant/utility_functions.hpp>
extern "C" {
#include <libavutil/hwcontext.h>
}
using godot::UtilityFunctions;

namespace {
const AVDOVIDecoderConfigurationRecord *record(const AVStream *stream) {
    for (int i = 0; i < stream->codecpar->nb_coded_side_data; ++i) {
        const AVPacketSideData &data = stream->codecpar->coded_side_data[i];
        if (data.type == AV_PKT_DATA_DOVI_CONF && data.size >= sizeof(AVDOVIDecoderConfigurationRecord))
            return reinterpret_cast<const AVDOVIDecoderConfigurationRecord *>(data.data);
    }
    return nullptr;
}
// MP4 and Matroska write a NAL's length before it. Transport streams have start codes.
int length_size(const AVCodecParameters *par) {
    return par->extradata_size >= 23 && par->extradata[0] == 1 ? 1 + (par->extradata[21] & 3) : 0;
}
constexpr int64_t SAME = 1000; // one presentation time in microseconds, rounded twice
}

void pcvr_plain_rpu(AVPacket *packet, const AVStream *video) {
    const int prefix = length_size(video->codecpar);
    if (!prefix) return;
    int at = 0, size = 0;
    for (int next = 0; next < packet->size; next = at + size) {
        if (packet->size - next <= prefix) return;
        uint32_t length = 0;
        for (int i = 0; i < prefix; ++i) length = length << 8 | packet->data[next + i];
        at = next + prefix;
        if (length < 4 || length > static_cast<uint32_t>(packet->size - at)) return;
        size = static_cast<int>(length);
    }
    if (!size || packet->data[at] != 62 << 1) return;
    std::vector<uint8_t> raw;
    for (int i = at + 2, zeros = 0; i < at + size; ++i) {
        const uint8_t value = packet->data[i];
        if (zeros >= 2 && value == 3) { zeros = 0; continue; }
        zeros = value ? 0 : zeros + 1;
        raw.push_back(value);
    }
    const size_t bits = raw.size() * 8;
    size_t place = 0;
    const auto bit = [&](size_t i) { return i < bits ? raw[i / 8] >> (7 - i % 8) & 1 : 0; };
    const auto take = [&](int count) {
        uint32_t value = 0;
        while (count--) value = value << 1 | bit(place++);
        return value;
    };
    const auto number = [&] {
        int zeros = 0;
        while (zeros < 24 && place < bits && !bit(place)) { ++place; ++zeros; }
        return take(zeros + 1) - 1;
    };
    take(14);
    const uint32_t format = take(11);
    take(8);
    if (!take(1)) return;
    take(1);
    if (!take(2)) number();
    take(3);
    if (format & 0x700) return;
    number();
    const size_t from = place;
    if (number() <= 8 || place >= bits) return;
    // Whole bytes go, so that what is aligned stays aligned.
    int keep = 1;
    while ((place - from - keep) % 8) keep += 2;
    const uint32_t code = keep == 1 ? 1 : 1 << (keep / 2) | (keep == 3);
    std::vector<uint8_t> plain((bits - (place - from) + keep + 7) / 8);
    size_t filled = 0;
    const auto put = [&](int value) { plain[filled / 8] |= value << (7 - filled % 8); ++filled; };
    for (size_t i = 0; i < from; ++i) put(bit(i));
    for (int i = keep - 1; i >= 0; --i) put(code >> i & 1);
    for (size_t i = place; i < bits; ++i) put(bit(i));
    std::vector<uint8_t> nal(packet->data + at, packet->data + at + 2);
    int zeros = 0;
    for (const uint8_t value : plain) {
        if (zeros >= 2 && value <= 3) { nal.push_back(3); zeros = 0; }
        zeros = value ? 0 : zeros + 1;
        nal.push_back(value);
    }
    const int added = static_cast<int>(nal.size()) - size;
    if (added > 0 ? av_grow_packet(packet, added) < 0 : av_packet_make_writable(packet) < 0) return;
    if (added < 0) av_shrink_packet(packet, packet->size + added);
    memcpy(packet->data + at, nal.data(), nal.size());
    for (int i = 0; i < prefix; ++i) packet->data[at - 1 - i] = static_cast<uint8_t>(nal.size() >> (8 * i));
}

bool PcvrFel::listed(const AVStream *video) {
    const auto *conf = record(video);
    return video->codecpar->codec_id == AV_CODEC_ID_HEVC && conf && conf->dv_profile == 7 && conf->el_present_flag && conf->rpu_present_flag;
}

int PcvrFel::profile(const AVStream *video) {
    const auto *conf = record(video);
    return conf ? conf->dv_profile : 0;
}

void PcvrFel::follow(const AVCodecContext *base, const AVStream *video) {
    drop();
    first = base && base->hw_device_ctx ? base : nullptr;
    unit = video->time_base;
    prefix = length_size(video->codecpar);
    empty = damaged = 0;
    failed = false;
}

void PcvrFel::halt() {
    for (auto &item : ready) av_frame_free(&item.frame);
    ready.clear();
    start.clear();
    sent.clear();
    previous = key = INT64_MIN;
    running = reordered = false;
}

void PcvrFel::flush() {
    halt();
    for (auto *&frame : waiting) av_frame_free(&frame);
    waiting.clear();
    over = false;
    if (context) avcodec_flush_buffers(context);
}

void PcvrFel::drop() {
    flush();
    avcodec_free_context(&context);
}

// Damage: what comes next can no longer be told apart. Begins again at the next key picture.
void PcvrFel::again() {
    if (++damaged > 24) return fail("second decoder");
    start.clear();
    sent.clear();
    previous = INT64_MIN;
    running = reordered = false;
    avcodec_flush_buffers(context);
}

void PcvrFel::fail(const char *reason) {
    UtilityFunctions::print("Dolby Vision without its second layer: ", reason);
    halt();
    avcodec_free_context(&context);
    failed = true;
}

bool PcvrFel::extract(const AVPacket *packet, Unit &out) {
    if (!prefix) return out.extract(packet->data, packet->size);
    scratch.clear();
    const uint8_t *at = packet->data, *const last = at + packet->size;
    while (last - at > prefix) {
        uint32_t size = 0;
        for (int i = 0; i < prefix; ++i) size = size << 8 | *at++;
        if (size < 2 || size > static_cast<size_t>(last - at)) return false;
        if (at[0] >> 1 == 63) {
            scratch.insert(scratch.end(), {0, 0, 0, 1});
            scratch.insert(scratch.end(), at, at + size);
        }
        at += size;
    }
    return out.extract(scratch.data(), static_cast<int>(scratch.size()));
}

bool PcvrFel::open() {
    context = avcodec_alloc_context3(first->codec);
    if (!context) return false;
    context->pkt_timebase = AV_TIME_BASE_Q;
    context->hw_device_ctx = av_buffer_ref(first->hw_device_ctx);
    context->get_format = first->get_format;
    context->extra_hw_frames = first->extra_hw_frames;
    context->profile = AV_PROFILE_HEVC_MAIN_10;
    if (context->hw_device_ctx && avcodec_open2(context, first->codec, nullptr) >= 0) return true;
    avcodec_free_context(&context);
    return false;
}

void PcvrFel::feed(const AVPacket *packet) {
    if (!first || failed) return;
    // The second layer is empty in many films. It costs nothing until a picture asks for it.
    if (empty >= 48) {
        if (running) {
            halt();
            avcodec_flush_buffers(context);
        }
        return;
    }
    Unit unit;
    if (packet->pts == AV_NOPTS_VALUE || !extract(packet, unit)) return;
    unit.pts = moment(packet->pts);
    if (unit.irap) {
        if (key != INT64_MIN && unit.pts > key) gap = std::max(gap, unit.pts - key);
        key = unit.pts;
    } else if (packet->flags & AV_PKT_FLAG_KEY) apart = true;
    if (running) return send(unit);
    start.push_back(std::move(unit));
    if (!quest::fel_random_access(start, false)) {
        if (start.size() > 96) start.clear();
        return;
    }
    if (!context && !open()) return fail("no second decoder");
    running = true;
    // Sending may end in halt(), which empties the queue.
    while (running && !start.empty()) {
        const Unit next = std::move(start.front());
        start.pop_front();
        send(next);
    }
}

void PcvrFel::send(const Unit &unit) {
    AVPacket *packet = av_packet_alloc();
    if (!packet || av_new_packet(packet, static_cast<int>(unit.bytes.size())) < 0) {
        av_packet_free(&packet);
        return fail("memory");
    }
    memcpy(packet->data, unit.bytes.data(), unit.bytes.size());
    packet->pts = unit.pts;
    if (unit.irap) packet->flags |= AV_PKT_FLAG_KEY;
    int result = avcodec_send_packet(context, packet);
    if (result == AVERROR(EAGAIN)) {
        collect();
        if (context) result = avcodec_send_packet(context, packet);
    }
    av_packet_free(&packet);
    if (!context) return;
    if (result < 0) return result == AVERROR_INVALIDDATA ? again() : fail("second decoder");
    if (previous != INT64_MIN && unit.pts < previous) reordered = true;
    previous = unit.pts;
    sent.insert(unit.pts);
    collect();
    // A packet gave no picture. Told by their order alone, all later ones would be taken for the one before.
    if (running && !reordered && sent.size() > static_cast<size_t>(std::max(0, context->has_b_frames))) again();
}

void PcvrFel::collect() {
    while (context) {
        AVFrame *frame = av_frame_alloc();
        const int got = frame ? avcodec_receive_frame(context, frame) : AVERROR(ENOMEM);
        if (got < 0) {
            av_frame_free(&frame);
            if (got == AVERROR_INVALIDDATA) again();
            else if (got == AVERROR_EOF) sent.clear();
            else if (got != AVERROR(EAGAIN)) fail("second decoder");
            return;
        }
        // Some files keep a first layer without B pictures over a second one with them. The packets
        // are then stamped in the order of display, unlike the pictures in them.
        const auto at = reordered ? sent.find(frame->pts) : sent.begin();
        if (frame->format != AV_PIX_FMT_D3D11) {
            av_frame_free(&frame);
            return fail("no room on the graphics card");
        }
        if (at == sent.end()) {
            av_frame_free(&frame);
            continue;
        }
        ready.push_back({frame, *at});
        sent.erase(sent.begin(), std::next(at)); // they come in the order of display
        damaged = 0;
        if (ready.size() > MOST) {
            av_frame_free(&ready.front().frame);
            ready.pop_front();
        }
    }
}

// No more packets come. What is on its way does.
void PcvrFel::end() {
    if (!context || !running) return;
    avcodec_send_packet(context, nullptr);
    collect();
    sent.clear();
}

int PcvrFel::receive(AVCodecContext *base, AVFrame *out) {
    while (!over && waiting.size() < MOST) {
        AVFrame *frame = av_frame_alloc();
        const int got = frame ? avcodec_receive_frame(base, frame) : AVERROR(ENOMEM);
        if (got >= 0) {
            waiting.push_back(frame);
            if (first && !failed && frame->format != AV_PIX_FMT_D3D11) fail("the first one is not on the graphics card");
            continue;
        }
        av_frame_free(&frame);
        if (got == AVERROR_EOF) over = true;
        else if (got != AVERROR(EAGAIN)) return got;
        break;
    }
    if (waiting.empty()) return over ? AVERROR_EOF : AVERROR(EAGAIN);
    AVFrame *frame = waiting.front();
    const int64_t at = moment(frame->pts);
    AVFrame *second = nullptr;
    if (at != AV_NOPTS_VALUE && first) {
        while (!ready.empty() && ready.front().at < at - SAME) {
            av_frame_free(&ready.front().frame);
            ready.pop_front();
        }
        if (!ready.empty() && ready.front().at <= at + SAME) {
            second = ready.front().frame;
            ready.pop_front();
        } else if (!over && waiting.size() < MOST) {
            const auto coming = sent.lower_bound(at - SAME);
            if ((coming != sent.end() && *coming <= at + SAME) || (!start.empty() && start.front().irap && start.front().pts <= at + SAME))
                return AVERROR(EAGAIN);
        }
    }
    waiting.pop_front();
    av_frame_unref(out);
    av_frame_move_ref(out, frame);
    av_frame_free(&frame);
    const AVFrameSideData *side = av_frame_get_side_data(out, AV_FRAME_DATA_DOVI_METADATA);
    if (side) {
        const auto data = reinterpret_cast<const AVDOVIMetadata *>(side->data);
        const AVDOVIRpuDataHeader *header = av_dovi_get_header(data);
        const AVDOVIDataMapping *mapping = av_dovi_get_mapping(data);
        const uint64_t one = 1ull << std::min<int>(header->coef_log2_denom, 63);
        bool nothing = !header->disable_residual_flag && mapping->nlq_method_idc == AV_DOVI_NLQ_LINEAR_DZ, some = nothing;
        for (const auto &nlq : mapping->nlq) {
            nothing = nothing && !nlq.nlq_offset && nlq.vdr_in_max == one && !nlq.linear_deadzone_slope && !nlq.linear_deadzone_threshold;
        }
        some = some && !nothing;
        empty = nothing ? empty + 1 : 0;
        if (some) kind = FULL;
        else if (nothing && kind == UNKNOWN) kind = MINIMAL;
        if (nothing) av_frame_free(&second);
    }
    // Both together are HDR10's values. A first layer that is something else says the file is mislabelled.
    if (second && out->color_trc != AVCOL_TRC_SMPTE2084 && out->color_trc != AVCOL_TRC_UNSPECIFIED) av_frame_free(&second);
    if (second) {
        out->opaque_ref = av_buffer_create(reinterpret_cast<uint8_t *>(second), sizeof(AVFrame),
            [](void *, uint8_t *data) {
                AVFrame *frame = reinterpret_cast<AVFrame *>(data);
                av_frame_free(&frame);
            }, nullptr, AV_BUFFER_FLAG_READONLY);
        if (!out->opaque_ref) av_frame_free(&second);
    }
    return 0;
}

std::unique_ptr<PcvrFelTracks> PcvrFelTracks::find(const AVFormatContext *format, int best) {
    // A disc's title comes as its transport stream, or from Thru3D-Stereo.dll when it has several clips.
    const bool transport = !strcmp(format->iformat->name, "mpegts") || !strcmp(format->iformat->name, "thru3d_stereo");
    AVStream *pair[2] = {};
    for (unsigned i = 0; i < format->nb_streams; ++i) for (unsigned j = 0; j < format->nb_streams; ++j) {
        AVStream *one = format->streams[i], *two = format->streams[j];
        const AVCodecParameters *a = one->codecpar, *b = two->codecpar;
        if (i == j || a->codec_id != AV_CODEC_ID_HEVC || b->codec_id != AV_CODEC_ID_HEVC || !a->width ||
            !((b->width == a->width && b->height == a->height) || (b->width * 2 == a->width && b->height * 2 == a->height))) continue;
        const auto *first = record(one), *second = record(two);
        const bool said = second && second->dv_profile == 7 && second->el_present_flag && second->rpu_present_flag &&
            !second->bl_present_flag && (!first || (first->dv_profile == 7 && first->bl_present_flag && !first->el_present_flag));
        // A disc says it by the numbers alone.
        const bool disc = transport && one->id == 0x1011 && two->id == 0x1015 && (!second || said);
        if (!said && !disc) continue;
        if (pair[0] && int(i) != best && int(j) != best) continue;
        pair[0] = one;
        pair[1] = two;
    }
    if (!pair[0]) return nullptr;
    const AVBitStreamFilter *filter = av_bsf_get_by_name("hevc_mp4toannexb");
    std::unique_ptr<PcvrFelTracks> made(new PcvrFelTracks);
    made->bl = pair[0];
    made->el = pair[1];
    made->disc = transport;
    made->prefix = length_size(pair[0]->codecpar);
    if (!filter || av_bsf_alloc(filter, &made->annexb) < 0 || avcodec_parameters_copy(made->annexb->par_in, pair[1]->codecpar) < 0) return nullptr;
    made->annexb->time_base_in = pair[1]->time_base;
    if (av_bsf_init(made->annexb) < 0) return nullptr;
    return made;
}

PcvrFelTracks::~PcvrFelTracks() {
    reset();
    av_bsf_free(&annexb);
}

void PcvrFelTracks::reset() {
    for (auto *queue : {&base, &extra}) {
        for (auto *&packet : *queue) av_packet_free(&packet);
        queue->clear();
    }
    bytes = 0;
    ending = 0;
    if (annexb) av_bsf_flush(annexb);
}

AVPacket *PcvrFelTracks::take(std::deque<AVPacket *> &from, size_t index) {
    AVPacket *packet = from[index];
    from.erase(from.begin() + index);
    bytes -= packet->size;
    return packet;
}

// Each of the second layer's NALs goes into one of type 63. The RPU (62) stays by itself and last.
static int pcvr_fel_wrap(const uint8_t *data, int size, int prefix, uint8_t *out) {
    int64_t total = 0;
    int start = -1;
    bool picture = false;
    for (int at = 0; at <= size; ++at) {
        if (at < size && (at > size - 3 || data[at] || data[at + 1] || data[at + 2] != 1)) continue;
        if (start >= 0) {
            int end = at;
            while (end > start && !data[end - 1]) --end;
            const int type = end - start < 2 ? 63 : data[start] >> 1;
            if (type >= 63) return 0;
            picture |= type < 32;
            const int head = type == 62 ? 0 : 2;
            const uint64_t length = end - start + head;
            const int lead = prefix ? prefix : 4;
            total += lead + length;
            if (length >= 1ull << (8 * lead) || total > 32 << 20) return 0;
            if (out) {
                const uint64_t code = prefix ? length : 1;
                for (int i = lead - 1; i >= 0; --i) *out++ = uint8_t(code >> (8 * i));
                if (head) { *out++ = 126; *out++ = 1; }
                memcpy(out, data + start, end - start);
                out += end - start;
            }
        }
        start = at + 3;
        at += 2;
    }
    return picture ? int(total) : 0;
}

int PcvrFelTracks::read(AVPacket *out, const std::function<int(AVPacket *)> &next) {
    for (;;) {
        if (!base.empty()) {
            const AVPacket *front = base.front();
            size_t match = extra.size();
            for (size_t i = 0; i < extra.size() && match == extra.size(); ++i) {
                // On a disc the second layer alone may have B pictures: only the order in the file is common.
                const bool dts = disc && front->dts != AV_NOPTS_VALUE && extra[i]->dts != AV_NOPTS_VALUE;
                const int64_t a = dts ? front->dts : front->pts, b = dts ? extra[i]->dts : extra[i]->pts;
                if (a != AV_NOPTS_VALUE && b != AV_NOPTS_VALUE && !av_compare_ts(a, bl->time_base, b, el->time_base)) match = i;
            }
            // Never wait long for a picture that is missing.
            if (match < extra.size() || ending || base.size() >= QUEUE || bytes >= BYTES) {
                AVPacket *second = match < extra.size() ? take(extra, match) : nullptr;
                AVPacket *first = take(base, 0);
                av_packet_move_ref(out, first);
                av_packet_free(&first);
                if (second && av_bsf_send_packet(annexb, second) >= 0 && av_bsf_receive_packet(annexb, second) >= 0) {
                    const int added = pcvr_fel_wrap(second->data, second->size, prefix, nullptr), size = out->size;
                    if (added && size < BYTES && av_grow_packet(out, added) >= 0)
                        pcvr_fel_wrap(second->data, second->size, prefix, out->data + size);
                }
                av_packet_free(&second);
                return 0;
            }
        }
        if (ending) return std::exchange(ending, 0); // a disc's menu goes on after its end
        if (extra.size() >= QUEUE || (!extra.empty() && bytes >= BYTES)) {
            AVPacket *stale = take(extra, 0);
            av_packet_free(&stale);
        }
        const int result = next(out);
        if (result < 0 && result != AVERROR(EAGAIN)) { // what waits comes first
            ending = result;
            continue;
        }
        if (result < 0 || (out->stream_index != bl->index && out->stream_index != el->index)) return result;
        AVPacket *own = av_packet_alloc();
        if (!own) return AVERROR(ENOMEM);
        av_packet_move_ref(own, out);
        bytes += own->size;
        (own->stream_index == bl->index ? base : extra).push_back(own);
    }
}
