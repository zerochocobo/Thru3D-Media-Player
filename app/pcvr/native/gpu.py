"""Keep the original CPU route available for unsupported adapters and renderers."""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_gpu.h", "pcvr_gpu.cpp", "pcvr_dolby.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ("#include <thread>", '#include <thread>\n#include <memory>\n#include <atomic>\n#include "pcvr_gpu.h"\n#include "pcvr_dolby.h"'),
        ("bool d3d11 = false;", """bool d3d11 = false;
    std::shared_ptr<AVFrame> surface;
    int hdr_transfer = 0;
    float pixel_aspect = 1.f; // as the stream states it
    int64_t decode_us = 0, transfer_us = 0, convert_us = 0;"""),
        ("    Vector<Ref<DecodedFrame>> get_decoded_frames(bool p_clear = true);",
         "    Vector<Ref<DecodedFrame>> get_decoded_frames(bool p_clear = true);\n    Vector<Ref<DecodedFrame>> take_decoded_frames(int room);"),
        ("int selected_audio = 0;", """int selected_audio = 0;
    std::atomic<bool> interop{false};"""),
    ])
    patch(src, "video_decoder.cpp", [
        ("Vector<Ref<DecodedFrame>> VideoDecoder::get_decoded_frames(bool p_clear) {", """Vector<Ref<DecodedFrame>> VideoDecoder::take_decoded_frames(int room) {
    MutexLock lock(*decoded_frames_mutex.ptr());
    const int count = MIN(room, int(decoded_frames.size()));
    Vector<Ref<DecodedFrame>> frames;
    for (int i = 0; i < count; ++i) frames.push_back(decoded_frames[i]);
    for (int i = 0; i < count; ++i) decoded_frames.remove_at(0);
    return frames;
}

Vector<Ref<DecodedFrame>> VideoDecoder::get_decoded_frames(bool p_clear) {"""),
        ("thread->join();", "thread->join();\n        decoded_frames.clear();"),
        ("video_file = p_file;", """video_file = p_file;
    interop = OS::get_singleton()->get_environment("THRU3D_PCVR_TRANSFER") != "cpu" && PcvrGpu::supported();"""),
        ("video_codec_context->get_format = []", """if (interop) video_codec_context->extra_hw_frames = 5;
            video_codec_context->get_format = []"""),
        ("[](AVCodecContext *, const AVPixelFormat *formats) {", """[](AVCodecContext *ctx, const AVPixelFormat *formats) {
                // Some HEVC Main 10 tracks actually carry 8-bit 4:2:0 surfaces. Only for
                // that pair allow FFmpeg to choose the driver's NV12 profile.
                if (ctx->codec_id == AV_CODEC_ID_HEVC) {
                    ctx->hwaccel_flags &= ~AV_HWACCEL_FLAG_ALLOW_PROFILE_MISMATCH;
                    if (ctx->profile == AV_PROFILE_HEVC_MAIN_10 && ctx->sw_pix_fmt == AV_PIX_FMT_YUV420P)
                        ctx->hwaccel_flags |= AV_HWACCEL_FLAG_ALLOW_PROFILE_MISMATCH;
                }"""),
        ("int receive_frame_result = avcodec_receive_frame(video_codec_context, p_received_frame);",
         """auto begin_decode = pcvr_ticks();
        int receive_frame_result = avcodec_receive_frame(video_codec_context, p_received_frame);
        auto begin_transfer = pcvr_ticks();"""),
        ("if (is_hardware_pixel_format((AVPixelFormat)p_received_frame->format)) {", QUEUE),
        ("        int rows = sws_scale(sws_context, source->data,", """        if(hdr_transfer) {
            const int *matrix=sws_getCoefficients(SWS_CS_BT2020);
            sws_setColorspaceDetails(sws_context,matrix,full_range,matrix,1,0,1<<16,1<<16);
        }
        int rows = sws_scale(sws_context, source->data,"""),
        ("AVFrame *source = frame->get_frame();",
         "auto begin_convert = pcvr_ticks();\n        AVFrame *source = frame->get_frame();"),
        ("decoded->d3d11 = from_d3d11;", """decoded->d3d11 = from_d3d11;
            decoded->hdr_transfer = hdr_transfer;
            decoded->pixel_aspect = pixel_aspect;
            decoded->decode_us = begin_transfer - begin_decode;
            decoded->transfer_us = begin_convert - begin_transfer;
            decoded->convert_us = pcvr_ticks() - begin_convert;"""),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("Ref<VideoDecoder> decoder;", "PcvrGpu gpu;\n    PcvrAhead ahead[2];\n    void look_ahead();\n    void forget_ahead();\n    Ref<VideoDecoder> decoder;\n    int wait_for_target = 3;"),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ('#include "video_stream_ffmpeg.h"', '#include "video_stream_ffmpeg.h"\n' + FALLBACK),
        ("decoder->publish_cues(texture);", """if (decoder->interop && !texture->has_meta("pcvr_gl") && wait_for_target-- > 0) return;
    decoder->publish_cues(texture);"""),
        # When an XR frame is a few ms late, two 60 Hz images can become due
        # together. Present the older one now and the other on the next XR
        # frame. Never grow an unbounded queue, delay seeks or change audio time.
        ("    bool got_new_frame = false;", """    const bool resuming = just_seeked;
    bool got_new_frame = false;"""),
        ("while (next_frame && (check_next_frame_valid(next_frame->get()) || just_seeked)) {",
         """while (next_frame && (check_next_frame_valid(next_frame->get()) || just_seeked)) {
        if (got_new_frame && !resuming && last_frame->surface && next_frame->get()->surface &&
                last_frame->seek_id == next_frame->get()->seek_id) {
            const double next_ms = next_frame->get()->get_time();
            const double gap = next_ms - last_frame->get_time();
            const double late = playback_position - next_ms;
            // At 90/60 Hz a single late submit often makes two frames due.
            // Keep chronological order while we can catch up within two
            // source periods. Never slow the media clock or defer seeks.
            if (gap >= 14.0 && gap <= 21.0 && late >= 0.0 && late < gap) break;
        }"""),
        ("if (texture->get_size() != last_frame_image->get_size()", PRESENT),
        ('texture->set_meta("pcvr_pts_ms", last_frame->get_time());', """texture->set_meta("pcvr_hdr", last_frame->hdr_transfer);
            texture->set_meta("pcvr_pixel_aspect", last_frame->pixel_aspect);
            texture->set_meta("pcvr_709", direct && gpu.matrix709);
            texture->set_meta("pcvr_gpu", direct);
            texture->set_meta("pcvr_sync", String(direct ? gpu.sync_mode() : "copy"));
            texture->set_meta("pcvr_reuse_us",gpu.reuse_us);
            texture->set_meta("pcvr_reuse_max_us",gpu.reuse_max_us);
            texture->set_meta("pcvr_busy",gpu.busy);
            texture->set_meta("pcvr_switches",gpu.switches);
            texture->set_meta("pcvr_drains",gpu.drains);
            texture->set_meta("pcvr_decode_us", last_frame->decode_us);
            texture->set_meta("pcvr_read_us", last_frame->transfer_us);
            texture->set_meta("pcvr_color_us", last_frame->convert_us);
            texture->set_meta("pcvr_present_us", int64_t(pcvr_ticks() - start));
            texture->set_meta("pcvr_pts_ms", last_frame->get_time());"""),
        # Always the same number of pictures ahead, not three to six in turns.
        ("""    if (available_frames.size() == 0 && decoder->get_decoded_frames(false).size() > 0) {
        for (Ref<DecodedFrame> frame : decoder->get_decoded_frames()) {""",
         """    if (available_frames.size() < 3 && decoder->get_decoded_frames(false).size() > 0) {
        for (Ref<DecodedFrame> frame : decoder->take_decoded_frames(3 - int(available_frames.size()))) {"""),
        ("        frames_processed++;\n    }\n", "        frames_processed++;\n    }\n    look_ahead();\n"),
        ("    just_seeked = true;\n    available_frames.clear();", "    just_seeked = true;\n    forget_ahead();\n    available_frames.clear();"),
        ("    decoder->return_frames(decoded_frames);", "    forget_ahead();\n    decoder->return_frames(decoded_frames);"),
        ("void VideoStreamFFmpegPlayback::clear() {\n", AHEAD + "void VideoStreamFFmpegPlayback::clear() {\n    forget_ahead();\n"),
    ])


