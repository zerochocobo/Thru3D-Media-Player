#pragma once
#include <cstdint>
#include <string_view>
#include <vector>

namespace quest {
// The FFmpeg listener has already divided the fixed-point NLQ values by
// 2^coef_log2_denom. A missing RPU (all zeroes) is not a MEL indication.
template<class Metadata>
inline bool mel_mapping(const Metadata& m) {
    for (int i=0; i<3; ++i)
        if (m.offset[i] != 0 || m.limit[i] != 1 || m.slope[i] != 0 || m.threshold[i] != 0)
            return false;
    return true;
}

inline bool fel_device(std::string_view model, std::string_view device,
                       std::string_view brand, int sdk, std::string_view manufacturer = {},
                       std::string_view board = {}) {
    auto equal = [](std::string_view a, std::string_view b) {
        if (a.size() != b.size()) return false;
        for (size_t i = 0; i < a.size(); ++i) {
            const char c = a[i];
            if ((c >= 'A' && c <= 'Z' ? c + 'a' - 'A' : c) != b[i]) return false;
        }
        return true;
    };
    // Same XR2 Gen 1 platform check as mvhevc_hardware() and InsvPreflight.
    // FEL only requires two ordinary HEVC decoders with independent surfaces.
    if (equal(board,"kona")) return true;
    if (board.empty() && (equal(device,"hollywood") || equal(model,"quest 2") ||
                          equal(model,"quest pro"))) return true;
    if (equal(device,"eureka") || equal(model,"quest 3")) return true;
    if (!equal(brand,"pico") && !equal(manufacturer,"pico")) return false;
    if (model.size() > 5 && equal(model.substr(0,5),"pico ")) model.remove_prefix(5);
    // Some firmware builds omit the platform property. These device IDs
    // cover regional model numbers for PICO 4 / 4 Pro and Neo3 respectively.
    if (board.empty() && (equal(device,"picoa8110") || equal(device,"picoa7h10") ||
                          equal(model,"4") || equal(model,"4 pro") ||
                          equal(model,"neo 3") || equal(model,"neo3"))) return true;
    // The 4 Ultra reports "sparrow" across regional SKUs (A9210, A921D,
    // A921J, A92U0, ...). Keep exact SKU fallbacks for missing device IDs.
    auto ultra_sku = [&](std::string_view value) {
        return equal(value,"a9210") || equal(value,"a921d") || equal(value,"a92y0");
    };
    return equal(device,"swan") || equal(model,"space pro") || equal(model,"4 ultra") ||
        equal(model,"4 ultra enterprise") ||
        (sdk >= 34 && (equal(device,"sparrow") || ultra_sku(model) || ultra_sku(device)));
}

struct FelPacket {
    int64_t pts = 0;
    bool irap = false;
    bool rasl = false;
    bool parameterSets = false;
    std::vector<uint8_t> bytes;

    // Single-track dual-layer HEVC after hevc_mp4toannexb. Preserve the
    // complete inner EBSP, including emulation-prevention bytes and all slices.
    bool extract(const uint8_t* data, int size) {
        if (!data || size < 8 || size > 32*1024*1024) return false;
        bool picture = false;
        int header = -1;
        for (int i = 0; i <= size; ++i) {
            if (i < size && (i > size-3 || data[i] || data[i+1] || data[i+2] != 1)) continue;
            // The scanner sees the 00 00 01 suffix of a four-byte start
            // code. Do not append its zero_byte to the preceding inner NAL.
            const int end = i < size && i > header && i > 0 && !data[i-1] ? i-1 : i;
            if (header >= 0 && end - header >= 5 && (data[header] >> 1) == 63) {
                const uint8_t* inner = data + header + 2;
                if ((inner[0] & 0x80) || !(inner[1] & 7)) return false;
                const int type = inner[0] >> 1;
                if (type < 32 && (inner[2] & 128)) {
                    if (picture) return false;
                    picture = true;
                    irap = type >= 16 && type <= 23;
                    rasl = type == 8 || type == 9;
                }
                if (type == 32) parameterSets = true;
                bytes.insert(bytes.end(), {0,0,0,1});
                bytes.insert(bytes.end(), inner, data + end);
            }
            header = i + 3;
            i += 2;
        }
        return picture;
    }
};

// On random access the first CRA cannot use preceding references. The RASL
// pictures immediately following it in decoding order are not displayed.
// A remux with a low-delay BL can nevertheless label the CRA with the first
// of these display times. Keep the CRA bitstream and the latest time + RPU.
template<class Queue>
bool fel_random_access(Queue& packets, bool ended) {
    while (!packets.empty() && !(packets.front().irap && packets.front().parameterSets))
        packets.pop_front();
    if (packets.empty()) return false;
    size_t next = 1, latest = 0;
    while (next < packets.size() && packets[next].rasl) {
        if (packets[next].pts > packets[latest].pts) latest = next;
        ++next;
    }
    if (!ended && next == packets.size()) return false;
    if (latest) {
        packets.front().pts = packets[latest].pts;
        packets.front().meta = packets[latest].meta;
    }
    if (next > 1) packets.erase(packets.begin()+1,packets.begin()+next);
    return true;
}
} // namespace quest
