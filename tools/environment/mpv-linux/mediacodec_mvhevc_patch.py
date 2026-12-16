"""Apply/verify the MediaCodec MV-HEVC decoder patch (0015) on the frame-rate-patched mediacodecdec.c."""
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]
DIRECTORY = ROOT/'native/mpv/patches'
MARKER = '.quest-mvhevc-manifest.json'
APPLIED = '.quest-mvhevc-applied.patch'


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def matches(ffmpeg, files):
    return all((ffmpeg/name).exists() and sha(ffmpeg/name) == digest for name, digest in files.items())


def unapply_mvhevc_patch(ffmpeg):
    """Restore the frame-rate-patched mediacodecdec.c so 0012 and the layers under it verify unchanged."""
    marker, applied = ffmpeg/MARKER, ffmpeg/APPLIED
    if not marker.exists():
        return
    previous = json.loads(marker.read_text())
    if not applied.exists() or sha(applied) != previous['patch_sha256'] or not matches(ffmpeg, previous['patched_files_sha256']):
        raise ValueError('Modified MediaCodec MV-HEVC build tree; refuse to overwrite')
    subprocess.run(['git', 'apply', '--reverse', '--check', str(applied)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', '--reverse', str(applied)], cwd=ffmpeg, check=True)
    marker.unlink(); applied.unlink()


def apply_mvhevc_patch(ffmpeg):
    patch = DIRECTORY/'0015-ffmpeg-mediacodec-mvhevc.patch'
    record = json.loads((DIRECTORY/'mediacodec-mvhevc-manifest.json').read_text())
    for name, digest in record['inputs_sha256'].items():
        if sha(ROOT/name) != digest: raise ValueError('Regenerate the MediaCodec MV-HEVC patch: ' + name)
    base = json.loads((DIRECTORY/'mediacodec-framerate-manifest.json').read_text())
    if sha(patch) != record['patch_sha256'] or base['patch_sha256'] != record['framerate_patch_sha256']:
        raise ValueError('MediaCodec MV-HEVC patch or its frame rate base changed')
    if not matches(ffmpeg, record['base_files_sha256']):
        raise ValueError('MediaCodec MV-HEVC base differs from the frame-rate-patched source')
    subprocess.run(['git', 'apply', '--check', str(patch)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', str(patch)], cwd=ffmpeg, check=True)
    if not matches(ffmpeg, record['patched_files_sha256']): raise ValueError('MediaCodec MV-HEVC patched source differs')
    (ffmpeg/MARKER).write_text(json.dumps(record, indent=2) + '\n')
    (ffmpeg/APPLIED).write_bytes(patch.read_bytes())
