
// ---- playing backwards (pcvr_reverse.h). The film's own decoder rests; what is shown is what it would have shown.

bool VideoStreamFFmpegPlayback::reverse(int command, int64_t at_ms, bool play) {
    if (texture.is_null() || decoder.is_null()) return false;
    if (command == 1) {
        if (backwards || source_path.is_empty() || !decoder->simple_film() || just_seeked || at_ms > INT32_MAX) return false;
        PcvrReverse::Wish wish;
        wish.path = reinterpret_cast<const wchar_t *>(source_path.utf16().get_data());
        wish.stream = decoder->picture_track();
        wish.zero = decoder->picture_start();
        wish.from_us = int64_t(std::ceil(at_ms >= 0 ? double(at_ms) * 1000.0 : double(texture->get_meta("pcvr_pts_ms", 0.0)) * 1000.0));
        wish.playing = play;
        wish.gpu = PcvrGpu::supported();
        backwards = std::make_unique<PcvrReverse>(wish);
        return true;
    }
    if (!backwards) return false;
    if (command == 2) backwards->play(play);
    else if (command == 3 && at_ms >= 0) { backwards->play(play); backwards->seek(at_ms * 1000); }
    else return false;
    return true;
}

// [phase, position in ms, pictures shown, ms they came late, width, height, pictures a 1000 s, fault, ms to the first
// picture, 1 while the film can be played backwards]: reverse_playback.gd
PackedInt32Array VideoStreamFFmpegPlayback::reverse_state() const {
    PackedInt32Array out;
    out.resize(10);
    out.fill(0);
    if (backwards) {
        const auto &state = backwards->state();
        const int values[] = {state.phase, int(state.position_us / 1000), int(state.shown.load()), int(state.stalled_us / 1000), state.width, state.height, state.millifps, state.fault, state.first_ms};
        for (int i = 0; i < 9; ++i) out[i] = values[i];
    }
    out[9] = decoder.is_valid() && decoder->simple_film() && !source_path.is_empty();
    return out;
}

void VideoStreamFFmpegPlayback::end_backwards() {
    if (!backwards) return;
    backwards_gpu.reset();
    pcvr_close_later(std::shared_ptr<PcvrReverse>(std::move(backwards))); // its threads may be in the middle of something
}

void VideoStreamFFmpegPlayback::show_backwards() {
    auto *picture = backwards->due();
    if (!picture) return;
    const auto start = pcvr_ticks();
    const char *reason = nullptr;
    bool direct = false;
    const auto redraw = [this](const Ref<Image> &image) {
        if (texture->get_size() == image->get_size() && texture->get_format() == image->get_format()) return texture->update(image);
        texture->set_image(image);
        texture->remove_meta("pcvr_gl"); // it is another texture now
    };
    if (picture->frame) {
        AVFrame *frame = picture->frame.get();
        const int64_t name = texture->get_meta("pcvr_gl", int64_t(0));
        if (name && texture->get_width() == frame->width - int(frame->crop_left) && texture->get_height() == frame->height - int(frame->crop_top)) {
            if (!backwards_gpu) backwards_gpu = std::make_unique<PcvrGpu>();
            reason = backwards_gpu->present(frame, name);
            direct = !reason;
        }
        if (!direct) { // as the film itself is shown on such a computer
            const auto image = drain_surface(frame);
            if (image.is_valid()) {
                redraw(image);
                reason = nullptr;
            } else if (!reason) reason = "picture";
        }
    } else {
        const auto image = Image::create_from_data(picture->width, picture->height, false, Image::FORMAT_RGBA8, picture->pixels);
        if (image.is_null()) reason = "pixels";
        else redraw(image);
    }
    if (!reason) {
        const double at = picture->pts / 1000.0;
        texture->set_meta("pcvr_pts_ms", at);
        texture->set_meta("pcvr_709", direct && backwards_gpu->matrix709);
        texture->set_meta("pcvr_gpu", direct);
        texture->set_meta("pcvr_present_us", int64_t(pcvr_ticks() - start));
        // The card turns Dolby Vision pictures into PQ, whatever the film calls them.
        texture->set_meta("pcvr_hdr", picture->hdr == AVCOL_TRC_SMPTE2084 || (direct && pcvr_dolby(picture->frame.get())) ? 1 : picture->hdr == AVCOL_TRC_ARIB_STD_B67 ? 2 : 0);
    } else UtilityFunctions::print("Backwards: not shown, ", reason);
    backwards->shown(picture, !reason);
}
