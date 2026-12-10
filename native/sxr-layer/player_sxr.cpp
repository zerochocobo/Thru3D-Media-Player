// Dream Pro on the community VR700 (Monado) runtime: that runtime shrinks every frame to 1465x1536 per
// eye before handing it to Qualcomm SXR, whose panels are 1832x1920. This gives SXR the eye images Godot
// drew instead. The runtime lives in our process and submits through the native method
// SxrApi.sxrSubmitFrame, which is registered over; anything unexpected leaves its own images in place.
// Frames that want the room (passthrough) keep their alpha and lie over the headset's cameras.
#include <jni.h>
#include <android/log.h>
#include <elf.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/mman.h>
#include <unistd.h>
#define EGL_EGLEXT_PROTOTYPES
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>
#include <vulkan/vulkan.h>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <mutex>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "SxrLayer", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "SxrLayer", __VA_ARGS__)

namespace {

// Vulkan memory exported to both GL and SXR.
struct Image {
    VkImage image = VK_NULL_HANDLE;
    VkDeviceMemory memory = VK_NULL_HANDLE;
    VkDeviceSize size = 0;
    int sxr_fd = -1; // see sxr_handle
    GLuint memory_object = 0, texture = 0, fbo = 0;
    int w = 0, h = 0;
};

// Both eyes of one Godot frame.
struct Eyes {
    Image eye[2];
    float rotation[4] = {}; // the head's, xyzw
    int fence = -1;         // native fence of the copies
    std::atomic<bool> room{false};
};
constexpr int kEyes = 5;
// The oldest are the next to be drawn over.
constexpr int kUsable = 3;
Eyes eyes[kEyes];
long frame_count = 0;
std::mutex frame_lock; // frame_count, and rotation and fence of the frames it counts

VkInstance vk_instance = VK_NULL_HANDLE;
VkDevice vk_device = VK_NULL_HANDLE;
bool dedicated = false;
VkPhysicalDeviceMemoryProperties memory_properties;
PFN_vkGetMemoryFdKHR get_fd = nullptr;

PFNGLCREATEMEMORYOBJECTSEXTPROC glCreateMemoryObjects = nullptr;
PFNGLIMPORTMEMORYFDEXTPROC glImportMemoryFd = nullptr;
PFNGLTEXSTORAGEMEM2DEXTPROC glTexStorageMem2D = nullptr;
PFNGLMEMORYOBJECTPARAMETERIVEXTPROC glMemoryObjectParameteriv = nullptr;
EGLContext owner_context = EGL_NO_CONTEXT;
GLuint eye_program = 0, eye_sampler = 0, vao = 0;
bool gl_ready = false, gl_failed = false;

using SubmitFn = void (*)(JNIEnv *, jclass, jobject, jobject);
SubmitFn original_submit = nullptr, original_begin = nullptr; // same parameters
void (*original_end)(JNIEnv *, jclass) = nullptr;
std::atomic<bool> sxr_restarted{false};
std::atomic<bool> active{false};
bool fields_ready = false, fields_failed = false;
jclass layer_class, coords_class, vulkan_class;
jfieldID f_layers, f_handle, f_type, f_coords, f_eye, f_flags, f_vulkan, f_outer;
jfieldID f_mem, f_w, f_h, f_mips, f_bpp, f_sem;
jfieldID f_ll, f_lr, f_ul, f_ur, f_luv, f_uuv, f_matrix;
jfieldID f_head, f_pose, f_rotation, f_rx, f_ry, f_rz, f_rw;
jobject vulkan_type, eye_left, eye_right;
jobject our_layers[2] = {};
// Submissions by the runtime; ours among them; without our frame; whose copy was still running.
std::atomic<long> submits{0}, replaced{0}, unmatched{0}, unfinished{0}, rooms{0};

bool vk_check(VkResult result, const char *what) {
    if (result == VK_SUCCESS) return true;
    LOGE("%s failed: %d", what, result);
    return false;
}

int export_fd(const Image &image) {
    VkMemoryGetFdInfoKHR info{VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR};
    info.memory = image.memory;
    info.handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    int fd = -1;
    return vk_check(get_fd(vk_device, &info, &fd), "vkGetMemoryFdKHR") ? fd : -1;
}

// What SXR knows the image by, on the submitting thread. SXR remembers images by the number of the fd,
// which importing closes, so no number may come twice. Each start of SXR imports anew.
int sxr_handle(Image &image) {
    static int next = 1000; // above those the runtime gets for its own images
    if (image.sxr_fd < 0) {
        int fd = export_fd(image);
        if (fd < 0) return -1;
        image.sxr_fd = fcntl(fd, F_DUPFD_CLOEXEC, next);
        close(fd);
        if (image.sxr_fd >= 0) next = image.sxr_fd + 1;
    }
    return image.sxr_fd;
}

bool create_image(Image &slot, int w, int h) {
    VkExternalMemoryImageCreateInfo external{VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO};
    external.handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    VkImageCreateInfo info{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
    info.pNext = &external;
    info.imageType = VK_IMAGE_TYPE_2D;
    info.format = VK_FORMAT_R8G8B8A8_UNORM; // same format the runtime hands to SXR
    info.extent = {uint32_t(w), uint32_t(h), 1};
    info.mipLevels = 1;
    info.arrayLayers = 1;
    info.samples = VK_SAMPLE_COUNT_1_BIT;
    info.tiling = VK_IMAGE_TILING_OPTIMAL;
    info.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT |
                 VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    if (!vk_check(vkCreateImage(vk_device, &info, nullptr, &slot.image), "vkCreateImage")) return false;

    VkMemoryDedicatedRequirements dedicated_requirements{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_REQUIREMENTS};
    VkMemoryRequirements2 requirements{VK_STRUCTURE_TYPE_MEMORY_REQUIREMENTS_2};
    requirements.pNext = &dedicated_requirements;
    VkImageMemoryRequirementsInfo2 requirements_info{VK_STRUCTURE_TYPE_IMAGE_MEMORY_REQUIREMENTS_INFO_2};
    requirements_info.image = slot.image;
    vkGetImageMemoryRequirements2(vk_device, &requirements_info, &requirements);
    dedicated = dedicated_requirements.prefersDedicatedAllocation || dedicated_requirements.requiresDedicatedAllocation;
    uint32_t type = UINT32_MAX;
    for (uint32_t i = 0; i < memory_properties.memoryTypeCount; ++i) {
        if ((requirements.memoryRequirements.memoryTypeBits & (1u << i)) &&
            (memory_properties.memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) {
            type = i;
            break;
        }
    }
    if (type == UINT32_MAX) { LOGE("no device-local memory type"); return false; }
    VkMemoryDedicatedAllocateInfo dedicated_info{VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO};
    dedicated_info.image = slot.image;
    VkExportMemoryAllocateInfo export_info{VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO};
    export_info.handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    export_info.pNext = dedicated ? &dedicated_info : nullptr;
    VkMemoryAllocateInfo allocate{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
    allocate.pNext = &export_info;
    allocate.allocationSize = requirements.memoryRequirements.size;
    allocate.memoryTypeIndex = type;
    if (!vk_check(vkAllocateMemory(vk_device, &allocate, nullptr, &slot.memory), "vkAllocateMemory")) return false;
    if (!vk_check(vkBindImageMemory(vk_device, slot.image, slot.memory, 0), "vkBindImageMemory")) return false;
    slot.size = requirements.memoryRequirements.size;
    slot.w = w;
    slot.h = h;
    return true;
}

bool create_vulkan() {
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    app.apiVersion = VK_API_VERSION_1_1;
    VkInstanceCreateInfo ici{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    ici.pApplicationInfo = &app;
    if (!vk_check(vkCreateInstance(&ici, nullptr, &vk_instance), "vkCreateInstance")) return false;
    uint32_t count = 1;
    VkPhysicalDevice physical;
    vkEnumeratePhysicalDevices(vk_instance, &count, &physical);
    if (count == 0) return false;
    float priority = 1.f;
    VkDeviceQueueCreateInfo qci{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
    qci.queueCount = 1;
    qci.pQueuePriorities = &priority;
    const char *extensions[] = {VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME};
    VkDeviceCreateInfo dci{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
    dci.queueCreateInfoCount = 1;
    dci.pQueueCreateInfos = &qci;
    dci.enabledExtensionCount = 1;
    dci.ppEnabledExtensionNames = extensions;
    if (!vk_check(vkCreateDevice(physical, &dci, nullptr, &vk_device), "vkCreateDevice")) return false;
    get_fd = (PFN_vkGetMemoryFdKHR)vkGetDeviceProcAddr(vk_device, "vkGetMemoryFdKHR");
    if (!get_fd) { LOGE("vkGetMemoryFdKHR missing"); return false; }
    vkGetPhysicalDeviceMemoryProperties(physical, &memory_properties);
    return true;
}

GLuint compile(GLenum kind, const char *source) {
    GLuint shader = glCreateShader(kind);
    glShaderSource(shader, 1, &source, nullptr);
    glCompileShader(shader);
    GLint ok = 0;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[1024];
        glGetShaderInfoLog(shader, sizeof log, nullptr, log);
        LOGE("shader: %s", log);
    }
    return shader;
}

bool import_image(Image &slot) {
    int fd = export_fd(slot);
    if (fd < 0) return false;
    glCreateMemoryObjects(1, &slot.memory_object);
    if (dedicated && glMemoryObjectParameteriv) {
        GLint yes = GL_TRUE;
        glMemoryObjectParameteriv(slot.memory_object, GL_DEDICATED_MEMORY_OBJECT_EXT, &yes);
    }
    glImportMemoryFd(slot.memory_object, slot.size, GL_HANDLE_TYPE_OPAQUE_FD_EXT, fd);
    glGenTextures(1, &slot.texture);
    glBindTexture(GL_TEXTURE_2D, slot.texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_TILING_EXT, GL_OPTIMAL_TILING_EXT);
    glTexStorageMem2D(GL_TEXTURE_2D, 1, GL_RGBA8, slot.w, slot.h, slot.memory_object, 0);
    glGenFramebuffers(1, &slot.fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, slot.fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, slot.texture, 0);
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    if (status != GL_FRAMEBUFFER_COMPLETE) {
        LOGE("framebuffer incomplete 0x%x gl_error=0x%x", status, glGetError());
        return false;
    }
    return true;
}

// The runtime builds these objects from its own class loader, so every class and
// field ID is taken from the live objects it passes in.
bool attach_layer_fields(JNIEnv *env, jobject params, jobject sample_layer) {
    jclass params_class = env->GetObjectClass(params);
    layer_class = (jclass)env->NewGlobalRef(env->GetObjectClass(sample_layer));
    f_layers = env->GetFieldID(params_class, "renderLayers", "[Lcom/qualcomm/sxrapi/SxrApi$sxrRenderLayer;");
    f_handle = env->GetFieldID(layer_class, "imageHandle", "I");
    f_type = env->GetFieldID(layer_class, "imageType", "Lcom/qualcomm/sxrapi/SxrApi$sxrTextureType;");
    f_coords = env->GetFieldID(layer_class, "imageCoords", "Lcom/qualcomm/sxrapi/SxrApi$sxrLayoutCoords;");
    f_eye = env->GetFieldID(layer_class, "eyeMask", "Lcom/qualcomm/sxrapi/SxrApi$sxrEyeMask;");
    f_flags = env->GetFieldID(layer_class, "layerFlags", "I");
    f_vulkan = env->GetFieldID(layer_class, "vulkanInfo", "Lcom/qualcomm/sxrapi/SxrApi$sxrVulkanTexInfo;");
    f_outer = env->GetFieldID(layer_class, "this$0", "Lcom/qualcomm/sxrapi/SxrApi;");
    f_head = env->GetFieldID(params_class, "headPoseState", "Lcom/qualcomm/sxrapi/SxrApi$sxrHeadPoseState;");
    if (!f_layers || !f_handle || !f_type || !f_coords || !f_eye || !f_flags || !f_vulkan || !f_outer || !f_head) return false;
    jobject head = env->GetObjectField(params, f_head);
    if (!head) return false;
    jclass head_class = env->GetObjectClass(head);
    f_pose = env->GetFieldID(head_class, "pose", "Lcom/qualcomm/sxrapi/SxrApi$sxrHeadPose;");
    if (!f_pose) return false;
    jobject pose = env->GetObjectField(head, f_pose);
    if (!pose) return false;
    jclass pose_class = env->GetObjectClass(pose);
    f_rotation = env->GetFieldID(pose_class, "rotation", "Lcom/qualcomm/sxrapi/SxrApi$sxrQuaternion;");
    if (!f_rotation) return false;
    jobject rotation = env->GetObjectField(pose, f_rotation);
    if (!rotation) return false;
    jclass quat_class = env->GetObjectClass(rotation);
    f_rx = env->GetFieldID(quat_class, "x", "F");
    f_ry = env->GetFieldID(quat_class, "y", "F");
    f_rz = env->GetFieldID(quat_class, "z", "F");
    f_rw = env->GetFieldID(quat_class, "w", "F");
    if (!f_rx || !f_ry || !f_rz || !f_rw) return false;
    jobject coords = env->GetObjectField(sample_layer, f_coords);
    jobject vk = env->GetObjectField(sample_layer, f_vulkan);
    jobject type = env->GetObjectField(sample_layer, f_type);
    jobject eye = env->GetObjectField(sample_layer, f_eye);
    if (!coords || !vk || !type || !eye) { LOGE("runtime layer has null members"); return false; }
    coords_class = (jclass)env->NewGlobalRef(env->GetObjectClass(coords));
    vulkan_class = (jclass)env->NewGlobalRef(env->GetObjectClass(vk));
    jclass type_class = env->GetObjectClass(type);
    jclass eye_class = env->GetObjectClass(eye);
    f_mem = env->GetFieldID(vulkan_class, "memSize", "I");
    f_w = env->GetFieldID(vulkan_class, "width", "I");
    f_h = env->GetFieldID(vulkan_class, "height", "I");
    f_mips = env->GetFieldID(vulkan_class, "numMips", "I");
    f_bpp = env->GetFieldID(vulkan_class, "bytesPerPixel", "I");
    f_sem = env->GetFieldID(vulkan_class, "renderSemaphore", "I");
    f_ll = env->GetFieldID(coords_class, "LowerLeftPos", "[F");
    f_lr = env->GetFieldID(coords_class, "LowerRightPos", "[F");
    f_ul = env->GetFieldID(coords_class, "UpperLeftPos", "[F");
    f_ur = env->GetFieldID(coords_class, "UpperRightPos", "[F");
    f_luv = env->GetFieldID(coords_class, "LowerUVs", "[F");
    f_uuv = env->GetFieldID(coords_class, "UpperUVs", "[F");
    f_matrix = env->GetFieldID(coords_class, "TransformMatrix", "[F");
    if (!f_mem || !f_w || !f_h || !f_mips || !f_bpp || !f_sem || !f_ll || !f_lr || !f_ul || !f_ur || !f_luv || !f_uuv || !f_matrix) return false;
    jfieldID vk_id = env->GetStaticFieldID(type_class, "kTypeVulkan", "Lcom/qualcomm/sxrapi/SxrApi$sxrTextureType;");
    jfieldID left_id = env->GetStaticFieldID(eye_class, "kEyeMaskLeft", "Lcom/qualcomm/sxrapi/SxrApi$sxrEyeMask;");
    jfieldID right_id = env->GetStaticFieldID(eye_class, "kEyeMaskRight", "Lcom/qualcomm/sxrapi/SxrApi$sxrEyeMask;");
    if (!vk_id || !left_id || !right_id) return false;
    vulkan_type = env->NewGlobalRef(env->GetStaticObjectField(type_class, vk_id));
    eye_left = env->NewGlobalRef(env->GetStaticObjectField(eye_class, left_id));
    eye_right = env->NewGlobalRef(env->GetStaticObjectField(eye_class, right_id));
    if (env->ExceptionCheck()) { env->ExceptionDescribe(); env->ExceptionClear(); return false; }
    LOGI("runtime SXR classes resolved");
    return true;
}

void set_floats(JNIEnv *env, jobject holder, jfieldID field, std::initializer_list<float> values) {
    jfloatArray array = env->NewFloatArray(jsize(values.size()));
    env->SetFloatArrayRegion(array, 0, jsize(values.size()), values.begin());
    env->SetObjectField(holder, field, array);
    env->DeleteLocalRef(array);
}

// The whole picture of one eye.
jobject make_layer(JNIEnv *env, jobject sample_layer, int eye, const Image &image) {
    jobject outer = env->GetObjectField(sample_layer, f_outer);
    const char *init = "(Lcom/qualcomm/sxrapi/SxrApi;)V";
    jobject layer = env->NewObject(layer_class, env->GetMethodID(layer_class, "<init>", init), outer);
    jobject coords = env->NewObject(coords_class, env->GetMethodID(coords_class, "<init>", init), outer);
    jobject vk = env->NewObject(vulkan_class, env->GetMethodID(vulkan_class, "<init>", init), outer);
    set_floats(env, coords, f_ll, {-1, -1, 0, 1});
    set_floats(env, coords, f_lr, {1, -1, 0, 1});
    set_floats(env, coords, f_ul, {-1, 1, 0, 1});
    set_floats(env, coords, f_ur, {1, 1, 0, 1});
    set_floats(env, coords, f_luv, {0, 0, 1, 0});
    set_floats(env, coords, f_uuv, {0, 1, 1, 1});
    set_floats(env, coords, f_matrix, {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1});
    env->SetIntField(vk, f_w, image.w);
    env->SetIntField(vk, f_h, image.h);
    env->SetIntField(vk, f_mips, 1);
    env->SetIntField(vk, f_bpp, 4);
    env->SetIntField(vk, f_mem, int(image.size));
    env->SetObjectField(layer, f_coords, coords);
    env->SetObjectField(layer, f_vulkan, vk);
    env->SetObjectField(layer, f_type, vulkan_type);
    env->SetObjectField(layer, f_eye, eye == 0 ? eye_left : eye_right);
    env->SetIntField(layer, f_flags, 0);
    jobject global = env->NewGlobalRef(layer);
    for (jobject local : {layer, coords, vk, outer}) env->DeleteLocalRef(local);
    return global;
}

// The frame SXR is about to warp, or -1. The runtime submits the rotation the app rendered with,
// conjugated. Waits a little for its copy: SXR does not.
int submitted_frame(JNIEnv *env, jobject params) {
    jobject head = env->GetObjectField(params, f_head);
    jobject pose = env->GetObjectField(head, f_pose);
    jobject q = env->GetObjectField(pose, f_rotation);
    const float submitted[4] = {env->GetFloatField(q, f_rx), env->GetFloatField(q, f_ry), env->GetFloatField(q, f_rz),
                                -env->GetFloatField(q, f_rw)};
    for (jobject local : {q, pose, head}) env->DeleteLocalRef(local);
    int found = -1, fence = -1;
    {
        std::lock_guard<std::mutex> guard(frame_lock);
        float best = 1e-3f;
        for (int i = 0; i < kUsable && i < frame_count; ++i) {
            int index = int((frame_count - 1 - i) % kEyes);
            float dot = 0, error = 0;
            for (int k = 0; k < 4; ++k) dot += eyes[index].rotation[k] * submitted[k];
            for (int k = 0; k < 4; ++k) error += fabsf(eyes[index].rotation[k] - (dot < 0 ? -submitted[k] : submitted[k]));
            if (error < best) { best = error; found = index; }
        }
        if (found >= 0 && eyes[found].fence >= 0) fence = dup(eyes[found].fence);
    }
    if (found < 0) { unmatched++; return -1; }
    if (fence >= 0) {
        pollfd wait{fence, POLLIN, 0};
        bool done = poll(&wait, 1, 4) > 0;
        close(fence);
        if (!done) { unfinished++; return -1; }
    }
    return found;
}

// Classes and the frame's layout, checked once: the runtime's two eyes in 16 slots, the rest empty.
bool resolve(JNIEnv *env, jobject params) {
    if (fields_ready || fields_failed) return fields_ready;
    jfieldID layers_field = env->GetFieldID(env->GetObjectClass(params), "renderLayers", "[Lcom/qualcomm/sxrapi/SxrApi$sxrRenderLayer;");
    auto layers = layers_field ? (jobjectArray)env->GetObjectField(params, layers_field) : nullptr;
    jobject first = layers && env->GetArrayLength(layers) == 16 ? env->GetObjectArrayElement(layers, 0) : nullptr;
    fields_ready = first && attach_layer_fields(env, params, first);
    if (env->ExceptionCheck()) { env->ExceptionClear(); fields_ready = false; }
    for (int i = 0; i < 16 && fields_ready; ++i) {
        jobject layer = env->GetObjectArrayElement(layers, i);
        fields_ready = layer && (env->GetIntField(layer, f_handle) != 0) == (i < 2);
        if (layer) env->DeleteLocalRef(layer);
    }
    fields_failed = !fields_ready;
    if (fields_failed) LOGE("Unrecognised SXR frame, keeping the runtime's images");
    return fields_ready;
}

void *find_sxr_symbol(const char *name, const char *expected_path);
#include "sxr_camera.inc"

// The fence of the runtime's own copy. SXR shows the frame only once the one on its first layer has passed,
// and closes it; left behind, they use up the process's files within minutes.
void hand_over_fence(JNIEnv *env, jobject from, jobject to) {
    jobject theirs = env->GetObjectField(from, f_vulkan), ours = env->GetObjectField(to, f_vulkan);
    env->SetIntField(ours, f_sem, env->GetIntField(theirs, f_sem));
    for (jobject local : {theirs, ours}) env->DeleteLocalRef(local);
}

// E.g. after the headset was taken off.
void hooked_begin(JNIEnv *env, jclass cls, jobject activity, jobject params) {
    sxr_restarted = true;
    LOGI("SXR starts");
    original_begin(env, cls, activity, params);
}

void hooked_end(JNIEnv *env, jclass cls) {
    camera_ends();
    original_end(env, cls);
}

void hooked_submit(JNIEnv *env, jclass cls, jobject activity, jobject params) {
    submits++;
    if (sxr_restarted.exchange(false))
        for (Eyes &pair : eyes) for (Image &image : pair.eye) image.sxr_fd = -1;
    const bool usable = active.load() && params && resolve(env, params);
    int index = usable ? submitted_frame(env, params) : -1;
    static int last = -1;
    // The runtime's own images are opaque and would hide the room for a moment.
    if (usable && index < 0 && last >= 0 && eyes[last].room) index = last;
    last = index;
    auto layers = index >= 0 ? (jobjectArray)env->GetObjectField(params, f_layers) : nullptr;
    jobject theirs[4] = {};
    if (layers) for (int i = 0; i < 4; ++i) theirs[i] = env->GetObjectArrayElement(layers, i);
    bool replace = theirs[0] && theirs[1] && theirs[2] && theirs[3] && sxr_handle(eyes[index].eye[0]) >= 0 && sxr_handle(eyes[index].eye[1]) >= 0;
    const bool room = camera_shows(replace && eyes[index].room) && make_camera_layers(env, theirs[0]);
    for (int eye = 0; eye < 2 && replace; ++eye) {
        if (!our_layers[eye]) our_layers[eye] = make_layer(env, theirs[0], eye, eyes[0].eye[eye]);
        env->SetIntField(our_layers[eye], f_handle, eyes[index].eye[eye].sxr_fd);
        if (room) env->SetObjectArrayElement(layers, eye, camera_layers[eye]);
        env->SetObjectArrayElement(layers, room ? 2 + eye : eye, our_layers[eye]);
        hand_over_fence(env, theirs[eye], room ? camera_layers[eye] : our_layers[eye]);
    }
    original_submit(env, cls, activity, params);
    if (replace) {
        replaced++;
        if (room) rooms++;
        for (int i = 0; i < 4; ++i) env->SetObjectArrayElement(layers, i, theirs[i]);
    }
    for (jobject local : theirs) if (local) env->DeleteLocalRef(local);
    if (layers) env->DeleteLocalRef(layers);
}

// libsxrapi.so is loaded into the runtime's linker namespace, so dlopen(RTLD_NOLOAD)
// from ours fails. Resolve the exported JNI entry from the file's dynamic symbols
// and the mapping base listed in /proc/self/maps.
void *find_sxr_symbol(const char *name, const char *expected_path) {
    FILE *maps = fopen("/proc/self/maps", "r");
    if (!maps) return nullptr;
    char line[1024], path[768] = {};
    uintptr_t base = 0;
    while (fgets(line, sizeof line, maps)) {
        char *at = strchr(line, '/');
        if (!at || !strstr(at, "/libsxrapi.so")) continue;
        unsigned long start = 0, offset = 0;
        char perms[8] = {};
        if (sscanf(line, "%lx-%*lx %7s %lx", &start, perms, &offset) != 3 || offset != 0) continue;
        base = start;
        snprintf(path, sizeof path, "%s", at);
        path[strcspn(path, "\n")] = 0;
        if (expected_path && strcmp(path, expected_path)) { base = 0; continue; }
        break;
    }
    fclose(maps);
    if (!base) return nullptr;
    FILE *file = fopen(path, "rb");
    if (!file) { LOGE("cannot open %s", path); return nullptr; }
    void *result = nullptr;
    Elf64_Ehdr header;
    if (fread(&header, sizeof header, 1, file) == 1 && header.e_shentsize == sizeof(Elf64_Shdr)) {
        Elf64_Shdr *sections = new Elf64_Shdr[header.e_shnum];
        fseek(file, long(header.e_shoff), SEEK_SET);
        if (fread(sections, sizeof(Elf64_Shdr), header.e_shnum, file) == header.e_shnum) {
            for (int i = 0; i < header.e_shnum && !result; ++i) {
                if (sections[i].sh_type != SHT_DYNSYM) continue;
                const Elf64_Shdr &strings = sections[sections[i].sh_link];
                char *names = new char[strings.sh_size];
                fseek(file, long(strings.sh_offset), SEEK_SET);
                size_t got = fread(names, 1, strings.sh_size, file);
                size_t count = sections[i].sh_size / sizeof(Elf64_Sym);
                Elf64_Sym *symbols = new Elf64_Sym[count];
                fseek(file, long(sections[i].sh_offset), SEEK_SET);
                if (got == strings.sh_size && fread(symbols, sizeof(Elf64_Sym), count, file) == count) {
                    for (size_t s = 0; s < count; ++s) {
                        if (symbols[s].st_name < strings.sh_size && symbols[s].st_value &&
                            strcmp(names + symbols[s].st_name, name) == 0) {
                            result = (void *)(base + symbols[s].st_value);
                            break;
                        }
                    }
                }
                delete[] symbols;
                delete[] names;
            }
        }
        delete[] sections;
    }
    fclose(file);
    LOGI("libsxrapi %s base=%p %s=%p", path, (void *)base, name, result);
    return result;
}

// Godot's GL state, put back when this goes out of scope.
struct GlState {
    GLint fbo, read_fbo, program, vao, active, external, array, tex2d, sampler, viewport[4];
    GLboolean blend, depth, scissor, cull, stencil, mask[4];
    GlState() {
        glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fbo);
        glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &read_fbo);
        glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &vao);
        glGetIntegerv(GL_ACTIVE_TEXTURE, &active);
        glGetIntegerv(GL_VIEWPORT, viewport);
        glActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &external);
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &tex2d);
        glGetIntegerv(GL_TEXTURE_BINDING_2D_ARRAY, &array);
        glGetIntegerv(GL_SAMPLER_BINDING, &sampler);
        blend = glIsEnabled(GL_BLEND);
        depth = glIsEnabled(GL_DEPTH_TEST);
        scissor = glIsEnabled(GL_SCISSOR_TEST);
        cull = glIsEnabled(GL_CULL_FACE);
        stencil = glIsEnabled(GL_STENCIL_TEST);
        glGetBooleanv(GL_COLOR_WRITEMASK, mask);
        glDisable(GL_BLEND);
        glDisable(GL_DEPTH_TEST);
        glDisable(GL_SCISSOR_TEST);
        glDisable(GL_CULL_FACE);
        glDisable(GL_STENCIL_TEST);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    }
    ~GlState() {
        glBindTexture(GL_TEXTURE_EXTERNAL_OES, GLuint(external));
        glBindTexture(GL_TEXTURE_2D, GLuint(tex2d));
        glBindTexture(GL_TEXTURE_2D_ARRAY, GLuint(array));
        glBindSampler(0, GLuint(sampler));
        glActiveTexture(GLenum(active));
        glBindVertexArray(GLuint(vao));
        glUseProgram(GLuint(program));
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, GLuint(fbo));
        glBindFramebuffer(GL_READ_FRAMEBUFFER, GLuint(read_fbo));
        glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        if (blend) glEnable(GL_BLEND);
        if (depth) glEnable(GL_DEPTH_TEST);
        if (scissor) glEnable(GL_SCISSOR_TEST);
        if (cull) glEnable(GL_CULL_FACE);
        if (stencil) glEnable(GL_STENCIL_TEST);
        glColorMask(mask[0], mask[1], mask[2], mask[3]);
    }
};

