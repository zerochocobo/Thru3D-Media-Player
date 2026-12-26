"""Apply/verify the display order patch (0017) on the pinned mov.c and isom.h. No other layer edits them."""
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]
DIRECTORY = ROOT/'native/mpv/patches'
MARKER = '.quest-display-order-manifest.json'
APPLIED = '.quest-display-order-applied.patch'


def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def matches(ffmpeg, files):
    return all((ffmpeg/name).exists() and sha(ffmpeg/name) == digest for name, digest in files.items())


def unapply_display_order_patch(ffmpeg):
    marker, applied = ffmpeg/MARKER, ffmpeg/APPLIED
    if not marker.exists():
        return
    previous = json.loads(marker.read_text())
    if not applied.exists() or sha(applied) != previous['patch_sha256'] or not matches(ffmpeg, previous['patched_files_sha256']):
        raise ValueError('Modified display order build tree; refuse to overwrite')
    subprocess.run(['git', 'apply', '--reverse', '--check', str(applied)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', '--reverse', str(applied)], cwd=ffmpeg, check=True)
    marker.unlink(); applied.unlink()


def apply_display_order_patch(ffmpeg):
    patch = DIRECTORY/'0017-ffmpeg-mov-display-order.patch'
    record = json.loads((DIRECTORY/'display-order-manifest.json').read_text())
    for name, digest in record['inputs_sha256'].items():
        if sha(ROOT/name) != digest: raise ValueError('Regenerate the display order patch: ' + name)
    if sha(patch) != record['patch_sha256']: raise ValueError('Display order patch changed')
    if not matches(ffmpeg, record['base_files_sha256']):
        raise ValueError('Display order base differs from the pinned source')
    subprocess.run(['git', 'apply', '--check', str(patch)], cwd=ffmpeg, check=True)
    subprocess.run(['git', 'apply', str(patch)], cwd=ffmpeg, check=True)
    if not matches(ffmpeg, record['patched_files_sha256']): raise ValueError('Display order patched source differs')
    (ffmpeg/MARKER).write_text(json.dumps(record, indent=2) + '\n')
    (ffmpeg/APPLIED).write_bytes(patch.read_bytes())
