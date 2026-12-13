// The room, seen by the headset's tracking cameras, or the MIX's colour ones, through the camera
// layer built into SXR 4.0.6, which the VR700 runtime never turns on. Offsets come from the library QiyuSxr.kt checks for; see
// docs/QIYU_SXR_LAYER_HANDOFF_20261207_CN.md section 0.1. SXR crashes when the cameras cannot be opened,
// e.g. without android.permission.CAMERA.
volatile uint8_t *camera_enable = nullptr;  // gEnableCameraLayer: SXR's warp thread runs the cameras while set
volatile uint8_t *camera_manager = nullptr; // gSvrCameraManager
constexpr int kCameraDevice = 0x8, kCameraUndistort = 0x11, kCameraRaw = 0x14, kCameraTwoPass = 0x15, kCameraPartial = 0x1c, kCameraOk = 0x222,
              kCameraSize = 0x488, kCameraInitialized = 0x49c, kCameraLeftEye = 0x5e0, kCameraRightEye = 0x708, kCameraSensor = 0xd70,
              kCameraIntrinsics = 0xda0, kCameraDeviceCalibration = 0xda1, kCameraFrameCalibration = 0xda2;
constexpr int kSensorSize = 0xd0;
// SvrCameraManager::Init's glm projections for the two eyes, 0x40 apart, used only when +0x1b (VST maps) is set.
constexpr int kCameraVst = 0x1b, kCameraProjection = 0x378;
// The matrices RenderCamera draws each eye's picture with, laid out like the projections.
constexpr int kCameraModel = 0x2f8, kCameraView = 0x3f8;
constexpr int64_t kCameraPatienceMs = 15000, kCalibrationPatienceMs = 1000;
jobject camera_layers[2] = {};
std::atomic<bool> camera_failed{false};
int64_t camera_waiting_since = 0, camera_unwrapped = 0;
// The MIX's colour cameras: the app wants them; SXR is told to use them; when they were given up.
std::atomic<bool> color_wanted{false}, camera_color{false};
bool color_failed = false;
int64_t color_dropped = 0;
constexpr int64_t kColorAttachMs = 1500, kColorPatienceMs = 7000;

// How Godot projects each eye: x scale, y scale, x offset, y offset. The camera layer lies over the eyes.
std::atomic<float> eye_projection[8];
std::atomic<bool> eye_projection_known{false};
bool projection_logged = false, centre_logged = false;

void set_eye_projection(const float p[8]) {
    for (int eye = 0; eye < 2; ++eye) {
        const float *q = p + eye * 4;
        for (int i = 0; i < 4; ++i)
            if (!std::isfinite(q[i])) return;
        if (q[0] < 0.3f || q[0] > 5.f || q[1] < 0.3f || q[1] > 5.f || fabsf(q[2]) > 1.f || fabsf(q[3]) > 1.f) return;
    }
    // A headset whose two eyes do not see the same angle shows here (the runtime tells SXR one angle for both).
    static float logged[8];
    bool changed = false;
    for (int i = 0; i < 8; ++i) changed |= fabsf(p[i] - logged[i]) > 1e-4f;
    if (changed) {
        memcpy(logged, p, sizeof(logged));
        LOGI("eyes project %.4f,%.4f,%.4f,%.4f and %.4f,%.4f,%.4f,%.4f", p[0], p[1], p[2], p[3], p[4], p[5], p[6], p[7]);
    }
    for (int i = 0; i < 8; ++i) eye_projection[i].store(p[i], std::memory_order_relaxed);
    eye_projection_known.store(true, std::memory_order_release);
}

