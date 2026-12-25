#include "../../native/mpv/decoder_memory.h"
#include <cassert>
#include <iostream>

int main() {
    using namespace quest;
    // the line MPV printed when the MPEG-4 MediaCodec decoder held every input without a frame.
    assert(hardware_decoder_abandoned("vd", "Attempting next decoding method after failure of mpeg4_mediacodec-mediacodec."));
    assert(!hardware_decoder_abandoned("vd", "Attempting next decoding method after failure of h264-vaapi."));
    assert(!hardware_decoder_abandoned("cplayer", "Attempting next decoding method after failure of mpeg4_mediacodec-mediacodec."));
    assert(!hardware_decoder_abandoned("vd", "Skipping previously attempted hwdec: mpeg4_mediacodec-mediacodec"));
    assert(!hardware_decoder_abandoned("vd", "Using software decoding."));

    assert(software_can_carry(1280, 720) && software_can_carry(1920, 1088) && software_can_carry(1080, 1920));
    assert(!software_can_carry(3840, 2160) && !software_can_carry(0, 0) && !software_can_carry(-1, 720));

    // cloud AVI on Android 10 headsets.
    const char* cloud = "http://127.0.0.1:41000/stream/1";
    assert(remote_untimed_in_software(cloud, 29, "avi", "mpeg4", 640, 480) && remote_untimed_in_software(cloud, 29, "avi", "h264", 1920, 1080));
    assert(!remote_untimed_in_software(cloud, 32, "avi", "mpeg4", 640, 480));          // Quest, PICO 4 Ultra, Space Pro
    assert(!remote_untimed_in_software("/storage/a.avi", 29, "avi", "mpeg4", 640, 480));  // Local files keep the memory below.
    assert(!remote_untimed_in_software(cloud, 29, "mov,mp4,m4a,3gp,3g2,mj2", "mpeg4", 640, 480));
    assert(!remote_untimed_in_software(cloud, 29, "avi", "mpeg4", 3840, 2160) && !remote_untimed_in_software(cloud, 29, "avi", "mpeg4", 0, 0));
    // S24JQ2WR: MPEG-4 in an old MKV on a PICO Neo3. Everything else in MKV has its display times.
    assert(remote_untimed_in_software(cloud, 29, "mkv", "mpeg4", 640, 480) && remote_untimed_in_software(cloud, 29, "matroska,webm", "mpeg4", 640, 480));
    assert(!remote_untimed_in_software(cloud, 29, "mkv", "hevc", 1920, 1080) && !remote_untimed_in_software(cloud, 29, "mkv", "h264", 640, 480));
    assert(!remote_untimed_in_software(cloud, 29, "mkv", "", 640, 480) && !remote_untimed_in_software(cloud, 34, "mkv", "mpeg4", 640, 480));

    AbandonedHardware memory(2);
    assert(!memory.contains("/storage/a.avi"));
    memory.remember("/storage/a.avi"); memory.remember("/storage/a.avi"); memory.remember("");
    assert(memory.contains("/storage/a.avi") && !memory.contains("") && !memory.contains("/storage/b.avi"));
    memory.remember("/storage/b.avi");
    assert(memory.contains("/storage/a.avi") && memory.contains("/storage/b.avi"));
    memory.remember("/storage/c.avi");  // The oldest gives way; the store never grows.
    assert(!memory.contains("/storage/a.avi") && memory.contains("/storage/b.avi") && memory.contains("/storage/c.avi"));
    std::cout << "decoder_memory_test passed\n";
    return 0;
}
