// A minimal GDExtension (plain C interface, no godot-cpp) that asks Godot's OpenXR instance for the
// layer extensions neither Godot nor the vendors plugin requests. Extensions are only enabled when the
// instance is created, at the SERVERS level: the wrapper registers itself at CORE, before that.
// Desktop editors load the same entry as an empty stub (no OpenXR runtime, nothing to request).
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#ifdef __ANDROID__
#include <ctime>
#include <android/log.h>
#include <dlfcn.h>
#include <sys/system_properties.h>
#include <unistd.h>
#endif
#include "gdextension_interface.h"
#include "layer_extensions.h"
#ifdef __ANDROID__
#include "../gaussian/gd_binding.h"
#endif

#ifdef _WIN32
#define THRU3D_EXPORT __declspec(dllexport)
#else
#define THRU3D_EXPORT __attribute__((visibility("default")))
#endif

namespace {

// Opaque engine values (64-bit builds): StringName/String 8 bytes, Variant 24.
struct Name { uint8_t data[8]; };
struct Text { uint8_t data[8]; };
struct Value { uint8_t data[24]; };

constexpr const char* kColorScaleBias = "XR_KHR_composition_layer_color_scale_bias";
// Undocumented; the community Monado runtime for iQIYI QIYU (A091, "Monado: QIYIVR") offers it beside
// ALPHA_BLEND, which alone composites over black. The ALVR-OpenXR fork enables it and then only
// switches to ALPHA_BLEND for passthrough; Thru3D already does the switch.
constexpr const char* kQiyuPassthrough = "XR_QIYU_passthrough";
// The runtime's own hand ray and pinch. On PICO the project setting that makes Godot request it stays
// off (controllers lost their poses with it on PICO 4 / 4 Pro / 4 Ultra), so it is requested here for
// one launch at a time: Godot registers the profile's metadata regardless and accepts its bindings
// once the extension is among the enabled ones (OpenXRAPI::is_top_level_path_supported).
constexpr const char* kHandInteraction = "XR_EXT_hand_interaction";
constexpr const char* kHandTrialRequest = "hand_trial_request";
// Two minutes: on PICO OS 6 the restart once only exited and the user reopened the app by hand (26 s).
constexpr long long kHandTrialValidMs = 120000;
// Gaze and pinch (gaze_pinch.gd) on PICO OS 6 (Space Pro): always requested there, with the runtime's
// hand interaction for its own pinch; Godot enables each only if the runtime offers it. Those launches
// are never hand trials. `adb shell setprop debug.vrpp.gaze 1` requests them anywhere, `0` nowhere.
constexpr const char* kEyeGaze = "XR_EXT_eye_gaze_interaction";
constexpr const char* kMouse = "XR_ANDROID_mouse_interaction";
constexpr const char* kMouseProfile = "/interaction_profiles/android/mouse_interaction_android";
constexpr int kPicoOs6Api = 36;
// OpenXRExtensionWrapper.register_extension_wrapper() in Godot 4.7's extension API.
constexpr GDExtensionInt kRegisterHash = 3218959716;
// OpenXRInteractionProfileMetadata.register_interaction_profile() and register_io_path() (4.7).
constexpr GDExtensionInt kRegisterProfileHash = 254767734;
constexpr GDExtensionInt kRegisterIoPathHash = 3443511926;

// The QIYU runtime binds its controllers only through its own profile; offered nothing else it falls
// back to khr/simple_controller (trigger only, user logs 2026-11-18). Godot suggests the action map
// before any script runs, so the profile's metadata has to come from this wrapper; the action map
// lists it with the Touch bindings. Subpaths are those oxr_verify_qiyu_touch_controller_subpath
// accepts (libmonado-service.so, QIYIVR 21.0.0); requiring the extension keeps other runtimes away.
constexpr const char* kQiyuProfile = "/interaction_profiles/qiyu/touch_controller";
enum IoType : int64_t { kBool = 0, kFloat = 1, kVector2 = 2, kPose = 3, kHaptic = 4 };
struct IoPath { const char* hand; const char* sub; IoType type; };
constexpr IoPath kMouseIoPaths[] = {
    {nullptr, "input/aim/pose", kPose}, {nullptr, "input/select/click", kBool},
    {nullptr, "input/secondary_android/click", kBool}, {nullptr, "input/tertiary_android/click", kBool},
    {nullptr, "input/scroll_android/value", kVector2},
};
constexpr IoPath kQiyuIoPaths[] = {
    {"left", "input/x/click", kBool}, {"left", "input/x/touch", kBool},
    {"left", "input/y/click", kBool}, {"left", "input/y/touch", kBool},
    {"left", "input/menu/click", kBool},
    {"right", "input/a/click", kBool}, {"right", "input/a/touch", kBool},
    {"right", "input/b/click", kBool}, {"right", "input/b/touch", kBool},
    {"right", "input/system/click", kBool},
    {nullptr, "input/squeeze/value", kFloat}, {nullptr, "input/trigger/value", kFloat},
    {nullptr, "input/trigger/touch", kBool}, {nullptr, "input/thumbstick", kVector2},
    {nullptr, "input/thumbstick/click", kBool}, {nullptr, "input/thumbstick/touch", kBool},
    {nullptr, "input/thumbrest/touch", kBool}, {nullptr, "input/grip/pose", kPose},
    {nullptr, "input/aim/pose", kPose}, {nullptr, "output/haptic", kHaptic},
};
// Written by Godot when it creates the instance.
bool color_scale_bias = false;
bool qiyu_passthrough = false;
bool hand_interaction = false;
// This launch consumed a hand trial request (see consume_hand_trial).
bool hand_trial = false;
bool eye_gaze = false;
bool mouse_interaction = false;
bool camera_image = false;
bool ext_future = false;
// This launch asks for eye gaze (see gaze_requested).
bool gaze = false;

GDExtensionClassLibraryPtr library = nullptr;
GDExtensionInterfaceStringNameNewWithLatin1Chars string_name_new = nullptr;
GDExtensionInterfaceStringNewWithUtf8Chars string_new = nullptr;
GDExtensionInterfaceGetVariantFromTypeConstructor variant_from_type = nullptr;
GDExtensionInterfaceVariantNewCopy variant_copy = nullptr;
GDExtensionInterfaceVariantDestroy variant_destroy = nullptr;
GDExtensionInterfaceVariantGetPtrDestructor destructor = nullptr;
GDExtensionInterfaceDictionaryOperatorIndex dictionary_index = nullptr;
GDExtensionInterfaceClassdbConstructObject2 construct_object = nullptr;
GDExtensionInterfaceObjectSetInstance set_instance = nullptr;
GDExtensionInterfaceClassdbGetMethodBind method_bind = nullptr;
GDExtensionInterfaceObjectMethodBindPtrcall ptrcall = nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClass4 register_class = nullptr;

Name class_name{};
Name parent_name{};
Name requested_name{};
Name metadata_name{};
Name session_destroyed_name{};
Name stopping_name{};
int instance_tag = 0; // the extension instance: the class keeps no per-object state

Name name(const char* text) {
    Name result{};
    string_name_new(&result, text, true);
    return result;
}

GDExtensionObjectPtr create_instance(void*, GDExtensionBool) {
    GDExtensionObjectPtr object = construct_object(&parent_name);
    set_instance(object, &class_name, &instance_tag);
    return object;
}

void free_instance(void*, GDExtensionClassInstancePtr) {}

void* virtual_data(void*, GDExtensionConstStringNamePtr method, uint32_t) {
    // StringNames are interned: the same text shares one pointer.
    if (std::memcmp(method, &requested_name, sizeof(Name)) == 0) return &requested_name;
    if (std::memcmp(method, &metadata_name, sizeof(Name)) == 0) return &metadata_name;
    if (std::memcmp(method, &session_destroyed_name, sizeof(Name)) == 0) return &session_destroyed_name;
    if (std::memcmp(method, &stopping_name, sizeof(Name)) == 0) return &stopping_name;
    return nullptr;
}

void request(GDExtensionTypePtr result, const char* extension, bool* enabled) {
    Text text{};
    string_new(&text, extension);
    Value key{};
    variant_from_type(GDEXTENSION_VARIANT_TYPE_STRING)(&key, &text);
    destructor(GDEXTENSION_VARIANT_TYPE_STRING)(&text);
    int64_t address = static_cast<int64_t>(reinterpret_cast<uintptr_t>(enabled));
    Value pointer{};
    variant_from_type(GDEXTENSION_VARIANT_TYPE_INT)(&pointer, &address);
    GDExtensionVariantPtr slot = dictionary_index(result, &key);
    variant_destroy(slot);
    variant_copy(slot, &pointer);
    variant_destroy(&pointer);
    variant_destroy(&key);
}

struct Texts {
    Text values[5]{};
    int count = 0;
    GDExtensionConstTypePtr add(const char* text) {
        string_new(&values[count], text);
        return &values[count++];
    }
    ~Texts() { for (int i = 0; i < count; ++i) destructor(GDEXTENSION_VARIANT_TYPE_STRING)(&values[i]); }
};

template <size_t Count>
void register_controller_profile(GDExtensionObjectPtr metadata, const char* display_name,
        const char* profile, const char* extension, const IoPath (&paths)[Count], const char* single_path = nullptr) {
    Name owner = name("OpenXRInteractionProfileMetadata");
    Name profile_method = name("register_interaction_profile");
    Name io_method = name("register_io_path");
    GDExtensionMethodBindPtr profile_bind = method_bind(&owner, &profile_method, kRegisterProfileHash);
    GDExtensionMethodBindPtr io_bind = method_bind(&owner, &io_method, kRegisterIoPathHash);
    if (!metadata || !profile_bind || !io_bind) return;
    if (single_path) {
        Name top_method = name("register_top_level_path");
        GDExtensionMethodBindPtr top_bind = method_bind(&owner, &top_method, kRegisterProfileHash);
        if (!top_bind) return;
        Texts texts;
        GDExtensionConstTypePtr args[] = {texts.add(display_name), texts.add(single_path), texts.add(extension)};
        ptrcall(top_bind, metadata, args, nullptr);
    }
    {
        Texts texts;
        GDExtensionConstTypePtr args[] = {texts.add(display_name), texts.add(profile), texts.add(extension)};
        ptrcall(profile_bind, metadata, args, nullptr);
    }
    for (const char* hand : {"left", "right"}) {
        const std::string top = single_path ? single_path : std::string("/user/hand/") + hand;
        for (const IoPath& io : paths) {
            if (io.hand && std::strcmp(io.hand, hand) != 0) continue;
            const std::string path = top + "/" + io.sub;
            Texts texts;
            int64_t type = io.type;
            GDExtensionConstTypePtr args[] = {texts.add(profile), texts.add(io.sub), texts.add(top.c_str()),
                texts.add(path.c_str()), texts.add(extension), &type};
            ptrcall(io_bind, metadata, args, nullptr);
        }
        if (single_path) break;
    }
}

// The app's files directory, which the native side cannot ask Android for: false when unknown.
bool files_path(const char* file, char* path, size_t size) {
#ifdef __ANDROID__
    char package[200] = {};
    FILE* cmdline = std::fopen("/proc/self/cmdline", "re");
    if (!cmdline) return false;
    const size_t length = std::fread(package, 1, sizeof(package) - 1, cmdline);
    std::fclose(cmdline);
    if (length == 0 || package[0] == 0 || std::strpbrk(package, ":/")) return false;
    std::snprintf(path, size, "/data/user/%u/%s/files/%s", static_cast<unsigned>(getuid() / 100000u), package, file);
    return true;
#else
    (void)file; (void)path; (void)size;
    return false;
#endif
}

// The request is a file the player writes right before it restarts itself (HandTrial.kt): the
// boot-clock milliseconds of that moment. It is removed before anything is enabled, and one that
// cannot be removed, is stale or unreadable is never honoured: every other launch is a normal one.
bool consume_hand_trial() {
#ifdef __ANDROID__
    char path[320];
    if (!files_path(kHandTrialRequest, path, sizeof(path))) return false;
    FILE* file = std::fopen(path, "re");
    if (!file) return false;
    long long written = -1;
    const bool parsed = std::fscanf(file, "%lld", &written) == 1;
    std::fclose(file);
    if (unlink(path) != 0) return false;
    timespec now{};
    if (!parsed || written < 0 || clock_gettime(CLOCK_BOOTTIME, &now) != 0) return false;
    const long long age = now.tv_sec * 1000LL + now.tv_nsec / 1000000LL - written;
    return age >= 0 && age <= kHandTrialValidMs;
#else
    return false;
#endif
}

#ifdef __ANDROID__
std::string property(const char* name) {
    char value[PROP_VALUE_MAX] = {};
    __system_property_get(name, value);
    std::string result(value);
    for (char& c : result) if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    return result;
}
#endif

bool pico_device() {
#ifdef __ANDROID__
    return property("ro.product.manufacturer").find("pico") != std::string::npos
        || property("ro.product.brand").find("pico") != std::string::npos;
#else
    return false;
#endif
}

bool gaze_requested() {
#ifdef __ANDROID__
    const std::string forced = property("debug.vrpp.gaze");
    if (forced == "1") return true;
    if (forced == "0") return false;
    return pico_device() && std::atoi(property("ro.build.version.sdk").c_str()) >= kPicoOs6Api;
#else
    return false;
#endif
}

#include "yvr_openxr.inc"

// _get_requested_extensions(xr_version) -> Dictionary {name: pointer to the bool Godot sets}.
// All optional: Godot enables only those the runtime offers.
// _on_register_metadata(metadata): Object arguments arrive as pointers to the object pointer.
void call_virtual(GDExtensionClassInstancePtr, GDExtensionConstStringNamePtr, void* method, const GDExtensionConstTypePtr* args, GDExtensionTypePtr result) {
#ifdef __ANDROID__
    if (method == &session_destroyed_name || method == &stopping_name) {
        thru3d_camera_shutdown(method == &session_destroyed_name);
        return;
    }
#endif
    if (method == &metadata_name) {
        const auto metadata = *static_cast<const GDExtensionObjectPtr*>(args[0]);
        if (yvr::active) {
            yvr::register_inputs(metadata);
        }
        register_controller_profile(metadata, "QIYU touch controller", kQiyuProfile, kQiyuPassthrough, kQiyuIoPaths);
        register_controller_profile(metadata, "Android mouse", kMouseProfile, kMouse, kMouseIoPaths, "/user/mouse");
        return;
    }
    if (yvr::active) {
        yvr::request_extensions(result);
        return;
    }
    request(result, kColorScaleBias, &color_scale_bias);
    request(result, kQiyuPassthrough, &qiyu_passthrough);
    if (hand_trial || gaze) request(result, kHandInteraction, &hand_interaction);
    if (gaze) request(result, kEyeGaze, &eye_gaze);
    // Independent of gaze and OS version. Older runtimes can omit this optional profile.
    if (pico_device()) {
        request(result, kMouse, &mouse_interaction);
        request(result, "XR_EXT_future", &ext_future);
        request(result, "XR_PICO_camera_image", &camera_image);
    }
}

void initialize(void*, GDExtensionInitializationLevel level) {
#ifndef __ANDROID__
    (void)level;
    return;
#else
    if (level == GDEXTENSION_INITIALIZATION_SCENE) thru::gs::register_model(yvr::get_proc, library);
#endif
    if (level != GDEXTENSION_INITIALIZATION_CORE) return;
    yvr::initialize();
    if (!yvr::active) {
        const bool trial = consume_hand_trial();
        gaze = gaze_requested();
        hand_trial = trial && !gaze;
    }
    class_name = name("Thru3DLayerExtensions");
    parent_name = name("OpenXRExtensionWrapper");
    requested_name = name("_get_requested_extensions");
    metadata_name = name("_on_register_metadata");
    session_destroyed_name = name("_on_session_destroyed");
    stopping_name = name("_on_state_stopping");
    GDExtensionClassCreationInfo4 info{};
    info.is_exposed = false;
    info.create_instance_func = create_instance;
    info.free_instance_func = free_instance;
    info.get_virtual_call_data_func = virtual_data;
    info.call_virtual_with_data_func = call_virtual;
    register_class(library, &class_name, &parent_name, &info);
    // One wrapper for the application's lifetime; OpenXR keeps its pointer.
    GDExtensionObjectPtr wrapper = construct_object(&class_name);
    Name method = name("register_extension_wrapper");
    GDExtensionMethodBindPtr bind = method_bind(&parent_name, &method, kRegisterHash);
    if (wrapper && bind) ptrcall(bind, wrapper, nullptr, nullptr);
}

void deinitialize(void*, GDExtensionInitializationLevel level) {
#ifdef __ANDROID__
    if (level == GDEXTENSION_INITIALIZATION_SCENE) thru::gs::unregister_model();
#else
    (void)level;
#endif
}

template <typename T>
bool load(GDExtensionInterfaceGetProcAddress get, T& function, const char* symbol) {
    function = reinterpret_cast<T>(get(symbol));
    return function != nullptr;
}

} // namespace

