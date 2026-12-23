// Build with a C++17 host compiler and -I native/mpv.
#undef NDEBUG
#include <cassert>
#include <cstdio>
#include <deque>
#include "dovi/fel_packet.h"

int main() {
    struct Mapping { float offset[3], limit[3], slope[3], threshold[3]; } m{};
    assert(!quest::mel_mapping(m));
    for (float& v : m.limit) v=1;
    assert(quest::mel_mapping(m));
    for (int i=0;i<3;i++) {
        auto other=m; other.slope[i]=0.5f; assert(!quest::mel_mapping(other));
        other=m; other.threshold[i]=0.25f; assert(!quest::mel_mapping(other));
        other=m; other.offset[i]=512; assert(!quest::mel_mapping(other));
        other=m; other.limit[i]=0; assert(!quest::mel_mapping(other));
    }
    using quest::fel_device;
    assert(fel_device("Quest 3","eureka","oculus",34));
    assert(fel_device("A9210","","Pico",34));
    assert(fel_device("A921D","sparrow","",34,"Pico"));
    for (const char* sku : {"A9210","A921A","A921B","A921C","A921D","A921F","A921H","A921J","A92U0","A92Y0"})
        assert(fel_device(sku,"sparrow","Pico",34));
    assert(fel_device("","SPARROW","Pico",34));
    assert(fel_device("PICO a921d","","PICO",34));
    assert(fel_device("","A921D","Pico",34));
    assert(!fel_device("A921D","sparrow","Pico",32));
    assert(!fel_device("A921D","sparrow","Other",34));
    assert(!fel_device("","sparrow","Other",34));
    assert(!fel_device("","sparrow","Pico",32));
    assert(!fel_device("A921X","","Pico",34));
    assert(fel_device("Pico A92Y0","","",34,"PICO"));
    assert(fel_device("","A92Y0","Pico",34));
    assert(!fel_device("A9210","","Pico",32));
    assert(fel_device("PICO 4 Ultra","","PICO",34));
    assert(fel_device("","swan","Pico",36));
    assert(fel_device("Pico Space Pro","","Pico",36));
    // All XR2 Gen 1 headsets, independent of brand and Android version.
    assert(fel_device("Quest 2","hollywood","oculus",34,"Oculus","kona"));
    assert(fel_device("Quest Pro","","Meta",32,"Meta","kona"));
    assert(fel_device("A8110","PICOA8110","Pico",29,"Pico","kona"));
    assert(fel_device("A821C","PICOA8110","Pico",29,"Pico","kona"));
    assert(fel_device("Pico Neo 3","PICOA7H10","Pico",29,"Pico","kona"));
    assert(fel_device("","","",29,"","kona"));
    assert(!fel_device("","","",34,"","anorak"));
    assert(!fel_device("","","",29,"","kona2"));
    // Known models still work when ro.board.platform is unavailable.
    assert(fel_device("Quest 2","hollywood","oculus",32));
    assert(fel_device("Quest Pro","","oculus",34));
    assert(fel_device("A821C","PICOA8110","Pico",29));
    assert(fel_device("","PICOA7H10","",29,"Pico"));
    assert(fel_device("PICO 4","","Pico",32));
    assert(fel_device("PICO 4 Pro","","Pico",29));
    assert(fel_device("Pico Neo 3","","Pico",29));
    assert(!fel_device("A8110","PICOA8110","Other",29));
    assert(!fel_device("Quest 3S","panther","oculus",34));
    assert(!fel_device("A9210","","Other",34));
    assert(!fel_device("","","",34));

    const uint8_t au[] = {
        0,0,0,1, 38,1,128,0x43,                    // ordinary BL
        0,0,1,126,1, 64,1,12,                     // nested VPS
        0,0,1,126,1, 38,1,128,0,0,3,1,0x42,       // IDR and emulation prevention
        0,0,1,126,1, 38,1,0x04,0x18,              // another slice
        0,0,1,124,1,0x19,0x08                     // RPU
    };
    const std::vector<uint8_t> expected = {0,0,0,1,64,1,12,0,0,0,1,38,1,128,0,0,3,1,0x42,
                                            0,0,0,1,38,1,0x04,0x18};
    quest::FelPacket pkt;
    assert(pkt.extract(au,sizeof(au)) && pkt.irap && pkt.parameterSets && pkt.bytes==expected);
    const uint8_t long_prefix[] = {0,0,0,1,126,1,64,1,12,0,0,0,1,126,1,38,1,128,
                                   0,0,0,1,124,1,15};
    quest::FelPacket long_pkt;
    assert(long_pkt.extract(long_prefix,sizeof(long_prefix)));
    assert(long_pkt.bytes==std::vector<uint8_t>({0,0,0,1,64,1,12,0,0,0,1,38,1,128}));
    for (int n=0; n<23; ++n)
        assert(!quest::FelPacket{}.extract(au,n));
    const uint8_t predicted[] = {0,0,0,1,126,1, 2,1,128};
    quest::FelPacket p;
    assert(p.extract(predicted,sizeof(predicted)) && !p.irap && !p.parameterSets);
    const uint8_t invalid[] = {0,0,1,126,1, 2,0,128};
    assert(!quest::FelPacket{}.extract(invalid,sizeof(invalid)));
    const uint8_t duplicate[] = {0,0,1,126,1, 2,1,128,0,0,1,126,1,2,1,128};
    assert(!quest::FelPacket{}.extract(duplicate,sizeof(duplicate)));
    const uint8_t leading[] = {0,0,1,126,1,16,1,128};
    quest::FelPacket rasl;
    assert(rasl.extract(leading,sizeof(leading)) && rasl.rasl && !rasl.irap);
    struct Frame : quest::FelPacket { int meta; };
    for (bool ordered : {true,false}) {
        std::deque<Frame> q{{p,0},{pkt,1},{rasl,2},{rasl,3}};
        q[1].pts=ordered?2036:2038; q[2].pts=ordered?2037:2036; q[3].pts=ordered?2038:2037;
        assert(!quest::fel_random_access(q,false));
        q.push_back({p,4});
        assert(quest::fel_random_access(q,false) && q.size()==2);
        assert(q.front().pts==2038 && q.front().meta==(ordered?3:1) && q.front().bytes==expected);
        q.pop_front();
        assert(!quest::fel_random_access(q,true));
    }
    std::deque<Frame> last{{pkt,1}};
    assert(quest::fel_random_access(last,true));
    puts("P7 device and EL NAL checks passed");
}
