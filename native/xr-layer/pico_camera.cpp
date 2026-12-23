#include "pico_camera.h"
#include "pico_camera_abi.h"
#include "layer_extensions.h"

#include <android/log.h>
#include <jni.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <locale>
#include <mutex>
#include <sstream>
#include <thread>
#include <type_traits>
#include <utility>
#include <vector>

#define CAM_LOG(...) __android_log_print(ANDROID_LOG_INFO, "Thru3DCamera", __VA_ARGS__)

namespace pico_cam {
bool Api::resolve(PFN_xrGetInstanceProcAddr proc) {
    auto load = [&](auto &fn, const char *name) {
        PFN_xrVoidFunction entry = nullptr;
        const XrResult rc = proc(instance, name, &entry);
        if (rc != XR_SUCCESS || !entry) {
            CAM_LOG("PICO missing %s result=%d", name, int(rc));
            return false;
        }
        fn = reinterpret_cast<std::decay_t<decltype(fn)>>(entry);
        return true;
    };
    return load(poll, "xrPollFutureEXT") && load(cancel, "xrCancelFutureEXT") &&
           load(enumerate, "xrEnumerateAvailableCamerasPICO") &&
           load(properties, "xrGetCameraPropertiesPICO") &&
           load(capabilities, "xrGetCameraSupportedCapabilitiesPICO") &&
           load(createDevice, "xrCreateCameraDeviceAsyncPICO") &&
           load(completeDevice, "xrCreateCameraDeviceCompletePICO") &&
           load(destroyDevice, "xrDestroyCameraDevicePICO") &&
           load(createSession, "xrCreateCameraCaptureSessionAsyncPICO") &&
           load(completeSession, "xrCreateCameraCaptureSessionCompletePICO") &&
           load(destroySession, "xrDestroyCameraCaptureSessionPICO") &&
           load(intrinsics, "xrGetCameraIntrinsicsPICO") &&
           load(extrinsics, "xrGetCameraExtrinsicsPICO") &&
           load(begin, "xrBeginCameraCapturePICO") && load(end, "xrEndCameraCapturePICO") &&
           load(acquire, "xrAcquireCameraImagePICO") && load(pixels, "xrGetCameraImageDataPICO") &&
           load(release, "xrReleaseCameraImagePICO");
}

namespace {
using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;

struct Failure {
    const char *stage;
    int code = 0;
};
void check(XrResult result, const char *stage) {
    if (result != XR_SUCCESS) throw Failure{stage, int(result)};
}
void cleanup(XrResult result, const char *stage) {
    if (result != XR_SUCCESS) CAM_LOG("PICO %s result=%d", stage, int(result));
}

// Only called by the worker after Android has granted access.
struct Config {
    CameraId left{}, right{};
    XrExtent2Di size{};
    int32_t fps{};
    std::string modes; // video only: what both eyes offer, as JSON
};
// Zero asks for the default size.
struct Video {
    bool on{};
    int width{}, height{}, fps{};
};
template<class T>
std::vector<T> options(const Api &api, CameraId id, int type) {
    CameraInfo query{Header(6), id};
    T items[32]{};
    Options<T> opts{Header(type), 32, 0, items};
    Header *fields[] = {&opts.head};
    List list{Header(7), 1, fields};
    check(api.capabilities(api.instance, &query, &list), "capabilities");
    if (!opts.count || opts.count > opts.capacity) throw Failure{"capability_count"};
    return {items, items + opts.count};
}
bool offers(const std::vector<XrExtent2Di> &sizes, XrExtent2Di size) {
    return std::any_of(sizes.begin(), sizes.end(), [&](auto r) {
        return r.width == size.width && r.height == size.height;
    });
}
void chooseVideo(Config &cfg, const Video &video, const std::vector<XrExtent2Di> &sizes,
                 const std::vector<XrExtent2Di> &other, const std::vector<int32_t> &rates) {
    const int width = video.width > 0 ? video.width : 1280, height = video.height > 0 ? video.height : 1280;
    std::ostringstream modes;
    modes.imbue(std::locale::classic());
    modes << "\"sizes\":[";
    int best = INT32_MAX, listed = 0;
    for (auto size : sizes) {
        // The same limits as SpatialClipPlan.sizes, so the choice is always on the list.
        if (size.width < 640 || size.height < 480 || size.width > 2048 || size.height > 2048 ||
                size.width % 2 || size.height % 2 || !offers(other, size)) continue;
        modes << (listed++ ? "," : "") << '[' << size.width << ',' << size.height << ']';
        const int cost = std::abs(size.width - width) + std::abs(size.height - height);
        if (cost < best) { best = cost; cfg.size = size; }
    }
    if (!listed) throw Failure{"resolution"};
    modes << "],\"rates\":[";
    listed = 0;
    int actual = 0;
    for (auto [id, fps] : {std::pair{Fps30, 30}, std::pair{Fps60, 60}}) {
        if (std::find(rates.begin(), rates.end(), id) == rates.end()) continue;
        modes << (listed++ ? "," : "") << fps;
        if (!cfg.fps || fps == video.fps) { cfg.fps = id; actual = fps; }
    }
    if (!listed) throw Failure{"fps"};
    modes << "],\"fps\":" << actual;
    cfg.modes = modes.str();
    CAM_LOG("PICO video %dx%d fps=%d asked=%dx%d@%d", cfg.size.width, cfg.size.height, actual,
            video.width, video.height, video.fps);
}
Config choose(const Api &api, bool stereo, int photoMaxPixels, const Video &video,
              const std::vector<XrExtent2Di> &rejected) {
    Config cfg;
    CameraId ids[16]{};
    uint32_t count = 0;
    Enumerate query;
    check(api.enumerate(api.instance, &query, 16, &count, ids), "enumerate");
    CAM_LOG("PICO cameras=%u stereo=%d", count, stereo);
    if (!count || count > 16) throw Failure{"camera_count"};
    for (uint32_t i = 0; i < count; ++i) {
        CameraInfo info{Header(1), ids[i]};
        Value<int32_t> facing{Header(3)}, position{Header(4)}, kind{Header(5)};
        Header *fields[] = {&facing.head, &position.head, &kind.head};
        List list{Header(2), 3, fields};
        const auto rc = api.properties(api.instance, &info, &list);
        CAM_LOG("PICO camera=%llu properties=%d facing=%d position=%d type=%d",
                (unsigned long long)ids[i], int(rc), facing.value, position.value, kind.value);
        if (rc == XR_SUCCESS && facing.value == World && kind.value == Color) {
            if (position.value == Left) cfg.left = ids[i];
            if (position.value == Right) cfg.right = ids[i];
            if (!stereo && !cfg.left && position.value == 1) cfg.left = ids[i];
        } else if (int(rc) == -1010033006 || rc == XR_ERROR_FUNCTION_UNSUPPORTED) {
            // CameraPack's XrCameraIdPICO for v1 runtimes without per-camera properties.
            if (ids[i] == 1) cfg.left = ids[i];
            if (ids[i] == 2) cfg.right = ids[i];
        }
    }
    if (!cfg.left || (stereo && !cfg.right)) throw Failure{"missing_camera"};
    if (!stereo) cfg.right = 0;
    const auto sizes = options<XrExtent2Di>(api, cfg.left, 8);
    const auto other = stereo ? options<XrExtent2Di>(api, cfg.right, 8) : sizes;
    if (video.on) {
        auto rates = options<int32_t>(api, cfg.left, 16);
        const auto right = options<int32_t>(api, cfg.right, 16);
        rates.erase(std::remove_if(rates.begin(), rates.end(), [&](int32_t fps) {
            return std::find(right.begin(), right.end(), fps) == right.end();
        }), rates.end());
        chooseVideo(cfg, video, sizes, other, rates);
        return cfg;
    }
    int score = INT32_MAX;
    for (auto size : sizes) {
        const int limit = photoMaxPixels ? 4096 : 2048;
        if (size.width < 320 || size.height < 240 || size.width > limit || size.height > limit) continue;
        const int pixels = size.width * size.height;
        if (photoMaxPixels && pixels > photoMaxPixels) continue;
        if (offers(rejected, size)) continue;
        const int cost = photoMaxPixels ? -pixels : std::abs(size.width - 1280) + std::abs(size.height - 1280);
        if (cost < score && offers(other, size)) {
            cfg.size = size;
            score = cost;
        }
    }
    if (!cfg.size.width) throw Failure{"resolution"};
    const auto rates = options<int32_t>(api, cfg.left, 16);
    const auto otherRates = stereo ? options<int32_t>(api, cfg.right, 16) : rates;
    for (auto fps : {Fps30, Fps60}) {
        if (std::find(rates.begin(), rates.end(), fps) != rates.end() &&
                std::find(otherRates.begin(), otherRates.end(), fps) != otherRates.end()) {
            cfg.fps = fps;
            break;
        }
    }
    if (!cfg.fps) throw Failure{"fps"};
    CAM_LOG("PICO capture %dx%d pinhole RGBA8888 fps=%d", cfg.size.width, cfg.size.height,
            cfg.fps == Fps30 ? 30 : 60);
    return cfg;
}

void waitReady(const Api &api, XrFutureEXT future, const std::atomic<bool> &stop) {
    const auto deadline = Clock::now() + 5s;
    XrFuturePollInfoEXT query{XR_TYPE_FUTURE_POLL_INFO_EXT, nullptr, future};
    XrFuturePollResultEXT result{};
    result.type = XR_TYPE_FUTURE_POLL_RESULT_EXT;
    XrResult rc = XR_SUCCESS;
    while (!stop && Clock::now() < deadline) {
        rc = api.poll(api.instance, &query, &result);
        if (rc != XR_SUCCESS) break;
        if (result.state == XR_FUTURE_STATE_READY_EXT) return;
        std::this_thread::sleep_for(8ms);
    }
    XrFutureCancelInfoEXT cancel{XR_TYPE_FUTURE_CANCEL_INFO_EXT, nullptr, future};
    cleanup(api.cancel(api.instance, &cancel), "cancel");
    throw Failure{"poll", int(rc)};
}

struct Lens {
    Intrinsics k;
    XrPosef pose{};
};
void calibrate(Lens &lens, XrExtent2Di size, CameraId id) {
    const auto f = lens.k.focal, c = lens.k.principal;
    const auto t = lens.pose.position;
    auto &q = lens.pose.orientation;
    const float norm = std::sqrt(q.x*q.x + q.y*q.y + q.z*q.z + q.w*q.w);
    CAM_LOG("PICO camera=%llu fx=%.2f fy=%.2f cx=%.2f cy=%.2f q=(%.5f,%.5f,%.5f,%.5f) t=(%.5f,%.5f,%.5f)",
            (unsigned long long)id, f.x, f.y, c.x, c.y, q.x, q.y, q.z, q.w, t.x, t.y, t.z);
    if (!(f.x > 0 && f.y > 0 && std::isfinite(f.x + f.y) &&
          c.x >= 0 && c.x < size.width && c.y >= 0 && c.y < size.height &&
          std::abs(t.x) < 1 && std::abs(t.y) < 1 && std::abs(t.z) < 1 &&
          norm > 0.95f && norm < 1.05f)) throw Failure{"calibration"};
    q = {q.x/norm, q.y/norm, q.z/norm, q.w/norm};
    // CameraPack PXR_CamTextureManager.GetCameraPoseInWorld uses a local X
    // half-turn for optical +Z forward, +Y down. Skip for XR-native -Z poses.
    if (1 - 2*(q.x*q.x + q.y*q.y) < 0) q = {q.w, q.z, -q.y, -q.x};
    // CameraPack's WorldToViewportPoint uses +fy*y/z+cy in Unity (+Y up).
    // ColorPicker indexes that y directly in the raw rows from CameraAPI.
    // Our top-left RGB8 packet and its principal point must flip together.
    lens.k.principal.y = float(size.height - 1) - c.y;
}

struct Eye {
    const Api &api;
    Camera device{};
    Capture capture{};
    Lens lens{};
    XrTime last{};
    bool started{};
    std::vector<uint8_t> rgb;
    explicit Eye(const Api &api) : api(api) {}
    ~Eye() {
        if (started) cleanup(api.end(capture), "end");
        if (capture) cleanup(api.destroySession(capture), "destroy_session");
        if (device) cleanup(api.destroyDevice(device), "destroy_device");
    }

