#pragma once
// Sound of a PS5 stream between the network thread and the audio device.
//
// The core receives, decrypts and delivers everything on one thread, so waiting for the audio device
// there holds up the picture and lets the socket overflow. The network thread only decodes and
// queues. Nothing here touches Chiaki or Android, see tests/native/ps5_audio_test.cpp.
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>

namespace ps5 {

// One sound packet: `source` new frames, then copies of the `fec` frames before them.
struct SoundPacket {
    uint16_t index;          // of the first new frame
    const uint8_t* data;
    unsigned unit, source, fec;
};

// Hands over every frame once and in order. Copies fill in for packets that never arrived.
class SoundOrder {
    static constexpr int kConceal = 5;   // longer holes are left to the queue
    uint16_t previous = 0;
    bool started = false;

public:
    std::atomic<int> repaired{0}, missing{0};

    void reset() { started = false; repaired = missing = 0; }

    // frame(data, size); without data the frame is gone and has to be concealed.
    template <class Frame> void packet(const SoundPacket& p, Frame&& frame) {
        if (!p.source) return;
        if (!started) {
            started = true;
            previous = static_cast<uint16_t>(p.index - 1);
        }
        auto ahead = [&](uint16_t index) { return static_cast<int16_t>(index - previous); };
        auto play = [&](uint16_t index, const uint8_t* data, bool copy) {
            const int step = ahead(index);
            if (step <= 0) return;
            missing += step - 1;
            for (int i = 1; i < step && i <= kConceal; ++i) frame(nullptr, 0);
            if (copy) ++repaired;
            frame(data, static_cast<size_t>(p.unit));
            previous = index;
        };
        for (unsigned i = 0; i < p.fec; ++i)
            play(static_cast<uint16_t>(p.index - p.fec + i), p.data + p.unit * (p.source + i), true);
        for (unsigned i = 0; i < p.source; ++i)
            play(static_cast<uint16_t>(p.index + i), p.data + p.unit * i, false);
    }
};

// A few frames of slack played by a thread of its own. `play` may block for the device and returns
// false when nothing was taken, then the same frame is offered again.
class SoundQueue {
    static constexpr size_t kStart = 3;    // 30 ms before the first frame, and again after running dry
    static constexpr size_t kLimit = 12;   // 120 ms: the picture does not wait, so drop back to
    static constexpr size_t kKeep = 5;     // 50 ms instead of staying late
    std::mutex mutex;
    std::condition_variable ready;
    std::deque<std::vector<int16_t>> frames;
    std::thread thread;
    bool running = false;

public:
    std::atomic<int> dry{0}, trimmed{0};

    template <class Play> void start(Play play) {
        stop();
        dry = trimmed = 0;
        running = true;
        thread = std::thread([this, play = std::move(play)]() mutable {
            bool filling = true;
            std::unique_lock<std::mutex> lock(mutex);
            while (running) {
                if (frames.empty() && !filling) {
                    filling = true;
                    ++dry;
                }
                if (filling) {
                    ready.wait(lock, [&] { return !running || frames.size() >= kStart; });
                    if (!running) break;
                    filling = false;
                }
                auto pcm = std::move(frames.front());
                frames.pop_front();
                lock.unlock();
                bool taken = play(pcm.data(), pcm.size() / 2);
                while (!taken) {
                    std::this_thread::sleep_for(std::chrono::milliseconds(4));
                    {
                        std::lock_guard<std::mutex> guard(mutex);
                        if (!running) break;
                    }
                    taken = play(pcm.data(), pcm.size() / 2);
                }
                lock.lock();
            }
        });
    }

    void push(const int16_t* pcm, size_t count) {
        {
            std::lock_guard<std::mutex> guard(mutex);
            if (!running) return;
            frames.emplace_back(pcm, pcm + count * 2);
            if (frames.size() > kLimit) {
                trimmed += static_cast<int>(frames.size() - kKeep);
                frames.erase(frames.begin(), frames.end() - kKeep);
            }
        }
        ready.notify_one();
    }

    void stop() {
        {
            std::lock_guard<std::mutex> guard(mutex);
            running = false;
            frames.clear();
        }
        ready.notify_one();
        if (thread.joinable()) thread.join();
    }

    ~SoundQueue() { stop(); }
};

} // namespace ps5
