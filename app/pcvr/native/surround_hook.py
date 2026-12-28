"""Film sound around the listener, or from the loudspeakers of the scene (pcvr_surround.h)."""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_surround.h", "pcvr_room.h", "pcvr_sound.inc", "headphone_surround.h", "scene_sound.h", "surround_ears.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ('#include "pcvr_io.h"', '#include "pcvr_io.h"\n#include "pcvr_surround.h"'),
        ("    SwrContext *swr_context = nullptr;", """    SwrContext *swr_context = nullptr;
    pcvr::FilmSound surround;
    String surround_told; // by the scripts
    std::vector<float> packet_sound;
    std::vector<const float *> packet_channels;
    void _place_sound(const AVFrame *p_heard, const AVFrame *p_mixed, float *p_to);"""),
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
        ("        memcpy(audio_frame->sample_data.ptrw(), frame->data[0], data_size);\n",
         "        memcpy(audio_frame->sample_data.ptrw(), frame->data[0], data_size);\n        _place_sound(p_received_frame, frame, audio_frame->sample_data.ptrw());\n"),
        ("    if (has_audio) {\n        avcodec_flush_buffers(audio_codec_context);\n", "    if (has_audio) {\n        surround.flush();\n        avcodec_flush_buffers(audio_codec_context);\n"),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ("        const bool ready = pending->prime(gpu);", '        pending->ask_surround(get_meta("pcvr_surround", ""));\n        const bool ready = pending->prime(gpu);'),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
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
