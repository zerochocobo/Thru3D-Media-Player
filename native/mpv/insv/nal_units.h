#pragma once
// MP4 HEVC and H.264 samples (length-prefixed units, parameter sets in the hvcC or avcC box) as the start-code
// stream MediaCodec takes. Plain C++, built by the host test too.
#include <cstdint>
#include <cstring>
#include <vector>

namespace quest::insv {
namespace detail {
// `count` units with 16-bit lengths from `at`; false when they run past the box.
inline bool append_units(const uint8_t* box, size_t bytes, size_t* at, int count, std::vector<uint8_t>* out) {
    for (int unit = 0; unit < count; ++unit) {
        if (*at + 2 > bytes) return false;
        const size_t length = static_cast<size_t>(box[*at] << 8 | box[*at + 1]);
        *at += 2;
        if (!length || length > bytes - *at) return false;
        out->insert(out->end(), {0, 0, 0, 1});
        out->insert(out->end(), box + *at, box + *at + length);
        *at += length;
    }
    return true;
}
} // namespace detail
// VPS, SPS and PPS with start codes; empty when this is not an hvcC box with 4-byte lengths.
inline std::vector<uint8_t> hevc_parameter_sets(const uint8_t* box, size_t bytes) {
    std::vector<uint8_t> out;
    if (!box || bytes < 23 || box[0] != 1 || (box[21] & 3) != 3) return out;
    size_t at = 23;
    for (int array = 0; array < box[22]; ++array) {
        if (at + 3 > bytes) return {};
        const int count = box[at + 1] << 8 | box[at + 2];
        at += 3;
        if (!detail::append_units(box, bytes, &at, count, &out)) return {};
    }
    return out;
}
// SPS and PPS with start codes; empty when this is not an avcC box with 4-byte lengths.
inline std::vector<uint8_t> avc_parameter_sets(const uint8_t* box, size_t bytes) {
    std::vector<uint8_t> out;
    if (!box || bytes < 7 || box[0] != 1 || (box[4] & 3) != 3) return out;
    size_t at = 6;
    const int sequences = box[5] & 31;
    if (!sequences || !detail::append_units(box, bytes, &at, sequences, &out) || at >= bytes) return {};
    const int pictures = box[at++];
    if (!pictures || !detail::append_units(box, bytes, &at, pictures, &out)) return {};
    return out;
}
// Writes `sample` with start codes in place of its lengths, after `before`. The size written, or 0 when it is
// malformed or does not fit.
inline size_t start_codes(const std::vector<uint8_t>* before, const uint8_t* sample, size_t bytes, uint8_t* to, size_t room) {
    const size_t head = before ? before->size() : 0;
    if (!sample || bytes < 5 || head > room || bytes > room - head) return 0;
    if (head) std::memcpy(to, before->data(), head);
    std::memcpy(to + head, sample, bytes);
    for (size_t at = 0; at < bytes;) {
        if (bytes - at < 5) return 0;
        const size_t length = static_cast<size_t>(sample[at]) << 24 | static_cast<size_t>(sample[at + 1]) << 16 |
            static_cast<size_t>(sample[at + 2]) << 8 | sample[at + 3];
        if (!length || length > bytes - at - 4) return 0;
        const uint8_t code[4] = {0, 0, 0, 1};
        std::memcpy(to + head + at, code, 4);
        at += 4 + length;
    }
    return head + bytes;
}
} // namespace quest::insv