int64_t now_ms() {
    timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

void find_camera(const char *path) {
    auto enable = (uint8_t *)find_sxr_symbol("gEnableCameraLayer", path);
    auto manager = (uint8_t *)find_sxr_symbol("gSvrCameraManager", path);
    if (!enable || !manager || manager - enable != 0x175900 - 0x16d760) {
        LOGE("camera: not the SXR library the offsets were taken from");
        camera_failed = true;
        return;
    }
    camera_enable = enable;
    camera_manager = manager;
}

// SXR takes the colour cameras only from a system property, which apps cannot set, so answer for it.
using GetProperty = void (*)(void *, const char *, char *, size_t, const char *);
GetProperty real_get_property = nullptr;

void get_property(void *manager, const char *name, char *value, size_t size, const char *fallback) {
    real_get_property(manager, name, value, size, fallback);
    if (!camera_color) return;
    if (!strcmp(name, "persist.sxr.doColorCamera")) snprintf(value, size, "true");
    // Reading frames before they are whole would rule out the two passes our layers need.
    if (!strcmp(name, "persist.sxr.doPartialFrame")) snprintf(value, size, "false");
    // SXR would ask for "rgb", but iQIYI has the colour cameras where others have those that watch the eyes.
    // Their frames come developed; SXR asks for raw ones unless it knows the name.
    if (!strcmp(name, "persist.sxr.camname")) {
        snprintf(value, size, "eye-tracking");
        camera_manager[kCameraRaw] = 0;
    }
}

// Through the library's own table of imports, which is read-only once loaded.
bool hook_properties() {
    if (real_get_property) return true;
    auto base = (uint8_t *)camera_enable - 0x16d760;
    auto slot = (void **)(base + 0x162258);
    if (*slot != base + 0xb25ac) { LOGE("camera: SXR's properties are not where expected"); return false; }
    const size_t page = size_t(sysconf(_SC_PAGESIZE));
    auto start = (void *)(uintptr_t(slot) & ~(page - 1));
    if (mprotect(start, page, PROT_READ | PROT_WRITE)) { LOGE("camera: cannot reach SXR's properties"); return false; }
    real_get_property = (GetProperty)*slot;
    *slot = (void *)get_property;
    mprotect(start, page, PROT_READ);
    return true;
}

// SXR draws colour cameras with a shader that swaps red and blue whenever the camera answers its PFD query, as the
// MIX's do ("PFD supported but camera is not configured for PFD"). Their frames are in the right order, so warm
// things came out blue and the room looked red. Put our own in its place: the source is in SXR's writable data,
// compiled at each start. It keeps the order, and it decodes the frames' sRGB values to linear: SXR draws into an
// sRGB target that encodes them again, so the room came out milky with shadows lifted (a MIX user's shot against the
// system's own passthrough matched 0.83 * system^0.48, which is 0.65 encoded twice); dimming could not fix that.
// The tracking cameras use another shader.
constexpr float kColorLevel = 1.0f;

void use_own_color_shader() {
    static bool done = false;
    if (done) return;
    done = true;
    constexpr size_t kSize = 576; // camTextureFragmentEXT_color_swap
    auto source = (char *)camera_enable - 0x16d760 + 0x16b739;
    const char *swap = strstr(source, "vec4(srcColor.b, srcColor.g, srcColor.r, 1.)");
    if (strnlen(source, kSize) != kSize - 1 || !swap || swap > source + kSize) {
        LOGE("camera: SXR's colour shader is not the one expected");
        return;
    }
    char own[kSize];
    const int length = snprintf(own, sizeof(own),
        "#version 320 es\n"
        "#extension GL_OES_EGL_image_external_essl3 : require\n"
        "precision highp float;\n"
        "precision highp samplerExternalOES;\n"
        "in vec2 vTexcoord0;\n"
        "uniform highp samplerExternalOES srcTex;\n"
        "out highp vec4 outColor;\n"
        "void main() {\n"
        "    vec3 c = vec3(0.0);\n"
        "    if (vTexcoord0.y > 0.0001 && vTexcoord0.y < 0.9999) c = texture(srcTex, vTexcoord0).rgb;\n"
        "    c = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));\n"
        "    outColor = vec4(c * %.3f, 1.0);\n"
        "}\n", kColorLevel);
    if (length <= 0 || size_t(length) >= kSize) return;
    memcpy(source, own, size_t(length) + 1);
    LOGI("camera: own colour shader, level %.2f", kColorLevel);
}

void use_color(bool color) {
    camera_color = color && hook_properties();
    if (camera_color) use_own_color_shader();
}

bool camera_ok() {
    return camera_manager[kCameraInitialized] && camera_manager[kCameraOk] && camera_manager[kCameraTwoPass];
}

void fail_camera(const char *why) {
    LOGE("camera: %s, init=%d ok=%d twopass=%d", why, camera_manager[kCameraInitialized], camera_manager[kCameraOk], camera_manager[kCameraTwoPass]);
    camera_enable[0] = 0;
    camera_failed = true;
}

// iQIYI wraps the Qualcomm camera library in its own libqvrcamera_client.qti.so. The wrapper hides
// GetFrameEx, through which SXR reads the lens calibration, and fails GetFrame for the near-black frames
// the cameras take in between to find the controllers, without giving them back. So let SXR reach the
// library beneath, and hand it the newest bright frame.
struct CameraOps { int version; void **ops; };
struct CameraFrame { uint32_t number; uint32_t pad; uint64_t start; uint32_t exposure; uint8_t rest[0x2c]; };
using CameraGetFrame = int (*)(void *, int *, int, int, CameraFrame *);
using CameraReleaseFrame = int (*)(void *, int);
constexpr int kGetFrame = 0x58 / 8, kReleaseFrame = 0x60 / 8, kGetFrameEx = 0xc8 / 8;
constexpr uint32_t kDarkExposureNs = 40000; // service.overlay.property1
CameraGetFrame real_get_frame = nullptr;
CameraReleaseFrame real_release_frame = nullptr;

// Both run on SXR's warp thread. The last bright frame stays taken until the next, to fill the gaps.
void *held_device = nullptr;
CameraFrame held_frame;

// What the cameras gave, logged every half minute: to tell from a user's log whether a flickering room comes
// from the pictures themselves, as exposure jumping between frames, or from how they are drawn.
struct FrameStats { int64_t since; int taken, dark, missed, swings; uint32_t low, high, last; } frame_stats = {};

void count_frame(const CameraFrame &frame, int number, bool held) {
    FrameStats &f = frame_stats;
    const uint32_t e = frame.exposure;
    if (f.taken == 0 || e < f.low) f.low = e;
    if (f.taken == 0 || e > f.high) f.high = e;
    if (f.last && (uint64_t(e) * 2 > uint64_t(f.last) * 3 || uint64_t(e) * 3 < uint64_t(f.last) * 2)) ++f.swings;
    f.last = e;
    if (held && number > int(held_frame.number) + 1) f.missed += number - int(held_frame.number) - 1;
    ++f.taken;
}

void log_frame_stats() {
    FrameStats &f = frame_stats;
    const int64_t now = now_ms();
    if (!f.since) f.since = now;
    if (now - f.since < 30000) return;
    LOGI("camera: frames in %lld ms: %d taken, %d dark, %d not seen, exposure %u-%u ns, %d jumps", (long long)(now - f.since),
         f.taken, f.dark, f.missed, f.low, f.high, f.swings);
    f = FrameStats{now};
}

int take_frame(void *device, int *number, CameraFrame *frame) {
    count_frame(*frame, *number, held_device == device);
    if (held_device == device) real_release_frame(device, int(held_frame.number));
    held_device = device;
    held_frame = *frame;
    held_frame.number = uint32_t(*number);
    return 0;
}

int bright_frame(void *device, int *number, int block, int drop, CameraFrame *frame) {
    log_frame_stats();
    const bool held = held_device == device;
    const int result = real_get_frame(device, number, block, drop, frame);
    if (result == 0) {
        if (held && *number == int(held_frame.number)) return 0;
        if (frame->exposure != kDarkExposureNs) return take_frame(device, number, frame);
        ++frame_stats.dark;
        real_release_frame(device, *number);
        // The bright one may have come and gone since the last refresh.
        for (int back = 1; back <= 2; ++back) {
            int older = *number - back;
            if (held && older <= int(held_frame.number)) break;
            if (real_get_frame(device, &older, 1, 1, frame) != 0) break;
            if (frame->exposure != kDarkExposureNs) {
                *number = older;
                return take_frame(device, number, frame);
            }
            real_release_frame(device, older);
        }
    }
    if (!held) return result ? result : -7;
    *frame = held_frame;
    *number = int(held_frame.number);
    return 0;
}

int keep_frame(void *device, int number) {
    if (device == held_device && number == int(held_frame.number)) return 0;
    return real_release_frame(device, number);
}

// SXR maps the cameras to the eyes before the first picture. It takes both to be placed in the same axes,
// but iQIYI gives the cameras' in the motion sensor's, where up is x, so the picture lies on its right side.
// It also wants the sensor's place seen from the eye, and fills in the opposite.
void turn_eyes() {
    for (int at : {kCameraLeftEye, kCameraRightEye}) {
        auto pose = (double *)(camera_manager + at); // rotation xyzw, position
        if (pose[3] != 1.0) continue; // already turned
        pose[2] = pose[3] = M_SQRT1_2;
        for (int i = 4; i < 7; ++i) pose[i] = -pose[i];
    }
}

// The lenses as the camera service describes them, which iQIYI's own passthrough reads too, and how SXR is set to
// project them: to tell from a user's log why the room looks too large or too small.
void log_lenses() {
    const uint32_t count = *(volatile uint32_t *)(camera_manager + kCameraSensor - 8);
    auto sensor = *(uint8_t *volatile *)(camera_manager + kCameraSensor);
    for (uint32_t i = 0; sensor && i < count && i < 4; ++i, sensor = *(uint8_t *volatile *)(sensor + 8)) {
        auto size = (const int32_t *)(sensor + kSensorSize);
        auto d = (const double *)(sensor + kSensorSize + 8); // cx cy fx fy, then the distortion
        auto pose = (const double *)(sensor + 0x68);         // rotation xyzw, position
        LOGI("camera: lens %u %dx%d c=%.1f,%.1f f=%.1f,%.1f k=%.4f,%.4f,%.4f,%.4f,%.4f,%.4f p=%.4f,%.4f model=%d "
             "at %.4f,%.4f,%.4f turn %.3f,%.3f,%.3f,%.3f",
             i, size[0], size[1], d[0], d[1], d[2], d[3], d[5], d[6], d[7], d[8], d[9], d[10], d[12], d[13],
             *(const int32_t *)(sensor + 0x148), pose[4], pose[5], pose[6], pose[0], pose[1], pose[2], pose[3]);
    }
    LOGI("camera: projection vst=%d mesh=%.0fx%.0f depth=%.3f", camera_manager[0x1b], *(volatile float *)(camera_manager + 0x480),
         *(volatile float *)(camera_manager + 0x484), *(volatile float *)(camera_manager + 0x770));
}

// SXR waits for the lens calibration that comes with a frame, which the MIX's colour cameras never give. Let it
// go by the one it read when it opened them. Without either SXR puts up a plain picture where its own
// perspective cuts it away, and the room is black.
void calibrate_without_frame() {
    auto sensor = *(uint8_t *volatile *)(camera_manager + kCameraSensor); // the left one; the right is alike
    auto frame = (volatile uint16_t *)(camera_manager + kCameraSize);
    const int32_t *size = camera_manager[kCameraDeviceCalibration] && sensor ? (const int32_t *)(sensor + kSensorSize) : nullptr;
    const bool known = size && size[0] > 0 && size[0] <= UINT16_MAX && size[1] > 0 && size[1] <= UINT16_MAX;
    LOGI("camera: no calibration from frames, frame %dx%d, lens %dx%d", frame[0], frame[1], known ? size[0] : 0, known ? size[1] : 0);
    if (known) {
        // One eye's picture, in the pixels the lens is described in: SXR only divides by it from here on.
        frame[0] = uint16_t(size[0]);
        frame[1] = uint16_t(size[1]);
        camera_manager[kCameraIntrinsics] = 1;
    }
    std::atomic_thread_fence(std::memory_order_seq_cst); // its warp thread goes ahead on the last one
    camera_manager[kCameraFrameCalibration] = 1;
}

void unwrap_camera(int64_t now) {
    auto helper = *(uint8_t *volatile *)(camera_manager + kCameraDevice);
    if (!camera_manager[kCameraInitialized] || !helper) return;
    auto wrapper = *(CameraOps **)(helper + 8);
    if (wrapper->ops[kGetFrame] != (void *)bright_frame) {
        auto base = (uint8_t *)wrapper->ops[kGetFrame] - 0x16b8;
        if ((uintptr_t(base) & 0xfff) || wrapper->ops[kReleaseFrame] != base + 0x180c) return fail_camera("not the known iQIYI wrapper");
        auto entry = *(void ***)(base + 0x4000); // the wrapper's own device: {client, device ops, handle}
        if (!entry || entry[2] != *(void **)(helper + 0x10)) return;
        auto real = (CameraOps *)entry[1];
        real_get_frame = (CameraGetFrame)real->ops[kGetFrame];
        real_release_frame = (CameraReleaseFrame)real->ops[kReleaseFrame];
        held_device = nullptr;
        wrapper->ops[kReleaseFrame] = (void *)keep_frame;
        wrapper->ops[kGetFrame] = (void *)bright_frame;
        if (real->version >= 8) wrapper->ops[kGetFrameEx] = real->ops[kGetFrameEx];
        camera_unwrapped = now;
        turn_eyes();
        LOGI("camera: unwrapped, library version %d", real->version);
    }
    if (now - camera_unwrapped > kCalibrationPatienceMs && !camera_manager[kCameraPartial] && !camera_manager[kCameraFrameCalibration])
        calibrate_without_frame();
}

// No picture from the colour cameras: use the tracking ones for the rest of the run.
void drop_color(int64_t now) {
    LOGE("camera: no colour, init=%d ok=%d device=%d", camera_manager[kCameraInitialized], camera_manager[kCameraOk],
         *(void *volatile *)(camera_manager + kCameraDevice) != nullptr);
    color_failed = true;
    camera_color = false;
    camera_waiting_since = now;
    // Without a device SXR is still trying, and gets the tracking cameras the next time.
    if (!*(void *volatile *)(camera_manager + kCameraDevice)) return;
    camera_enable[0] = 0;
    color_dropped = now;
}

// Once SXR's warp thread is done with the colour cameras. False: not yet, or never.
bool close_color(int64_t now) {
    if (now - color_dropped < 500) return false;
    color_dropped = 0;
    if (!*(void *volatile *)(camera_manager + kCameraDevice)) return true; // SXR ended meanwhile
    // SvrCameraManager::Shutdown also deletes GL objects by name, here without a context to find others in.
    if (eglGetCurrentContext() != EGL_NO_CONTEXT) { fail_camera("cannot close the colour cameras"); return false; }
    ((void (*)(volatile void *))(camera_enable - 0x16d760 + 0xb2d90))(camera_manager);
    return true;
}

// SXR draws the cameras with a projection from its own device field of view (91 degrees on the MIX), but the eyes it
// lays them over are rendered and shown at the runtime's (about 77 degrees), so the room came out about 0.78 times
// too small. Draw them as the eyes are drawn. Init writes its own again whenever the cameras start.
void match_eye_projection() {
    if (!camera_manager[kCameraVst] || !eye_projection_known.load(std::memory_order_acquire)) return;
    for (int eye = 0; eye < 2; ++eye) {
        auto m = (volatile float *)(camera_manager + kCameraProjection + eye * 0x40); // glm, column-major
        float p[4];
        for (int i = 0; i < 4; ++i) p[i] = eye_projection[eye * 4 + i].load(std::memory_order_relaxed);
        if (m[0] == p[0] && m[5] == p[1] && m[8] == p[2] && m[9] == p[3]) continue;
        if (!projection_logged)
            LOGI("camera: eye %d projection %.4f,%.4f,%.4f,%.4f to %.4f,%.4f,%.4f,%.4f", eye, m[0], m[5], m[8], m[9], p[0], p[1], p[2], p[3]);
        m[0] = p[0];
        m[5] = p[1];
        m[8] = p[2];
        m[9] = p[3];
    }
    projection_logged = true;
}

// SXR draws the cameras' picture through each eye's view matrix, and Init also moves it by that matrix's own
// shift (model = translate(view[3].xy)). The two cancel only against the eye places SXR fills in itself. With the
// places turn_eyes gives it the picture is already laid out around the eye, so they left it a whole eye distance
// toward the nose on SXR's plane 1 m away: 3.7 degrees for each eye, the room looked nearer than it is and the
// eyes had to cross. Take both shifts out. Init writes its own again whenever the cameras start.
void centre_camera_picture() {
    if (!camera_manager[kCameraVst]) return;
    for (int eye = 0; eye < 2; ++eye) {
        auto model = (volatile float *)(camera_manager + kCameraModel + eye * 0x40); // glm, column-major
        auto view = (volatile float *)(camera_manager + kCameraView + eye * 0x40);
        const float x = view[12], y = view[13];
        // Only what Init leaves: anything else is not understood, or already done.
        if (model[12] != x || model[13] != y || (x == 0 && y == 0)) continue;
        if (!centre_logged) LOGI("camera: eye %d picture was %.4f,%.4f off its eye, view at %.4f,%.4f,%.4f", eye, 2 * x, 2 * y, x, y, view[14]);
        model[12] = -x;
        model[13] = -y;
    }
    centre_logged = true;
}

// Runs the cameras while the frames want the room, and says whether there is a picture of it.
bool camera_shows(bool wanted) {
    if (!camera_enable || camera_failed) return false;
    const int64_t now = now_ms();
    if (color_dropped && !close_color(now)) return false;
    if (!camera_enable[0]) {
        if (!wanted) return false;
        // sxrBeginXr clears the switch, e.g. after the headset was taken off. SXR's own shutdown
        // leaves the manager marked as initialised with no device, so let it start over.
        if (!*(void *volatile *)(camera_manager + kCameraDevice)) {
            camera_manager[kCameraInitialized] = 0;
            use_color(color_wanted && !color_failed);
        }
        camera_manager[kCameraOk] = 0;
        camera_enable[0] = 1;
        camera_waiting_since = now;
        projection_logged = centre_logged = false;
        frame_stats = {};
        LOGI("camera: turned on, color=%d", camera_color.load());
        return false;
    }
    if (!wanted && camera_manager[kCameraInitialized]) {
        // SXR's own pause would leave it drawing into the cameras' image, and the display black.
        camera_enable[0] = 0;
        camera_waiting_since = 0;
        return false;
    }
    unwrap_camera(now);
    if (camera_failed) return false;
    if (camera_ok()) {
        // SXR gave up on the lenses, see calibrate_without_frame.
        if (camera_color && !camera_manager[kCameraUndistort]) { drop_color(now); return false; }
        if (camera_waiting_since) {
            LOGI("camera: picture after %lld ms", (long long)(now - camera_waiting_since));
            if (camera_manager[kCameraDeviceCalibration]) log_lenses();
        }
        camera_waiting_since = 0;
        match_eye_projection();
        centre_camera_picture();
        return true;
    }
    // A failing start is retried on every display refresh, so do not let it go on.
    if (!camera_waiting_since) camera_waiting_since = now;
    const bool device = *(void *volatile *)(camera_manager + kCameraDevice);
    if (camera_color) {
        if (now - camera_waiting_since > (device ? kColorPatienceMs : kColorAttachMs)) drop_color(now);
        return false;
    }
    if (now - camera_waiting_since > kCameraPatienceMs) fail_camera("no picture");
    return false;
}

// Before SXR ends: it closes the cameras only while they are switched on.
void camera_ends() {
    if (camera_enable && !camera_failed && *(void *volatile *)(camera_manager + kCameraDevice)) camera_enable[0] = 1;
}

bool make_camera_layers(JNIEnv *env, jobject sample_layer) {
    if (camera_layers[0]) return true;
    // The Java enum has no camera entry, and SXR reads only the ordinal: 7 is its camera type.
    jclass type_class = env->GetObjectClass(vulkan_type);
    jmethodID init = env->GetMethodID(type_class, "<init>", "(Ljava/lang/String;II)V");
    jstring name = init ? env->NewStringUTF("kTypeCamera") : nullptr;
    jobject type = name ? env->NewObject(type_class, init, name, 7, 7) : nullptr;
    if (env->ExceptionCheck()) { env->ExceptionDescribe(); env->ExceptionClear(); }
    for (int eye = 0; eye < 2 && type; ++eye) {
        camera_layers[eye] = make_layer(env, sample_layer, eye, eyes[0].eye[eye]);
        env->SetObjectField(camera_layers[eye], f_type, type);
        env->SetIntField(camera_layers[eye], f_handle, 1); // SXR replaces it with the camera's texture
        env->SetIntField(camera_layers[eye], f_flags, 2);  // kLayerFlagOpaque
    }
    if (!type) fail_camera("cannot make the layers");
    for (jobject local : {type, (jobject)name, (jobject)type_class}) if (local) env->DeleteLocalRef(local);
    return camera_layers[0];
}
