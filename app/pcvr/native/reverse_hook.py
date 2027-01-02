"""Playing a file backwards (pcvr_reverse.h)."""
from pathlib import Path
import shutil


def apply(src, patch):
    for name in ("pcvr_reverse.h", "pcvr_reverse_picture.h", "pcvr_reverse.cpp", "reverse_plan.h"):
        shutil.copyfile(Path(__file__).with_name(name), src / name)
    patch(src, "video_decoder.h", [
        ("    int get_audio_channel_count() const;", """    int get_audio_channel_count() const;
    // One picture track of one file, which a second reader can follow by itself.
    bool simple_film() const {
        return video_stream && !remote && web_playlist.is_empty() && web_audio.is_empty() && dvd_offsets.is_empty() && !stereo && !title && !film && !alternating && !broken;
    }
    int picture_track() const { return video_stream ? video_stream->index : -1; }
    int64_t picture_start() const { return !video_stream ? INT64_MIN : video_stream->start_time == AV_NOPTS_VALUE ? 0 : video_stream->start_time; }"""),
    ])
    patch(src, "video_stream_ffmpeg.h", [
        ('#include "video_decoder.h"\n', '#include "video_decoder.h"\n#include "pcvr_reverse_picture.h"\n'),
        ("    void publish();\nprivate:", """    void publish();
    String source_path; // of a film that is one file here or on the network
    bool reverse(int command, int64_t at_ms, bool play);
    PackedInt32Array reverse_state() const;
private:
    // Playing backwards: the film stands still while another reader shows its pictures (pcvr_reverse.h).
    std::unique_ptr<PcvrReverse> backwards;
    std::unique_ptr<PcvrGpu> backwards_gpu;
    void show_backwards();
    void end_backwards();"""),
        ('        ClassDB::bind_method(D_METHOD("publish"), &VideoStreamFFmpeg::publish);\n', """        ClassDB::bind_method(D_METHOD("publish"), &VideoStreamFFmpeg::publish);
        ClassDB::bind_method(D_METHOD("reverse", "command", "at_ms", "play"), &VideoStreamFFmpeg::reverse);
        ClassDB::bind_method(D_METHOD("reverse_state"), &VideoStreamFFmpeg::reverse_state);
"""),
        ("    int open_status = 0;\n", """    String source_path;
    bool reverse(int command, int64_t at_ms, bool play) {
        auto *running = Object::cast_to<VideoStreamFFmpegPlayback>(ObjectDB::get_instance(playback_id));
        return running && running->reverse(command, at_ms, play);
    }
    PackedInt32Array reverse_state() {
        auto *running = Object::cast_to<VideoStreamFFmpegPlayback>(ObjectDB::get_instance(playback_id));
        return running ? running->reverse_state() : PackedInt32Array();
    }
    int open_status = 0;
"""),
        ("            fa = FileAccess::open(path, FileAccess::READ);\n", "            fa = FileAccess::open(path, FileAccess::READ);\n            if (fa.is_valid()) source_path = fa->get_path_absolute();\n"),
        ("        pb->stereo_request = int(get_meta(\"pcvr_stereo\", 0));\n", "        pb->stereo_request = int(get_meta(\"pcvr_stereo\", 0));\n        pb->source_path = source_path;\n"),
    ])
    path = src / "video_stream_ffmpeg.cpp"
    text = path.read_text(encoding="utf-8")
    for old, new in ((
            "    publish_cache();\n    decoder->publish_cues(texture);\n    decoder->publish_bitmap(texture, playback_position);\n}",
            "    publish_cache();\n    if (backwards) { show_backwards(); return; }\n    decoder->publish_cues(texture);\n    decoder->publish_bitmap(texture, playback_position);\n}"),
            ("void VideoStreamFFmpegPlayback::_seek(double p_time) {\n", "void VideoStreamFFmpegPlayback::_seek(double p_time) {\n    end_backwards();\n"),
            ("void VideoStreamFFmpegPlayback::_stop() {\n", "void VideoStreamFFmpegPlayback::_stop() {\n    end_backwards();\n"),
            ("void VideoStreamFFmpegPlayback::_play() {\n", "void VideoStreamFFmpegPlayback::_play() {\n    end_backwards();\n"),
            ("    if (paused || !playing) {\n        return;\n    }\n", "    if (paused || !playing || backwards) {\n        return;\n    }\n")):
        if text.count(old) != 1:
            raise ValueError("Review video_stream_ffmpeg.cpp: " + old[:60])
        text = text.replace(old, new)
    path.write_text(text + Path(__file__).with_name("pcvr_backwards.inc").read_text(encoding="utf-8"), encoding="utf-8", newline="\n")
