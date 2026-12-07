// The room, seen by the headset's tracking cameras through the camera layer built into SXR 4.0.6, which
// the VR700 runtime never turns on. Offsets come from the library QiyuSxr.kt checks for; see
// docs/QIYU_SXR_LAYER_HANDOFF_20261207_CN.md section 0.1. SXR crashes when the cameras cannot be opened,
// e.g. without android.permission.CAMERA.
volatile uint8_t *camera_enable = nullptr;  // gEnableCameraLayer: SXR's warp thread runs the cameras while set
volatile uint8_t *camera_manager = nullptr; // gSvrCameraManager
constexpr int kCameraDevice = 0x8, kCameraTwoPass = 0x15, kCameraPartial = 0x1c, kCameraOk = 0x222,
              kCameraInitialized = 0x49c, kCameraLeftEye = 0x5e0, kCameraRightEye = 0x708, kCameraFrameCalibration = 0xda2;
constexpr int64_t kCameraPatienceMs = 15000;
jobject camera_layers[2] = {};
std::atomic<bool> camera_failed{false};
int64_t camera_waiting_since = 0, camera_unwrapped = 0;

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

int take_frame(void *device, int *number, CameraFrame *frame) {
    if (held_device == device) real_release_frame(device, int(held_frame.number));
    held_device = device;
    held_frame = *frame;
    held_frame.number = uint32_t(*number);
    return 0;
}

int bright_frame(void *device, int *number, int block, int drop, CameraFrame *frame) {
    const bool held = held_device == device;
    const int result = real_get_frame(device, number, block, drop, frame);
    if (result == 0) {
        if (held && *number == int(held_frame.number)) return 0;
        if (frame->exposure != kDarkExposureNs) return take_frame(device, number, frame);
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
    // Without calibration from a frame SXR never starts, so call it done. The picture then lacks lens correction.
    if (now - camera_unwrapped > 3000 && !camera_manager[kCameraPartial] && !camera_manager[kCameraFrameCalibration]) {
        camera_manager[kCameraFrameCalibration] = 1;
        LOGI("camera: skipping calibration from frames");
    }
}

// Runs the cameras while the frames want the room, and says whether there is a picture of it.
bool camera_shows(bool wanted) {
    if (!camera_enable || camera_failed) return false;
    const int64_t now = now_ms();
    if (!camera_enable[0]) {
        if (!wanted) return false;
        // sxrBeginXr clears the switch, e.g. after the headset was taken off. SXR's own shutdown
        // leaves the manager marked as initialised with no device, so let it start over.
        if (!*(void *volatile *)(camera_manager + kCameraDevice)) camera_manager[kCameraInitialized] = 0;
        camera_manager[kCameraOk] = 0;
        camera_enable[0] = 1;
        camera_waiting_since = now;
        LOGI("camera: turned on");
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
        if (camera_waiting_since) LOGI("camera: picture after %lld ms", (long long)(now - camera_waiting_since));
        camera_waiting_since = 0;
        return true;
    }
    // A failing start is retried on every display refresh, so do not let it go on.
    if (!camera_waiting_since) camera_waiting_since = now;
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
