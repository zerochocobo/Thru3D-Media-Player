"""Apply/verify the system Atmos decoder patch (0019), the last layer on the FFmpeg tree."""
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]
DIRECTORY = ROOT/'native/mpv/patches'
PATCH = '0019-ffmpeg-system-atmos.patch'
MANIFEST = 'ffmpeg-atmos-manifest.json'
MARKER = '.quest-atmos-manifest.json'
APPLIED = '.quest-atmos-applied.patch'


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def matches(ffmpeg, files):
    return all((ffmpeg/name).exists() and sha(ffmpeg/name) == digest for name, digest in files.items())


def unapply_atmos_patch(ffmpeg):
    """Restore the files so that the layers under it verify unchanged."""
    marker, applied = ffmpeg/MARKER, ffmpeg/APPLIED
    if not marker.exists():
        return
    previous = json.loads(marker.read_text())
    if not applied.exists() or sha(applied) != previous['patch_sha256'] or not matches(ffmpeg, previous['patched_files_sha256']):
        raise ValueError('Modified system Atmos build tree; refuse to overwrite')
    subprocess.run(['git', 'apply', '--reverse', '--check', str(applied)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', '--reverse', str(applied)], cwd=ffmpeg, check=True)
    marker.unlink(); applied.unlink()


def apply_atmos_patch(ffmpeg):
    patch = DIRECTORY/PATCH
    record = json.loads((DIRECTORY/MANIFEST).read_text())
    if sha(patch) != record['patch_sha256']:
        raise ValueError('System Atmos patch changed')
    if not matches(ffmpeg, record['base_files_sha256']):
        raise ValueError('System Atmos base differs from the patched source')
    subprocess.run(['git', 'apply', '--check', str(patch)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', str(patch)], cwd=ffmpeg, check=True)
    if not matches(ffmpeg, record['patched_files_sha256']): raise ValueError('System Atmos patched source differs')
    (ffmpeg/MARKER).write_text(json.dumps(record, indent=2) + '\n')
    (ffmpeg/APPLIED).write_bytes(patch.read_bytes())