# A model asks for a size, a layout and how many milliseconds ahead. The answer is one small
# picture out of the queue, before its turn, so that its depth or mask is ready in time.
AHEAD = r"""static const char *const AHEAD_WANT[2] = {"pcvr_want_0", "pcvr_want_1"};
static const char *const AHEAD_HAVE[2] = {"pcvr_ahead_0", "pcvr_ahead_1"};

void VideoStreamFFmpegPlayback::forget_ahead() {
    for (int i = 0; i < 2; ++i) {
        ahead[i].drop();
        if (texture.is_null()) continue;
        texture->remove_meta(AHEAD_WANT[i]);
        texture->remove_meta(AHEAD_HAVE[i]);
    }
}

void VideoStreamFFmpegPlayback::look_ahead() {
    if (texture.is_null() || !decoder->interop) return;
    for (int i = 0; i < 2; ++i) {
        PcvrAhead &copy = ahead[i];
        if (copy.pending) {
            PackedByteArray data;
            if (data.resize(copy.width * copy.height * 4) != OK) continue;
            const int got = copy.read(data.ptrw());
            if (got == 0) continue;
            if (got > 0) {
                Dictionary row;
                row["pts"] = copy.pts;
                row["size"] = Vector3i(copy.width, copy.height, copy.layout);
                row["data"] = data;
                texture->set_meta(AHEAD_HAVE[i], row);
            }
        }
        if (copy.unable || !texture->has_meta(AHEAD_WANT[i])) continue;
        const Vector4i want = texture->get_meta(AHEAD_WANT[i]);
        const double target = playback_position + want.w;
        Ref<DecodedFrame> best;
        auto consider = [&](const Ref<DecodedFrame> &frame) {
            if (!frame->surface || frame->get_time() <= copy.pts) return;
            if (best.is_null() || Math::abs(frame->get_time() - target) < Math::abs(best->get_time() - target)) best = frame;
        };
        for (const Ref<DecodedFrame> &frame : available_frames) consider(frame);
        for (const Ref<DecodedFrame> &frame : decoder->get_decoded_frames(false)) consider(frame);
        if (best.is_null()) continue;
        texture->remove_meta(AHEAD_WANT[i]);
        if (copy.grab(best->surface.get(), want.x, want.y, want.z)) copy.pts = best->get_time();
    }
}

"""

