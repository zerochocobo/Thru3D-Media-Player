#!/usr/bin/env bash
# Build the desktop checks of film listening in WSL: the production reader, Silero segments and TinyASR.
#   bash tools/Build-ListeningHosts.sh [segment inference silence throughput queue]
# Needs the desktop FFmpeg of Test-NarrationReaders, and a Linux ONNX Runtime in LISTENING_HOST_RUNTIME.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
bash "$repo/tools/Test-TransducerHost.sh"
ffmpeg="$repo/build/narration-readers-host"
headers="$repo/tmp/narration-deps/FFmpeg-094a2f8a2a5e7fa64736e067de224ce28fdf5979"
runtime="${LISTENING_HOST_RUNTIME:-$repo/tmp/live-interpretation/moonshine-voice-linux-x86_64/lib}"
features="$repo/build/output/transducer-host"
output="$repo/build/output/listening-hosts"
mkdir -p "$output/include"
cp "${LISTENING_JNI_HEADER:-$repo/build/output/live-interpretation/reader/include/jni.h}" "$output/include/jni.h"
flags=(-std=c++17 -O2 -Wall -Wextra -Werror -Wno-misleading-indentation -ffunction-sections -fdata-sections)
# features/include holds the ONNX Runtime headers for the desktop library, and json.hpp.
jobs=()
for source in speech_segmenter_bridge transducer_bridge; do
    g++ "${flags[@]}" -isystem "$features/include" -isystem "$repo/tmp/speech-features" -I"$repo/native/narration" \
        -c "$repo/native/narration/$source.cpp" -o "$output/$source.o" & jobs+=($!)
done
for job in "${jobs[@]}"; do wait "$job"; done
tests=("$@"); [[ $# -gt 0 ]] || tests=(segment inference silence throughput queue)
jobs=()
for test in "${tests[@]}"; do
    g++ "${flags[@]}" -isystem "$output/include" -isystem "$features/include" -isystem "$headers" \
        "$repo/tests/native/listening_${test}_host.cpp" "$output/speech_segmenter_bridge.o" "$output/transducer_bridge.o" "$features"/k*.o "$features"/feature-*.o \
        "$features"/{whisper-feature,mel-computations,online-feature,rfft,log}.o \
        -L"$ffmpeg/libavformat" -L"$ffmpeg/libavcodec" -L"$ffmpeg/libavutil" -L"$ffmpeg/libswresample" \
        -L"$runtime" -l:libonnxruntime.so.1 -lavformat -lavcodec -lavutil -lswresample -Wl,--gc-sections -pthread \
        -Wl,-rpath,"$runtime:$ffmpeg/libavformat:$ffmpeg/libavcodec:$ffmpeg/libavutil:$ffmpeg/libswresample" \
        -o "$output/$test-host" & jobs+=($!)
done
for job in "${jobs[@]}"; do wait "$job"; done
echo "Listening hosts built: $output (${tests[*]})"