bool thru3d_color_scale_bias_enabled() { return color_scale_bias; }
bool thru3d_camera_enabled() { return camera_image; }
bool thru3d_future_enabled() { return ext_future; }
bool thru3d_qiyu_passthrough_enabled() { return qiyu_passthrough; }
int thru3d_hand_trial_state() { return hand_trial ? (hand_interaction ? 2 : 1) : 0; }
int thru3d_gaze_state() { return gaze ? (eye_gaze ? 2 : 1) | (hand_interaction ? 4 : 0) : 0; }

extern "C" THRU3D_EXPORT GDExtensionBool thru3d_layer_extensions_init(GDExtensionInterfaceGetProcAddress get,
        GDExtensionClassLibraryPtr p_library, GDExtensionInitialization* initialization) {
    library = p_library;
    yvr::get_proc = get;
    const bool loaded = load(get, string_name_new, "string_name_new_with_latin1_chars")
        && load(get, string_new, "string_new_with_utf8_chars")
        && load(get, variant_from_type, "get_variant_from_type_constructor")
        && load(get, variant_copy, "variant_new_copy")
        && load(get, variant_destroy, "variant_destroy")
        && load(get, destructor, "variant_get_ptr_destructor")
        && load(get, dictionary_index, "dictionary_operator_index")
        && load(get, construct_object, "classdb_construct_object2")
        && load(get, set_instance, "object_set_instance")
        && load(get, method_bind, "classdb_get_method_bind")
        && load(get, ptrcall, "object_method_bind_ptrcall")
        && load(get, register_class, "classdb_register_extension_class4");
    if (!loaded) return false;
    initialization->minimum_initialization_level = GDEXTENSION_INITIALIZATION_CORE;
    initialization->initialize = initialize;
    initialization->deinitialize = deinitialize;
    initialization->userdata = nullptr;
    return true;
}
