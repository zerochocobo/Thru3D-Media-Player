#include "../../native/mpv/playback_failure.h"
#include <cassert>
#include <iostream>

int main() {
    using namespace quest;
    assert(playback_end_failure(-13, {}).reason == "unknown");
    assert(playback_end_failure(-17, {}).reason == "unknown_format");
    assert(playback_end_failure(-16, {}).reason == "nothing_to_play");
    const auto decoder = playback_log_failure("vd", "Error opening decoder with private address https://secret/video");
    assert(decoder.reason == "decoder_failed" && decoder.detail.find("secret") == std::string::npos);
    assert(playback_end_failure(-16, decoder).reason == "decoder_failed");
    assert(playback_end_failure(-15, decoder).reason == "video_output_failed");
    assert(playback_end_failure(-14, decoder).reason == "audio_output_failed");
    assert(playback_log_failure("sub", "Timeout downloading optional subtitles").reason.empty());
    assert(playback_log_failure("ad", "Error opening decoder").reason.empty());
    assert(playback_log_failure("vo/gpu", "Timeout initializing video output").reason.empty());
    const auto timeout = playback_log_failure("stream", "Read timed out at https://secret/video");
    assert(timeout.reason == "network_timeout" && timeout.detail.find("secret") == std::string::npos);
    assert(playback_end_failure(-17, timeout).reason == "unknown_format");
    assert(playback_end_failure(-13, timeout).reason == "network_timeout");
    // A direct HTTP address that could not be reached names how.
    const auto dns = playback_log_failure("curl", "transfer failed: Could not resolve hostname");
    assert(dns.reason == "host_not_found" && playback_end_failure(-13, dns).reason == "host_not_found");
    assert(playback_log_failure("curl", "transfer failed: Couldn't resolve host name").reason == "host_not_found");
    assert(playback_log_failure("curl", "transfer failed: Could not connect to server").reason == "connection_failed");
    assert(playback_log_failure("curl", "transfer failed: Couldn't connect to server").reason == "connection_failed");
    assert(playback_log_failure("curl", "transfer failed: Timeout was reached").reason == "network_timeout");
    assert(playback_log_failure("curl", "transfer failed: SSL connect error").reason == "tls_failed");
    const auto hung_up = playback_log_failure("curl", "transfer failed: Server returned nothing (no headers, no data)");
    assert(hung_up.reason == "connection_failed" && hung_up.stage == "reading");
    assert(playback_log_failure("curl", "transfer failed: Failure when receiving data from the peer").reason == "connection_failed");
    // Headers, then the connection closed without a byte. MPV ends with "unrecognized file format".
    const auto cut = playback_log_failure("curl", "transfer failed: Transferred a partial file");
    assert(cut.reason == "source_cut" && cut.stage == "reading");
    assert(playback_end_failure(-17, cut).reason == "source_cut" && playback_end_failure(-13, cut).reason == "source_cut");
    assert(playback_log_failure("curl", "Transferred a partial file, retrying (#1) from 0").reason.empty());
    // Our own close of a transfer, and the same words from another module, say nothing.
    assert(playback_log_failure("curl", "transfer failed: Failed writing received data to disk/application").reason.empty());
    assert(playback_log_failure("sub", "transfer failed: Could not resolve hostname").reason.empty());
    const auto index = playback_log_failure("ffmpeg/demuxer", "mov,mp4,m4a,3gp,3g2,mj2: moov atom not found");
    assert(index.reason == "media_incomplete" && index.stage == "parsing");
    assert(playback_end_failure(-17, index).reason == "media_incomplete");
    assert(playback_end_failure(-13, index).reason == "media_incomplete");
    assert(playback_log_failure("cplayer", "moov atom not found").reason.empty());
    const auto refused = playback_log_failure("file", "Cannot open file '/storage/emulated/0/Movies/private name.mp4': Permission denied");
    assert(refused.reason == "file_access_denied" && refused.stage == "opening" && refused.detail.find("private") == std::string::npos);
    assert(playback_end_failure(-13, refused).reason == "file_access_denied");
    assert(playback_log_failure("file", "Cannot open file '/sdcard/gone.mp4': No such file or directory").reason == "not_found");
    assert(playback_log_failure("file", "Cannot open file '/sdcard/a.mp4': Is a directory").reason.empty());
    assert(playback_log_failure("stream", "Cannot open file 'x': Permission denied").reason.empty());
    assert(playback_exception_failure("MPV video output format did not become ready within 15 seconds").reason == "output_timeout");
    assert(playback_log_failure("ffmpeg", "SSL peer certificate cannot be authenticated").reason == "tls_failed");
    assert(playback_exception_failure(kSourceDimensionsExceeded).reason == "resolution_unsupported");
    assert(playback_exception_failure(kSpatialEyesUnknown).reason == "spatial_unsupported" &&
           playback_exception_failure(kSpatialEyesUnknown).stage == "decoding");
    assert(source_dimensions_supported(7680, 4320) && source_dimensions_supported(8192, 4320) && source_dimensions_supported(5760, 5760));
    assert(!source_dimensions_supported(7680, 7680) && !source_dimensions_supported(8200, 100) && !source_dimensions_supported(0, 1080));
    // Space Pro's HEVC; wider than 8192 stays refused there too.
    assert(source_dimensions_supported(7680, 5760, true) && source_dimensions_supported(7680, 7680, true) && source_dimensions_supported(8192, 8192, true));
    assert(!source_dimensions_supported(12288, 6144, true) && !source_dimensions_supported(8192, 8208, true) && !source_dimensions_supported(0, 1080, true));
    assert(tall_hevc_device("Pico", "Pico", "swan") && tall_hevc_device("PICO", "", "Swan"));
    // Quest 3, PICO 4 Ultra and PICO 4 keep the limit, whatever their decoders say of themselves.
    assert(!tall_hevc_device("Oculus", "oculus", "eureka") && !tall_hevc_device("Pico", "Pico", "sparrow") &&
           !tall_hevc_device("Pico", "Pico", "PICOA8110") && !tall_hevc_device("other", "other", "swan"));
    for (const char* change : {kSourceSizeChanged, kSourceRotationChanged, kSourceFrameFormatChanged})
        assert(source_format_changed(change) && playback_exception_failure(change).reason == "source_format_changed");
    assert(!source_format_changed("MPV immutable color render: something happened"));
    assert(std::string(render_failure_reason(kSourceSizeChanged)) == "source_format_changed" && std::string(render_failure_reason(kSourceFrameLost)) == "source_frame_lost");
    assert(std::string(render_failure_reason("MPV producer completion fence failed")) == "video_output_failed");
    // A status read before the control thread publishes still classifies the render failure.
    assert(published_failure("", "", true, kSourceFrameLost).reason == "source_frame_lost" && published_failure("", "", true, kSourceFrameLost).stage == "output");
    assert(published_failure("", "", true, kSourceSizeChanged).reason == "source_format_changed");
    assert(published_failure("", "", true, "").reason == "video_output_failed");
    assert(published_failure("network_timeout", "reading", true, kSourceFrameLost).reason == "network_timeout");
    assert(published_failure("", "", false, kSourceFrameLost).reason.empty());
    // MPV patch 0011's fixed text, and the cause it names when opening still fails.
    assert(hls_loopback_log("Thru3D HLS loopback reference rebased to the playlist host"));
    assert(hls_loopback_log("Thru3D HLS loopback reference left on this device"));
    assert(!hls_loopback_log("Failed to open http://127.0.0.1:9978/proxy"));
    assert(hls_loopback_failure(playback_end_failure(-13, {}), true).reason == "sender_local_address");
    assert(hls_loopback_failure(playback_end_failure(-13, timeout), true).reason == "sender_local_address");
    assert(hls_loopback_failure(playback_end_failure(-13, {}), true).detail.find("127.") == std::string::npos);
    assert(hls_loopback_failure(playback_end_failure(-13, {}), false).reason == "unknown");
    assert(hls_loopback_failure(playback_end_failure(-17, {}), true).reason == "unknown_format");
    assert(hls_loopback_failure(playback_end_failure(-13, decoder), true).reason == "decoder_failed");
    // A proxied source keeps its log lines. Only the proxy the user entered is replaced.
    assert(proxied_mpv_log("ffmpeg/demuxer", "mov: missing PTS in stream 0", "http://192.168.1.100:7890") == "[ffmpeg/demuxer] mov: missing PTS in stream 0");
    assert(proxied_mpv_log("curl", "Failed to connect to 192.168.1.100 port 7890", "http://192.168.1.100:7890") == "[curl] Failed to connect to <proxy> port 7890");
    assert(proxied_mpv_log("cplayer", "Set property: http-proxy=http://Proxy.Home:7890", "http://proxy.home:7890") == "[cplayer] Set property: http-proxy=http://<proxy>");
    assert(proxied_mpv_log("curl", "Could not resolve proxy: proxy.home", "http://proxy.home:7890") == "[curl] Could not resolve proxy: <proxy>");
    assert(proxied_mpv_log("curl", "connect to fd00::abc port 7890 via [fd00::abc]:7890", "http://[fd00::abc]:7890") == "[curl] connect to <proxy> port 7890 via <proxy>");
    assert(proxied_mpv_log("curl", "nas:7890 refused; nasal tone kept", "http://nas:7890") == "[curl] <proxy> refused; nasal tone kept");
    assert(proxied_mpv_log("curl", "HTTP error 502", "") == "[curl] HTTP error 502");
    std::cout << "Playback failure native checks passed\n";
}