    void open(CameraId id, const Config &cfg, const std::atomic<bool> &stop) {
        XrFutureEXT future{};
        CameraInfo info{Header(18), id};
        check(api.createDevice(api.instance, &info, &future), "open_device");
        waitReady(api, future, stop);
        Completion<Camera> camera{Header(19)};
        check(api.completeDevice(api.instance, future, &camera), "complete_device");
        check(camera.result, "device");
        device = camera.handle;
        if (!device || stop) throw Failure{"device"};

        Value<XrExtent2Di> size{Header(9), cfg.size};
        Value<int32_t> transfer{Header(11), CpuBuffer}, format{Header(13), Rgba8888};
        Value<int32_t> model{Header(15), Pinhole}, fps{Header(17), cfg.fps};
        const Header *fields[] = {&size.head, &fps.head, &transfer.head, &format.head, &model.head};
        SessionInfo session{Header(20), device, 5, fields};
        check(api.createSession(api.session, &session, &future), "open_session");
        waitReady(api, future, stop);
        Completion<Capture> out{Header(21)};
        check(api.completeSession(api.session, future, &out), "complete_session");
        check(out.result, "session");
        capture = out.handle;
        if (!capture || stop) throw Failure{"session"};
        Extrinsics pose{Header(23)};
        check(api.intrinsics(capture, &lens.k), "intrinsics");
        check(api.extrinsics(capture, &pose), "extrinsics");
        lens.pose = pose.value;
        calibrate(lens, cfg.size, id);
        Header begin(24);
        check(api.begin(capture, &begin), "begin");
        started = true;
    }

