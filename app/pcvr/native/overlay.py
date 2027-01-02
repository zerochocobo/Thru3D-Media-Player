"""PC-only changes on top of the existing pinned EIRTeam FFmpegPlayer fixes.

This file runs in a fresh PC build tree, between source verification/patching
and CMake generation. The existing cinema binary and its inputs stay intact.
"""
from pathlib import Path
import sys
import tracks
import gpu
import network
import demux
import stereo_hook
import opening
import fel_hook
import insv_hook
import picture_gl
import surround_hook
import reverse_hook


def patch(src, name, edits):
    path = src / name
    data = path.read_text(encoding="utf-8")
    for old, new in edits:
        if data.count(old) != 1:
            raise ValueError(f"Review {name}: expected one match for {old!r}")
        data = data.replace(old, new)
    path.write_text(data, encoding="utf-8", newline="\n")


def main(src):
    patch(src, "video_decoder.h", [
        ("Ref<ImageTexture> get_texture() const;", """bool d3d11 = false;
    int64_t seek_id = 0;
    Ref<ImageTexture> get_texture() const;"""),
        ("DXVA2 = 4,", "DXVA2 = 4,\n        D3D11 = 128,"),
        ("bool hw_decoding_allowed = false;", """bool hw_decoding_allowed = true;
    int64_t active_seek_id = 0;
    int64_t next_seek_id = 0;"""),
        ("target_hw_video_decoders = HardwareVideoDecoder::ANY;",
         "target_hw_video_decoders = HardwareVideoDecoder::D3D11;"),
        ("_seek_command(double p_target_timestamp);", "_seek_command(double p_target_timestamp, int64_t id);"),
        ("void seek(double p_time, bool p_wait = false);",
         "void seek(double p_time, bool p_wait = false);\n    int64_t requested_seek() const { return next_seek_id; }"),
    ])
    patch(src, "video_decoder.cpp", [
        ("video_file = p_file;", """video_file = p_file;
    hw_decoding_allowed = OS::get_singleton()->get_environment("THRU3D_PCVR_DECODER") != "software";"""),
        ("case AV_HWDEVICE_TYPE_NONE: {", """case AV_HWDEVICE_TYPE_D3D11VA: return VideoDecoder::D3D11;
        case AV_HWDEVICE_TYPE_NONE: {"""),
        ("switch (p_device_type) {\n        case AV_HWDEVICE_TYPE_VDPAU:", """switch (p_device_type) {
        case AV_HWDEVICE_TYPE_D3D11VA: return 12;
        case AV_HWDEVICE_TYPE_VDPAU:"""),
        ("video_codec_context->pkt_timebase = video_stream->time_base;", "if (!video_codec_context) continue;\n        video_codec_context->pkt_timebase = video_stream->time_base;"),
        ('ERR_CONTINUE_MSG(hw_device_create_result < 0, vformat("Couldn\'t create hardware video decoder context %s for codec %s: %s", av_hwdevice_get_type_name(info.device_type), info.codec->get_codec_ptr()->name, ffmpeg_get_error_message(hw_device_create_result)));',
         """if (hw_device_create_result < 0) continue;
            video_codec_context->get_format = [](AVCodecContext *, const AVPixelFormat *formats) {
                for (auto f = formats; *f != AV_PIX_FMT_NONE; ++f)
                    if (*f == AV_PIX_FMT_D3D11) return AV_PIX_FMT_D3D11;
                for (auto f = formats; *f != AV_PIX_FMT_NONE; ++f)
                    if (!is_hardware_pixel_format(*f)) return *f;
                return AV_PIX_FMT_NONE;
            };"""),
        ("void VideoDecoder::_seek_command(double p_target_timestamp) {",
         """void VideoDecoder::_seek_command(double p_target_timestamp, int64_t id) {
    active_seek_id = id;
    // A frame may have been in conversion while the caller cleared the queues.
    decoded_frames_mutex->lock();
    decoded_frames.clear();
    decoded_frames_mutex->unlock();
    audio_buffer_mutex->lock();
    decoded_audio_frames.clear();
    audio_buffer_mutex->unlock();"""),
        ("decoder_commands.push_and_sync(this, &VideoDecoder::_seek_command, p_time);",
         "decoder_commands.push_and_sync(this, &VideoDecoder::_seek_command, p_time, ++next_seek_id);"),
        ("decoder_commands.push(this, &VideoDecoder::_seek_command, p_time);",
         "decoder_commands.push(this, &VideoDecoder::_seek_command, p_time, ++next_seek_id);"),
        ("av_seek_frame(format_context, video_stream->index, (long)(p_target_timestamp / video_time_base_in_seconds / 1000.0), AVSEEK_FLAG_BACKWARD);",
         """int result = -1;
    // Use the VTS address of the preceding navigation pack. MPEG-PS may
    // have no index and its last sector may contain only padding.
    if (dvd_interval_ms > 0 && !dvd_offsets.is_empty()) {
        int64_t index = p_target_timestamp <= 1000 ? 0 : int64_t(p_target_timestamp - 1000) / dvd_interval_ms;
        if (index >= 0 && index < dvd_offsets.size() && dvd_offsets[index] >= 0)
            result = av_seek_frame(format_context, -1, dvd_offsets[index], AVSEEK_FLAG_BYTE);
    }
    if (result < 0 && av_seek_frame(format_context, video_stream->index,
            (int64_t)(p_target_timestamp / video_time_base_in_seconds / 1000.0) +
            (video_stream->start_time == AV_NOPTS_VALUE ? 0 : video_stream->start_time), AVSEEK_FLAG_BACKWARD) < 0
            && p_target_timestamp > 0) {
        // The consumer rejects this request on timeout. Never label old video as the new seek.
        active_seek_id = -1;
    }"""),
        ("(frame_timestamp - video_stream->start_time)", "(frame_timestamp - (video_stream->start_time == AV_NOPTS_VALUE ? 0 : video_stream->start_time))"),
        ("(frame_timestamp - audio_stream->start_time) * audio_time_base_in_seconds * 1000.0",
         "frame_timestamp * audio_time_base_in_seconds * 1000.0 - sound_origin_ms()"),
        ("if (skip_output_until_time > frame_time || skip_current_outputs.is_set()) {\n            continue;\n        }\n\n        Ref<FFmpegFrame> frame;",
         """double span = p_received_frame->duration * video_time_base_in_seconds * 1000.0;
        if (span <= 0 && video_stream->avg_frame_rate.num > 0)
            span = 1000.0 * video_stream->avg_frame_rate.den / video_stream->avg_frame_rate.num;
        if ((skip_output_until_time > frame_time && skip_output_until_time >= frame_time + span)
                || skip_current_outputs.is_set()) continue;

        Ref<FFmpegFrame> frame;"""),
        ("if (is_hardware_pixel_format((AVPixelFormat)p_received_frame->format)) {",
         """const bool from_d3d11 = p_received_frame->format == AV_PIX_FMT_D3D11;
        if (is_hardware_pixel_format((AVPixelFormat)p_received_frame->format)) {"""),
        ("int transfer_result = av_hwframe_transfer_data", """av_frame_unref(hw_transfer_frame->get_frame());
            int transfer_result = av_hwframe_transfer_data"""),
        ("frame = hw_transfer_frame;", """frame = hw_transfer_frame;
            if (p_received_frame->crop_left || p_received_frame->crop_top) {
                // A surface is cut at its right and bottom only: the rest of what a stream hides goes here.
                AVFrame *copied = hw_transfer_frame->get_frame();
                copied->crop_left = p_received_frame->crop_left;
                copied->crop_top = p_received_frame->crop_top;
                av_frame_apply_cropping(copied, AV_FRAME_CROP_UNALIGNED);
            }
            av_frame_unref(p_received_frame);"""),
        ("decoded_frames.push_back(memnew(DecodedFrame(frame_time, image)));",
         """Ref<DecodedFrame> decoded = memnew(DecodedFrame(frame_time, image));
            decoded->d3d11 = from_d3d11;
            decoded->seek_id = active_seek_id;
            decoded_frames.push_back(decoded);"""),
        ("available_textures.push_back(p_frame->get_texture());",
         "if (p_frame->get_texture().is_valid()) available_textures.push_back(p_frame->get_texture());"),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ("if (available_audio_frames.size() == 0 && decoder->get_decoded_audio_frames(false).size() > 0)",
         """if (available_audio_frames.size() < 1024 && decoder->get_decoded_audio_frames(false).size() > 0)"""),
        ("while (next_audio_frame && check_next_audio_frame_valid(next_audio_frame->get())) {",
         """while (next_audio_frame && next_audio_frame->get()->get_time() <= audio_due_ms) {"""),
        ("Ref<DecodedAudioFrame> peek_audio_frame;", """// A stalled consumer must not wedge behind a stale packet forever.
    const double offset = double(texture->get_meta("pcvr_delay_ms", 0.0));
    const double delay_ms = offset > 0.0 && offset <= 10000.0 ? offset : 0.0;
    const double audio_due_ms = playback_position - delay_ms;
    // Bound the catch-up burst after decreasing a long offset.
    const double audio_limit = delay_ms == 0.0 ? LENIENCE_BEFORE_SEEK : 250.0;
    while (!available_audio_frames.is_empty() &&
            available_audio_frames.front()->get()->get_time() < audio_due_ms - audio_limit)
        available_audio_frames.pop_front();
    Ref<DecodedAudioFrame> peek_audio_frame;"""),
        ("mix_audio(sample_count, audio_frame->get_sample_data(), 0);",
         """int mixed = mix_audio(sample_count, audio_frame->get_sample_data(), 0);
        if (mixed > 0) {
            texture->set_meta("pcvr_mixed_ms", audio_frame->get_time());
            texture->set_meta("pcvr_mixed_frames", mixed);
        }"""),
        ("decoder->seek(playback_position);", """decoder->seek(playback_position);
    if (texture.is_valid()) texture->set_meta("pcvr_request_id", decoder->requested_seek());"""),
        ("decoder->seek(p_time * 1000.0f);", """decoder->seek(p_time * 1000.0f);
    if (texture.is_valid()) texture->set_meta("pcvr_request_id", decoder->requested_seek());"""),
        ("texture->update(last_frame_image);\n            }", """texture->update(last_frame_image);
            }
            texture->set_meta("pcvr_pts_ms", last_frame->get_time());
            texture->set_meta("pcvr_seek_id", last_frame->seek_id);
            texture->set_meta("pcvr_d3d11", last_frame->d3d11);"""),
        ("decoder->get_decoder_state() == VideoDecoder::DecoderState::END_OF_STREAM && available_frames.size() == 0",
         "decoder->get_decoder_state() == VideoDecoder::DecoderState::END_OF_STREAM && available_frames.size() == 0 && decoder->get_decoded_frames(false).is_empty() && !just_seeked"),
    ])


    tracks.apply(src, patch)
    # Write directly into the final Godot CPU image. Each queued frame owns
    # its storage. No extra RGBA AVFrame, row copies or shared COW buffers.
    original = (src / "video_decoder.cpp").read_text(encoding="utf-8")
    start = original.index("        // Note: this is the pixel format that the video texture expects internally")
    end = original.index("#ifdef FFMPEG_MT_GPU_UPLOAD", start)
    patch(src, "video_decoder.cpp", [
        ("    PackedByteArray unwrapped_frame;", ""),
        (original[start:end], """        AVFrame *source = frame->get_frame();
        int width = source->width, height = source->height;
        if (width <= 0 || height <= 0 || width > 16384 || height > 16384 ||
                int64_t(width) * height > 67108864) {
            frame->do_return();
            continue;
        }
        sws_context = sws_getCachedContext(sws_context, width, height,
            (AVPixelFormat)source->format, width, height, AV_PIX_FMT_RGBA,
            SWS_FAST_BILINEAR, nullptr, nullptr, nullptr);
        PackedByteArray pixels;
        const int bytes = width * height * 4;
        if (!sws_context || pixels.resize(bytes + AV_INPUT_BUFFER_PADDING_SIZE) != OK) {
            frame->do_return();
            continue;
        }
        uint8_t *destination[4] = { pixels.ptrw(), nullptr, nullptr, nullptr };
        int strides[4] = { width * 4, 0, 0, 0 };
        int rows = sws_scale(sws_context, source->data, source->linesize, 0, height, destination, strides);
        frame->do_return();
        if (rows != height || pixels.resize(bytes) != OK) continue;
        image = Image::create_from_data(width, height, false, Image::FORMAT_RGBA8, pixels);
"""),
    ])


    gpu.apply(src, patch)
    network.apply(src, patch)
    demux.apply(src, patch)
    stereo_hook.apply(src, patch)
    opening.apply(src, patch)
    # The engine takes six channels as L C R Ls Rs LFE. FFmpeg hands them over as L R C LFE Ls Rs, so a
    # film's voices came from the right ear alone. More than two are folded down here, by name.
    sound = (src / "video_decoder.cpp").read_text(encoding="utf-8")
    start = sound.index("AVFrame *VideoDecoder::_ensure_frame_audio_format(")
    end = sound.index("void VideoDecoder::seek(", start)
    patch(src, "video_decoder.cpp", [
        ("""    // Godot's video resampler accepts mono, stereo, quad, 5.1 and 7.1.
    switch (const int channels = audio_codec_context->ch_layout.nb_channels) {
        case 1: case 2: case 4: case 6: case 8:
            return channels;
        default:
            return 2;
    }""", """    // The engine asks once, when a film starts. It must hold when the sound changes on the way, and one
    // channel placed in a scene reaches both ears differently.
    return 2;"""),
        (sound[start:end], """AVFrame *VideoDecoder::_ensure_frame_audio_format(AVFrame *p_frame, AVSampleFormat p_target_audio_format) {
    const AVChannelLayout ears = AV_CHANNEL_LAYOUT_STEREO;
    // Uncompressed sound often does not name its channels. The converter names them for itself and
    // would then take every further packet for a change of input, which left such films silent.
    const int held = p_frame->ch_layout.nb_channels;
    if (p_frame->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&p_frame->ch_layout, held);
    if (p_frame->format == p_target_audio_format && av_channel_layout_compare(&p_frame->ch_layout, &ears) == 0) {
        return p_frame;
    }
    int result = 0;
    for (const bool again : { false, true }) {
        // A broadcast may go from two channels to six and back: start over with what comes now.
        if (again) swr_free(&swr_context);
        result = swr_alloc_set_opts2(&swr_context, &ears, p_target_audio_format, p_frame->sample_rate,
                &p_frame->ch_layout, (AVSampleFormat)p_frame->format, p_frame->sample_rate, 0, nullptr);
        if (result < 0) break;
        if (p_frame->ch_layout.order == AV_CHANNEL_ORDER_AMBISONIC && held >= 4 && held <= 64 && !swr_is_initialized(swr_context)) {
            // Sound around the viewer (W Y Z X ...) has no speakers to go by: listen to the left and to the right.
            double sides[2 * 64] = { 0.5, 0.5 };
            sides[held] = 0.5;
            sides[held + 1] = -0.5;
            result = swr_set_matrix(swr_context, sides, held);
            if (result < 0) break;
        }
        if (held == 1 && !swr_is_initialized(swr_context)) {
            // As loud in either ear as the one channel is; the converter alone would take 3 dB off.
            const double both[2] = { 1, 1 };
            result = swr_set_matrix(swr_context, both, 1);
            if (result < 0) break;
        }
        AVFrame *out_frame = av_frame_alloc();
        if (!out_frame || av_channel_layout_copy(&out_frame->ch_layout, &ears) < 0) {
            av_frame_free(&out_frame);
            return nullptr;
        }
        out_frame->format = p_target_audio_format;
        out_frame->sample_rate = p_frame->sample_rate;
        out_frame->nb_samples = p_frame->nb_samples;
        result = av_frame_get_buffer(out_frame, 0);
        if (result >= 0) result = swr_convert_frame(swr_context, out_frame, p_frame);
        if (result >= 0) return out_frame;
        av_frame_free(&out_frame);
    }
    UtilityFunctions::print("Failed to convert audio frame:", ffmpeg_get_error_message(result));
    return nullptr;
}

"""),
    ])
    insv_hook.apply(src, patch)
    fel_hook.apply(src, patch)
    picture_gl.apply(src, patch)
    surround_hook.apply(src, patch)
    reverse_hook.apply(src, patch)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
