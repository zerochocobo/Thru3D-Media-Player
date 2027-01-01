"""Production packet-copy integration: fixtures on Windows, the same C++ core on Linux, packet verification."""
import argparse
import errno
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/output/original-capture"


def run(args, **kwargs):
    return subprocess.run([str(x) for x in args], check=True, capture_output=True, text=True, **kwargs)


def prepare():
    OUT.mkdir(parents=True, exist_ok=True)
    common = ["ffmpeg", "-y", "-v", "error"]
    run(common + ["-f", "lavfi", "-i", "testsrc2=size=640x320:rate=30", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
                  "-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000", "-t", "8", "-map", "0:v", "-map", "1:a", "-map", "2:a",
                  "-c:v", "libx264", "-g", "60", "-keyint_min", "60", "-sc_threshold", "0", "-bf", "3", "-pix_fmt", "yuv420p",
                  "-c:a", "aac", "-b:a", "96k", OUT / "avc.mp4"])
    run(common + ["-i", OUT / "avc.mp4", "-map", "0:a:1", "-c", "copy", OUT / "sidecar.m4a"])
    run(common + ["-i", OUT / "avc.mp4", "-map", "0:v", "-map", "0:a:0", "-c:v", "copy", "-c:a", "pcm_s16le", OUT / "pcm.mkv"])
    run(common + ["-f", "lavfi", "-i", "testsrc2=size=512x256:rate=30", "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=48000",
                  "-t", "6", "-vf", "format=yuv420p10le", "-c:v", "libx265", "-threads", "2", "-x265-params",
                  "pools=2:frame-threads=2:keyint=60:min-keyint=60:scenecut=0:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
                  "-c:a", "aac", OUT / "hdr.mp4"])
    # For Test-OriginalClipCancel.py, which runs where there is no ffmpeg: twelve minutes of pictures, five seconds of sound.
    run(common + ["-f", "lavfi", "-i", "testsrc2=size=320x160:rate=10:duration=720", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=5",
                  "-c:v", "libx264", "-preset", "ultrafast", "-threads", "2", "-g", "20", "-c:a", "aac", OUT / "early-silence.mkv"])
    run(common + ["-f", "lavfi", "-i", "testsrc2=size=320x160:rate=30:duration=4", "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8",
                  "-g", "60", OUT / "vp9.mkv"])
    run(common + ["-f", "lavfi", "-i", "testsrc2=size=320x160:rate=30:duration=4", "-c:v", "libvpx", "-deadline", "realtime", "-cpu-used", "8",
                  "-g", "60", OUT / "vp8.mkv"])
    run(common + ["-i", OUT / "hdr.mp4", "-c", "copy", "-f", "mpegts", OUT / "hdr.ts"])
    print("Prepared AVC B-frame/two-audio, sidecar, PCM/Matroska, 10-bit HDR HEVC (MP4, TS), early silence, VP9 and VP8 fixtures")