bool create_eyes(GLuint texture) {
    GLint w = 0, h = 0;
    glBindTexture(GL_TEXTURE_2D_ARRAY, texture);
    glGetTexLevelParameteriv(GL_TEXTURE_2D_ARRAY, 0, GL_TEXTURE_WIDTH, &w);
    glGetTexLevelParameteriv(GL_TEXTURE_2D_ARRAY, 0, GL_TEXTURE_HEIGHT, &h);
    if (w <= 0 || h <= 0 || !create_vulkan()) return false;
    glCreateMemoryObjects = (PFNGLCREATEMEMORYOBJECTSEXTPROC)eglGetProcAddress("glCreateMemoryObjectsEXT");
    glImportMemoryFd = (PFNGLIMPORTMEMORYFDEXTPROC)eglGetProcAddress("glImportMemoryFdEXT");
    glTexStorageMem2D = (PFNGLTEXSTORAGEMEM2DEXTPROC)eglGetProcAddress("glTexStorageMem2DEXT");
    glMemoryObjectParameteriv = (PFNGLMEMORYOBJECTPARAMETERIVEXTPROC)eglGetProcAddress("glMemoryObjectParameterivEXT");
    if (!glCreateMemoryObjects || !glImportMemoryFd || !glTexStorageMem2D) { LOGE("GL memory objects missing"); return false; }
    for (Eyes &pair : eyes)
        for (Image &image : pair.eye)
            if (!create_image(image, w, h) || !import_image(image)) return false;
    const char *vs = "#version 300 es\n"
                     "out vec2 uv;\n"
                     "void main(){ uv = vec2(float((gl_VertexID<<1)&2), float(gl_VertexID&2));\n"
                     " gl_Position = vec4(uv*2.0-1.0,0.0,1.0); }\n";
    const char *fs = "#version 300 es\n"
                     "precision highp float; precision highp sampler2DArray;\n"
                     "uniform sampler2DArray eyes; uniform float layer; uniform bool room; in vec2 uv; out vec4 color;\n"
                     // SXR takes linear light and encodes it for the panel.
                     "vec3 linear(vec3 c){ return mix(c/12.92, pow((c+0.055)/1.055, vec3(2.4)), step(0.04045, c)); }\n"
                     "void main(){ vec4 t = texture(eyes, vec3(uv, layer));\n"
                     " vec3 c = linear(t.rgb);\n"
                     " float a = room ? t.a : 1.0;\n"
                     // Godot blends premultiplied on encoded colours; SXR blends straight alpha in linear light,
                     // where the same alpha lets more through. Take the alpha that looks as Godot would over
                     // both a black and a white room.
                     " if (a < 1.0) {\n"
                     "  a = 1.0 - dot(linear(min(t.rgb + 1.0 - a, vec3(1.0))) - c, vec3(0.2126, 0.7152, 0.0722));\n"
                     "  c = a > 0.0 ? min(c/a, vec3(1.0)) : vec3(0.0);\n"
                     " }\n"
                     " color = vec4(c, a); }\n";
    eye_program = glCreateProgram();
    glAttachShader(eye_program, compile(GL_VERTEX_SHADER, vs));
    glAttachShader(eye_program, compile(GL_FRAGMENT_SHADER, fs));
    glLinkProgram(eye_program);
    GLint linked = 0;
    glGetProgramiv(eye_program, GL_LINK_STATUS, &linked);
    if (!linked) { LOGE("eye program link failed"); return false; }
    glGenVertexArrays(1, &vao);
    // Read the stored bytes, whatever colour space the swapchain declares.
    glGenSamplers(1, &eye_sampler);
    glSamplerParameteri(eye_sampler, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glSamplerParameteri(eye_sampler, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glSamplerParameteri(eye_sampler, GL_TEXTURE_SRGB_DECODE_EXT, GL_SKIP_DECODE_EXT);
    LOGI("eye images %dx%d error=0x%x", w, h, glGetError());
    return true;
}

// Copies the eye images Godot just drew, rendered for this head rotation. room: what they leave transparent shows it.
void copy_eyes(GLuint texture, const float rotation[4], bool room) {
    int index = int(frame_count % kEyes); // only this thread counts
    Eyes &pair = eyes[index];
    glUseProgram(eye_program);
    glBindVertexArray(vao);
    glBindTexture(GL_TEXTURE_2D_ARRAY, texture);
    glBindSampler(0, eye_sampler);
    glUniform1i(glGetUniformLocation(eye_program, "room"), room);
    for (int eye = 0; eye < 2; ++eye) {
        glBindFramebuffer(GL_FRAMEBUFFER, pair.eye[eye].fbo);
        GLenum whole = GL_COLOR_ATTACHMENT0;
        glInvalidateFramebuffer(GL_FRAMEBUFFER, 1, &whole);
        glViewport(0, 0, pair.eye[eye].w, pair.eye[eye].h);
        glUniform1f(glGetUniformLocation(eye_program, "layer"), float(eye));
        glDrawArrays(GL_TRIANGLES, 0, 3);
    }
    static auto create_sync = (PFNEGLCREATESYNCKHRPROC)eglGetProcAddress("eglCreateSyncKHR");
    static auto destroy_sync = (PFNEGLDESTROYSYNCKHRPROC)eglGetProcAddress("eglDestroySyncKHR");
    static auto dup_fence = (PFNEGLDUPNATIVEFENCEFDANDROIDPROC)eglGetProcAddress("eglDupNativeFenceFDANDROID");
    EGLDisplay display = eglGetCurrentDisplay();
    EGLSyncKHR sync = create_sync(display, EGL_SYNC_NATIVE_FENCE_ANDROID, nullptr);
    glFlush();
    int fence = sync == EGL_NO_SYNC_KHR ? -1 : dup_fence(display, sync);
    if (sync != EGL_NO_SYNC_KHR) destroy_sync(display, sync);
    std::lock_guard<std::mutex> guard(frame_lock);
    if (pair.fence >= 0) close(pair.fence);
    pair.fence = fence;
    memcpy(pair.rotation, rotation, sizeof pair.rotation);
    pair.room = room;
    frame_count++;
}

} // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_QiyuSxr_install(JNIEnv *env, jclass, jclass sdk, jstring library_path) {
    if (original_submit) return true;
    const char *path = env->GetStringUTFChars(library_path, nullptr);
    if (!path) return false;
    auto entry = find_sxr_symbol("Java_com_qualcomm_sxrapi_SxrApi_sxrSubmitFrame", path);
    auto begin = find_sxr_symbol("Java_com_qualcomm_sxrapi_SxrApi_sxrBeginXr", path);
    auto end = find_sxr_symbol("Java_com_qualcomm_sxrapi_SxrApi_sxrEndXr", path);
    if (entry && begin && end) find_camera(path);
    env->ReleaseStringUTFChars(library_path, path);
    const unsigned char expected[] = {0xff,0x43,0x04,0xd1,0xfc,0x6f,0x0b,0xa9,0xfa,0x67,0x0c,0xa9,0xf8,0x5f,0x0d,0xa9};
    if (!entry || !begin || !end || memcmp(entry, expected, sizeof expected)) { LOGE("SXR owner or entry mismatch"); return false; }
    original_submit = reinterpret_cast<SubmitFn>(entry);
    original_begin = reinterpret_cast<SubmitFn>(begin);
    original_end = reinterpret_cast<decltype(original_end)>(end);
    JNINativeMethod methods[] = {
        {const_cast<char *>("sxrBeginXr"),
         const_cast<char *>("(Landroid/app/Activity;Lcom/qualcomm/sxrapi/SxrApi$sxrBeginParams;)V"),
         reinterpret_cast<void *>(hooked_begin)},
        {const_cast<char *>("sxrEndXr"), const_cast<char *>("()V"), reinterpret_cast<void *>(hooked_end)},
        {const_cast<char *>("sxrSubmitFrame"),
         const_cast<char *>("(Landroid/app/Activity;Lcom/qualcomm/sxrapi/SxrApi$sxrFrameParams;)V"),
         reinterpret_cast<void *>(hooked_submit)}};
    if (env->RegisterNatives(sdk, methods, 3) != JNI_OK) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        original_submit = nullptr;
        return false;
    }
    LOGI("player SXR registered");
    return true;
}