    // Video keeps the camera's own rows and channels. The GPU reads them either way up.
    void read(XrExtent2Di size, bool untouched) {
        if (!rgb.empty()) return;
        Acquire query{Header(25), last};
        Image image;
        const auto rc = api.acquire(capture, &query, &image);
        if (int(rc) == NoUpdate) return;
        check(rc, "acquire");
        struct Release {
            Eye &eye;
            ImageId id;
            ~Release() { cleanup(eye.api.release(eye.capture, id), "release"); }
        } release{*this, image.id};
        if (image.time <= last) return;
        Pixels raw;
        check(api.pixels(capture, image.id, &raw.head), "pixels");
        if (!last) CAM_LOG("PICO raw %ux%u stride=%u bytes=%u pixelStride=%u buffer=%u",
                           raw.width, raw.height, raw.stride, raw.bytesPerPixel, raw.pixelStride, raw.bufferSize);
        const uint64_t row = uint64_t(size.width) * 4;
        if (!raw.buffer || raw.width != uint32_t(size.width) || raw.height != uint32_t(size.height) ||
                raw.bytesPerPixel != 4 || raw.pixelStride != 4 || raw.stride < row ||
                uint64_t(raw.height-1)*raw.stride + row > raw.bufferSize) throw Failure{"layout"};
        last = image.time;
        if (untouched) {
            rgb.reserve(row * raw.height);
            for (uint32_t y = 0; y < raw.height; ++y) {
                const auto *src = raw.buffer + uint64_t(y) * raw.stride;
                rgb.insert(rgb.end(), src, src + row);
            }
            return;
        }
        rgb.resize(raw.height * raw.width * 3);
        auto *dst = rgb.data();
        for (uint32_t y = 0; y < raw.height; ++y) {
            const auto *src = raw.buffer + (raw.height - 1 - y) * raw.stride;
            for (uint32_t x = 0; x < raw.width; ++x, src += 4, dst += 3) {
                dst[0] = src[0]; dst[1] = src[1]; dst[2] = src[2];
            }
        }
    }
};

void addLens(std::ostream &json, const Lens &lens, const char *prefix) {
    const auto f = lens.k.focal, c = lens.k.principal;
    const auto q = lens.pose.orientation;
    const auto t = lens.pose.position;
    json << ",\"" << prefix << "fx\":" << f.x << ",\"" << prefix << "fy\":" << f.y
         << ",\"" << prefix << "cx\":" << c.x << ",\"" << prefix << "cy\":" << c.y
         << ",\"" << prefix << "q\":[" << q.x << ',' << q.y << ',' << q.z << ',' << q.w << ']'
         << ",\"" << prefix << "t\":[" << t.x << ',' << t.y << ',' << t.z << ']';
}

std::string header(const Config &cfg, const Lens &left, const Lens &right) {
    std::ostringstream json;
    json.imbue(std::locale::classic());
    json.precision(9);
    json << "{\"w\":" << cfg.size.width << ",\"h\":" << cfg.size.height
         << ",\"stereo\":" << (cfg.right ? "true" : "false");
    addLens(json, left, "");
    float baseline = 0;
    if (cfg.right) {
        const auto l = left.pose.position, r = right.pose.position;
        baseline = std::hypot(r.x-l.x, r.y-l.y, r.z-l.z);
        if (r.x <= l.x || baseline < .015f || baseline > .25f) throw Failure{"baseline"};
        addLens(json, right, "right_");
    }
    json << ",\"baseline\":" << baseline << ",\"age_ms\":";
    return json.str();
}

struct Frame {
    std::string prefix;
    std::vector<uint8_t> left, right;
    Clock::time_point time;
};

// Android OpenXR normally uses CLOCK_MONOTONIC nanoseconds. If a vendor clock
// has a different epoch, retain only the known time spent in the delivery queue.
Clock::time_point captureTime(XrTime time) {
    const auto now = Clock::now();
    const auto stamp = Clock::time_point(std::chrono::nanoseconds(time));
    return stamp <= now && stamp > now - 5s ? stamp : now;
}

struct Backend {
    // Session life and worker joins never hold the frame lock.
    std::mutex life, output, reading;
    Api api;
    bool supported{};
    std::thread worker;
    std::atomic<bool> stop{false};
    Frame frame;
    Frame lent; // guarded by reading. Hands its buffers back on the next frame.
    std::string finder, modes;
    const char *state = "unsupported";
    const char *detail = "";
    bool stereo{};
    ~Backend() { close(); }

