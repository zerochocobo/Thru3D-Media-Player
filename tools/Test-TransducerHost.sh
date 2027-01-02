#!/usr/bin/env bash
# Build the desktop check of the mirroring recognizer (tests/native/transducer_host.cpp) in WSL.
# Sound features: tools/environment/prepare_speech_features.py. Runtime: any Linux ONNX Runtime 1.23 or later.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
third="$repo/tmp/speech-features"
runtime="${LISTENING_HOST_RUNTIME:-$repo/tmp/live-interpretation/moonshine-voice-linux-x86_64/lib}"
output="$repo/build/output/transducer-host"
mkdir -p "$output/include"
# The Linux runtime is ORT 1.23; the product headers target 1.28. Every call used
# here exists in API 23, so request that version for the desktop check only.
cp "$repo"/tmp/narration-deps/onnxruntime_*.h "$repo/tmp/narration-deps/json.hpp" "$output/include/"
sed -i 's/#define ORT_API_VERSION 28/#define ORT_API_VERSION 23/' "$output/include/onnxruntime_c_api.h"
# Third-party sources build quietly and once; the project files keep full warnings.
compile() {
    local source=$1 object="$output/$(basename "${1%.*}").o"
    local build=(g++ -std=c++17); [[ "$source" == *.c ]] && build=(gcc)
    [[ -s "$object" && "$object" -nt "$source" ]] || { "${build[@]}" -O2 -w -I"$third" -I"$third/kissfft" -c "$source" -o "$object.tmp" && mv "$object.tmp" "$object"; }
}
sources=("$third/kissfft/kiss_fft.c" "$third/kissfft/kiss_fftr.c")
for name in feature-fbank feature-mfcc feature-raw-audio-samples whisper-feature feature-functions feature-window mel-computations online-feature rfft kaldi-math log; do
    sources+=("$third/kaldi-native-fbank/csrc/$name.cc")
done
objects=(); jobs=()
for source in "${sources[@]}"; do
    compile "$source" & jobs+=($!); objects+=("$output/$(basename "${source%.*}").o")
done
for job in "${jobs[@]}"; do wait "$job"; done
g++ -std=c++17 -O2 -Wall -Wextra -Werror -isystem "$output/include" -isystem "$third" -I"$repo/native/narration" \
    "$repo/tests/native/transducer_host.cpp" "${objects[@]}" \
    -L"$runtime" -l:libonnxruntime.so.1 -Wl,-rpath,"$runtime" -pthread -o "$output/transducer-host"
echo "Transducer host built: $output/transducer-host"
