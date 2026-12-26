#pragma once

#ifdef __ANDROID__
#include <aaudio/AAudio.h>
#endif
#include <atomic>
#include <chrono>
#include <cstdint>

namespace pc_stream {

// Moonlight calls init before starting AudioDec, then joins AudioDec before cleanup.
// Keep all stream operations on that path. Polling only reads the atomic counters.
class AudioOutput {
    using Clock = std::chrono::steady_clock;
    using Ms = std::chrono::milliseconds;
    AAudioStream* stream = nullptr;
    int rate = 0;
    int blocked = 0;
    int delayMs = 250;
    Clock::time_point retryAt{};

    void failed(int error, Clock::time_point now) {
        lastError = error;
        ++failures;
        close();
        retryAt = now + Ms(delayMs);
        if (delayMs < 2000) delayMs *= 2;
    }

    void open(Clock::time_point now) {
        AAudioStreamBuilder* builder = nullptr;
        int rc = AAudio_createStreamBuilder(&builder);
        if (rc != AAUDIO_OK) return failed(rc, now);
        AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
        AAudioStreamBuilder_setFormat(builder, AAUDIO_FORMAT_PCM_I16);
        AAudioStreamBuilder_setSampleRate(builder, rate);
        AAudioStreamBuilder_setChannelCount(builder, 2);
        AAudioStreamBuilder_setPerformanceMode(builder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
        AAudioStream* next = nullptr;
        rc = AAudioStreamBuilder_openStream(builder, &next);
        AAudioStreamBuilder_delete(builder);
        if (rc != AAUDIO_OK) return failed(rc, now);
        stream = next;
        AAudioStream_setBufferSizeInFrames(stream, 3 * AAudioStream_getFramesPerBurst(stream));
        rc = AAudioStream_requestStart(stream);
        if (rc != AAUDIO_OK) failed(rc, now);
    }

public:
    std::atomic<int> failures{0}, lastError{0};

    void start(int sampleRate, Clock::time_point now = Clock::now()) {
        rate = sampleRate;
        failures = lastError = 0;
        delayMs = 250;
        open(now);
    }

    bool write(const int16_t* pcm, int frames, Clock::time_point now = Clock::now()) {
        if (!stream) {
            if (now < retryAt) return false;
            open(now);
            if (!stream) return false;
        }
        int written = AAudioStream_write(stream, pcm, frames, 8000000);
        if (written > 0) {
            blocked = 0;
            delayMs = 250;
            return true;
        }
        // A single full buffer is normal. Reopen only after sustained backpressure
        // or a hard error (e.g. the system disconnected the old audio device).
        if (written == 0 || written == AAUDIO_ERROR_TIMEOUT || written == AAUDIO_ERROR_WOULD_BLOCK) {
            if (++blocked < 32) return false;
            written = AAUDIO_ERROR_TIMEOUT;
        }
        failed(written, now);
        return false;
    }

    void close() {
        blocked = 0;
        if (!stream) return;
        AAudioStream_requestStop(stream);
        AAudioStream_close(stream);
        stream = nullptr;
    }
};

} // namespace pc_stream