    void close() {
        stop = true;
        if (worker.joinable()) worker.join();
        std::lock_guard<std::mutex> lock(output);
        frame = {};
        state = "unsupported";
        finder.clear();
        modes.clear();
        detail = "";
        stereo = false;
    }

    void run(bool pair, const Config &cfg, bool photo, bool video) {
        Eye left(api), right(api);
        if (stop) return;
        left.open(cfg.left, cfg, stop);
        if (stop) return;
        if (pair) right.open(cfg.right, cfg, stop);
        const auto prefix = header(cfg, left.lens, right.lens);
        unsigned frames = 0, dropped = 0;
        Clock::duration shift{};
        auto deadline = Clock::now() + 6s;
        while (!stop) {
            if (Clock::now() > deadline) throw Failure{"frame_timeout"};
            left.read(cfg.size, video);
            if (pair) right.read(cfg.size, video);
            if (pair && !left.rgb.empty() && !right.rgb.empty() &&
                    std::abs(left.last - right.last) > 1000000) {
                (left.last < right.last ? left : right).rgb.clear();
                ++dropped;
            }
            if (left.rgb.empty() || (pair && right.rgb.empty())) {
                std::this_thread::sleep_for(video ? 2ms : 6ms);
                continue;
            }
            const Clock::time_point stamp{std::chrono::nanoseconds(left.last)};
            // One clock decision per clip. Deciding again would make its time jump.
            if (video && !frames) shift = captureTime(left.last) - stamp;
            const auto time = video ? stamp + shift : captureTime(left.last);
            {
                std::lock_guard<std::mutex> lock(output);
                frame.prefix = prefix;
                if ((photo || video) && finder.empty()) finder = prefix + "0}";
                if (video && modes.empty()) modes = cfg.modes;
                frame.time = time;
                frame.left.swap(left.rgb);
                frame.right.swap(right.rgb);
                state = "ready";
            }
            left.rgb.clear();
            right.rgb.clear();
            if (++frames == 1 || frames % (video ? 600 : 60) == 0)
                CAM_LOG("PICO frames=%u stereo=%d dropped=%u age_ms=%lld", frames, pair, dropped,
                        (long long)std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now()-time).count());
            deadline = Clock::now() + 6s;
            for (int i = 0; i < 8 && !stop && !video; ++i) std::this_thread::sleep_for(10ms);
        }
        CAM_LOG("PICO stopped frames=%u stereo=%d dropped=%u", frames, pair, dropped);
    }
    void fail(Failure error) {
        if (stop) return;
        CAM_LOG("PICO failure stage=%s result=%d", error.stage, error.code);
        std::lock_guard<std::mutex> lock(output);
        frame = {};
        state = "error";
        detail = error.stage;
    }
    void start(bool pair, int photoMaxPixels, const Video &video = {}) {
        std::lock_guard<std::mutex> guard(life);
        close();
        if (!supported) return;
        {
            std::lock_guard<std::mutex> lock(output);
            state = "starting";
            stereo = pair;
        }
        stop = false;
        try {
            worker = std::thread([this, pair, photoMaxPixels, video] {
                try {
                    std::vector<XrExtent2Di> rejected;
                    while (!stop) {
                        const auto cfg = choose(api, pair, photoMaxPixels, video, rejected);
                        try { run(pair, cfg, photoMaxPixels > 0, video.on); return; }
                        catch (Failure error) {
                            // A listed size can fail with two streams open. Only retry
                            // before the first synchronized pair. Never switch mid-shot.
                            if (!photoMaxPixels || !finder.empty() || stop) throw;
                            CAM_LOG("PICO photo retry after %s", error.stage);
                            rejected.push_back(cfg.size);
                        }
                    }
                }
                catch (Failure error) { fail(error); }
                catch (...) { fail({"capture"}); }
            });
        } catch (...) { fail({"worker"}); }
    }
};
Backend backend;

// Distinguish a runtime that never offered the extension from one where
// the engine did not enable it. This does not enumerate or open cameras.
void reportExtensions(PFN_xrGetInstanceProcAddr proc) {
    PFN_xrVoidFunction fn{};
    if (!proc || proc(XR_NULL_HANDLE, "xrEnumerateInstanceExtensionProperties", &fn) != XR_SUCCESS || !fn) return;
    const auto enumerate = reinterpret_cast<PFN_xrEnumerateInstanceExtensionProperties>(fn);
    uint32_t count = 0;
    if (enumerate(nullptr, 0, &count, nullptr) != XR_SUCCESS || !count || count > 4096) return;
    std::vector<XrExtensionProperties> list(count);
    for (auto &item : list) item.type = XR_TYPE_EXTENSION_PROPERTIES;
    if (enumerate(nullptr, count, &count, list.data()) != XR_SUCCESS) return;
    bool available = false;
    for (const auto &item : list) {
        if (std::strstr(item.extensionName, "camera") || std::strstr(item.extensionName, "secure_mixed") ||
                std::strstr(item.extensionName, "readback_tensor"))
            CAM_LOG("Runtime offers %s v%u", item.extensionName, item.extensionVersion);
        if (std::strcmp(item.extensionName, "XR_PICO_camera_image") == 0) available = true;
    }
    CAM_LOG("Runtime extensions=%u camera_image_offered=%d", count, available);
}
} // namespace
} // namespace pico_cam

