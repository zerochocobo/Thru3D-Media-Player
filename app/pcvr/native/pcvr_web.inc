// Streams chosen from a web page. The services process publishes them on loopback:
// a playlist may open only what the same server lists, and separate audio is read in step.

static int pcvr_web_open(AVFormatContext *s, AVIOContext **pb, const char *url, int flags, AVDictionary **options) {
    auto *decoder = static_cast<VideoDecoder *>(s->opaque);
    const char *plain = strncmp(url, "crypto+", 7) && strncmp(url, "crypto:", 7) ? url : url + 7;
    const auto &root = decoder->web_root;
    if (root.empty() || strncmp(plain, root.c_str(), root.size()) || (flags & AVIO_FLAG_WRITE)) return AVERROR(EACCES);
    // An empty choice also outranks an http_proxy in the environment.
    AVDictionary *own = nullptr;
    AVDictionary **chosen = options ? options : &own;
    av_dict_set(chosen, "http_proxy", "", 0);
    const int result = decoder->web_default_open(s, pb, url, flags, chosen);
    av_dict_free(&own);
    return result;
}

static int pcvr_web_stopping(void *opaque) { return static_cast<VideoDecoder *>(opaque)->stopping(); }

// "http://127.0.0.1:port/" or nothing.
static std::string pcvr_web_loopback(const String &url) {
    const std::string text = url.utf8().get_data();
    const std::string host = "http://127.0.0.1:";
    if (text.compare(0, host.size(), host)) return {};
    size_t end = host.size();
    while (end < text.size() && text[end] >= '0' && text[end] <= '9') ++end;
    return end > host.size() && end < text.size() && text[end] == '/' ? text.substr(0, end + 1) : std::string();
}

AVDictionary *VideoDecoder::web_options(AVFormatContext *context) {
    AVDictionary *options = nullptr;
    // The caller already closed this context to further addresses.
    AVFormatContext *fresh = avformat_alloc_context();
    web_default_open = fresh->io_open;
    avformat_free_context(fresh);
    context->opaque = this;
    context->io_open = pcvr_web_open;
    context->interrupt_callback = {pcvr_web_stopping, this};
    av_dict_set(&options, "protocol_whitelist", "http,tcp,crypto", 0);
    av_dict_set(&options, "allowed_extensions", "ALL", 0);
    av_dict_set(&options, "http_persistent", "0", 0);
    av_dict_set(&options, "http_multiple", "0", 0);
    return options;
}

// FFmpeg goes to the start of the part that holds the wanted time, and drops what is stamped before that
// start as the list has it. With sound first in the file, or lengths that are rounded, that takes the
// part's key picture as well: the sound plays and the picture waits for the next part. _demux_run looks
// at the first picture and goes further back, for which it has to know where the parts begin.
void VideoDecoder::read_parts(const String &url) {
    AVIOContext *in = nullptr;
    AVDictionary *options = nullptr;
    av_dict_set(&options, "http_proxy", "", 0);
    std::string text;
    // The context has no address yet, so its own way of opening one cannot be used.
    if (!web_root.empty() && avio_open2(&in, url.utf8().get_data(), AVIO_FLAG_READ, &format_context->interrupt_callback, &options) >= 0) {
        char block[8192];
        int got;
        while (text.size() < 4u << 20 && (got = avio_read(in, (unsigned char *)block, sizeof(block))) > 0) text.append(block, got);
        avio_closep(&in);
    }
    av_dict_free(&options);
    const bool nested = text.find("#EXT-X-STREAM-INF") != std::string::npos;
    playlist = nested || (text.find("#EXT-X-ENDLIST") != std::string::npos && text.find("#EXT-X-DISCONTINUITY\n") == std::string::npos &&
        text.find("#EXT-X-DISCONTINUITY\r") == std::string::npos);
    if (!playlist || nested) return;
    double at = 0.0;
    for (size_t i = 0; (i = text.find("#EXTINF:", i)) != std::string::npos;) {
        i += 8;
        parts.push_back(at);
        at += std::max(0.0, String(text.substr(i, 24).c_str()).get_slice(",", 0).to_float()) * 1000.0;
    }
}

void VideoDecoder::note_part(const AVPacket *packet) {
    if (!playlist || part_stream || packet->dts == AV_NOPTS_VALUE) return;
    const AVStream *stream = format_context->streams[packet->stream_index];
    if (stream != video_stream && stream->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) return;
    part_first = packet->dts;
    part_stream = stream;
}

// Demux thread.
bool VideoDecoder::part_seek(double target_ms, double back_ms) {
    AVPacket *packet = av_packet_alloc();
    // Opening the list has already read this far.
    for (int i = 0; i < 64 && !part_stream && av_read_frame(format_context, packet) >= 0; ++i) {
        note_part(packet);
        av_packet_unref(packet);
    }
    av_packet_free(&packet);
    const double first_ms = part_stream ? part_first * av_q2d(part_stream->time_base) * 1000.0 : origin_ms();
    double place = target_ms + origin_ms() - first_ms;
    if (!parts.empty()) {
        const auto next = std::upper_bound(parts.begin(), parts.end(), place + 1.0);
        place = next == parts.begin() ? 0.0 : *(next - 1);
    }
    place -= back_ms;
    if (place > 0.0 || !part_stream) {
        // One more, or rounding may choose the part before.
        const int64_t stamp = llround((first_ms + place) / 1000.0 / av_q2d(video_stream->time_base)) + 1;
        return av_seek_frame(format_context, video_stream->index, stamp, AVSEEK_FLAG_BACKWARD) >= 0;
    }
    // There is no part before the first. Asking for the very first packet of all, by its own stream, drops nothing.
    for (int more = 0; more < 2; ++more) // rounding may put that packet a hair before itself
        if (av_seek_frame(format_context, part_stream->index, part_first + more, AVSEEK_FLAG_BACKWARD) >= 0) return true;
    return false;
}

