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

bool VideoDecoder::open_side() {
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
    const int index = av_find_best_stream(side, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
    if (index < 0 || !avcodec_find_decoder(side->streams[index]->codecpar->codec_id)) return false;
    audio_stream = side->streams[index];
    audio_time_base_in_seconds = audio_stream->time_base.num / (double)audio_stream->time_base.den;
    for (auto *&packet : held) packet = av_packet_alloc();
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
    if (!side) return av_read_frame(format_context, packet);
    AVFormatContext *const contexts[] = {format_context, side};
    double at[2];
    for (int i = 0; i < 2; ++i) {
        while (!ended[i] && !held[i]->buf) {
            const int result = av_read_frame(contexts[i], held[i]);
            if (result == AVERROR_EOF) ended[i] = true;
            else if (result < 0) return result;
            else if (i && held[i]->stream_index != (lens_stream ? lens_stream : audio_stream)->index) av_packet_unref(held[i]);
        }
        at[i] = INFINITY;
        if (ended[i]) continue;
        const int64_t stamp = held[i]->dts != AV_NOPTS_VALUE ? held[i]->dts : held[i]->pts;
        at[i] = stamp == AV_NOPTS_VALUE ? -INFINITY : stamp * av_q2d(contexts[i]->streams[held[i]->stream_index]->time_base);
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
