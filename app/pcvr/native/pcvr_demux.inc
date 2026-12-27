// Reading ahead on its own thread. The original loop read one packet, decoded it and
// slept, so three frames were all that stood between the picture and a slow source.
//
// Demux thread: owns format_context, side and the readers. Fills the packet queues.
// Decode thread: owns every codec context. Takes packets, answers seeks.
// Main thread: publishes the clock and asks whether the queues ran dry.

static constexpr int64_t DEMUX_LOCAL_BYTES = 96ll << 20;
static constexpr int64_t DEMUX_REMOTE_BYTES = 256ll << 20;
// Badly interleaved files and an audio lead may go past the ordinary limits.
static constexpr int64_t DEMUX_MOST_BYTES = 768ll << 20;
static constexpr double DEMUX_LOCAL_MS = 4000.0, DEMUX_REMOTE_MS = 30000.0;
static constexpr int DEMUX_GIVE_UP_MS = 30000, DEMUX_REFUSED_MS = 12000;
// No single try takes this long. The PC slept.
static constexpr int DEMUX_SLEPT_MS = 120000;

static double pcvr_packet_ms(const AVPacket *packet, AVRational base, double origin) {
    const int64_t stamp = packet->dts != AV_NOPTS_VALUE ? packet->dts : packet->pts;
    return stamp == AV_NOPTS_VALUE ? NAN : stamp * av_q2d(base) * 1000.0 - origin;
}

// A file beside the film counts from its own start, a page's separate sound from the picture's.
double VideoDecoder::sound_origin_ms() const { return side_sound() && !sound_file.is_empty() ? side_start_ms : origin_ms(); }

double VideoDecoder::origin_ms() const {
    return !video_stream || video_stream->start_time == AV_NOPTS_VALUE ? 0.0 :
        video_stream->start_time * video_time_base_in_seconds * 1000.0;
}

void VideoDecoder::Demux::clear() {
    for (auto *queue : {&video, &audio, &pictures, &lens}) {
        for (auto &item : *queue) av_packet_free(&item.data);
        queue->clear();
    }
    bytes = 0;
    over[0] = over[1] = false;
    head = audio_head = -INFINITY;
}

// Called with the lock held.
bool VideoDecoder::_demux_full() const {
    const double now = clock_ms.load(), lead = std::max(0.0, lead_ms.load());
    const double ahead = demux.head - now;
    const double goal = (distant ? DEMUX_REMOTE_MS : DEMUX_LOCAL_MS) + lead;
    if (demux.bytes >= DEMUX_MOST_BYTES) return true;
    if (demux.video.empty() || (lens_stream && demux.lens.empty() && !ended[1])) return false;
    // Sound that sits further along the file, or that has to be early.
    if (has_audio && ahead < lead + 12000.0 && demux.audio_head - now < lead + 1500.0) return false;
    // Captions moved to an earlier time have to be read that much earlier.
    if (cue_lead_ms.load() > 0.0 && ahead < cue_lead_ms.load() + 2000.0) return false;
    return ahead >= goal || demux.bytes >= (distant ? DEMUX_REMOTE_BYTES : DEMUX_LOCAL_BYTES);
}

