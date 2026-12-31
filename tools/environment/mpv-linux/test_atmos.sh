#!/usr/bin/env bash
# Runs native/mpv/quest_atmos.h on the host. Arguments: an .eac3 file, and "atmos" if it is an Atmos track.
# Without one it makes a plain 5.1 file, which needs an ffmpeg with an E-AC-3 encoder in FFMPEG.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
src=${FFMPEG_TREE:?Set FFMPEG_TREE to the prepared FFmpeg tree}
if [[ -z "${FF_BUILD:-}" ]]; then
    mkdir -p "$repo/build"
    FF_BUILD=$(mktemp -d "$repo/build"/atmos-test.XXXXXX)
    echo "Reuse with FF_BUILD=$FF_BUILD"
fi
cd "$FF_BUILD"
export TMPDIR=$PWD
if [[ ! -f libavcodec/libavcodec.a || ! -f libavformat/libavformat.a ]]; then
    "$src"/configure --disable-everything --disable-doc --disable-programs --disable-debug --disable-x86asm \
        --disable-autodetect --disable-network --disable-avdevice --disable-avfilter --disable-swscale --disable-swresample \
        --enable-decoder=eac3,ac3 --enable-demuxer=eac3 --enable-protocol=file --enable-parser=ac3 > configure.log
    make -j"${cores:-6}" > make.log
fi
cc -std=gnu11 -O1 -g -fsanitize=address,undefined -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -I"$repo/native/mpv" -I. -I"$src" "$repo/tools/environment/mpv-linux/test_atmos.c" \
    libavformat/libavformat.a libavcodec/libavcodec.a libavutil/libavutil.a -lm -pthread -o test_atmos
file=${1:-}
if [[ -z "$file" ]]; then
    file=$PWD/plain.eac3
    "${FFMPEG:-ffmpeg}" -v error -y -f lavfi -i "anoisesrc=d=4:r=48000:a=0.2,pan=5.1(side)|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0" -c:a eac3 -b:a 448k "$file"
fi
./test_atmos "$file" ${2:-}
