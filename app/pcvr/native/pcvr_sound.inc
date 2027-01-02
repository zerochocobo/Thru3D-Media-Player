// What was decoded, as the surround mix takes it: one row of floats for every channel.
template <class Sample>
static void pcvr_rows(const AVFrame *from, int tracks, int count, double level, double middle, float *to) {
    const bool apart = av_sample_fmt_is_planar((AVSampleFormat)from->format);
    for (int track = 0; track < tracks; ++track, to += count) {
        const auto *source = reinterpret_cast<const Sample *>(from->extended_data[apart ? track : 0]) + (apart ? 0 : track);
        const int step = apart ? 1 : tracks;
        for (int i = 0; i < count; ++i) to[i] = float((double(source[i * step]) - middle) * level);
    }
}

// Sound around the camera (Ambisonics) is made of directions, not speakers: how much of each goes to every speaker of
// 7.1, as on the headset (quest_field_matrix in native/mpv/patches/0013-mpv-audio-layout.patch). The pairs stand at 30,
// 90 and 150 degrees, where the ring has them, the middle and the low bass stay silent, and height is heard all around.
static bool pcvr_field(const AVChannelLayout &from, std::vector<double> &to) {
    static const int angles[8] = { 30, -30, 0, 0, 150, -150, 90, -90 };
    static const double scale[] = { 1, 2, 2 / 0.86602540378443865, 1 / 0.79056941504209483 };
    const int count = from.nb_channels;
    if ((from.order != AV_CHANNEL_ORDER_AMBISONIC && from.order != AV_CHANNEL_ORDER_CUSTOM) || count > 64 || !av_channel_layout_check(&from)) return false;
    std::vector<int> parts(count, -1);
    int order = -1;
    for (int i = 0; i < count; ++i) {
        const auto id = av_channel_layout_channel_from_index(&from, i);
        if (id == AV_CHAN_FRONT_LEFT || id == AV_CHAN_FRONT_RIGHT) continue; // a pair that stays with the head
        if (id < AV_CHAN_AMBISONIC_BASE || id > AV_CHAN_AMBISONIC_END) return false;
        parts[i] = id - AV_CHAN_AMBISONIC_BASE;
        order = std::max(order, int(std::sqrt(parts[i])));
    }
    if (order < 0) return false;
    order = std::min(order, 3);
    to.assign(size_t(count) * 8, 0);
    for (int i = 0; i < count; ++i) {
        if (parts[i] < 0) { to[(av_channel_layout_channel_from_index(&from, i) == AV_CHAN_FRONT_LEFT ? 0 : count) + i] = 1; continue; }
        const int degree = int(std::sqrt(parts[i])), index = parts[i] - degree * degree - degree;
        if (degree > 3 || std::abs(index) != degree) continue;
        const double pi = 3.14159265358979323846, weight = (1 + std::cos(degree * pi / (2 * order + 2))) / 2;
        for (int out = 0; out < 8; ++out) if (angles[out]) {
            const double turn = degree * angles[out] * pi / 180;
            to[size_t(out) * count + i] = 2.0 / 6 * weight * scale[degree] * (index < 0 ? std::sin(turn) : std::cos(turn));
        }
    }
    return true;
}

// The film's own channels for the loudspeakers Windows has, in Windows' order: front, middle and bass, back, side.
// With six of them the third pair is the only one behind the listener, whatever Windows calls it.
static void pcvr_loud(const AVChannelLayout &from, const float *rows, int tracks, int count, int wide, std::vector<float> &to) {
    to.assign(size_t(pcvr::SpeakerLine::kWide) * count, 0.f);
    const auto has = [&](AVChannel id) { return av_channel_layout_index_from_channel(&from, id) >= 0; };
    const bool both = has(AV_CHAN_SIDE_LEFT) && has(AV_CHAN_BACK_LEFT);
    const int side = wide == 8 ? 6 : 4, back = wide == 8 && !both ? 6 : 4; // one pair of 7.1 stands beside the listener
    const float half = .70710678f, folded = wide == 8 || !both ? 1.f : half;
    for (int track = 0; track < tracks; ++track) {
        const auto add = [&](int speaker, float gain) {
            float *row = to.data() + size_t(speaker) * count;
            const float *own = rows + size_t(track) * count;
            for (int i = 0; i < count; ++i) row[i] += own[i] * gain;
        };
        switch (av_channel_layout_channel_from_index(&from, track)) {
            case AV_CHAN_FRONT_LEFT: add(0, 1); break;
            case AV_CHAN_FRONT_RIGHT: add(1, 1); break;
            case AV_CHAN_FRONT_CENTER: add(2, 1); break;
            case AV_CHAN_LOW_FREQUENCY: case AV_CHAN_LOW_FREQUENCY_2: add(3, 1); break;
            case AV_CHAN_BACK_LEFT: add(back, folded); break;
            case AV_CHAN_BACK_RIGHT: add(back + 1, folded); break;
            case AV_CHAN_SIDE_LEFT: add(side, 1); break;
            case AV_CHAN_SIDE_RIGHT: add(side + 1, 1); break;
            case AV_CHAN_BACK_CENTER: add(4, half); add(5, half); break;
            case AV_CHAN_FRONT_LEFT_OF_CENTER: case AV_CHAN_WIDE_LEFT: case AV_CHAN_TOP_FRONT_LEFT: add(0, half); break;
            case AV_CHAN_FRONT_RIGHT_OF_CENTER: case AV_CHAN_WIDE_RIGHT: case AV_CHAN_TOP_FRONT_RIGHT: add(1, half); break;
            case AV_CHAN_TOP_SIDE_LEFT: add(side, half); break;
            case AV_CHAN_TOP_SIDE_RIGHT: add(side + 1, half); break;
            case AV_CHAN_TOP_BACK_LEFT: add(4, half); break;
            case AV_CHAN_TOP_BACK_RIGHT: add(5, half); break;
            default: break;
        }
    }
}