// The demuxer never learns of a short outage. It would hand on half a packet and go
// on with the next one. Opening a file keeps its own quick answer.
int VideoDecoder::patient(PcvrReader *reader, uint8_t *buffer, int size, bool beside) {
    // The file of a recording's second lens has a handle of its own.
    Ref<FileAccess> &source = beside ? lens_file : video_file;
    const uint64_t length = beside ? lens_length : file_length;
    // Counted from the first failure, not from a read that itself waited or slept.
    std::chrono::steady_clock::time_point begun, asked;
    for (int failures = 0;; ++failures) {
        int64_t place = -1;
        if (reader) {
            const int got = reader->read(buffer, size);
            if (got > 0 || got == AVERROR_EOF || got == AVERROR_EXIT) return got;
        } else {
            place = source->get_position();
            const uint64_t got = source->get_buffer(buffer, size);
            if (got) return int(got);
            // A lost handle no longer knows the length. The one from the start does.
            if (uint64_t(place) >= std::max(length, source->get_length())) return AVERROR_EOF;
        }
        if (stopping()) return AVERROR_EXIT;
        if (!demux_thread.joinable()) return AVERROR(EIO);
        // A refusal does not turn into data by asking for half a minute.
        const int status = reader ? reader->status() : 0;
        const bool refused = status >= 400 && status < 500 && status != 408 && status != 429;
        const auto now = std::chrono::steady_clock::now();
        if (!failures || now - asked > std::chrono::milliseconds(DEMUX_SLEPT_MS)) begun = now;
        asked = now;
        if (reader) {
            std::lock_guard<std::mutex> guard(demux.lock);
            demux.refusal = reader->refusal();
        }
        if (exhausted || now - begun > std::chrono::milliseconds(refused ? DEMUX_REFUSED_MS : DEMUX_GIVE_UP_MS)) {
            exhausted = true;
            return AVERROR(EIO);
        }
        if (!failures) UtilityFunctions::print(vformat("Source stopped answering (%d)", status));
        {
            std::unique_lock<std::mutex> guard(demux.lock);
            if (demux.room.wait_for(guard, std::chrono::milliseconds(std::min(250 << std::min(failures, 4), 4000)),
                    [this] { return demux.stop || superseded(); })) return AVERROR_EXIT;
        }
        if (reader) continue;
        // The handle of a lost share stays lost.
        Ref<FileAccess> again = FileAccess::open(source->get_path_absolute(), FileAccess::READ);
        if (again.is_valid() && again->get_length() > uint64_t(std::max<int64_t>(place, 0))) {
            again->seek(std::max<int64_t>(place, 0));
            source = again;
        }
    }
}

// Called with the lock held.
void VideoDecoder::_break_read() {
    if (remote) remote->interrupt(demux.stop);
    if (side_remote) side_remote->interrupt(demux.stop);
    if (distant && !remote && demux_thread.joinable()) CancelSynchronousIo(demux_thread.native_handle());
}

bool VideoDecoder::_demux_seek(double target, double back) {
    {
        std::lock_guard<std::mutex> lock(cue_lock);
        cues.clear();
        cues_dirty = true;
    }
    if (remote && remote->live()) return true; // it only goes on, and asking would drop what was read
    // A failed read leaves both flags set. Seeking inside the buffer would keep them.
    if (format_context->pb) { format_context->pb->error = 0; format_context->pb->eof_reached = 0; }
    if (side_io) { side_io->error = 0; side_io->eof_reached = 0; }
    int result = -1;
    bool found = true;
    // Use the VTS address of the preceding navigation pack. MPEG-PS may
    // have no index and its last sector may contain only padding.
    if (dvd_interval_ms > 0 && !dvd_offsets.is_empty()) {
        int64_t index = target <= 1000 ? 0 : int64_t(target - 1000) / dvd_interval_ms;
        if (index >= 0 && index < dvd_offsets.size() && dvd_offsets[index] >= 0)
            result = av_seek_frame(format_context, -1, dvd_offsets[index], AVSEEK_FLAG_BYTE);
    }
    // The time of the very first key picture would find the ones after it.
    if (!playlist && back > 0.0 && target <= back) result = av_seek_frame(format_context, -1, 0, AVSEEK_FLAG_BYTE);
    if (playlist) found = part_seek(target, back) || target <= 0;
    else if (result < 0 && av_seek_frame(format_context, video_stream->index,
            (int64_t)(std::max(0.0, target - back) / video_time_base_in_seconds / 1000.0) +
            (video_stream->start_time == AV_NOPTS_VALUE ? 0 : video_stream->start_time), AVSEEK_FLAG_BACKWARD) < 0
            && target > 0) found = false;
    seek_side(target);
    return found;
}

// To the first key picture after the target. False when there is none, or no quick way to know.
bool VideoDecoder::_demux_ahead(double target) {
    const int64_t stamp = (int64_t)(target / video_time_base_in_seconds / 1000.0) +
        (video_stream->start_time == AV_NOPTS_VALUE ? 0 : video_stream->start_time);
    const String name = format_context->iformat->name;
    // These know all their key pictures. Asked for one past the last, they would read on to the end.
    if (name.contains("matroska") || name.contains("mp4") || name.contains("avi")) {
        if (!avformat_index_get_entries_count(video_stream) || !avformat_index_get_entry_from_timestamp(video_stream, stamp, 0)) return false;
    }
    {
        std::lock_guard<std::mutex> lock(cue_lock);
        cues.clear();
        cues_dirty = true;
    }
    if (format_context->pb) { format_context->pb->error = 0; format_context->pb->eof_reached = 0; }
    return av_seek_frame(format_context, video_stream->index, stamp, 0) >= 0;
}