def execute():
    binary = OUT / "clip-host"
    # Opening this fd again by pathname with O_TRUNC would turn a read-only
    # descriptor into a writable one. The writer must respect the borrowed fd.
    readonly = OUT / "readonly.output"
    readonly.write_bytes(b"unchanged")
    with readonly.open("rb") as fd:
        failed = subprocess.run([str(binary), str(OUT / "avc.mp4"), str(fd.fileno()), "0", "2000000", "-2"],
                                text=True, capture_output=True, pass_fds=(fd.fileno(),))
    error = json.loads(failed.stdout)
    assert failed.returncode == 1 and error["state"] == "error" and error["code"] == -errno.EBADF, error
    assert error["stage"] in ("header", "write", "trailer") and readonly.read_bytes() == b"unchanged", error
    cases = [
        ("avc-selected", "avc.mp4", 2500000, 5750000, 2, ""),
        ("avc-auto", "avc.mp4", 2500000, 5750000, -2, ""),
        ("avc-muted", "avc.mp4", 2500000, 5750000, -1, ""),
        ("external", "avc.mp4", 2500000, 5750000, -1, "sidecar.m4a"),
        # A loop of one second, 1.5 s after its keyframe: saved as three seconds until 2027-01-01.
        ("one-second", "avc.mp4", 3500000, 4500000, 1, ""),
        ("from-keyframe", "avc.mp4", 4000000, 5000000, 1, ""),
        ("mkv-pcm", "pcm.mkv", 2500000, 5750000, 1, ""),
        ("hdr", "hdr.mp4", 2500000, 4750000, 1, ""),
        ("hdr-ts", "hdr.ts", 2500000, 4750000, 1, ""),
        ("vp9", "vp9.mkv", 2500000, 3500000, -1, ""),
        ("vp8", "vp8.mkv", 2500000, 3500000, -1, ""), # MP4 has no place for it: Matroska, with the pictures before A
        ("invalid-audio", "avc.mp4", 2500000, 5750000, 99, ""),
        ("empty", "avc.mp4", 2500000, 2500000, 1, ""),
    ]
    reports = []
    for name, source, start, end, audio, sidecar in cases:
        target = OUT / (name + ".output")
        # Borrow an already open descriptor, as Android does with MediaStore.
        with target.open("wb+") as fd:
            args = [str(binary), str(OUT / source), str(fd.fileno()), str(start), str(end), str(audio)]
            if sidecar:
                args.append(str(OUT / sidecar))
            result = subprocess.run(args, text=True, capture_output=True, pass_fds=(fd.fileno(),))
        (OUT / (name + ".stderr.log")).write_text(result.stderr)
        report = json.loads(result.stdout.strip())
        report.update(name=name, source=source, audio=audio, sidecar=sidecar, requested_start=start, requested_end=end)
        reports.append(report)
    (OUT / "clip-reports.json").write_text(json.dumps(reports, indent=2))
    print(json.dumps(reports, indent=2))


def inspect(path, packets=False):
    args = ["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json"]
    if packets:
        args += ["-show_packets", "-show_data_hash", "sha256"]
    return json.loads(run(args + [path]).stdout)


def pictures(path):
    """Time and hash of every picture a player shows, in order."""
    lines = run(["ffmpeg", "-v", "error", "-i", path, "-map", "0:v:0", "-fps_mode", "passthrough", "-copyts", "-enc_time_base", "1:1000000",
                 "-f", "framemd5", "-"]).stdout.splitlines()
    rows = [line.split(",") for line in lines if line and not line.startswith("#")]
    return [(int(row[2]), row[-1].strip()) for row in rows]


def check_shown(name, report, output, source, saved):
    """An MP4 shows A to B and nothing before A. After B only what the decoder needed for a picture before it."""
    begins = round(float(inspect(source)["format"]["start_time"]) * 1000000) # a transport stream's clock starts anywhere
    asked = [(at, each) for at, each in pictures(source) if report["requested_start"] - 1000 <= at - begins < report["requested_end"] - 1000]
    shown = pictures(output)
    hashes = [each for _, each in shown]
    assert hashes[:len(asked)] == [each for _, each in asked], name + ": other pictures shown than asked for"
    assert len(shown) - len(asked) <= 4, (name, len(shown), len(asked))
    assert abs(shown[0][0]) <= 34000, (name, shown[0])
    length = float(saved["format"]["duration"])
    wanted = (report["requested_end"] - report["requested_start"]) / 1000000
    assert wanted - 0.04 <= length <= wanted + 0.15, (name, "length", length, wanted)
    assert report["lead_us"] <= 1000 and report["start_us"] + report["lead_us"] == report["requested_start"], report
    tags = {k.lower(): v for k, v in saved["format"].get("tags", {}).items()}
    assert ("thru3d_lead" in tags) == (report["hidden_us"] > 0), (name, tags)
    return length


def check_marks(name, video):
    """What players that do not know thru3d_mode go by: the host's layout is side by side, all around."""
    told = {each["side_data_type"]: each for each in video.get("side_data_list", [])}
    assert told["Stereo 3D"]["type"] == "side by side" and not int(told["Stereo 3D"].get("inverted", 0)), (name, told)
    assert told["Spherical Mapping"]["projection"] == "equirectangular", (name, told)
    if video["codec_name"] == "hevc":
        assert video["codec_tag_string"] == ("hev1" if name == "hdr-ts" else "hvc1"), (name, video["codec_tag_string"])