// Names the channels, and brings every track to the one rate the rooms were measured at. The engine asks for the rate
// once, before anything was decoded, and an AAC track or a broadcast may turn out to have another.
AVFrame *VideoDecoder::_steady_sound(AVFrame *p_from) {
    const int tracks = p_from->ch_layout.nb_channels, rate = p_from->sample_rate, steady = pcvr::SoundPlace::kRate;
    const size_t stream = audio_stream ? size_t(audio_stream->index) : SIZE_MAX; // of this file, not of one beside it
    if (stream < declared_fields.size() && declared_fields[stream].nb_channels == tracks && stream < format_context->nb_streams
            && format_context->streams[stream] == audio_stream) av_channel_layout_copy(&p_from->ch_layout, &declared_fields[stream]);
    if (p_from->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&p_from->ch_layout, tracks);
    if (rate < 1000 || rate > 768000) return nullptr; // Only a damaged header says so, and a packet would become minutes.
    if (rate == steady || tracks < 1) return p_from;
    const std::array<int, 3> kind{ rate, tracks, p_from->format };
    if (!rate_context || kind != rate_kind) {
        swr_free(&rate_context);
        AVChannelLayout any{}; // The converter need not know what they are.
        any.order = AV_CHANNEL_ORDER_UNSPEC;
        any.nb_channels = tracks;
        if (swr_alloc_set_opts2(&rate_context, &any, AV_SAMPLE_FMT_FLT, steady, &any, AVSampleFormat(p_from->format), rate, 0, nullptr) < 0
                || swr_init(rate_context) < 0) { swr_free(&rate_context); return nullptr; }
        rate_kind = kind;
    }
    AVFrame *to = av_frame_alloc();
    if (!to) return nullptr;
    to->format = AV_SAMPLE_FMT_FLT;
    to->sample_rate = steady;
    to->nb_samples = std::max(1, swr_get_out_samples(rate_context, p_from->nb_samples));
    if (av_channel_layout_copy(&to->ch_layout, &p_from->ch_layout) >= 0 && av_frame_get_buffer(to, 0) >= 0) {
        const int count = swr_convert(rate_context, to->extended_data, to->nb_samples, const_cast<const uint8_t **>(p_from->extended_data), p_from->nb_samples);
        if (count >= 0) { to->nb_samples = count; return to; }
    }
    av_frame_free(&to);
    return nullptr;
}

void VideoDecoder::_place_sound(const AVFrame *p_heard, const AVFrame *p_mixed, pcvr::PlacedSound &p_to) {
    int tracks = p_heard->ch_layout.nb_channels;
    const int count = p_mixed->nb_samples;
    if (p_mixed->ch_layout.nb_channels != 2 || p_heard->nb_samples != count || p_heard->sample_rate != pcvr::SoundPlace::kRate || tracks < 1 || tracks > 64 || count < 1) return;
    packet_sound.resize(size_t(tracks) * count);
    float *rows = packet_sound.data();
    switch (av_get_packed_sample_fmt((AVSampleFormat)p_heard->format)) {
        case AV_SAMPLE_FMT_U8: pcvr_rows<uint8_t>(p_heard, tracks, count, 1.0 / 128, 128, rows); break;
        case AV_SAMPLE_FMT_S16: pcvr_rows<int16_t>(p_heard, tracks, count, 1.0 / 32768, 0, rows); break;
        case AV_SAMPLE_FMT_S32: pcvr_rows<int32_t>(p_heard, tracks, count, 1.0 / 2147483648.0, 0, rows); break;
        case AV_SAMPLE_FMT_S64: pcvr_rows<int64_t>(p_heard, tracks, count, 1.0 / 9223372036854775808.0, 0, rows); break;
        case AV_SAMPLE_FMT_FLT: pcvr_rows<float>(p_heard, tracks, count, 1, 0, rows); break;
        case AV_SAMPLE_FMT_DBL: pcvr_rows<double>(p_heard, tracks, count, 1, 0, rows); break;
        default: return;
    }
    char layout[160] = {};
    std::vector<double> field;
    if (pcvr_field(p_heard->ch_layout, field)) {
        std::vector<float> ring(size_t(8) * count);
        for (int out = 0; out < 8; ++out) for (int track = 0; track < tracks; ++track) {
            const float part = float(field[size_t(out) * tracks + track]);
            if (part) for (int i = 0; i < count; ++i) ring[size_t(out) * count + i] += rows[size_t(track) * count + i] * part;
        }
        packet_sound = std::move(ring);
        rows = packet_sound.data();
        tracks = 8;
        std::snprintf(layout, sizeof(layout), "7.1");
    } else if (av_channel_layout_describe(&p_heard->ch_layout, layout, sizeof(layout)) < 0) return;
    if (tracks > 16) return;
    packet_channels.clear();
    for (int track = 0; track < tracks; ++track) packet_channels.push_back(rows + size_t(track) * count);
    surround.apply(layout, packet_channels.data(), tracks, count, p_to);
    if (!surround.speakers()) return;
    AVChannelLayout ring = AV_CHANNEL_LAYOUT_7POINT1;
    pcvr_loud(field.empty() ? p_heard->ch_layout : ring, rows, tracks, count, surround.speakers(), p_to.speakers);
}
