// The decoder's side of pcvr_insv.h: which track is the second lens, and the two pictures of one
// moment. See insv_hook.py for the places it is called from.

// Before the demux thread exists. Leaves the source where the demuxer left it.
bool VideoDecoder::open_insv() {
    const int64_t place = io_context->pos;
    const int64_t size = _stream_seek_callback(this, 0, AVSEEK_SIZE);
    int fault = 0;
    const auto read = [this, &fault](int64_t at, void *to, size_t bytes) {
        if (_stream_seek_callback(this, at, SEEK_SET) != at) return false;
        for (auto *out = static_cast<uint8_t *>(to); bytes;) {
            const int got = _read_packet_callback(this, out, int(std::min<size_t>(bytes, 1 << 20)));
            if (got <= 0) {
                if (got != AVERROR_EOF) fault = AVERROR(EIO);
                return false;
            }
            out += got;
            bytes -= got;
        }
        return true;
    };
    const bool other = !insv_other.is_empty();
    std::string reason;
    film = PcvrInsv::open(format_context, size, read, insv_request == INSV_NAMED, other, reason);
    _stream_seek_callback(this, place, SEEK_SET);
    if (film && film->two_files() && !open_lens_file(reason)) {
        film.reset();
        if (insv_request != INSV_NAMED || reason != "other_unreadable") close_side(); // else asked what went wrong
    } else if (!film && fault && insv_request == INSV_NAMED) {
        // The source broke off. Nothing is known of the file.
        open_error = fault;
        UtilityFunctions::print("Recording not readable");
        return false;
    }
    if (!film) {
        // A name that only resembles a recording's: it plays as any other film.
        if (insv_request != INSV_NAMED) return true;
        insv_refusal = String(reason.c_str());
        open_error = AVERROR_PATCHWELCOME;
        UtilityFunctions::print("Recording not stitched: ", insv_refusal);
        return false;
    }
    film->steady = insv_steady;
    if (film->second() >= 0) lens_stream = format_context->streams[film->second()];
    UtilityFunctions::print(vformat("Insta360 recording: %s, attitude %s", film->camera().c_str(), film->attitude()));
    return true;
}

// ONE X2, X3 and ONE RS write each lens to its own file.
// Another file of the film's folder: [where] is its {"path"} or {"url","headers","proxy"}.
bool VideoDecoder::open_beside(const Dictionary &where) {
    const String url = where.get("url", String());
    if (!url.is_empty()) side_remote.reset(new PcvrReader(url, where.get("headers", String()), where.get("proxy", String())));
    else {
        lens_file = FileAccess::open(where.get("path", String()), FileAccess::READ);
        if (lens_file.is_null()) return false;
        lens_length = lens_file->get_length();
    }
    const int size = distant ? 262144 : 65536;
    side_io = avio_alloc_context((unsigned char *)av_malloc(size), size, 0, this,
        [](void *p, uint8_t *data, int count) {
            auto *decoder = static_cast<VideoDecoder *>(p);
            if (decoder->side_remote || decoder->distant) return decoder->patient(decoder->side_remote.get(), data, count, true);
            const uint64_t got = decoder->lens_file->get_buffer(data, count);
            return got ? int(got) : decoder->lens_file->get_position() < decoder->lens_length ? AVERROR(EIO) : AVERROR_EOF;
        }, nullptr,
        [](void *p, int64_t offset, int whence) -> int64_t {
            auto *decoder = static_cast<VideoDecoder *>(p);
            if (decoder->side_remote) return decoder->side_remote->seek(offset, whence);
            if (whence == AVSEEK_SIZE) return int64_t(decoder->lens_length);
            const int64_t base = whence == SEEK_CUR ? int64_t(decoder->lens_file->get_position()) : whence == SEEK_END ? int64_t(decoder->lens_length) : 0;
            decoder->lens_file->seek(base + offset);
            return decoder->lens_file->get_position();
        });
    side = avformat_alloc_context();
    side->pb = side_io;
    side->flags |= AVFMT_FLAG_GENPTS;
    side->io_open = [](AVFormatContext *, AVIOContext **, const char *, int, AVDictionary **) -> int { return AVERROR(EACCES); };
    return avformat_open_input(&side, "dummy", nullptr, nullptr) >= 0 && avformat_find_stream_info(side, nullptr) >= 0;
}