double VideoDecoder::landing() {
    std::lock_guard<std::mutex> guard(demux.lock);
    return demux.landed_id == next_seek_id ? demux.landed : NAN;
}

void VideoDecoder::_demux_run() {
    AVPacket *packet = av_packet_alloc();
    int failures = 0;
    std::chrono::steady_clock::time_point failing{};
    // What a playlist gave since a jump, until its first picture shows that the place is right.
    std::vector<std::pair<std::deque<Packet> *, Packet>> early;
    bool looking = false;
    int keying = 0; // demux.rough, until its key picture has come
    int tries = 0;
    double back = 0.0;
    // Without an index a file is searched by time, and that stops at any picture. Begin early enough
    // for a key picture, as much earlier as this film has needed.
    bool searching = false;
    double search_back = 1000.0;
    const auto place = [this, &searching](std::deque<Packet> &queue, const Packet &item) {
        const bool picture = &queue == &demux.video, sound = &queue == &demux.audio;
        if (picture && (playlist || searching) && (item.data->flags & AV_PKT_FLAG_KEY) && item.data->pts != AV_NOPTS_VALUE &&
                item.data->pts * video_time_base_in_seconds * 1000.0 - origin_ms() <= demux.target) {
            // Of the pictures before the wanted one, those from the last key picture on are enough.
            for (auto &old : queue) {
                demux.bytes -= old.data->size;
                av_packet_free(&old.data);
            }
            queue.clear();
        }
        demux.bytes += item.data->size;
        queue.push_back(item);
        double &head = sound ? demux.audio_head : demux.head;
        // Stamps far below the last ones start over: files joined end to end.
        if ((picture || sound) && std::isfinite(item.at)) head = item.at < head - 5000.0 ? item.at : std::max(head, item.at);
    };
    const auto settle = [&](bool keep) {
        for (auto &item : early) {
            if (keep) place(*item.first, item.second);
            else av_packet_free(&item.second.data);
        }
        early.clear();
        looking = false;
    };
    std::unique_lock<std::mutex> guard(demux.lock);
    // Parts shorter than they say, or without a key picture at their start: look further back. The lock is held.
    const auto further = [&](double late) {
        if (++tries > 3) return false;
        back += parts.empty() ? late + 500.0 : 1000.0 * tries * tries;
        settle(false);
        const double target = demux.target;
        demux.reading = true;
        guard.unlock();
        const bool found = _demux_seek(target, back);
        guard.lock();
        demux.reading = false;
        looking = found;
        demux.failed = !found;
        return true;
    };
    // To the very target after all, when no key picture turned up. The lock is held.
    const auto exactly = [&]() {
        settle(false);
        if (!keying) searching = false; // nor by searching: these pictures are not marked
        demux.rough = keying = tries = 0;
        back = searching ? search_back : 0.0;
        const double target = demux.target, from = back;
        demux.reading = true;
        guard.unlock();
        const bool found = _demux_seek(target, from);
        guard.lock();
        demux.reading = false;
        demux.failed = !found;
        looking = found && (playlist || searching);
    };
    // How far back to go for a key picture when the file ended without one.
    const auto deeper = [&]() { return searching ? std::array<double, 3>{3000.0, 10000.0, 30000.0}[std::min(tries, 2)] : 0.0; };
    while (!demux.stop) {
        if (demux.pending) {
            const double target = demux.target;
            const int rough = demux.rough;
            keying = 0;
            const String kind = format_context->iformat->name;
            searching = (kind == "mpegts" || kind == "mpeg") && !playlist && !stereo && !fel &&
                dvd_offsets.is_empty() && !(remote && remote->live());
            back = searching ? search_back : 0.0;
            demux.pending = false;
            settle(false);
            demux.reading = true;
            exhausted = false;
            if (remote) remote->resume();
            if (side_remote) side_remote->resume();
            failures = 0;
            demux.indexing = distant && !demux.indexed && String(format_context->iformat->name).begins_with("matroska");
            guard.unlock();
            const bool ahead = rough == 2 && _demux_ahead(target);
            const bool found = ahead || _demux_seek(target, back);
            guard.lock();
            demux.reading = demux.indexing = false;
            demux.indexed = true;
            if (demux.pending) continue;
            looking = found && (playlist || searching);
            if (!found || (rough == 2 && !ahead)) demux.rough = 0;
            keying = demux.rough;
            tries = 0;
            // The consumer rejects this request on timeout. Never label old video as the new seek.
            demux.failed = !found;
            continue;
        }
        const bool live = remote && remote->live();
        if (demux.eof && live && remote->waiting()) { // a menu goes on after a still picture
            remote->go_on();
            demux.eof = false;
            format_context->pb->error = 0;
            format_context->pb->eof_reached = 0;
        }
        if (demux.eof || demux.error || _demux_full()) {
            if (lens_stream && !demux.error) {
                demux.over[0] |= demux.video.empty();
                demux.over[1] |= demux.lens.empty();
            }
            demux.idle = true;
            demux.room.wait_for(guard, std::chrono::milliseconds(live ? 10 : 200));
            continue;
        }
        demux.idle = false;
        demux.reading = true;
        guard.unlock();
        const int result = read_packet(packet);
        const bool lens = result >= 0 && is_lens(packet);
        const bool sound = result >= 0 && has_audio && is_audio(packet), picture = result >= 0 && packet->stream_index == video_stream->index;
        bool graphic = false;
        if (result >= 0 && !sound && !picture && !lens && !is_audio(packet)) {
            const auto codec = format_context->streams[packet->stream_index]->codecpar->codec_id;
            graphic = codec == AV_CODEC_ID_HDMV_PGS_SUBTITLE || codec == AV_CODEC_ID_DVD_SUBTITLE || codec == AV_CODEC_ID_DVB_SUBTITLE;
            if (film && packet->stream_index == film->notes()) film->note(packet, format_context->streams[packet->stream_index]);
            else if (!graphic) receive_cue(packet);
        }
        guard.lock();
        demux.reading = false;
        if (demux.stop || demux.pending) {
            av_packet_unref(packet);
            continue;
        }
        if (exhausted && (result < 0 || (packet->flags & AV_PKT_FLAG_CORRUPT))) {
            av_packet_unref(packet);
            demux.error = AVERROR(EIO);
            demux.data.notify_one();
            continue;
        }
        if (result >= 0) {
            failures = 0;
            demux.received += packet->size;
            if (sound || picture || graphic || lens) {
                AVPacket *own = av_packet_alloc();
                av_packet_move_ref(own, packet);
                // The table of streams may grow while the decoder looks at it. Its entries stay.
                const AVStream *source = sound ? audio_stream : lens ? lens_stream : format_context->streams[own->stream_index];
                const double at = pcvr_packet_ms(own, source->time_base, sound ? sound_origin_ms() : origin_ms());
                auto &queue = sound ? demux.audio : lens ? demux.lens : picture ? demux.video : demux.pictures;
                const bool key = own->flags & AV_PKT_FLAG_KEY;
                if (keying && picture) {
                    if (!std::isfinite(at) || at > demux.target + 15000.0) {
                        av_packet_free(&own);
                        exactly();
                        continue;
                    }
                    if (!key || (keying == 2 && at < demux.target - 250.0)) {
                        av_packet_free(&own);
                        continue;
                    }
                    if (keying == 1 && at > demux.target + 300.0 && demux.target > 0.0 && further(at - demux.target)) {
                        av_packet_free(&own);
                        continue;
                    }
                    if (searching && tries) search_back = std::min(back, 12000.0);
                    // Shown by its own time, which is not the one it is decoded at.
                    demux.landed = own->pts != AV_NOPTS_VALUE ? own->pts * av_q2d(source->time_base) * 1000.0 - origin_ms() : at;
                    demux.landed_id = demux.epoch;
                    keying = 0;
                    looking = searching = false;
                } else if (keying) {
                    if (early.size() < 4000) early.push_back({&queue, Packet{own, demux.epoch, at, source}});
                    else av_packet_free(&own);
                    continue;
                }
                if (looking && searching && picture) {
                    if (!key) {
                        const bool unmarked = at > demux.target + 15000.0;
                        av_packet_free(&own);
                        if (unmarked) exactly();
                        continue;
                    }
                    if (tries) search_back = std::min(back, 12000.0);
                }
                if (looking && picture && at > demux.target + 300.0 && further(at - demux.target)) {
                    av_packet_free(&own);
                    continue;
                }
                const Packet item{own, demux.failed ? -1 : demux.epoch, at, source};
                if (looking && !picture && early.size() < 4000) {
                    early.push_back({&queue, item});
                    continue;
                }
                settle(true);
                place(queue, item);
                // Subtitle pictures nobody takes must not hold the reader up.
                while (demux.pictures.size() > 4096) {
                    demux.bytes -= demux.pictures.front().data->size;
                    av_packet_free(&demux.pictures.front().data);
                    demux.pictures.pop_front();
                }
                demux.data.notify_one();
            } else av_packet_unref(packet);
            continue;
        }
        if (result == AVERROR_EOF) {
            if (keying == 1 && searching && further(deeper())) continue;
            if (!keying && looking && further(deeper())) continue;
            if (keying || (looking && searching)) {
                exactly();
                continue;
            }
            settle(true);
            demux.eof = true;
            demux.data.notify_one();
            continue;
        }
        if (result == AVERROR(EAGAIN)) {
            demux.room.wait_for(guard, std::chrono::milliseconds(5));
            continue;
        }
        const auto now = std::chrono::steady_clock::now();
        if (!failures++) {
            failing = now;
            UtilityFunctions::print(vformat("Failed to read data into avcodec packet: %s", ffmpeg_get_error_message(result)));
        }
        if (format_context->pb) { format_context->pb->error = 0; format_context->pb->eof_reached = 0; }
        if (side_io) { side_io->error = 0; side_io->eof_reached = 0; }
        // Playlists open their parts themselves and come here.
        if (distant ? now - failing > std::chrono::milliseconds(DEMUX_GIVE_UP_MS) : failures > 200) {
            // Local damage plays out what was read. A source that went away is reported.
            const bool gone = !distant && video_file.is_valid() && !FileAccess::file_exists(video_file->get_path_absolute());
            if (distant || gone) demux.error = result;
            else {
                if (keying) demux.rough = keying = 0;
                demux.eof = true;
            }
            demux.data.notify_one();
        } else if (distant) {
            demux.room.wait_for(guard, std::chrono::milliseconds(std::min(250 << std::min(failures, 4), 4000)),
                [this] { return demux.stop || demux.pending; });
        }
    }
    settle(false);
    guard.unlock();
    av_packet_free(&packet);
}