def verify():
    reports = json.loads((OUT / "clip-reports.json").read_text())
    checks = []
    for report in reports:
        name = report["name"]
        if name in ("empty", "invalid-audio"):
            assert report["state"] == "error", report
            checks.append(name + ": rejected")
            continue
        assert report["state"] == "saved", report
        assert report["progress"] == 99, report  # 100 belongs to MediaStore publication.
        output = OUT / (name + ".output")
        source = inspect(OUT / report["source"], True)
        saved = inspect(output, True)
        source_video = next(s for s in source["streams"] if s["codec_type"] == "video")
        saved_video = next(s for s in saved["streams"] if s["codec_type"] == "video")
        for key in ("codec_name", "width", "height", "pix_fmt", "color_range", "color_space", "color_transfer", "color_primaries"):
            assert source_video.get(key) == saved_video.get(key), (name, key, source_video.get(key), saved_video.get(key))
        assert report["start_us"] <= report["requested_start"] and report["lead_us"] <= 2000000, report
        assert report["requested_end"] - 100000 <= report["end_us"] <= report["requested_end"] + 250000, report
        tags = {k.lower(): v for k, v in saved["format"].get("tags", {}).items()}
        assert json.loads(tags["thru3d_mode"])["geometry"] == 3, (name, tags)
        if name == "hdr-ts": # MP4 wraps the same pictures and sound otherwise: what is shown has to do
            length = check_shown(name, report, output, OUT / report["source"], saved)
            check_marks(name, saved_video)
            checks.append(f"{name}.{report['extension']}: same pictures, layout metadata, marks, {length:.3f} s long")
            continue
        source_packets = [p for p in source["packets"] if p["stream_index"] == source_video["index"]]
        saved_packets = [p for p in saved["packets"] if p["stream_index"] == saved_video["index"]]
        hashes = [p["data_hash"] for p in source_packets]
        copied = [p["data_hash"] for p in saved_packets]
        assert copied and "K" in saved_packets[0]["flags"], name
        index = hashes.index(copied[0])
        assert hashes[index:index+len(copied)] == copied, name + ": video packets changed"
        assert report["video_packets"] == len(copied), name
        audio = [s for s in saved["streams"] if s["codec_type"] == "audio"]
        if name in ("avc-muted", "vp9", "vp8"):
            assert not audio
        else:
            assert len(audio) == 1
            audio_source = inspect(OUT / report["sidecar"], True) if report["sidecar"] else source
            audio_index = 0 if report["sidecar"] else report["audio"]
            if audio_index == -2:
                audio_index = next(s["index"] for s in source["streams"] if s["codec_type"] == "audio")
            original_audio = [p["data_hash"] for p in audio_source["packets"] if p["stream_index"] == audio_index]
            copied_audio = [p["data_hash"] for p in saved["packets"] if p["stream_index"] == audio[0]["index"]]
            begin = original_audio.index(copied_audio[0])
            assert original_audio[begin:begin+len(copied_audio)] == copied_audio, name + ": audio packets changed"
            # Both moved by the same time. A reader may leave out hidden sound, so the first packets need not begin together.
            moved_video = float(source_packets[index]["pts_time"]) - float(saved_packets[0]["pts_time"])
            from_audio = [p for p in audio_source["packets"] if p["stream_index"] == audio_index][begin]
            to_audio = next(p for p in saved["packets"] if p["stream_index"] == audio[0]["index"])
            moved_audio = float(from_audio["pts_time"]) - float(to_audio["pts_time"])
            assert abs(moved_video - moved_audio) < 0.03, (name, moved_video, moved_audio)
            assert float(to_audio["pts_time"]) < 0.08, (name, to_audio["pts_time"])
        run(["ffmpeg", "-v", "error", "-err_detect", "explode", "-i", output, "-f", "null", "-"])
        length = ""
        assert report["extension"] == ("mkv" if name == "vp8" else "mp4"), report
        if report["extension"] == "mp4":
            length = f", {check_shown(name, report, output, OUT / report['source'], saved):.3f} s long"
            check_marks(name, saved_video)
        else:
            assert report["hidden_us"] == 0, report # Matroska cannot hide the pictures before A
        checks.append(f"{name}.{report['extension']}: byte-identical video/audio packets, layout metadata, clean decode, source resolution/color and timing" + length)
    (OUT / "verification.json").write_text(json.dumps({"state": "passed", "cases": checks}, indent=2))
    print("Production source-clip integration passed:")
    print("\n".join(checks))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("phase", choices=("prepare", "execute", "verify"))
    args = parser.parse_args()
    {"prepare": prepare, "execute": execute, "verify": verify}[args.phase]()
