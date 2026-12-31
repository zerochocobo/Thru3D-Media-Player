"""Validate/extract locked archives onto Linux ext4 and apply the frame patch."""
import os
from pathlib import Path
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parents[3]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def apply_dovi_patch(ffmpeg):
    patch_dir = ROOT / 'native/mpv/patches'
    patch = patch_dir / '0002-ffmpeg-profile5-rpu.patch'
    record = json.loads((patch_dir / 'dovi-rpu-manifest.json').read_text())
    if sha(patch) != record['patch_sha256']:
        raise ValueError('Dolby RPU patch hash differs')
    applied = all((ffmpeg/name).exists() and sha(ffmpeg/name) == digest
                  for name, digest in record['patched_files_sha256'].items())
    if not applied:
        base_matches = all(sha(ffmpeg/name) == digest for name, digest
                           in record['base_files_sha256'].items())
        if not base_matches:
            previous_path = ffmpeg / '.quest-dovi-manifest.json'
            previous_patch = ffmpeg / '.quest-dovi-applied.patch'
            if not previous_path.exists() or not previous_patch.exists():
                raise ValueError('Modified FFmpeg tree has no verified Dolby patch')
            previous = json.loads(previous_path.read_text())
            if (sha(previous_patch) != previous['patch_sha256'] or
                not all((ffmpeg/name).exists() and sha(ffmpeg/name) == digest
                        for name, digest in previous['patched_files_sha256'].items())):
                raise ValueError('Previous Dolby patch/tree bytes differ')
            subprocess.run(['git', 'apply', '--reverse', '--check', str(previous_patch)], cwd=ffmpeg, check=True)
            subprocess.run(['git', 'apply', '--reverse', str(previous_patch)], cwd=ffmpeg, check=True)
        for name, digest in record['base_files_sha256'].items():
            if sha(ffmpeg/name) != digest:
                raise ValueError(f'FFmpeg is not the pinned Dolby patch base: {name}')
        subprocess.run(['git', 'apply', '--check', str(patch)], cwd=ffmpeg, check=True)
        subprocess.run(['git', 'apply', str(patch)], cwd=ffmpeg, check=True)
    for name, digest in record['patched_files_sha256'].items():
        if sha(ffmpeg/name) != digest:
            raise ValueError(f'Patched Dolby source bytes differ: {name}')
    (ffmpeg / '.quest-dovi-applied.patch').write_bytes(patch.read_bytes())
    (ffmpeg / '.quest-dovi-manifest.json').write_text(json.dumps(record, indent=2)+'\n')


# Lift the audio layers in reverse order before checking earlier layers.
# 0013 shares decoder_wrapper with 0001 and demux_lavf with 0011, 0018 shares ao_aaudio with 0004 and 0005,
# 0020 shares ad_lavc and quest_layout with 0013.
AUDIO_PATCHES = (('0013', 'audio-layout'), ('0014', 'stereo-peak'), ('0018', 'room-sound'), ('0020', 'system-atmos'))