bool VideoDecoder::open_side() {
    if (!sound_file.is_empty()) {
        if (!open_beside(sound_file)) return false;
        return side_sound_ready();
    }
    side_remote.reset(new PcvrReader(web_audio, String(), String()));
    const int size = 65536;
    side_io = avio_alloc_context((unsigned char *)av_malloc(size), size, 0, this,
        [](void *p, uint8_t *data, int count) {
            auto *decoder = static_cast<VideoDecoder *>(p);
            return decoder->patient(decoder->side_remote.get(), data, count);
        }, nullptr,
        [](void *p, int64_t offset, int whence) { return static_cast<VideoDecoder *>(p)->side_remote->seek(offset, whence); });
    side = avformat_alloc_context();
    side->pb = side_io;
    side->flags |= AVFMT_FLAG_GENPTS;
    AVDictionary *options = nullptr;
    if (web_audio_playlist) options = web_options(side);
    else side->io_open = [](AVFormatContext *, AVIOContext **, const char *, int, AVDictionary **) -> int { return AVERROR(EACCES); };
    const CharString name = web_audio_playlist ? web_audio.utf8() : String("dummy").utf8();
    // A failed open frees the context itself.
    const int opened = avformat_open_input(&side, name.get_data(), nullptr, &options);
    av_dict_free(&options);
    if (opened < 0 || avformat_find_stream_info(side, nullptr) < 0) return false;
    return side_sound_ready();
}

bool VideoDecoder::side_sound_ready() {
    const int index = av_find_best_stream(side, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
    if (index < 0 || !avcodec_find_decoder(side->streams[index]->codecpar->codec_id)) return false;
    audio_stream = side->streams[index];
    audio_time_base_in_seconds = audio_stream->time_base.num / (double)audio_stream->time_base.den;
    for (auto *&packet : held) packet = av_packet_alloc();
    if (!sound_file.is_empty()) {
        // Already in the player's list of tracks.
        side_start_ms = audio_stream->start_time == AV_NOPTS_VALUE ? 0.0 : audio_stream->start_time * audio_time_base_in_seconds * 1000.0;
        return true;
    }
    Dictionary track;
    track["id"] = int(format_context->nb_streams + 1);
    track["stream_index"] = int(format_context->nb_streams);
    track["type"] = "audio";
    track["codec"] = avcodec_get_name(audio_stream->codecpar->codec_id);
    track["title"] = track["language"] = track["lang"] = String();
    track["default"] = true;
    track["forced"] = false;
    track["channels"] = audio_stream->codecpar->ch_layout.nb_channels;
    tracks.push_back(track);
    return true;
}

// Whichever of the two files is behind goes next, so neither queue runs dry.
int VideoDecoder::read_packet(AVPacket *packet) {
    if (!side) {
        const int result = av_read_frame(format_context, packet);
        if (result >= 0) note_part(packet);
        return result;
    }
    AVFormatContext *const contexts[] = {format_context, side};
    double at[2];
    for (int i = 0; i < 2; ++i) {
        while (!ended[i] && !held[i]->buf) {
            const int result = av_read_frame(contexts[i], held[i]);
            if (result == AVERROR_EOF) ended[i] = true;
            else if (result < 0) return result;
            else if (!i) note_part(held[i]);
            else if (held[i]->stream_index != (lens_stream ? lens_stream : audio_stream)->index) av_packet_unref(held[i]);
        }
        at[i] = INFINITY;
        if (ended[i]) continue;
        const int64_t stamp = held[i]->dts != AV_NOPTS_VALUE ? held[i]->dts : held[i]->pts;
        at[i] = stamp == AV_NOPTS_VALUE ? -INFINITY : stamp * av_q2d(contexts[i]->streams[held[i]->stream_index]->time_base) -
            (sound_file.is_empty() ? 0.0 : (i ? sound_origin_ms() : origin_ms()) / 1000.0);
    }
    if (ended[0] && ended[1]) return AVERROR_EOF;
    const int next = ended[0] || (!ended[1] && at[1] < at[0]) ? 1 : 0;
    av_packet_move_ref(packet, held[next]);
    if (next) packet->stream_index = SIDE_AUDIO;
    return 0;
}

void VideoDecoder::seek_side(double target_ms) {
    if (!side) return;
    for (int i = 0; i < 2; ++i) { av_packet_unref(held[i]); ended[i] = false; }
    const AVStream *beside = lens_stream ? lens_stream : audio_stream;
    const int64_t start = beside->start_time == AV_NOPTS_VALUE ? 0 : beside->start_time;
    if (av_seek_frame(side, beside->index, int64_t(target_ms / 1000.0 / av_q2d(beside->time_base)) + start, AVSEEK_FLAG_BACKWARD) < 0)
        ended[1] = side->duration != AV_NOPTS_VALUE && target_ms * 1000.0 >= side->duration; // past a shorter audio track
}

void VideoDecoder::close_side() {
    for (auto *&packet : held) av_packet_free(&packet);
    if (side) avformat_close_input(&side);
    if (side_io) {
        av_free(side_io->buffer);
        avio_context_free(&side_io);
    }
}
