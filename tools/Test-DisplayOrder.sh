#!/usr/bin/env bash
# Patch 0017: the display order of MP4 films without composition times.
#   tools/Test-DisplayOrder.sh                          the ordering alone, about two seconds
#   tools/Test-DisplayOrder.sh FFMPEG CLIPS [FILE...]   real files through mov.c as well
# FFMPEG is the prepared, patched source tree; it is copied, never written to. CLIPS and FILE are described
# in tests/native/display_order_files.py. The first run builds two small host copies of ffprobe.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=${DISPLAY_ORDER_WORK:-${TMPDIR:-/tmp}/thru3d-display-order}
mkdir -p "$work"
gcc -std=c11 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
    "$repo/tests/native/display_order_test.c" -o "$work/order_test"
"$work/order_test"
[[ $# -ge 2 ]] || exit 0

source=$1; clips=$2; shift 2
stamp=$(sha256sum "$repo/native/mpv/patches/0017-ffmpeg-mov-display-order.patch" | cut -c1-16)
if [[ ! -x "$work/$stamp/ffprobe-new" ]]; then
    rm -rf "${work:?}/$stamp"; mkdir -p "$work/$stamp/src" "$work/$stamp/build"
    tar -C "$source" --exclude='_build*' -cf - . | tar -C "$work/$stamp/src" -xf -
    cd "$work/$stamp/build"
    ../src/configure --disable-doc --disable-autodetect --disable-network --disable-everything --disable-x86asm \
        --disable-ffplay --disable-ffmpeg --enable-protocol=file --enable-demuxer=mov \
        --enable-decoder=hevc,h264,aac --enable-parser=hevc,h264,aac >configure.log
    make -j"${QUEST_MPV_CORES:-6}" ffprobe >make.log 2>&1
    cp ffprobe ../ffprobe-patched
    (cd ../src && python3 -c "
import sys; sys.path.insert(0, sys.argv[1])
from pathlib import Path; from display_order_patch import unapply_display_order_patch
unapply_display_order_patch(Path('.'))" "$repo/tools/environment/mpv-linux")
    make -j"${QUEST_MPV_CORES:-6}" ffprobe >>make.log 2>&1
    cp ffprobe ../ffprobe-old; mv ../ffprobe-patched ../ffprobe-new
fi
python3 "$repo/tests/native/display_order_files.py" --old "$work/$stamp/ffprobe-old" \
    --new "$work/$stamp/ffprobe-new" --clips "$clips" "$@"
