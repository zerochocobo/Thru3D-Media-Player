#pragma once
#include "../mpv/playback_proxy_jni.h"
extern "C" {
#include <libavutil/dict.h>
}

namespace quest {
inline AVDictionary* reader_network(const std::string& proxy) {
    AVDictionary* options = nullptr;
    av_dict_set(&options, "rw_timeout", "8000000", 0);
    av_dict_set(&options, "tls_verify", "1", 0);
    // TLS opens FFmpeg's httpproxy tunnel for HTTPS through an HTTP proxy.
    av_dict_set(&options, "protocol_whitelist", proxy.empty() ?
        "file,http,https,tcp,tls,crypto" : "file,http,https,tcp,tls,crypto,httpproxy", 0);
    if (!proxy.empty()) av_dict_set(&options, "http_proxy", proxy.c_str(), 0);
    return options;
}
}
