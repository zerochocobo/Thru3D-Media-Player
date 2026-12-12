#include "../../native/mpv/decoder_memory.h"
#include <cassert>
#include <iostream>

int main() {
    using namespace quest;
    // UND3H467: the line MPV printed when the MPEG-4 MediaCodec decoder held every input without a frame.
    assert(hardware_decoder_abandoned("vd", "Attempting next decoding method after failure of mpeg4_mediacodec-mediacodec."));
    assert(!hardware_decoder_abandoned("vd", "Attempting next decoding method after failure of h264-vaapi."));
    assert(!hardware_decoder_abandoned("cplayer", "Attempting next decoding method after failure of mpeg4_mediacodec-mediacodec."));
    assert(!hardware_decoder_abandoned("vd", "Skipping previously attempted hwdec: mpeg4_mediacodec-mediacodec"));
    assert(!hardware_decoder_abandoned("vd", "Using software decoding."));

    assert(software_can_carry(1280, 720) && software_can_carry(1920, 1088) && software_can_carry(1080, 1920));
    assert(!software_can_carry(3840, 2160) && !software_can_carry(0, 0) && !software_can_carry(-1, 720));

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
