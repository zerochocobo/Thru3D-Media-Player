"""Apply/verify the MediaCodec drain patch (0016) on the MV-HEVC-patched mediacodecdec.c."""
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]
DIRECTORY = ROOT/'native/mpv/patches'
MARKER = '.quest-drain-manifest.json'
APPLIED = '.quest-drain-applied.patch'


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def matches(ffmpeg, files):
    return all((ffmpeg/name).exists() and sha(ffmpeg/name) == digest for name, digest in files.items())


def unapply_drain_patch(ffmpeg):
    """Restore the MV-HEVC-patched mediacodecdec.c so 0015 and the layers under it verify unchanged."""
    marker, applied = ffmpeg/MARKER, ffmpeg/APPLIED
    if not marker.exists():
        return
    previous = json.loads(marker.read_text())
    if not applied.exists() or sha(applied) != previous['patch_sha256'] or not matches(ffmpeg, previous['patched_files_sha256']):
        raise ValueError('Modified MediaCodec drain build tree; refuse to overwrite')
    subprocess.run(['git', 'apply', '--reverse', '--check', str(applied)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', '--reverse', str(applied)], cwd=ffmpeg, check=True)
    marker.unlink(); applied.unlink()


def apply_drain_patch(ffmpeg):
    patch = DIRECTORY/'0016-ffmpeg-mediacodec-drain.patch'
    record = json.loads((DIRECTORY/'mediacodec-drain-manifest.json').read_text())
    for name, digest in record['inputs_sha256'].items():
        if sha(ROOT/name) != digest: raise ValueError('Regenerate the MediaCodec drain patch: ' + name)
    base = json.loads((DIRECTORY/'mediacodec-mvhevc-manifest.json').read_text())
    if sha(patch) != record['patch_sha256'] or base['patch_sha256'] != record['mvhevc_patch_sha256']:
        raise ValueError('MediaCodec drain patch or its MV-HEVC base changed')
    if not matches(ffmpeg, record['base_files_sha256']):
        raise ValueError('MediaCodec drain base differs from the MV-HEVC-patched source')
    subprocess.run(['git', 'apply', '--check', str(patch)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', str(patch)], cwd=ffmpeg, check=True)
    if not matches(ffmpeg, record['patched_files_sha256']): raise ValueError('MediaCodec drain patched source differs')
    (ffmpeg/MARKER).write_text(json.dumps(record, indent=2) + '\n')
    (ffmpeg/APPLIED).write_bytes(patch.read_bytes())
