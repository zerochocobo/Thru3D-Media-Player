"""Both layers of Dolby Vision Profile 7. Applied after insv_hook.py; see pcvr_fel.h.

Only a film that says it has a second layer comes here. Every other one keeps its path.
"""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_fel.h", "pcvr_fel.cpp", "fel_packet.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ('#include "pcvr_insv.h"', '#include "pcvr_insv.h"\n#include "pcvr_fel.h"'),
        ("    std::unique_ptr<PcvrInsv> film;", "    std::unique_ptr<PcvrInsv> film;\n    std::unique_ptr<PcvrFel> fel;              // decode thread\n    std::unique_ptr<PcvrFelTracks> fel_tracks; // demux thread"),
        ("    Dictionary insv_report() const;", """    // 0: not known (yet), 1: a second layer with something in it, 2: an empty one. Negative: not used.
    int fel_state() const { return !fel ? 0 : fel->failed ? -fel->kind : int(fel->kind); }
    int dolby_profile = 0;
    Dictionary insv_report() const;"""),
    ])
    patch(src, "video_decoder.cpp", [
        ("        if (stereo_request == PcvrStereo::AUTO && web_playlist", """        // The library that pairs two eyes does not tell it.
        const int seen = av_find_best_stream(format_context, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
        if (seen >= 0) dolby_profile = PcvrFel::profile(format_context->streams[seen]);
        if (stereo_request == PcvrStereo::AUTO && web_playlist"""),
        ("    video_stream = format_context->streams[stream_index];\n", """    if (!film && !stereo) {
        // Never the second layer by itself, whichever of the two looks better.
        fel_tracks = PcvrFelTracks::find(format_context, stream_index);
        if (fel_tracks) stream_index = fel_tracks->first();
        dolby_profile = fel_tracks ? 7 : PcvrFel::profile(format_context->streams[stream_index]);
        const bool whole = interop && OS::get_singleton()->get_environment("THRU3D_PCVR_FEL") != "0";
        if (!whole) fel_tracks.reset();
        if (whole && (fel_tracks || PcvrFel::listed(format_context->streams[stream_index]))) {
            fel.reset(new PcvrFel);
            PcvrGpu::warm_fel();
        }
    }
    video_stream = format_context->streams[stream_index];
"""),
        ("        if (s != video_stream && s != lens_stream &&", "        if (s != video_stream && s != lens_stream && !(fel_tracks && int(i) == fel_tracks->second()) &&"),
        ("            if (interop) video_codec_context->extra_hw_frames = 5;", "            if (interop) video_codec_context->extra_hw_frames = fel ? 5 + PcvrFel::MOST : 5;"),
        ("    if (film && !_open_lens_decoder()) {", "    if (fel) fel->follow(video_codec_context, video_stream);\n    if (film && !_open_lens_decoder()) {"),
        ("        int receive_frame_result = film ? _receive_lenses(p_received_frame) :", "        int receive_frame_result = film ? _receive_lenses(p_received_frame) : fel ? fel->receive(video_codec_context, p_received_frame) :"),
        ("interop && pcvr_dolby(p_received_frame) ? AVCOL_TRC_SMPTE2084 :", "interop && (pcvr_dolby(p_received_frame) || pcvr_fel(p_received_frame)) ? AVCOL_TRC_SMPTE2084 :"),
    ])
    patch(src, "video_decoder.cpp", [
        ("    _demux_request(p_target_timestamp, id);", "    _demux_request(fel ? std::max(0.0, p_target_timestamp - fel->lead_ms()) : p_target_timestamp, id);"),
    ])
    patch(src, "pcvr_demux.inc", [
        ("    if (remote && remote->live()) return true; // it only goes on", "    if (fel_tracks) fel_tracks->reset();\n    if (remote && remote->live()) return true; // it only goes on"),
        ("        const int result = read_packet(packet);", """        const int result = fel_tracks ? fel_tracks->read(packet, [this](AVPacket *into) { return read_packet(into); }) :
            read_packet(packet);"""),
        ("            _flush_video();\n            drained = false;\n        }\n", "            _flush_video();\n            drained = false;\n        }\n        if (held_video && !stereo && dolby_profile == 20) pcvr_plain_rpu(held_video, video_stream);\n        if (held_video && fel) fel->feed(held_video);\n"),
        ("        drained = true;\n        _send_packet(video_codec_context, frame, nullptr);", "        drained = true;\n        if (fel) fel->end();\n        _send_packet(video_codec_context, frame, nullptr);"),
    ])
    patch(src, "pcvr_stereo.inc", [
        ("    else avcodec_flush_buffers(video_codec_context);", "    else avcodec_flush_buffers(video_codec_context);\n    if (fel) fel->flush();"),
    ])
    patch(src, "video_stream_ffmpeg.cpp", [
        ('                texture->set_meta("pcvr_dolby", direct', '                texture->set_meta("pcvr_fel", direct && gpu.fel);\n                texture->set_meta("pcvr_dolby", direct'),
        ('    texture->set_meta("pcvr_undecodable", bool(decoder->broken));', '    texture->set_meta("pcvr_undecodable", bool(decoder->broken));\n    texture->set_meta("pcvr_dolby_profile", decoder->dolby_profile);\n    texture->set_meta("pcvr_dolby_layer", decoder->fel_state());'),
    ])