void thru3d_camera_bind(XrInstance instance, XrSession session, PFN_xrGetInstanceProcAddr proc) {
    auto &b = pico_cam::backend;
    std::lock_guard<std::mutex> guard(b.life);
    if (b.api.instance == instance && b.api.session == session) return;
    b.close();
    b.api = {};
    b.api.instance = instance;
    b.api.session = session;
    b.supported = thru3d_camera_enabled() && instance && session && proc && b.api.resolve(proc);
    if (!b.supported && thru3d_future_enabled()) pico_cam::reportExtensions(proc);
    CAM_LOG("XR_PICO_camera_image=%d XR_EXT_future=%d functions=%d",
            thru3d_camera_enabled(), thru3d_future_enabled(), b.supported);
}

void thru3d_camera_shutdown(bool unbind) {
    auto &b = pico_cam::backend;
    std::lock_guard<std::mutex> guard(b.life);
    b.close();
    if (unbind) {
        b.api = {};
        b.supported = false;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_available(JNIEnv *, jobject) {
    auto &b = pico_cam::backend;
    std::lock_guard<std::mutex> guard(b.life);
    return b.supported;
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_start(JNIEnv *, jobject, jboolean stereo, jint photoMaxPixels) {
    pico_cam::backend.start(stereo, photoMaxPixels);
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_stop(JNIEnv *, jobject) {
    thru3d_camera_shutdown(false);
}

extern "C" JNIEXPORT jstring JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_status(JNIEnv *env, jobject) {
    auto &b = pico_cam::backend;
    std::string status;
    {
        std::lock_guard<std::mutex> lock(b.output);
        char json[160];
        std::snprintf(json, sizeof(json), "{\"state\":\"%s\",\"detail\":\"%s\",\"stereo\":%s",
                      b.state, b.detail, b.stereo ? "true" : "false");
        status = json;
        if (!b.finder.empty()) status += ",\"finder\":" + b.finder;
        if (!b.modes.empty()) status += ",\"modes\":{" + b.modes + "}";
    }
    status += "}";
    return env->NewStringUTF(status.c_str());
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_take(JNIEnv *env, jobject) {
    auto &b = pico_cam::backend;
    pico_cam::Frame frame;
    bool photo;
    {
        std::lock_guard<std::mutex> lock(b.output);
        photo = !b.finder.empty();
        std::swap(frame, b.frame);
    }
    if (frame.left.empty()) return env->NewByteArray(0);
    const auto age = std::chrono::duration_cast<std::chrono::milliseconds>(pico_cam::Clock::now()-frame.time);
    // Never pass an old exposure from a stalled stream to the shutter.
    if (photo && age.count() > 350) return env->NewByteArray(0);
    char suffix[32];
    const int n = std::snprintf(suffix, sizeof(suffix), "%lld}", (long long)age.count());
    const uint32_t bytes = frame.prefix.size() + n;
    const auto data = env->NewByteArray(4 + bytes + frame.left.size() + frame.right.size());
    if (!data) return nullptr;
    // Android ABIs are little endian. Keep the same packet as ToolFrameFormat.
    jsize offset = 0;
    auto append = [&](const void *ptr, jsize length) {
        env->SetByteArrayRegion(data, offset, length, static_cast<const jbyte *>(ptr));
        offset += length;
    };
    append(&bytes, sizeof(bytes));
    append(frame.prefix.data(), frame.prefix.size());
    append(suffix, n);
    append(frame.left.data(), frame.left.size());
    if (!frame.right.empty()) append(frame.right.data(), frame.right.size());
    return data;
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_startVideo(JNIEnv *, jobject, jint width, jint height, jint fps) {
    pico_cam::backend.start(true, 0, {true, width, height, fps});
}

extern "C" JNIEXPORT jlong JNICALL
Java_org_vrpassthroughplayer_plugin_ToolboxPico_takeVideo(JNIEnv *env, jobject, jobject left, jobject right) {
    auto &b = pico_cam::backend;
    std::lock_guard<std::mutex> guard(b.reading);
    b.lent.left.clear();
    b.lent.right.clear();
    {
        std::lock_guard<std::mutex> lock(b.output);
        if (std::strcmp(b.state, "ready") != 0) return std::strcmp(b.state, "starting") == 0 ? 0 : -1;
        if (b.modes.empty()) return -1;
        if (b.frame.left.empty()) return 0;
        std::swap(b.frame, b.lent);
    }
    const std::pair<jobject, const std::vector<uint8_t> *> eyes[] = {{left, &b.lent.left}, {right, &b.lent.right}};
    for (const auto &[buffer, pixels] : eyes) {
        void *target = env->GetDirectBufferAddress(buffer);
        if (!target || env->GetDirectBufferCapacity(buffer) < jlong(pixels->size())) return -1;
        std::memcpy(target, pixels->data(), pixels->size());
    }
    return std::chrono::duration_cast<std::chrono::nanoseconds>(b.lent.time.time_since_epoch()).count();
}
