// Build this file alone as a C++17 host executable. Drive the real output lifecycle
// with a scripted AAudio device and a monotonic clock, without sleeping or playing sound.
#include <cassert>
#include <chrono>
#include <cstdint>
#include <iostream>

constexpr int AAUDIO_OK = 0, AAUDIO_ERROR_DISCONNECTED = -899, AAUDIO_ERROR_TIMEOUT = -885,
              AAUDIO_ERROR_WOULD_BLOCK = -884, AAUDIO_DIRECTION_OUTPUT = 0,
              AAUDIO_FORMAT_PCM_I16 = 1, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY = 12;
struct AAudioStreamBuilder {} fakeBuilder;
struct AAudioStream {} device;
int createError, openError, startError, writeResult = 240;
int builders, attempts, opens, stops, closes, writes, rate;
int AAudio_createStreamBuilder(AAudioStreamBuilder** out) {
    ++attempts;
    if (createError) return createError;
    ++builders;
    *out = &fakeBuilder;
    return AAUDIO_OK;
}
void AAudioStreamBuilder_delete(AAudioStreamBuilder*) { --builders; }
void AAudioStreamBuilder_setDirection(AAudioStreamBuilder*, int d) { assert(d == AAUDIO_DIRECTION_OUTPUT); }
void AAudioStreamBuilder_setFormat(AAudioStreamBuilder*, int f) { assert(f == AAUDIO_FORMAT_PCM_I16); }
void AAudioStreamBuilder_setSampleRate(AAudioStreamBuilder*, int r) { rate = r; }
void AAudioStreamBuilder_setChannelCount(AAudioStreamBuilder*, int c) { assert(c == 2); }
void AAudioStreamBuilder_setPerformanceMode(AAudioStreamBuilder*, int m) {
    assert(m == AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
}
int AAudioStreamBuilder_openStream(AAudioStreamBuilder*, AAudioStream** out) {
    assert(opens == closes);
    if (openError) return openError;
    ++opens;
    *out = &device;
    return AAUDIO_OK;
}
int AAudioStream_getFramesPerBurst(AAudioStream*) { return 192; }
void AAudioStream_setBufferSizeInFrames(AAudioStream*, int size) { assert(size == 576); }
int AAudioStream_requestStart(AAudioStream*) { return startError; }
void AAudioStream_requestStop(AAudioStream*) { ++stops; }
void AAudioStream_close(AAudioStream*) { assert(opens > closes); ++closes; }
int AAudioStream_write(AAudioStream* output, const void*, int frames, int64_t timeout) {
    assert(output == &device && opens == closes + 1 && timeout == 8000000 && frames == 240);
    ++writes;
    return writeResult;
}

#include "../../native/pc-stream/audio_output.h"

int main() {
    using namespace std::chrono_literals;
    pc_stream::AudioOutput output;
    std::chrono::steady_clock::time_point now{};
    int16_t pcm[480]{};
    auto send = [&] { return output.write(pcm, 240, now); };

    // No audio device at startup, followed by a failed open and a failed start.
    createError = -1;
    output.start(48000, now);
    assert(output.failures == 1 && output.lastError == -1 && builders == 0);
    createError = 0;
    openError = -2;
    now += 249ms;
    assert(!send() && attempts == 1);
    now += 1ms;
    assert(!send() && attempts == 2 && builders == 0 && output.lastError == -2);
    openError = 0;
    startError = -3;
    now += 500ms;
    assert(!send() && closes == 1 && output.lastError == -3 && writes == 0);
    now += 1000ms;
    assert(!send() && closes == 2);
    now += 2000ms;
    assert(!send() && closes == 3);
    startError = 0;
    now += 2000ms;
    assert(send() && output.failures == 5 && rate == 48000);

    // A disconnected stream is retired once. A good write reset the backoff.
    writeResult = AAUDIO_ERROR_DISCONNECTED;
    assert(!send() && closes == 4 && output.lastError == AAUDIO_ERROR_DISCONNECTED);
    writeResult = 240;
    now += 249ms;
    assert(!send() && writes == 2);
    now += 1ms;
    assert(send() && opens == 5 && output.failures == 6);

    // Timeout bursts separated by partial progress must not restart the stream.
    for (int result : {0, AAUDIO_ERROR_TIMEOUT, AAUDIO_ERROR_WOULD_BLOCK}) {
        writeResult = result;
        for (int i = 0; i < 31; ++i) assert(!send());
        writeResult = 120;
        assert(send() && opens == 5 && closes == 4);
    }
    writeResult = 0;
    for (int i = 0; i < 32; ++i) assert(!send());
    assert(output.failures == 7 && output.lastError == AAUDIO_ERROR_TIMEOUT && closes == 5);
    now += 250ms;
    writeResult = 240;
    assert(send() && opens == 6);
    writeResult = AAUDIO_ERROR_DISCONNECTED;
    assert(!send());
    output.close();

    // Ending during retry cannot defer the next session or leak the previous format.
    output.start(44100, now);
    writeResult = 240;
    assert(send() && rate == 44100 && output.failures == 0 && output.lastError == 0);
    output.close();
    assert(builders == 0 && opens == closes && stops == opens);
    std::cout << "PC stream audio recovery passed\n";
}
