#!/usr/bin/env bash
# Run tools/environment/mpv-linux/generate_audio_fixtures.py first.
# Optionally supply the absolute path to a 7.1 LPCM MOV.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
work=${THRU3D_MPV_WORK:-"$HOME/.cache/thru3d-mpv"}
src="$work/mpv-android/buildscripts/deps"
mpv=${MPV_TREE:-$src/mpv}
out=$repo/build/multichannel
if [[ -z "${FF_BUILD:-}" ]]; then
    mkdir -p "$work/build"
    FF_BUILD=$(mktemp -d "$work/build"/multichannel-test.XXXXXX)
    echo "Reuse with FF_BUILD=$FF_BUILD"
    (
        cd "$FF_BUILD"
        export TMPDIR=$PWD
        "$src"/ffmpeg/configure --disable-everything --disable-doc --disable-programs \
            --disable-debug --disable-x86asm --disable-autodetect --disable-network \
            --disable-avdevice --disable-avfilter --disable-swscale \
            --enable-decoder=pcm_s24le,pcm_s24be,pcm_s16le,opus,aac --enable-demuxer=mov,wav,ogg,matroska \
            --enable-protocol=file --enable-parser=opus,aac > configure.log
        make -j6 > make.log
    )
fi
ff=$(cd "$FF_BUILD" && pwd)
mkdir -p "$out/test"
cd "$out/test"
export TMPDIR=$ff
printf '#define HAVE_POSIX 1\n#define HAVE_STRNLEN 1\n' > config.h
cc -std=gnu11 -O2 -DNDEBUG -D_GNU_SOURCE -ffunction-sections -fdata-sections \
    -I. -I"$mpv" -I"$ff" -I"$src/ffmpeg" \
    "$mpv"/audio/{chmap,chmap_avchannel,aframe,fmt-conversion,format}.c \
    "$mpv"/ta/{ta,ta_utils,ta_talloc}.c "$mpv"/misc/bstr.c \
    "$repo/tools/environment/mpv-linux/test_audio_layout.c" -Wl,--gc-sections \
    "$ff"/lib{avformat/libavformat,avcodec/libavcodec,swresample/libswresample,avutil/libavutil}.a \
    -lm -pthread -o "$out/test/audio_layout"
cd "$out"
./test/audio_layout "$@" | tee test/result.log
