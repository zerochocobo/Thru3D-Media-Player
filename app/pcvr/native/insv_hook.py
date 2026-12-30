"""Stitch Insta360 originals while they play. Applied after opening.py.

Only a stream that carries "pcvr_insv" comes here. Every other film keeps its path.
"""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_insv.h", "pcvr_insv.cpp", "pcvr_insv.inc", "insv_format.h", "insv_lens.h", "insv_motion.h", "insv_seam.h", "osv_format.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ('#include "pcvr_stereo.h"', '#include "pcvr_stereo.h"\n#include "pcvr_insv.h"'),
        ("        std::deque<Packet> video, audio, pictures;", """        std::deque<Packet> video, audio, pictures, lens;
        bool over[2] = {false, false}; // no more of a recording's first or second lens, though the file goes on"""),
        ("    int patient(PcvrReader *reader, uint8_t *buffer, int size);", "    int patient(PcvrReader *reader, uint8_t *buffer, int size, bool beside = false);"),
        ("    void _resume_decoding();", """    void _resume_decoding();
    // A 360 recording: the second lens's track, here or in a file of its own (side).
    std::unique_ptr<PcvrInsv> film;
    AVStream *lens_stream = nullptr;
    AVCodecContext *lens_context = nullptr;
    AVPacket *held_lens = nullptr;
    AVFrame *mate = nullptr;
    std::deque<AVFrame *> lenses[2];
    bool lens_done[2] = {false, false}, lens_drained = false;
    Ref<FileAccess> lens_file;
    uint64_t lens_length = 0;
    bool open_insv();
    bool open_beside(const Dictionary &where);
    bool open_lens_file(std::string &reason);
    bool _open_lens_decoder();
    void _clear_lenses();
    bool _feed_lens(AVFrame *frame);
    bool _lens_over(int i);
    bool _ran_out(int i) const { return lens_done[i] && lenses[i].empty(); }
    int _receive_lenses(AVFrame *out);
    void _skip_lens(double at);
    bool side_sound() const { return side && !lens_stream; }
    bool is_lens(const AVPacket *packet) const {
        return lens_stream && packet->stream_index == (side ? SIDE_AUDIO : lens_stream->index);
    }"""),
        ("packet->stream_index == (side ? SIDE_AUDIO : audio_stream->index);", "packet->stream_index == (side_sound() ? SIDE_AUDIO : audio_stream->index);"),
        ("    int64_t dvd_interval_ms = 0;", """    int64_t dvd_interval_ms = 0;
    enum { INSV_NAMED = 1, INSV_PERHAPS = 2 }; // called .insv, or only named like a renamed one
    int insv_request = 0;
    Dictionary insv_other; // where the other lens's file is
    Dictionary sound_file; // sound kept beside the film, and the number it goes by
    String insv_refusal;
    bool insv_steady = true;
    Dictionary insv_report() const;
    void set_steady(bool value) { if (film) film->steady = value; }
    int64_t stitch_us() const { return film ? int64_t(film->stitch_us) : 0; }"""),
    ])
    patch(src, "video_decoder.cpp", [
        ('#include "pcvr_stereo.inc"\n', '#include "pcvr_stereo.inc"\n#include "pcvr_insv.inc"\n'),
        ("    int stream_index = stereo ? stereo->video() :", "    if (insv_request && !stereo && !title && !open_insv()) return;\n    int stream_index = film ? film->first() : stereo ? stereo->video() :"),
        ("        if (s != video_stream && (side || s != audio_stream) &&", "        if (s != video_stream && s != lens_stream && !(film && int(i) == film->notes()) && (side_sound() || s != audio_stream) &&"),
        ("selected_audio = (side ? int(format_context->nb_streams)", "selected_audio = (side_sound() ? int(sound_file.get(\"id\", int(format_context->nb_streams) + 1)) - 1"),
        ("    if (!audio_stream || audio_codec_context) {\n        return OK;", """    if (film && !_open_lens_decoder()) {
        avcodec_free_context(&lens_context);
        insv_refusal = "second_decoder";
        open_error = AVERROR_DECODER_NOT_FOUND;
        return ERR_CANT_CREATE;
    }
    if (!audio_stream || audio_codec_context) {
        return OK;"""),
        ("        int receive_frame_result = stereo ? stereo->receive(p_received_frame) :", "        int receive_frame_result = film ? _receive_lenses(p_received_frame) : stereo ? stereo->receive(p_received_frame) :"),
        ("        if (stereo && interop) stereo->upload(p_received_frame);", """        if (stereo && interop) stereo->upload(p_received_frame);
        if (film && !film->stitch(p_received_frame, mate, int64_t(frame_time * 1000.0), interop)) {
            // Never the lenses' own pictures.
            if (!broken) UtilityFunctions::print("Recording not stitched: the graphics card refused");
            broken = true;
            continue;
        }"""),
        ("    if (video_codec_context) {\n        return Vector2i(video_codec_context->width, video_codec_context->height);",
         "    if (film) return Vector2i(film->width(interop), film->width(interop) / 2);\n    if (video_codec_context) {\n        return Vector2i(video_codec_context->width, video_codec_context->height);"),
        ("    close_side();\n    if (format_context != nullptr && input_opened) {", """    _clear_lenses();
    avcodec_free_context(&lens_context);
    close_side();
    if (format_context != nullptr && input_opened) {"""),
        ("    stereo.reset();\n    title.reset();\n    if (sws_context", "    film.reset();\n    stereo.reset();\n    title.reset();\n    if (sws_context"),
        ('    told["error"] = open_error;', '    told["error"] = open_error;\n    if (!insv_refusal.is_empty()) told["insv"] = insv_refusal;'),
        ("    if (remote) {\n        told[\"status\"] = remote->status();\n        told[\"fault\"] = remote->fault();\n        told[\"refusal\"] = remote->refusal();\n        told[\"saying\"] = remote->saying();\n        told[\"cut\"] = remote->cut();",
         "    if (const auto &asked = insv_refusal == \"other_unreadable\" ? side_remote : remote) {\n        told[\"status\"] = asked->status();\n        told[\"fault\"] = asked->fault();\n        told[\"refusal\"] = asked->refusal();\n        told[\"saying\"] = asked->saying();\n        told[\"cut\"] = asked->cut();"),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("        const bool ready = pending->prime(gpu);", """        pending->insv_request = int(get_meta("pcvr_insv", 0));
        pending->insv_other = get_meta("pcvr_insv_other", Dictionary());
        pending->sound_file = get_meta("pcvr_sound", Dictionary());
        pending->insv_steady = get_meta("pcvr_steady", true);
        const bool ready = pending->prime(gpu);"""),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        # The picture of a pause is drawn before the next update hands the choice on.
        ("    decoder->seek(p_time * 1000.0f);\n    if (texture.is_valid())", """    if (texture.is_valid() && texture->has_meta("pcvr_steady")) decoder->set_steady(texture->get_meta("pcvr_steady"));
    decoder->seek(p_time * 1000.0f);
    if (texture.is_valid())"""),
        ('    texture->set_meta("pcvr_stereo", decoder->stereo_report());', '    texture->set_meta("pcvr_stereo", decoder->stereo_report());\n    texture->set_meta("pcvr_insv", decoder->insv_report());'),
        ("    if (texture.is_valid() && decoder.is_valid()) publish_cache();", """    if (texture.is_valid() && decoder.is_valid()) publish_cache();
    if (texture.is_valid() && decoder.is_valid() && texture->has_meta("pcvr_steady")) decoder->set_steady(texture->get_meta("pcvr_steady"));"""),
        ('            texture->set_meta("pcvr_decode_us", last_frame->decode_us);', '            texture->set_meta("pcvr_decode_us", last_frame->decode_us);\n            texture->set_meta("pcvr_stitch_us", decoder->stitch_us());'),
    ])