QUEUE = r"""// pcvr_gpu.cpp turns a Dolby Vision frame into HDR10's values, whatever the stream calls them.
        const auto trc = from_d3d11 && interop && pcvr_dolby(p_received_frame) ? AVCOL_TRC_SMPTE2084 :
            p_received_frame->color_trc == AVCOL_TRC_UNSPECIFIED ?
            video_codec_context->color_trc : p_received_frame->color_trc;
        const int hdr_transfer = trc == AVCOL_TRC_SMPTE2084 ? 1 : trc == AVCOL_TRC_ARIB_STD_B67 ? 2 : 0;
        const int full_range = p_received_frame->color_range == AVCOL_RANGE_JPEG;
        const AVRational pixel = p_received_frame->sample_aspect_ratio;
        const float pixel_aspect = pixel.num > 0 && pixel.den > 0 ? float(av_q2d(pixel)) : 1.f;
        // The passes for Dolby Vision draw whole surfaces only.
        const bool cut = p_received_frame->crop_left || p_received_frame->crop_top;
        if (from_d3d11 && interop && !(cut && av_frame_get_side_data(p_received_frame, AV_FRAME_DATA_DOVI_METADATA)) &&
                !p_received_frame->crop_bottom && !p_received_frame->crop_right) {
            AVFrame *reference = av_frame_clone(p_received_frame);
            if (reference) {
                av_frame_unref(p_received_frame);
                if(hdr_transfer)reference->color_trc = trc;
                last_decoded_frame_time.set(frame_time);
                Ref<DecodedFrame> decoded = memnew(DecodedFrame(frame_time, Ref<Image>()));
                decoded->d3d11 = true;
                decoded->hdr_transfer = hdr_transfer;
                decoded->pixel_aspect = pixel_aspect;
                decoded->surface.reset(reference, [](AVFrame *frame) { av_frame_free(&frame); });
                decoded->seek_id = active_seek_id;
                decoded->decode_us = begin_transfer - begin_decode;
                decoded_frames_mutex->lock();
                if (!skip_current_outputs.is_set()) decoded_frames.push_back(decoded);
                decoded_frames_mutex->unlock();
                continue;
            }
        }
        if (is_hardware_pixel_format((AVPixelFormat)p_received_frame->format)) {"""

