#include "insv_film.h"
#include "insv_gpu.h"
#include "insv_motion.h"
#include "insv_stream.h"
#include "osv_format.h"
#include <android/hardware_buffer_jni.h>
#include <jni.h>
#include <condition_variable>
#include <sys/system_properties.h>
#include <thread>
#include <unordered_map>

namespace quest::insv {
namespace {
// SeamFinder off the drawing thread: some 10 ms for each look at the seam.
class SeamWorker {
    SeamFinder finder;
    std::mutex mutex;
    std::condition_variable wake, done;
    std::vector<uint8_t> strips;
    double seconds = 0;
    bool fresh = false, given = false, busy = false, ended = false, changed = false;
    SeamTable table;
    std::thread thread;
    void run() {
        std::unique_lock<std::mutex> lock(mutex);
        while (true) {
            wake.wait(lock, [this] { return given || ended; });
            if (ended) return;
            std::vector<uint8_t> taken;
            taken.swap(strips);
            const double since = seconds;
            const bool first = fresh;
            given = false; busy = true;
            lock.unlock();
            const auto began = std::chrono::steady_clock::now();
            const SeamTable found = finder.feed(taken.data(), since, first);
            find_us += std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - began).count();
            ++finds;
            lock.lock();
            table = found; busy = false; changed = true;
            done.notify_all();
        }
    }
public:
    std::atomic<uint64_t> finds{0};
    std::atomic<int64_t> find_us{0};
    explicit SeamWorker(double stick) : finder(stick) {}
    ~SeamWorker() {
        { std::lock_guard<std::mutex> lock(mutex); ended = true; }
        wake.notify_all();
        if (thread.joinable()) thread.join();
    }
    void give(std::vector<uint8_t>&& what, double since, bool first) {
        std::lock_guard<std::mutex> lock(mutex);
        // Strips nobody got to are dropped; what they stood for is not.
        fresh = first || (given && fresh); seconds = given ? seconds + since : since;
        strips = std::move(what); given = true; changed = false;
        if (!thread.joinable()) thread = std::thread([this] { run(); });
        wake.notify_all();
    }
    // The newest table, if there is one since the last call. `wait`: for the strips given last.
    bool take(SeamTable* out, bool wait) {
        std::unique_lock<std::mutex> lock(mutex);
        if (wait) done.wait_for(lock, std::chrono::milliseconds(200), [this] { return !given && !busy; });
        if (!changed) return false;
        *out = table; changed = false;
        return true;
    }
};

class OpenFilm final : public Film {
    Recording file;
    LiveAttitude live;
    LensNumbers lens[2];
    const bool can_level;                // before the reading thread adds to the attitude
    std::unique_ptr<SecondLens> second;
    int side = 0, track_width = 0, track_height = 0;
    int half = -1;                       // both lenses in one picture: the side of it the first lens is on
    const bool two_files;
    Stitcher gl;
    SeamWorker seam;
    int64_t looked_us = INT64_MIN;       // film time of the strips on their way or used last; drawing thread
    double looked_since = 0;
    bool looked_fresh = true;
    float apart = 0;                     // degrees, the middle one of the last table
    int64_t meet_us = 0;
    std::atomic<bool> steadied{true}, ended{false};
    std::atomic<uint64_t> drawn{0}, partial{0};
    std::atomic<int64_t> draw_us{0};
    std::string name;
public:
    // `coded`: the first lens's track. `input` holds the second lens as its track `other`; -1: both are in one picture.
    OpenFilm(const AVCodecParameters* coded, std::unique_ptr<Input> input, Recording recording, int other, bool own_file, int64_t start_us,
             const ReadAhead& ahead, const OsvMotion& motion, int notes) :
        file(std::move(recording)), can_level(!file.attitude.empty()), two_files(own_file), seam(stick_direction(file)) {
        live.motion = motion;
        track_width = coded->width; track_height = coded->height;
        for (int i = 0; i < 2; ++i) lens[i] = lens_numbers(file, i);
        side = other >= 0 ? track_width : track_width / 2;
        for (const char c : file.camera) if (std::isalnum(static_cast<unsigned char>(c)) || c == ' ' || c == '-') name += c;
        // Last: from here on the reading thread hands the attitude over.
        if (other >= 0) second = std::make_unique<SecondLens>(std::move(input), other, start_us, ahead, live.follows() ? notes : -1,
            [this](int64_t us, const uint8_t* data, size_t size) { live.add(&file, us, data, size); });
        // The 5.7K cameras write the first lens on the left; the preview file of one with two tracks has it on the right.
        else half = file.two_tracks ? 1 : 0;
    }
    int panorama_width() const override { return side * 2; }
    int width() const { return track_width; }
    int height() const { return track_height; }
    bool two_tracks() const { return second != nullptr; }
    bool can_steady() const { return can_level; }
    const std::string& camera() const { return name; }
    // Keeps the two pictures meeting at the seam. The strips are some 15 times a second; the table follows a frame or
    // two behind. After a seek the picture waits for its own, or it would be seen moving into place.
    void meet(const Stitcher::Source& first, const Stitcher::Source* other, int64_t pts_us) {
        // Debug: adb shell setprop debug.vrpp.insv.seam 0 cuts both lenses at 90 degrees, as before.
        char off[PROP_VALUE_MAX]{};
        if (__system_property_get("debug.vrpp.insv.seam", off) > 0 && off[0] == '0') { gl.align(nullptr); looked_us = INT64_MIN; return; }
        if (half < 0 && !other) return;
        SeamTable table;
        std::vector<uint8_t> strips;
        if (gl.looked(&strips, false)) seam.give(std::move(strips), looked_since, looked_fresh);
        const int64_t since = looked_us == INT64_MIN ? -1 : pts_us - looked_us;
        const bool fresh = since < 0 || since > 1000000;
        if (fresh || (since >= 60000 && !gl.looking())) {
            if (!gl.look(lens, first, other, half, fresh)) { gl.align(nullptr); return; }
            looked_us = pts_us; looked_since = fresh ? 0 : since / 1e6; looked_fresh = fresh;
            if (fresh && gl.looked(&strips, true)) seam.give(std::move(strips), 0, true);
        }
        if (!seam.take(&table, fresh)) return;
        gl.align(&table);
        std::array<float, SeamTable::kColumns> all;
        for (int c = 0; c < SeamTable::kColumns; ++c) all[c] = table.values[c * 4];
        std::nth_element(all.begin(), all.begin() + all.size() / 2, all.end());
        apart = all[all.size() / 2];
    }
    bool draw(AHardwareBuffer* first, int64_t pts_us, int width, int height, unsigned framebuffer, int out_width, int out_height, bool flip) override {
        if (!first || ended) return false;
        const auto began = std::chrono::steady_clock::now();
        const Matrix view = steadied ? live.view(file, pts_us) : Matrix{};
        AHardwareBuffer *other = nullptr, *stale = nullptr;
        if (second) other = second->match(pts_us, &stale);
        if (ended) return false;
        if (second && !other && partial++ % 120 == 0)
            __android_log_print(ANDROID_LOG_WARN, "QuestInsv", "No second lens for %lld us (%s)", static_cast<long long>(pts_us), stale ? "kept the last" : "left out");
        const Stitcher::Source a{first, width, height}, b{other ? other : stale, track_width, track_height};
        const auto matched = std::chrono::steady_clock::now();
        meet(a, other ? &b : nullptr, pts_us);
        const auto met = std::chrono::steady_clock::now();
        const bool ok = gl.draw(lens, view, a, b.buffer ? &b : nullptr, half, framebuffer, out_width, out_height, flip, framebuffer ? 0 : 2); // 0: the layer's own surface
        const auto done = std::chrono::steady_clock::now();
        draw_us += std::chrono::duration_cast<std::chrono::microseconds>(done - met).count();
        meet_us += std::chrono::duration_cast<std::chrono::microseconds>(met - matched).count();
        if (++drawn % 300 == 0) {
            const auto finds = seam.finds.exchange(0);
            __android_log_print(ANDROID_LOG_INFO, "QuestInsv", "%dx%d: draw %.2f ms average, seam %.2f ms, found %llu times in %.1f ms each, %.1f degrees apart, %s", out_width, out_height,
                draw_us.exchange(0) / 300000.0, std::exchange(meet_us, 0) / 300000.0, static_cast<unsigned long long>(finds),
                finds ? seam.find_us.exchange(0) / 1000.0 / static_cast<double>(finds) : 0.0, apart, stats().c_str());
        }
        if (drawn == 1) __android_log_print(ANDROID_LOG_INFO, "QuestInsv", "First panorama %dx%d at %lld us, waited %lld ms", out_width, out_height,
            static_cast<long long>(pts_us), static_cast<long long>(std::chrono::duration_cast<std::chrono::milliseconds>(matched - began).count()));
        return ok;
    }
    void release_gl() override { gl.release(); }
    void hint(int64_t pts_us, Seek kind) override { if (second) second->hint(pts_us, kind); }
    void steady(bool enabled) override { steadied = enabled; }
    void cancel() override { ended = true; if (second) second->cancel(); }
    bool short_of_data() override { return second && !ended && second->short_of_data(); }
    void beside(int64_t us) override { if (second && !two_files) second->beside(us); }
    std::string stats() const override {
        return "{\"camera\":\"" + name + "\",\"drawn\":" + std::to_string(drawn) + ",\"partial\":" + std::to_string(partial) +
            ",\"two_tracks\":" + (second ? "true" : "false") + ",\"two_files\":" + (two_files ? "true" : "false") +
            ",\"second_ahead_ms\":" + std::to_string(second ? second->ahead_ms() : 0) + ",\"second_failed\":" + (second && second->failed() ? "true" : "false") +
            ",\"longest_wait_ms\":" + std::to_string(second ? second->longest_wait_ms.load() : 0) +
            ",\"steady\":" + (can_steady() ? (steadied ? "\"on\"" : "\"off\"") : "\"none\"") + "}";
    }
};

std::mutex films_mutex;
int64_t films_sequence = 0;
std::unordered_map<int64_t, std::shared_ptr<OpenFilm>> films;

std::string refused(const char* reason, const std::string& detail) {
    std::string safe;
    for (const char c : detail) if (std::isalnum(static_cast<unsigned char>(c)) || c == ' ' || c == '-') safe += c;
    return std::string("{\"handle\":0,\"reason\":\"") + reason + "\",\"detail\":\"" + safe.substr(0, 80) + "\"}";
}
std::string text(JNIEnv* env, jstring value) {
    const char* chars = value ? env->GetStringUTFChars(value, nullptr) : nullptr;
    std::string out = chars ? chars : "";
    if (chars) env->ReleaseStringUTFChars(value, chars);
    return out;
}

// What open_film was asked for. `other`: the camera's file of the second lens, where each has its own; else empty.
struct Request {
    std::string path, other, authorities, proxy;
    bool dual = true;                    // false: no second decoder on this headset
    bool named = true;                   // false: only the name of a renamed file hints at a recording
    int64_t start_us = 0;
    int ahead_mib = 0;                   // 0: local
};
struct Tracks { int video[2] = {-1, -1}, count = 0; };
Tracks video_tracks(const AVFormatContext* format) {
    Tracks out;
    for (unsigned i = 0; i < format->nb_streams; ++i) {
        const auto* stream = format->streams[i];
        if (stream->codecpar->codec_type != AVMEDIA_TYPE_VIDEO || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        if (out.count < 2) out.video[out.count] = static_cast<int>(i);
        ++out.count;
    }
    return out;
}

// DJI's track of notes, the first where there are two; -1: this is no .osv.
int notes_track(const AVFormatContext* format) {
    for (unsigned i = 0; i < format->nb_streams; ++i)
        if (format->streams[i]->codecpar->codec_tag == MKTAG('d', 'j', 'm', 'd') && avformat_index_get_entry(format->streams[i], 0)) return static_cast<int>(i);
    return -1;
}

std::string open_film(const Request& ask, DiscProbe& job) {
    // The probe outlives this call only through the caller: it must not be asked once the film owns a reader.
    struct Opening {
        std::unique_ptr<Input> input = std::make_unique<Input>();
        explicit Opening(DiscProbe& probe) { input->opening = &probe; }
        std::unique_ptr<Input> take() { input->opening = nullptr; return std::move(input); }
    } main(job);
    try { main.input->open(ask.path, ask.authorities, ask.proxy); }
    catch (const std::exception& failure) { return refused("unreadable", failure.what()); }
    auto* format = main.input->format;
    const auto tracks = video_tracks(format);
    if (tracks.count < 1 || tracks.count > 2) return refused("layout", "video tracks " + std::to_string(tracks.count));
    const auto* a = format->streams[tracks.video[0]]->codecpar;
    const auto* b = tracks.count == 2 ? format->streams[tracks.video[1]]->codecpar : nullptr;
    const std::string shape = std::to_string(a->width) + " by " + std::to_string(a->height);
    if (a->width < 256 || a->height < 256 || a->width > 8192 || a->height > 8192) return refused("layout", "picture size");
    const bool square = a->width == a->height, wide = a->width == a->height * 2;
    // An exported panorama has the shape of a picture holding both lenses: a file no longer named .insv is not taken for one.
    if (b ? !square || a->width != b->width || a->height != b->height : !square && (!wide || !ask.named)) return refused("layout", shape);
    const bool pair = !b && square;
    if (pair && ask.other.empty()) {
        // 8UCFP6QF: which camera it is, for the log. A drive is not asked for the end of the film just for that:
        // the caller may be about to find the other lens there.
        Recording about;
        std::string ignored;
        if (ask.path.rfind("http", 0) != 0) parse(main.input->size(), main.input->reader(), &about, &ignored, false);
        return refused("one_lens", about.camera.empty() ? shape : shape + " " + about.camera.substr(0, 24));
    }
    // hvcC: bitDepthLumaMinus8. The stream itself has not been read.
    const bool ten_bit = a->codec_id == AV_CODEC_ID_HEVC && a->extradata_size >= 23 && (a->extradata[17] & 7) == 2;
    Recording recording;
    std::string why;
    const int64_t place = avio_tell(format->pb);
    const auto parsing = std::chrono::steady_clock::now();
    OsvMotion motion;
    const int notes = b ? notes_track(format) : -1;
    if (notes >= 0) {
        const auto* entry = avformat_index_get_entry(format->streams[notes], 0);
        std::vector<uint8_t> first(static_cast<size_t>(std::clamp(entry->size, 0, 1 << 20)));
        if (!main.input->reader()(entry->pos, first.data(), first.size())) return refused("unreadable", "notes");
        if (!parse_osv(first.data(), first.size(), a->width, &recording, &motion, &why)) return refused("calibration", why);
    } else if (!parse(main.input->size(), main.input->reader(), &recording, &why)) return refused("calibration", why);
    __android_log_print(ANDROID_LOG_INFO, "QuestInsv", "Attitude %s: %zu, still %d%%, trailer read in %lld ms", recording.attitude_from, recording.attitude.size(),
        recording.still_percent, static_cast<long long>(std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - parsing).count()));
    if ((b || pair) && !ask.dual) return refused("second_decoder", "left out on this device");
    // Back to where the format left it. Not to 0: the MP4 reader takes that for a new file and drops its index.
    if (avio_seek(format->pb, place, SEEK_SET) < 0) return refused("unreadable", "seek");
    Opening beside(job);
    int other = tracks.video[1];
    if (pair) {
        try { beside.input->open(ask.other, ask.authorities, ask.proxy); }
        catch (const std::exception& failure) { return refused("other_unreadable", failure.what()); }
        const auto found = video_tracks(beside.input->format);
        const auto* c = found.count == 1 ? beside.input->format->streams[found.video[0]]->codecpar : nullptr;
        if (!c || c->width != a->width || c->height != a->height) return refused("one_lens", "the other file is no match");
        other = found.video[0];
    }
    ReadAhead ahead;
    if (ask.ahead_mib > 0) {
        ahead.network = true;
        ahead.shared = !pair;
        ahead.bytes = static_cast<size_t>(ask.ahead_mib) << 20;
        ahead.us = network_ahead_seconds(ask.ahead_mib) * 1000000LL;
    }
    std::shared_ptr<OpenFilm> film;
    try {
        film = std::make_shared<OpenFilm>(a, pair ? beside.take() : b ? main.take() : nullptr, std::move(recording), other, pair, ask.start_us, ahead, motion, notes);
    } catch (const std::exception& failure) { return refused("second_decoder", failure.what()); }
    std::lock_guard<std::mutex> lock(films_mutex);
    const auto handle = ++films_sequence;
    films.emplace(handle, film);
    return "{\"handle\":" + std::to_string(handle) + ",\"width\":" + std::to_string(film->width()) + ",\"height\":" + std::to_string(film->height()) +
        ",\"panorama_width\":" + std::to_string(film->panorama_width()) + ",\"camera\":\"" + film->camera() + "\"" +
        ",\"ten_bit\":" + (ten_bit ? "true" : "false") + ",\"two_tracks\":" + (film->two_tracks() ? "true" : "false") +
        ",\"two_files\":" + (pair ? "true" : "false") + ",\"can_steady\":" + (film->can_steady() ? "true" : "false") + "}";
}
} // namespace

