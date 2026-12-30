// Build this file alone as a C++17 host executable. Packets and the device are scripted, no sound.
#include "../../native/ps5-stream/ps5_audio.h"
#undef NDEBUG
#include <cassert>
#include <iostream>
#include <set>
#include <string>
using namespace std::chrono_literals;

// The console sends a new frame with copies of the two before it. One byte per frame is its number.
struct Heard {
    ps5::SoundOrder order;
    std::string played;
    void packet(uint16_t index) {
        const uint8_t data[] = {uint8_t(index), uint8_t(index - 2), uint8_t(index - 1)};
        order.packet({index, data, 1, 1, 2}, [&](const uint8_t* d, size_t n) {
            assert(!d == !n);
            played += d ? std::to_string(*d) + " " : "- ";
        });
    }
};

static std::string run(std::vector<uint16_t> indexes, int repaired, int missing) {
    Heard h;
    for (auto i : indexes) h.packet(i);
    if (h.order.repaired != repaired || h.order.missing != missing)
        std::cerr << h.played << h.order.repaired << " " << h.order.missing << "\n";
    assert(h.order.repaired == repaired && h.order.missing == missing);
    return h.played;
}

int main() {
    assert(run({10, 11, 12}, 0, 0) == "10 11 12 ");
    // One or two lost packets are whole again, a third is concealed.
    assert(run({10, 12, 13}, 1, 0) == "10 11 12 13 ");
    assert(run({10, 13}, 2, 0) == "10 11 12 13 ");
    assert(run({10, 14}, 2, 1) == "10 - 12 13 14 ");
    // Late and repeated packets never play twice; numbers wrap at 65536.
    assert(run({10, 12, 11, 12, 13}, 1, 0) == "10 11 12 13 ");
    assert(run({65534, 1}, 2, 0) == "254 255 0 1 ");
    // What the headset met with the vibration stream: about twenty missing in a row.
    assert(run({10, 35}, 2, 22) == "10 - - - - - 33 34 35 ");

    // The network thread never waits, even for a device that takes nothing.
    {
        ps5::SoundQueue queue;
        std::atomic<bool> accept{false};
        std::atomic<int> played{0};
        queue.start([&](const int16_t*, size_t frames) {
            assert(frames == 4);
            if (accept) ++played;
            return accept.load();
        });
        int16_t pcm[8]{};
        const auto begin = std::chrono::steady_clock::now();
        for (int i = 0; i < 100; ++i) queue.push(pcm, 4);
        assert(std::chrono::steady_clock::now() - begin < 200ms);
        assert(queue.trimmed > 0 && played == 0);
        accept = true;
        for (int i = 0; i < 500 && !played; ++i) std::this_thread::sleep_for(2ms);
        assert(played > 0);
        queue.stop();
        queue.push(pcm, 4);
    }
    // Nothing plays before there is some slack, everything plays once and in order after that.
    {
        ps5::SoundQueue queue;
        std::mutex lock;
        std::vector<int> played;
        std::atomic<bool> open{false};
        queue.start([&](const int16_t* pcm, size_t) {
            if (!open) return false;
            std::lock_guard<std::mutex> guard(lock);
            played.push_back(pcm[0]);
            return true;
        });
        auto count = [&] { std::lock_guard<std::mutex> guard(lock); return played.size(); };
        int16_t pcm[2]{};
        open = true;
        for (int i = 0; i < 2; ++i) { pcm[0] = int16_t(i); queue.push(pcm, 1); }
        std::this_thread::sleep_for(50ms);
        assert(count() == 0);
        open = false;   // take the rest in one go, or the test itself would run the queue dry
        for (int i = 2; i < 5; ++i) { pcm[0] = int16_t(i); queue.push(pcm, 1); }
        open = true;
        for (int i = 0; i < 500 && (count() < 5 || !queue.dry); ++i) std::this_thread::sleep_for(2ms);
        assert((played == std::vector<int>{0, 1, 2, 3, 4}) && queue.dry == 1 && !queue.trimmed);
    }
    // Leaving a stream does not wait for a device that is stuck.
    {
        ps5::SoundQueue queue;
        queue.start([](const int16_t*, size_t) { return false; });
        int16_t pcm[2]{};
        for (int i = 0; i < 5; ++i) queue.push(pcm, 1);
        std::this_thread::sleep_for(20ms);
        const auto begin = std::chrono::steady_clock::now();
        queue.stop();
        assert(std::chrono::steady_clock::now() - begin < 200ms);
    }
    std::cout << "PS5 sound: order, copies, holes, queue and shutdown passed\n";
}