# This path only drains already queued surfaces after a context or device change.
FALLBACK = r"""
static Ref<Image> drain_surface(AVFrame *gpu) {
    const int left = int(gpu->crop_left), top = int(gpu->crop_top);
    AVFrame *cpu = av_frame_alloc();
    if (!cpu) return {};
    Ref<Image> result;
    int w = gpu->width, h = gpu->height;
    if (w > 0 && h > 0 && int64_t(w) * h <= 67108864 && av_hwframe_transfer_data(cpu, gpu, 0) >= 0) {
        cpu->crop_left = left;
        cpu->crop_top = top;
        if ((left || top) && av_frame_apply_cropping(cpu, AV_FRAME_CROP_UNALIGNED) >= 0) w = cpu->width, h = cpu->height;
        SwsContext *sws = sws_getContext(w, h, (AVPixelFormat)cpu->format, w, h, AV_PIX_FMT_RGBA,
                                        SWS_FAST_BILINEAR, nullptr, nullptr, nullptr);
        PackedByteArray buffer;
        if (sws && buffer.resize(w * h * 4 + AV_INPUT_BUFFER_PADDING_SIZE) == OK) {
            uint8_t *planes[4] = {buffer.ptrw()};
            int stride[4] = {w * 4};
            if (sws_scale(sws, cpu->data, cpu->linesize, 0, h, planes, stride) == h &&
                    buffer.resize(w * h * 4) == OK)
                result = Image::create_from_data(w, h, false, Image::FORMAT_RGBA8, buffer);
        }
        sws_freeContext(sws);
    }
    av_frame_free(&cpu);
    return result;
}
"""

PRESENT = r"""auto start = pcvr_ticks();
            bool direct = false;
            if (last_frame->surface) {
                AVFrame *frame = last_frame->surface.get();
                if (decoder->interop && texture->get_width() == frame->width - int(frame->crop_left) &&
                        texture->get_height() == frame->height - int(frame->crop_top)) {
                    int64_t name = texture->get_meta("pcvr_gl", int64_t(0));
                    auto reason = gpu.present(frame, name);
                    if (reason) {
                        texture->set_meta("pcvr_gpu_fallback", String(reason));
                        decoder->interop = false;
                    } else direct = true;
                }
                texture->set_meta("pcvr_dolby", direct && pcvr_dolby(frame) != nullptr);
                if (!direct) {
                    decoder->interop = false;
                    texture->remove_meta("pcvr_gl");
                    last_frame_image = drain_surface(frame);
                }
                last_frame->surface.reset();
            }
            if (!direct && !last_frame_image.is_valid()) return;
            if (direct) {
                // GL copy precedes the draw on this context.
            } else if (texture->get_size() != last_frame_image->get_size()"""
