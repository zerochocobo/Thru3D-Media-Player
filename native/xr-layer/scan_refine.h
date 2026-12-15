#pragma once
#include <atomic>
#include <cstddef>
#include <cstdint>

namespace scan_refine {
// The caller owns a private copy. Ignore it on failure.
// The 16-float layout and camera packet are written by tool_scan_photos.gd.
bool fit(float* core, size_t count, const uint8_t* views, size_t size,
         std::atomic<int>* progress = nullptr);
}
