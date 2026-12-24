// The decoder's side of Thru3D-Stereo.dll. See stereo_hook.py for the places it is called from.

bool VideoDecoder::open_stereo() {
    std::string reason = "seek";
    // Both demuxers read the one source. The first gets it back where it left it.
    const int64_t place = input_opened ? io_context->pos : 0;
    if (_stream_seek_callback(this, 0, SEEK_SET) == 0) {
        const PcvrStereo::Source source = {this, _read_packet_callback, _stream_seek_callback,
            [](void *p) { return int(static_cast<VideoDecoder *>(p)->stopping()); }};
        stereo = PcvrStereo::open(source, stereo_request, stereo_playlist, reason);
    }
    AVFormatContext *context = stereo ? stereo->context() : nullptr;
    if (!context) {
        stereo.reset();
        _stream_seek_callback(this, place, SEEK_SET);
        stereo_refusal = String(reason.empty() ? "streams" : reason.c_str());
        UtilityFunctions::print("Two views not paired: ", stereo_refusal);
        return false;
    }
    if (input_opened) avformat_close_input(&format_context);
    else avformat_free_context(format_context);
    format_context = context;
    input_opened = true;
    if (stereo->single()) {
        title = std::move(stereo);
        UtilityFunctions::print("Disc title in one view");
    } else UtilityFunctions::print("Two views paired: ", stereo->kind());
    return true;
}

void VideoDecoder::_flush_video() {
    if (stereo) stereo->flush();
    else avcodec_flush_buffers(video_codec_context);
    if (!lens_context) return;
    avcodec_flush_buffers(lens_context);
    _clear_lenses();
}

// This PC cannot keep up with both eyes: pictures come late for most of the time that passes, however
// often a key picture or a waiting clock lets them catch up.
void VideoDecoder::_note_pace(double now, double behind) {
    const double passed = now - paced_at;
    paced_at = now;
    if (!stereo || passed <= 0 || passed > 1000) return; // held, or moved elsewhere
    // Played faster than it was made it asks for more than the film does.
    const auto wall = std::chrono::steady_clock::now();
    const double lasted = std::chrono::duration<double, std::milli>(wall - paced_from).count();
    paced_ms += passed;
    if (lasted >= 1000) {
        hurried = lasted < 3000 && paced_ms > lasted * 1.1;
        paced_from = wall;
        paced_ms = 0;
    }
    {
        // Nothing left to decode: the end of a film whose sound goes on, or a slow address.
        std::lock_guard<std::mutex> guard(demux.lock);
        if (hurried || (!held_video && demux.video.empty())) return;
    }
    late_ms = std::max(0.0, late_ms + (behind > 250 ? passed : passed * -0.5));
    if (late_ms > 8000) stereo_slow = true;
}

Dictionary VideoDecoder::stereo_report() const {
    Dictionary report;
    if (!stereo_refusal.is_empty()) report["refused"] = stereo_refusal;
    if (!stereo) return report;
    const T3Info &info = stereo->details();
    report["kind"] = stereo->kind();
    if (info.baseline_um > 0) report["baseline_meters"] = info.baseline_um * 1e-6;
    if (info.fov_millidegrees > 0) report["horizontal_fov_degrees"] = info.fov_millidegrees / 1000.0;
    if (info.has_disparity) report["horizontal_disparity"] = info.disparity_ppm * 1e-6;
    return report;
}
