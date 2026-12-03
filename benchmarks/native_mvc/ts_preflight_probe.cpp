#include "../../native/mpv/ts_mvc_probe.h"
#include "../../native/mpv/json_quote.h"
#include <cstdio>
#include <cstdlib>

int main(int argc, char **argv) {
    if (argc < 2 || argc > 3) return 2;
    try {
        const int timeout = argc == 3 ? std::atoi(argv[2]) : 45000;
        if (timeout <= 0 || timeout > 45000) return 2;
        quest::DiscProbe control(quest::DiscProbe::Clock::now() + std::chrono::milliseconds(timeout));
        auto result = quest::probe_ts_mvc(argv[1], "", control);
        std::printf("{\"mvc\":%s,\"present\":%s,\"width\":%d,\"height\":%d,\"header_bytes\":%lld,\"reason\":%s}\n",
            result.mvc ? "true" : "false", result.present ? "true" : "false", result.width, result.height,
            static_cast<long long>(result.read_bytes), quest::json_quote(result.reason).c_str());
        return 0;
    } catch (const std::exception& error) {
        std::fprintf(stderr, "%s\n", error.what()); return 1;
    }
}