// On Godot's GL thread after each frame. False: the runtime keeps showing its own images.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_QiyuSxr_frame(JNIEnv *env, jclass, jint texture, jfloatArray head, jboolean room, jboolean color) {
    const jsize head_length = head ? env->GetArrayLength(head) : 0;
    if (!original_submit || gl_failed || !texture || (head_length != 4 && head_length != 12)) return false;
    EGLContext current = eglGetCurrentContext();
    if (current == EGL_NO_CONTEXT || (owner_context != EGL_NO_CONTEXT && owner_context != current)) return false;
    GlState restore;
    if (!gl_ready) {
        owner_context = current;
        gl_ready = create_eyes(GLuint(texture));
        gl_failed = !gl_ready;
        if (gl_failed) return false;
    }
    color_wanted = color;
    float rotation[4];
    env->GetFloatArrayRegion(head, 0, 4, rotation);
    if (head_length == 12) {
        float projection[8];
        env->GetFloatArrayRegion(head, 4, 8, projection);
        set_eye_projection(projection);
    }
    copy_eyes(GLuint(texture), rotation, room);
    active = true;
    if (frame_count % 720 == 0)
        LOGI("frames=%ld submits=%ld replaced=%ld unmatched=%ld unfinished=%ld rooms=%ld", frame_count, submits.exchange(0),
             replaced.exchange(0), unmatched.exchange(0), unfinished.exchange(0), rooms.exchange(0));
    return true;
}

extern "C" JNIEXPORT void JNICALL
Java_org_vrpassthroughplayer_plugin_QiyuSxr_stop(JNIEnv *, jclass) { active = false; }

// For good: the cameras gave no picture.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_vrpassthroughplayer_plugin_QiyuSxr_roomFailed(JNIEnv *, jclass) { return camera_failed; }