bool VideoDecoder::open_lens_file(std::string &reason) {
    reason = "other_unreadable";
    if (!open_beside(insv_other)) return false;
    const int index = PcvrInsv::other_track(side, format_context->streams[film->first()]);
    if (index < 0) {
        reason = "one_lens"; // some other file of that name
        return false;
    }
    lens_stream = side->streams[index];
    for (unsigned i = 0; i < side->nb_streams; ++i) if (int(i) != index) side->streams[i]->discard = AVDISCARD_ALL;
    for (auto *&packet : held) packet = av_packet_alloc();
    return true;
}

// The same decoder as the first lens has, on the same device.
bool VideoDecoder::_open_lens_decoder() {
    avcodec_free_context(&lens_context);
    _clear_lenses();
    if (!lens_stream) return true;
    const AVCodec *codec = video_codec_context->codec;
    lens_context = avcodec_alloc_context3(codec);
    if (!lens_context) return false;
    lens_context->pkt_timebase = lens_stream->time_base;
    if (avcodec_parameters_to_context(lens_context, lens_stream->codecpar) < 0) return false;
    if (video_codec_context->hw_device_ctx && OS::get_singleton()->get_environment("THRU3D_PCVR_DECODER") != "mixed") {
        lens_context->hw_device_ctx = av_buffer_ref(video_codec_context->hw_device_ctx);
        lens_context->get_format = video_codec_context->get_format;
        lens_context->extra_hw_frames = 5;
    } else lens_context->thread_count = 0;
    return avcodec_open2(lens_context, codec, nullptr) >= 0;
}

void VideoDecoder::_clear_lenses() {
    av_packet_free(&held_lens);
    av_frame_free(&mate);
    for (int i = 0; i < 2; ++i) {
        for (auto *&frame : lenses[i]) av_frame_free(&frame);
        lenses[i].clear();
        lens_done[i] = false;
    }
    lens_drained = false;
}

// Nothing more comes of this lens. The other one's track may be a few pictures longer.
bool VideoDecoder::_lens_over(int i) {
    std::lock_guard<std::mutex> guard(demux.lock);
    return (i ? demux.lens : demux.video).empty() && !demux.pending && (demux.eof || demux.over[i]);
}

// Both lenses get a packet a turn, so neither decoder waits long with full hands.
bool VideoDecoder::_feed_lens(AVFrame *frame) {
    if (!lens_context) return false;
    if (!held_lens) held_lens = _demux_take(demux.lens, INFINITY, nullptr);
    if (!held_lens) {
        if (lens_drained || !_lens_over(1)) return false;
        lens_drained = true;
        avcodec_send_packet(lens_context, nullptr);
        _read_decoded_frames(frame);
        return true;
    }
    if (lens_drained || _ran_out(0)) {
        av_packet_free(&held_lens);
        return true;
    }
    lens_context->skip_frame = video_codec_context->skip_frame;
    const int result = avcodec_send_packet(lens_context, held_lens);
    if (result != AVERROR(EAGAIN)) av_packet_free(&held_lens);
    if (result < 0 && result != AVERROR(EAGAIN)) {
        if (++bad_packets <= 3) UtilityFunctions::print(vformat("Second lens: %s", ffmpeg_get_error_message(result)));
        _bad_video(result);
        return true;
    }
    const size_t before = lenses[1].size();
    _read_decoded_frames(frame);
    // Full: the first lens is behind and has to come next.
    return result != AVERROR(EAGAIN) || lenses[1].size() != before;
}

