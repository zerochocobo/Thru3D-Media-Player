// Kept in the layer extension's translation unit to reuse its Godot ABI and input helpers.
namespace yvr {
bool active = false;
bool controller_extension = false;
GDExtensionInterfaceGetProcAddress get_proc = nullptr;

constexpr IoPath inputs[] = {
    {nullptr, "input/grip/pose", kPose}, {nullptr, "input/aim/pose", kPose},
    {nullptr, "input/trigger/value", kFloat}, {nullptr, "input/thumbstick", kVector2},
    {nullptr, "input/squeeze/click", kBool}, {nullptr, "input/thumbstick/click", kBool},
    {"left", "input/x/click", kBool}, {"right", "input/a/click", kBool},
    {"left", "input/y/click", kBool}, {"right", "input/b/click", kBool},
    {"left", "input/menu/click", kBool},
};

void register_inputs(GDExtensionObjectPtr metadata) {
    // Older DreamOS accepts its profiles even when the optional extension is not advertised.
    register_controller_profile(metadata, "YVR legacy controller", "/interaction_profiles/yvr/touch_controller_yvr", "", inputs);
    register_controller_profile(metadata, "YVR controller", "/interaction_profiles/yvr/touch_controller", "", inputs);
}

void request_extensions(GDExtensionTypePtr result) {
    request(result, "XR_YVR_controller_interaction", &controller_extension);
}

void initialize() {
#ifdef THRU3D_YVR_PROBE
    active = true; // The standalone probe already has its own project settings.
#elif defined(__ANDROID__)
    const char* selection = std::getenv("THRU3D_YVR_OPENXR");
    if (!selection) return;
    if (std::strcmp(selection, "sdk") == 0) {
        // Verify the Java preload is visible under the very SONAME Godot opens at SERVERS.
        void* lib = dlopen("libopenxr_loader.so", RTLD_NOW | RTLD_NOLOAD);
        Dl_info info{};
        void* symbol = lib ? dlsym(lib, "xrGetInstanceProcAddr") : nullptr;
        const char* base = symbol && dladdr(symbol, &info) && info.dli_fname ? std::strrchr(info.dli_fname, '/') : nullptr;
        const bool matched = base && std::strcmp(base + 1, "libthru3d_yvr_openxr.so") == 0;
        if (lib) dlclose(lib);
        if (!matched) __android_log_print(ANDROID_LOG_WARN, "Thru3D", "YVR loader not visible in engine namespace");
    } else if (std::strcmp(selection, "system") != 0) {
        return;
    }
    Name owner = name("ProjectSettings");
    Name method = name("set_setting");
    const auto singleton = reinterpret_cast<GDExtensionInterfaceGlobalGetSingleton>(get_proc("global_get_singleton"));
    const auto settings = singleton ? singleton(&owner) : nullptr;
    const auto setter = method_bind(&owner, &method, 402577236);
    if (!settings || !setter) return;
    auto set_string = [&](const char* key, const char* value) {
        Texts strings;
        auto path = strings.add(key);
        Text text{};
        string_new(&text, value);
        Value variant{};
        variant_from_type(GDEXTENSION_VARIANT_TYPE_STRING)(&variant, &text);
        GDExtensionConstTypePtr args[] = {path, &variant};
        ptrcall(setter, settings, args, nullptr);
        variant_destroy(&variant);
        destructor(GDEXTENSION_VARIANT_TYPE_STRING)(&text);
    };
    set_string("xr/openxr/target_api_version", "1.0.0");
    set_string("xr/openxr/default_action_map", "res://addons/quest_player/bin/yvr_input.tres");
    active = true;
#endif
}
} // namespace yvr