std::shared_ptr<Film> find_film(int64_t handle) {
    std::lock_guard<std::mutex> lock(films_mutex);
    const auto it = films.find(handle);
    return it == films.end() ? nullptr : it->second;
}
} // namespace quest::insv

namespace quest { std::shared_ptr<DiscProbe> disc_probe_job(int64_t handle); } // mpv_source.cpp

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_open(JNIEnv* env, jclass, jlong probe, jstring path, jstring other, jstring ca, jstring proxy,
                                                   jboolean dual, jboolean named, jlong start_ms, jint ahead_mib) {
    try {
        const auto job = quest::disc_probe_job(probe);
        quest::insv::Request ask;
        ask.path = quest::insv::text(env, path); ask.other = quest::insv::text(env, other);
        ask.authorities = quest::insv::text(env, ca); ask.proxy = quest::insv::text(env, proxy);
        ask.dual = dual == JNI_TRUE; ask.named = named == JNI_TRUE;
        ask.start_us = static_cast<int64_t>(start_ms) * 1000;
        ask.ahead_mib = std::min(std::max(static_cast<int>(ahead_mib), 0), 1024);
        const auto json = quest::insv::open_film(ask, *job);
        return env->NewStringUTF(json.c_str());
    } catch (const std::exception& failure) {
        return env->NewStringUTF(quest::insv::refused("unreadable", failure.what()).c_str());
    }
}
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_draw(JNIEnv* env, jclass, jlong handle, jobject hardware_buffer, jlong timestamp_ns,
                                                   jint width, jint height, jint out_width, jint out_height, jboolean flip) {
    const auto film = quest::insv::find_film(handle);
    AHardwareBuffer* buffer = hardware_buffer ? AHardwareBuffer_fromHardwareBuffer(env, hardware_buffer) : nullptr;
    if (!film || !buffer || width <= 0 || height <= 0 || out_width <= 0 || out_height <= 0) return JNI_FALSE;
    return film->draw(buffer, timestamp_ns / 1000, width, height, 0, out_width, out_height, flip == JNI_TRUE) ? JNI_TRUE : JNI_FALSE;
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_releaseGl(JNIEnv*, jclass, jlong handle) {
    if (const auto film = quest::insv::find_film(handle)) film->release_gl();
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_steady(JNIEnv*, jclass, jlong handle, jboolean enabled) {
    if (const auto film = quest::insv::find_film(handle)) film->steady(enabled == JNI_TRUE);
}
extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_stats(JNIEnv* env, jclass, jlong handle) {
    const auto film = quest::insv::find_film(handle);
    return env->NewStringUTF(film ? film->stats().c_str() : "{}");
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_cancel(JNIEnv*, jclass, jlong handle) {
    if (const auto film = quest::insv::find_film(handle)) film->cancel();
}
extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_InsvNative_close(JNIEnv*, jclass, jlong handle) {
    std::shared_ptr<quest::insv::OpenFilm> film;
    {
        std::lock_guard<std::mutex> lock(quest::insv::films_mutex);
        const auto it = quest::insv::films.find(handle);
        if (it == quest::insv::films.end()) return;
        film = std::move(it->second);
        quest::insv::films.erase(it);
    }
    film->cancel(); // the decoder ends here, or with the last thread still drawing
}