static int64_t pcvr_moment(const AVFrame *frame, const AVStream *stream) {
    const int64_t stamp = frame->best_effort_timestamp != AV_NOPTS_VALUE ? frame->best_effort_timestamp : frame->pts;
    if (stamp == AV_NOPTS_VALUE) return AV_NOPTS_VALUE;
    return av_rescale_q(stamp - (stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time), stream->time_base, AV_TIME_BASE_Q);
}

// One picture of the first lens. [mate] is the second's of the same moment.
int VideoDecoder::_receive_lenses(AVFrame *out) {
    static constexpr int64_t SAME = 1500; // one presentation time in microseconds, rounded twice
    static constexpr size_t MOST = 4;
    av_frame_free(&mate);
    av_frame_unref(out); // one that was skipped
    if (!lens_stream) return avcodec_receive_frame(video_codec_context, out);
    if (!lens_context) return AVERROR(EAGAIN);
    AVCodecContext *const contexts[2] = {video_codec_context, lens_context};
    for (;;) {
        for (int i = 0; i < 2; ++i) while (!lens_done[i] && lenses[i].size() < MOST) {
            AVFrame *frame = av_frame_alloc();
            const int got = avcodec_receive_frame(contexts[i], frame);
            if (got >= 0) { lenses[i].push_back(frame); continue; }
            av_frame_free(&frame);
            if (got == AVERROR_EOF) lens_done[i] = true;
            else if (got != AVERROR(EAGAIN)) return got;
            break;
        }
        auto &first = lenses[0], &second = lenses[1];
        const auto drop = [](std::deque<AVFrame *> &from) { av_frame_free(&from.front()); from.pop_front(); };
        if (first.empty()) return lens_done[0] ? AVERROR_EOF : AVERROR(EAGAIN);
        if (second.empty()) {
            if (!lens_done[1]) return AVERROR(EAGAIN);
            drop(first); // the other lens stopped earlier: half a sphere is no picture
            continue;
        }
        // The card had no room for the second decoder, which FFmpeg learns with its first picture only.
        if ((first.front()->format == AV_PIX_FMT_D3D11) != (second.front()->format == AV_PIX_FMT_D3D11)) {
            _try_disable_hw_decoding(AVERROR_EXTERNAL);
            return AVERROR(EAGAIN);
        }
        const int64_t a = pcvr_moment(first.front(), video_stream), b = pcvr_moment(second.front(), lens_stream);
        if (a != AV_NOPTS_VALUE && b != AV_NOPTS_VALUE) { // else they pair as they come
            if (b < a - SAME) { drop(second); continue; }
            if (a < b - SAME) { drop(first); continue; }
        }
        av_frame_move_ref(out, first.front());
        mate = second.front();
        second.pop_front();
        drop(first);
        return 0;
    }
}

// The decoder moved on to a later key picture of the first lens. The second goes there too.
void VideoDecoder::_skip_lens(double at) {
    std::lock_guard<std::mutex> guard(demux.lock);
    auto &queue = demux.lens;
    size_t best = 0;
    for (size_t i = 0; i < queue.size() && !(queue[i].at > at + 2.0); ++i)
        if (queue[i].data->flags & AV_PKT_FLAG_KEY) best = i;
    while (best--) {
        demux.bytes -= queue.front().data->size;
        av_packet_free(&queue.front().data);
        queue.pop_front();
    }
}

Dictionary VideoDecoder::insv_report() const {
    Dictionary report;
    if (!film) return report;
    report["camera"] = String(film->camera().c_str());
    report["steady"] = film->can_steady();
    report["attitude"] = String(film->attitude());
    report["two_files"] = film->two_files();
    report["one_picture"] = film->one_picture();
    report["source"] = Vector2i(video_stream->codecpar->width, video_stream->codecpar->height);
    return report;
}
