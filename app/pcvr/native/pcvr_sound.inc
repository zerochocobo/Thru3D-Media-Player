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

void VideoDecoder::_place_sound(const AVFrame *p_heard, const AVFrame *p_mixed, float *p_to) {
    const int tracks = p_heard->ch_layout.nb_channels, count = p_mixed->nb_samples, rate = p_mixed->sample_rate;
    if (p_mixed->ch_layout.nb_channels != 2 || p_heard->nb_samples != count || p_heard->sample_rate != rate || tracks < 1 || tracks > 16 || count < 1) return;
    char layout[160] = {};
    if (av_channel_layout_describe(&p_heard->ch_layout, layout, sizeof(layout)) < 0) return;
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
    packet_channels.clear();
    for (int track = 0; track < tracks; ++track) packet_channels.push_back(rows + size_t(track) * count);
    surround.apply(layout, rate, packet_channels.data(), tracks, p_to, count);
}