void VideoDecoder::_demux_request(double target, int64_t id) {
    std::lock_guard<std::mutex> guard(demux.lock);
    demux.clear();
    // Everything with a second file, a second eye or parts of its own goes to the very place.
    const int kind = approach_id == id ? approach.exchange(0) : 0;
    demux.rough = side || playlist || stereo || film || fel || lens_stream || alternating || !dvd_offsets.is_empty() ||
        !web_playlist.is_empty() || (remote && remote->live()) || target <= 0.0 ? 0 : kind;
    demux.landed_id = -1;
    demux.epoch = id;
    demux.target = target;
    demux.pending = true;
    demux.eof = demux.failed = false;
    demux.error = 0;
    // Only the read in flight. The new position has not been asked for yet.
    if (demux.reading && !demux.indexing) _break_read();
    demux.room.notify_all();
}

void VideoDecoder::_demux_stop() {
    {
        std::lock_guard<std::mutex> guard(demux.lock);
        demux.stop = true;
        demux.room.notify_all();
        demux.data.notify_all();
    }
    // A share is opened again in several calls. Each can block on its own.
    while (demux_thread.joinable() && !demux_over) {
        {
            std::lock_guard<std::mutex> guard(demux.lock);
            _break_read();
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    if (demux_thread.joinable()) demux_thread.join();
    std::lock_guard<std::mutex> guard(demux.lock); // the decoder may still be taking packets
    demux.clear();
}

// The oldest packet of the wanted position. Anything older is dropped.
AVPacket *VideoDecoder::_demux_take(std::deque<Packet> &queue, double until, int64_t *label, const AVStream **stream) {
    std::lock_guard<std::mutex> guard(demux.lock);
    if (queue.empty() || (std::isfinite(queue.front().at) && queue.front().at > until)) return nullptr;
    Packet item = queue.front();
    queue.pop_front();
    demux.bytes -= item.data->size;
    if (label) *label = item.epoch;
    if (stream) *stream = item.stream;
    if (demux.idle) demux.room.notify_one();
    return item.data;
}

// Behind by more than a second: go on from the last key picture already read, if it is due.
bool VideoDecoder::_demux_skip(double shown, double now) {
    std::lock_guard<std::mutex> guard(demux.lock);
    auto &queue = demux.video;
    size_t best = 0;
    for (size_t i = 0; i < queue.size() && !(queue[i].at > now + 200.0); ++i)
        if ((queue[i].data->flags & AV_PKT_FLAG_KEY) && queue[i].at > shown + 200.0) best = i;
    if (!best) return false;
    while (best--) {
        demux.bytes -= queue.front().data->size;
        av_packet_free(&queue.front().data);
        queue.pop_front();
    }
    return true;
}

bool VideoDecoder::_decode_step(AVFrame *frame) {
    bool worked = false;
    double now = clock_ms.load();
    {
        std::lock_guard<std::mutex> guard(demux.lock);
        if (demux.rough) {
            if (demux.landed_id != demux.epoch) return false;
            demux.rough = 0;
            skip_output_until_time = demux.landed - 1.0;
            last_decoded_frame_time.set(demux.landed);
            skipped_at = demux.landed;
        }
        // The clock hears of it with its next picture.
        if (demux.landed_id == demux.epoch && now == demux.target) now = demux.landed;
    }
    if (has_audio) {
        const double until = now + lead_ms.load() + 700.0;
        for (int i = 0; i < 32; ++i) {
            if (!held_audio) held_audio = _demux_take(demux.audio, until, nullptr);
            if (!held_audio) break;
            worked = true;
            if (_send_packet(audio_codec_context, frame, held_audio) != AVERROR(EAGAIN)) av_packet_free(&held_audio);
        }
    }
    const AVStream *source = nullptr;
    while (AVPacket *picture = _demux_take(demux.pictures, now + 1500.0 + cue_lead_ms.load(), nullptr, &source)) {
        receive_bitmap(picture, source);
        av_packet_free(&picture);
        worked = true;
    }
    decoded_frames_mutex->lock();
    const bool wanted = decoded_frames.size() < MAX_PENDING_FRAMES;
    decoded_frames_mutex->unlock();
    if (!wanted) {
        decoder_state = DecoderState::READY;
        return worked;
    }
    // A decoder slower than the film leaves out pictures nothing else refers to first.
    const double behind = now - last_decoded_frame_time.get();
    // More than the clock tolerates is a splice whose stamps start over, not a slow decoder.
    const bool slow = behind < 2500.0;
    if (slow && behind > 1000.0 && now - skipped_at > 1000.0 && _demux_skip(last_decoded_frame_time.get(), now)) {
        skipped_at = now;
        av_packet_free(&held_video);
        avcodec_flush_buffers(video_codec_context);
        if (film) {
            double at = 0;
            {
                std::lock_guard<std::mutex> guard(demux.lock);
                if (!demux.video.empty()) at = demux.video.front().at;
            }
            _skip_lens(at);
        }
    }
    if (slow && behind > 250.0) video_codec_context->skip_frame = AVDISCARD_NONREF;
    else if (behind < 50.0) video_codec_context->skip_frame = AVDISCARD_DEFAULT;
    worked |= _feed_lens(frame);
    if (!held_video) {
        int64_t label = active_seek_id;
        held_video = _demux_take(demux.video, INFINITY, &label);
        if (held_video) active_seek_id = label;
        if (held_video && drained && remote && remote->live()) {
            _flush_video();
            drained = false;
        }
    }
    if (held_video && lens_stream && _ran_out(1)) av_packet_free(&held_video); // half a sphere is no picture
    if (held_video) {
        decoder_state = DecoderState::RUNNING;
        const int result = _send_packet(video_codec_context, frame, held_video);
        if (result != AVERROR(EAGAIN)) {
            av_packet_free(&held_video);
            // Bits go in and no picture comes out: this driver cannot decode the file.
            if (result >= 0 && video_codec_context->hw_device_ctx && ++silent_packets >= 240) {
                UtilityFunctions::print("Hardware decoder returned no pictures");
                silent_packets = 0;
                _try_disable_hw_decoding(AVERROR_EXTERNAL);
            }
        } else if (lens_stream) return worked; // full until the other lens has caught up
        return true;
    }
    bool ended;
    {
        std::lock_guard<std::mutex> guard(demux.lock);
        ended = (demux.eof || demux.over[0]) && demux.video.empty() && !demux.pending;
    }
    if (!ended) return worked;
    if (!drained) {
        drained = true;
        _send_packet(video_codec_context, frame, nullptr);
        return true;
    }
    if (remote && remote->live()) return worked; // the viewer has not chosen yet
    if (lens_stream) {
        _read_decoded_frames(frame);
        if (!_ran_out(0) && !_ran_out(1)) return worked;
    }
    bool silent;
    {
        std::lock_guard<std::mutex> guard(demux.lock);
        silent = demux.audio.empty();
    }
    if (has_audio && (held_audio || !silent)) return worked;
    if (has_audio) _send_packet(audio_codec_context, frame, nullptr);
    if (looping) seek(0);
    else decoder_state = DecoderState::END_OF_STREAM;
    return true;
}

void VideoDecoder::_thread_func(void *userdata) {
    VideoDecoder *decoder = (VideoDecoder *)userdata;
    AVFrame *receive_frame = av_frame_alloc();
    while (!decoder->thread_abort.is_set()) {
        bool worked = false;
        if (decoder->decoder_state == DecoderState::READY || decoder->decoder_state == DecoderState::RUNNING)
            worked = decoder->_decode_step(receive_frame);
        if (!worked) {
            std::unique_lock<std::mutex> guard(decoder->demux.lock);
            decoder->demux.data.wait_for(guard, std::chrono::milliseconds(decoder->decoder_state == DecoderState::END_OF_STREAM ? 20 : 2));
        }
        decoder->decoder_commands.flush_if_pending();
    }
    av_frame_free(&receive_frame);
    av_packet_free(&decoder->held_video);
    av_packet_free(&decoder->held_audio);
    if (decoder->decoder_state != DecoderState::FAULTED) decoder->decoder_state = DecoderState::STOPPED;
}

// One damaged picture says nothing about the decoder. A run of them does.
void VideoDecoder::_bad_video(int error) {
    if (stereo) return;
    if (video_codec_context->hw_device_ctx) {
        if (error != AVERROR_INVALIDDATA || bad_packets >= 12) _try_disable_hw_decoding(error);
    } else if (bad_packets >= 72) broken = true;
}

void VideoDecoder::_fall_back() {
    if (recreate_codec_context() == OK && (stereo || video_codec_context)) {
        bad_packets = 0;
        _resume_decoding();
        return;
    }
    broken = true;
    decoder_state = DecoderState::FAULTED;
}

// A replaced decoder starts from a key frame. The queues are past it.
void VideoDecoder::_resume_decoding() {
    if (decoder_state == DecoderState::FAULTED || !video_codec_context || !avcodec_is_open(video_codec_context)) return;
    _seek_command(std::max(0.0, std::min(clock_ms.load(), double(last_decoded_frame_time.get()))), active_seek_id);
}

VideoDecoder::Buffer VideoDecoder::buffered() {
    Buffer value;
    decoded_frames_mutex->lock();
    const bool shown = !decoded_frames.is_empty();
    decoded_frames_mutex->unlock();
    std::lock_guard<std::mutex> guard(demux.lock);
    value.ended = demux.eof;
    value.error = demux.error;
    value.idle = demux.idle || demux.eof;
    value.received = demux.received;
    value.status = http_status();
    value.refusal = demux.refusal;
    value.ahead_ms = std::isfinite(demux.head) ? std::max(0.0, demux.head - clock_ms.load()) : 0.0;
    const bool one_eyed = lens_stream && demux.lens.empty() && !demux.over[1];
    value.dry = !shown && (demux.video.empty() || one_eyed) && !demux.eof;
    // A file without usable stamps counts its packets instead.
    const double fps = source_fps();
    if (!std::isfinite(demux.head) && fps > 0) value.ahead_ms = demux.video.size() * 1000.0 / fps;
    const double wanted = distant ? 1500.0 : 250.0;
    value.live = remote && remote->live();
    if (value.live) {
        // A picture stands under sound, or alone. The clock goes on while there is either.
        value.dry = !shown && demux.video.empty() && !(has_audio && demux.audio_head > clock_ms.load() + 50.0);
        value.enough = !value.dry;
        return value;
    }
    value.enough = demux.eof || (!one_eyed && value.ahead_ms >= wanted) || demux.bytes >= (distant ? DEMUX_REMOTE_BYTES : DEMUX_LOCAL_BYTES);
    return value;
}
