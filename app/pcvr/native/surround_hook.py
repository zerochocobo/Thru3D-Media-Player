"""Film sound around the listener, or from the loudspeakers of the scene (pcvr_surround.h)."""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_surround.h", "pcvr_speakers.h", "pcvr_room.h", "pcvr_sound.inc", "headphone_surround.h", "room_stage.h", "room_sound.h", "scene_sound.h", "surround_ears.h", "surround_ears_people.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ('#include "pcvr_io.h"', '#include "pcvr_io.h"\n#include "pcvr_surround.h"\n#include "pcvr_speakers.h"'),
        ("    SwrContext *swr_context = nullptr;", """    SwrContext *swr_context = nullptr;
    pcvr::FilmSound surround;
    String surround_told; // by the scripts
    std::vector<float> packet_sound;
    std::vector<const float *> packet_channels;
    SwrContext *rate_context = nullptr;
    std::array<int, 3> rate_kind{};
    std::vector<AVChannelLayout> declared_fields; // by stream: the file's own word that its sound is around the camera
    AVFrame *_steady_sound(AVFrame *p_from);
    void _place_sound(const AVFrame *p_heard, const AVFrame *p_mixed, pcvr::PlacedSound &p_to);"""),
        ("    PackedFloat32Array sample_data;\n", "    PackedFloat32Array sample_data;\n    pcvr::PlacedSound placed;\n"),
        ("    int get_audio_channel_count() const;", """    int get_audio_channel_count() const;
    int surround_state() const { return surround.state(); }
    void ask_surround(const String &p_wish) {
        if (p_wish == surround_told) return;
        surround_told = p_wish;
        surround.ask(p_wish.utf8().get_data());
    }"""),
    ])
    patch(src, "video_decoder.cpp", [
        ('#include "pcvr_insv.inc"\n', '#include "pcvr_insv.inc"\n#include "pcvr_sound.inc"\n'),
        # Probing decodes a little, and AAC then calls four channels a room with one rear speaker.
        ("    int find_stream_info_result = avformat_find_stream_info(format_context, nullptr);", """    declared_fields.assign(format_context->nb_streams, AVChannelLayout{});
    for (unsigned i = 0; i < format_context->nb_streams; ++i) {
        const auto &sound = format_context->streams[i]->codecpar->ch_layout;
        if (sound.order == AV_CHANNEL_ORDER_AMBISONIC) declared_fields[i] = sound; // this kind holds no memory of its own
    }
    int find_stream_info_result = avformat_find_stream_info(format_context, nullptr);"""),
        ("        AVFrame *frame = _ensure_frame_audio_format(p_received_frame, AV_SAMPLE_FMT_FLT);\n", """        AVFrame *heard = _steady_sound(p_received_frame);
        AVFrame *frame = heard ? _ensure_frame_audio_format(heard, AV_SAMPLE_FMT_FLT) : nullptr;
"""),
        ("""        if (!frame) {
            av_frame_unref(p_received_frame);
            return;
        }

        ERR_FAIL_COND_MSG(av_sample_fmt_is_planar""", """        if (!frame || frame->nb_samples < 1) {
            const bool nothing_yet = frame; // a converter that has only just begun
            if (frame && frame != heard) av_frame_free(&frame);
            if (heard && heard != p_received_frame) av_frame_free(&heard);
            av_frame_unref(p_received_frame);
            if (nothing_yet) continue;
            return;
        }

        ERR_FAIL_COND_MSG(av_sample_fmt_is_planar"""),
        ("        memcpy(audio_frame->sample_data.ptrw(), frame->data[0], data_size);\n",
         "        memcpy(audio_frame->sample_data.ptrw(), frame->data[0], data_size);\n        _place_sound(heard, frame, audio_frame->placed);\n"),
        ("""        av_frame_unref(p_received_frame);
        if (frame != p_received_frame) {
            av_frame_free(&frame);
        }""", """        if (frame != heard) av_frame_free(&frame);
        if (heard != p_received_frame) av_frame_free(&heard);
        av_frame_unref(p_received_frame);"""),
        ("    if (has_audio) {\n        avcodec_flush_buffers(audio_codec_context);\n", "    if (has_audio) {\n        surround.flush();\n        swr_free(&rate_context);\n        avcodec_flush_buffers(audio_codec_context);\n"),
        ("        return audio_codec_context->sample_rate;", "        return pcvr::SoundPlace::kRate; // _steady_sound"),
        ("    if (swr_context != nullptr) {\n        swr_free(&swr_context);", "    swr_free(&rate_context);\n    if (swr_context != nullptr) {\n        swr_free(&swr_context);"),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("    List<Ref<DecodedAudioFrame>> available_audio_frames;", "    List<Ref<DecodedAudioFrame>> available_audio_frames;\n    pcvr::PlacedMix film_sound{false};"),
        ("        const bool ready = pending->prime(gpu);", '        pending->ask_surround(get_meta("pcvr_surround", ""));\n        const bool ready = pending->prime(gpu);'),
    ])
    # Whatever empties the list has left the place where the last sound belonged.
    text = (src / "video_stream_ffmpeg.cpp").read_text(encoding="utf-8")
    if text.count("    available_audio_frames.clear();\n") != 3: raise ValueError("Review the places where sound is dropped")
    (src / "video_stream_ffmpeg.cpp").write_text(text.replace("    available_audio_frames.clear();\n", "    available_audio_frames.clear();\n    film_sound.jump();\n"), encoding="utf-8")
    patch(src, "video_stream_ffmpeg.cpp", [
        ("        int mixed = mix_audio(sample_count, audio_frame->get_sample_data(), 0);", """        // Here and not when it was decoded: the speakers stay where they are while the head turns.
        PackedFloat32Array ears = audio_frame->get_sample_data();
        if (!film_sound.passes(audio_frame->placed)) film_sound.play(audio_frame->placed, sample_count, ears.ptrw());
        if (!audio_frame->placed.speakers.empty()) pcvr::SpeakerLine::shared().put(audio_frame->placed.speakers.data(), ears.ptrw(), sample_count);
        else pcvr::SpeakerLine::shared().rest(sample_count);
        int mixed = mix_audio(sample_count, ears, 0);"""),
        ("    if (texture.is_valid() && decoder.is_valid()) publish_cache();", """    if (texture.is_valid() && decoder.is_valid()) publish_cache();
    if (texture.is_valid() && decoder.is_valid()) {
        if (texture->has_meta("pcvr_surround")) decoder->ask_surround(texture->get_meta("pcvr_surround"));
        if (int(texture->get_meta("pcvr_surround_state", -1)) != decoder->surround_state()) texture->set_meta("pcvr_surround_state", decoder->surround_state());
    }"""),
    ])
    patch(src, "register_types.cpp", [
        ('#include "pcvr_ears.h"', '#include "pcvr_ears.h"\n#include "pcvr_room.h"'),
        ("GDREGISTER_CLASS(PcvrEarsPart);", "GDREGISTER_CLASS(PcvrRoomPart);\n    GDREGISTER_CLASS(PcvrRoom);\n    GDREGISTER_CLASS(PcvrEarsPart);"),
    ])
