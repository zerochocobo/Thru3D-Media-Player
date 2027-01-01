// A recording is written through the handle the system gave, never by opening it again: the kernel checks the file's
// permissions anew on /proc/self/fd, and a PICO Space Pro refused a recording the app had just created.
#include "../../native/mpv/original_clip_core.h"
#include <cassert>
#include <iostream>

static int64_t size_of(int fd) { struct stat info{}; assert(fstat(fd, &info) == 0); return info.st_size; }

static void write_film(const std::string& path, int packets) {
    quest::capture::ClipOutput output;
    quest::capture::check(avformat_alloc_output_context2(&output.ctx, nullptr, "matroska", nullptr));
    auto* sound = avformat_new_stream(output.ctx, nullptr);
    assert(sound);
    sound->codecpar->codec_type = AVMEDIA_TYPE_AUDIO;
    sound->codecpar->codec_id = AV_CODEC_ID_PCM_F32LE;
    sound->codecpar->sample_rate = 48000;
    sound->codecpar->bits_per_coded_sample = 32;
    av_channel_layout_default(&sound->codecpar->ch_layout, 2);
    sound->time_base = {1, 48000};
    output.open(path);
    quest::capture::check(avformat_write_header(output.ctx, nullptr));
    for (int i = 0; i < packets; ++i) {
        auto packet = quest::capture::packet();
        quest::capture::check(av_new_packet(packet.get(), 960 * 8));
        memset(packet->data, i, packet->size);
        packet->pts = packet->dts = av_rescale_q(i * 960, {1, 48000}, sound->time_base);
        packet->duration = av_rescale_q(960, {1, 48000}, sound->time_base);
        quest::capture::check(av_interleaved_write_frame(output.ctx, packet.get()));
    }
    quest::capture::check(av_write_trailer(output.ctx));
    avio_flush(output.ctx->pb);
    quest::capture::check(output.ctx->pb->error);
}
static double seconds(int fd) {
    // Read back by a copy of our own: the file itself may not be opened.
    char copy[] = "/tmp/thru3d-capture-copy-XXXXXX";
    const int out = mkstemp(copy);
    std::vector<char> bytes(size_of(fd));
    assert(pread(fd, bytes.data(), bytes.size(), 0) == ssize_t(bytes.size()));
    assert(write(out, bytes.data(), bytes.size()) == ssize_t(bytes.size()));
    close(out);
    AVFormatContext* film = nullptr;
    quest::capture::check(avformat_open_input(&film, copy, nullptr, nullptr));
    const double length = double(film->duration) / AV_TIME_BASE; // the header's own, fixed up by seeking back
    int found = 0;
    for (auto packet = quest::capture::packet(); av_read_frame(film, packet.get()) >= 0; av_packet_unref(packet.get())) ++found;
    avformat_close_input(&film);
    unlink(copy);
    assert(std::abs(found * .02 - length) < .001);
    return length;
}
int main() {
    char name[] = "/tmp/thru3d-capture-output-XXXXXX";
    const int fd = mkstemp(name);
    assert(fd >= 0 && fchmod(fd, 0) == 0);
    if (geteuid() == 0) assert(seteuid(65534) == 0);
    const auto link = "/proc/self/fd/" + std::to_string(fd);
    assert(::open(link.c_str(), O_WRONLY) < 0); // what the system did to the recordings
    write_film(link, 500);
    const auto first = size_of(fd);
    assert(std::abs(seconds(fd) - 10) < .001);
    // A second attempt on the same handle that comes out shorter leaves nothing of the first behind.
    write_film(link, 50);
    assert(size_of(fd) < first / 5 && std::abs(seconds(fd) - 1) < .001);
    assert(fcntl(fd, F_GETFD) >= 0); // still Kotlin's to close
    // A file of our own, by its path.
    char own[] = "/tmp/thru3d-capture-own-XXXXXX";
    close(mkstemp(own));
    write_film(own, 100);
    const int back = ::open(own, O_RDONLY);
    assert(back >= 0 && std::abs(seconds(back) - 2) < .001);
    close(back);
    unlink(own);
    // What cannot be written says so, with the system's number.
    std::string report;
    try { write_film("/proc/self/fd/987", 1); } catch (const std::exception& error) { report = quest::capture::save_failure(error, "output"); }
    assert(report.find("\"stage\":\"output\"") != std::string::npos && report.find("\"code\":-9") != std::string::npos);
    try { report.clear(); write_film("/nowhere/film.mkv", 1); } catch (const std::exception& error) { report = quest::capture::save_failure(error, "output"); }
    assert(report.find("\"code\":-2") != std::string::npos);
    close(fd);
    if (geteuid() != getuid()) assert(seteuid(getuid()) == 0);
    unlink(name);
    std::cout << "capture output passed\n";
}