def audio_patch(mpv, number, layer, *, reverse):
    applied = mpv/f'.quest-{layer}-applied.patch'
    marker = mpv/f'.quest-{layer}-manifest.json'
    directory = ROOT/'native/mpv/patches'
    if reverse and not marker.exists() and not applied.exists():
        return
    patch = applied if reverse else directory/f'{number}-mpv-{layer}.patch'
    record = json.loads((marker if reverse else directory/f'{layer}-manifest.json').read_text())
    if sha(patch) != record['patch_sha256']:
        raise ValueError(f'{layer} patch hash differs')
    before, after = record['base_files_sha256'], record['patched_files_sha256']
    if reverse:
        before, after = after, before
    for name, digest in before.items():
        if sha(mpv/name) != digest:
            raise ValueError(f'{layer} patch base changed: {name}')
    flags = ['--reverse'] if reverse else []
    subprocess.run(['git', 'apply', *flags, '--check', str(patch)], cwd=mpv, check=True)
    subprocess.run(['git', 'apply', *flags, str(patch)], cwd=mpv, check=True)
    for name, digest in after.items():
        if sha(mpv/name) != digest:
            raise ValueError(f'{layer} patched source differs: {name}')
    if reverse:
        marker.unlink()
        applied.unlink()
    else:
        marker.write_text(json.dumps(record, indent=2)+'\n')
        applied.write_bytes(patch.read_bytes())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cache", type=Path, default=Path(os.environ.get('THRU3D_MPV_DOWNLOADS', str(Path.home() / '.cache/thru3d-mpv/downloads'))))
    parser.add_argument("--builder", type=Path, default=Path(str(Path(os.environ.get('THRU3D_MPV_WORK', str(Path.home() / '.cache/thru3d-mpv'))) / 'mpv-android/buildscripts')))
    args = parser.parse_args()
    lock = json.loads((ROOT/"third_party/mpv/source-lock.json").read_text())
    plan = json.loads((ROOT/"third_party/mpv/source-plan.json").read_text())
    if {p["name"] for p in lock["sources"]} != {p["name"] for p in plan["sources"]}:
        raise ValueError("Source resolution incomplete")
    base = (args.builder/"deps").resolve()
    base.mkdir(parents=True, exist_ok=True)
    for record in lock["sources"]:
        source = args.cache/record["archive"]
        if sha(source) != record["sha256"]:
            raise ValueError(f"Source SHA256 mismatch: {record['name']}")
        destination = (base/record["name"]).resolve()
        if not destination.is_relative_to(base):
            raise ValueError("Source path escapes the owned dependency directory")
        marker = destination/".quest-source.json"
        if marker.exists():
            if json.loads(marker.read_text()) != record:
                raise ValueError("Existing source tree belongs to a different locked archive")
            continue
        destination.mkdir(parents=True, exist_ok=True)
        with tarfile.open(source) as archive:
            for member in archive.getmembers():
                parts = PurePosixPath(member.name).parts
                if not parts or ".." in parts or PurePosixPath(member.name).is_absolute():
                    raise ValueError("Source archive path is unsafe")
        subprocess.run(["tar", "-xf", str(source), "--strip-components=1", "-C", str(destination)], check=True)
        marker.write_text(json.dumps(record, indent=2)+"\n")
        print(f"Extracted {record['name']} {record['revision']}", flush=True)
    mpv = base/"mpv"
    for number, layer in reversed(AUDIO_PATCHES):
        audio_patch(mpv, number, layer, reverse=True)
    http_patch = ROOT/"native/mpv/patches/0008-mpv-open-http-status.patch"
    # Remove this layer before the subtitle and capture patches verify shared files.
    applied_http_patch = mpv/".quest-open-http-applied.patch"
    loopback_patch = ROOT/"native/mpv/patches/0011-mpv-hls-loopback-rebase.patch"
    applied_loopback_patch = mpv/".quest-hls-loopback-applied.patch"
    if applied_loopback_patch.exists():
        subprocess.run(["git", "apply", "--reverse", str(applied_loopback_patch)], cwd=mpv, check=True)
        applied_loopback_patch.unlink()
    if applied_http_patch.exists():
        subprocess.run(["git", "apply", "--reverse", str(applied_http_patch)], cwd=mpv, check=True)
        applied_http_patch.unlink()
    patch = ROOT/"native/mpv/patches/0001-quest-source-frame.patch"
    record = json.loads((patch.parent/"source-frame-manifest.json").read_text())
    if sha(patch) != record["patch_sha256"]:
        raise ValueError("Frame patch hash differs")
    already_applied = all(sha(mpv/name) == digest for name,digest in record["patched_files_sha256"].items()
                          if (mpv/name).exists())
    already_applied &= all((mpv/name).exists() for name in record["patched_files_sha256"])
    if not already_applied:
        base_matches = all(sha(mpv/name) == digest for name,digest in record["base_files_sha256"].items())
        if not base_matches:
            previous_path = mpv/".quest-frame-manifest.json"
            previous_patch = mpv/".quest-frame-applied.patch"
            if not previous_path.exists() or not previous_patch.exists():
                raise ValueError("Modified MPV tree has no verified previous frame patch")
            previous = json.loads(previous_path.read_text())
            if (sha(previous_patch) != previous["patch_sha256"] or
                not all((mpv/name).exists() and sha(mpv/name) == digest
                        for name,digest in previous["patched_files_sha256"].items())):
                raise ValueError("Previous MPV patch/tree bytes differ; refuse to overwrite")
            subprocess.run(["git", "apply", "--reverse", "--check", str(previous_patch)], cwd=mpv, check=True)
            subprocess.run(["git", "apply", "--reverse", str(previous_patch)], cwd=mpv, check=True)
        for name,digest in record["base_files_sha256"].items():
            if sha(mpv/name) != digest:
                raise ValueError(f"MPV source is not the pinned patch base: {name}")
        subprocess.run(["git", "apply", "--check", str(patch)], cwd=mpv, check=True)
        subprocess.run(["git", "apply", str(patch)], cwd=mpv, check=True)
    for name,digest in record["patched_files_sha256"].items():
        if sha(mpv/name) != digest:
            raise ValueError(f"Patched source bytes differ: {name}")
    (mpv/".quest-frame-applied.patch").write_bytes(patch.read_bytes())
    (mpv/".quest-frame-manifest.json").write_text(json.dumps(record, indent=2)+"\n")
    from mediacodec_priority_patch import unapply_priority_patch, apply_priority_patch
    from mediacodec_stall_patch import unapply_stall_patch, apply_stall_patch
    from mediacodec_skip_patch import unapply_skip_patch, apply_skip_patch
    from mediacodec_framerate_patch import unapply_framerate_patch, apply_framerate_patch
    from mediacodec_mvhevc_patch import unapply_mvhevc_patch, apply_mvhevc_patch
    from mediacodec_drain_patch import unapply_drain_patch, apply_drain_patch
    from atmos_patch import unapply_atmos_patch, apply_atmos_patch
    from display_order_patch import unapply_display_order_patch, apply_display_order_patch
    # The priority option edits the Dolby-patched mediacodecdec.c, the stall bound edits that, the
    # non-reference skip edits that, the frame rate option edits that, the MV-HEVC probe edits that
    # and the drain loop edits that: lift all six, newest first, before verifying 0002. The system Atmos
    # decoder lies over all of them and over the MVC layer.
    unapply_atmos_patch(base/'ffmpeg')
    unapply_drain_patch(base/'ffmpeg')
    unapply_mvhevc_patch(base/'ffmpeg')
    unapply_framerate_patch(base/'ffmpeg')
    unapply_skip_patch(base/'ffmpeg')
    unapply_stall_patch(base/'ffmpeg')
    unapply_priority_patch(base/'ffmpeg')
    apply_dovi_patch(base/'ffmpeg')
    apply_priority_patch(base/'ffmpeg')
    apply_stall_patch(base/'ffmpeg')
    apply_skip_patch(base/'ffmpeg')
    apply_framerate_patch(base/'ffmpeg')
    apply_mvhevc_patch(base/'ffmpeg')
    apply_drain_patch(base/'ffmpeg')
    # libavformat/mov.c: no other layer edits it.
    unapply_display_order_patch(base/'ffmpeg')
    apply_display_order_patch(base/'ffmpeg')
    from capture_patch import prepare_base, apply_capture_patch
    from pgs_patch import apply_pgs_patch
    from aaudio_patch import unapply_aaudio_patch, apply_aaudio_patch
    from vsync_patch import unapply_vsync_patch, apply_vsync_patch
    unapply_vsync_patch(mpv)
    # The AAudio clock fix edits the live-capture ao_aaudio.c: lift it before verifying that layer.
    unapply_aaudio_patch(mpv)
    if not prepare_base(mpv):
        apply_pgs_patch(mpv)
    apply_capture_patch(mpv)
    apply_aaudio_patch(mpv)
    apply_vsync_patch(mpv)
    subprocess.run(["git", "apply", str(http_patch)], cwd=mpv, check=True)
    applied_http_patch.write_bytes(http_patch.read_bytes())
    # The HLS loopback layer adds demux/quest_hls_loopback.h, a copy of native/mpv/hls_loopback.h.
    if (ROOT/"native/mpv/hls_loopback.h").read_bytes() not in loopback_patch.read_bytes().replace(b"\n+", b"\n"):
        raise ValueError("Regenerate the HLS loopback patch for the current native/mpv/hls_loopback.h")
    subprocess.run(["git", "apply", str(loopback_patch)], cwd=mpv, check=True)
    applied_loopback_patch.write_bytes(loopback_patch.read_bytes())
    for number, layer in AUDIO_PATCHES:
        audio_patch(mpv, number, layer, reverse=False)
    from mvc_patch import apply_mvc_patch
    ffmpeg_record = next(s for s in lock['sources'] if s['name'] == 'ffmpeg')
    apply_mvc_patch(base/'ffmpeg', args.cache/ffmpeg_record['archive'])
    apply_atmos_patch(base/'ffmpeg')
    print("Locked sources, same-render frame patch and Profile 5 RPU patch verified")


if __name__ == "__main__":
    main()
