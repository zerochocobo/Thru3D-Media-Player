extends RefCounted
## iQIYI's QIYU factory runtime (Monado "QIYIVR") binds its controllers only through its own
## /interaction_profiles/qiyu/touch_controller; offered nothing else it falls back to
## khr/simple_controller, so the trigger ray works but sticks and grips never report (user logs
## 2026-11-18). Godot suggests the action map at module start, before any script, so the profile is
## listed in openxr_action_map.tres and its metadata registered by native/xr-layer/layer_extensions.cpp.

const PlatformMethods := preload("res://scripts/platform_methods.gd")

## The instance runs on the QIYU factory runtime (it enabled XR_QIYU_passthrough).
static var runtime := false
## QIYU headsets on the community Monado "Lenovo VR700" runtime instead (Dream Pro iQIYI-A7-P / A7-B,
## memory variants; 2026-11-30 reports): no XR_QIYU_passthrough, so not [runtime],
## and only the QIYU policies proven there follow this flag. Set from the OpenXR system name.
static var vr700 := false
## The eye images go to Qualcomm SXR as drawn this run (qiyu_sxr.gd): composition layers would not show.
static var sharp := false
## The VR700 runtime's SXR is the one that works with; on unless the user turned it off, or it crashed.
static var sharp_supported := false
const SHARP_KEY := "qiyu_sharp"
static func sharp_wanted(settings: ConfigFile) -> bool: return bool(settings.get_value("video", SHARP_KEY, true))
## Any QIYU headset, on either runtime. The scene scale never drops there: sharp display warped with
## the head when it did (VR700 user, confirmed 2026-12-20), and the user wants it off on all of them.
static func fixed_eye_buffer() -> bool: return runtime or vr700 or sharp
static func vr700_runtime(system_name: String) -> bool: return system_name.to_lower().contains("vr700")
## QIYU draws menus in the eye buffer and decodes its washed-out pictures (pages, video, photos,
## AirPlay); both always on since the user feedback of 2026-11-19, so no longer settings.
static var page_decode := true
## Decoded pictures may first be lifted by this exponent on their encoded values (black and white stay
## put). The decode alone left video dark for one QIYU tester (2026-11-23), and a QIYU streaming client
## (moonproX, ALVR on the QiYu SDK) settled on the same 0.65; another user found the lifted picture
## foggy next to the system player and MoonVR (2026-11-29), so it is a setting, off by default.
const DISPLAY_GAMMA := 0.65
const SHADOW_LIFT_KEY := "qiyu_shadow_lift"
static var shadow_lift := false
const SHADOW_LIFT_TITLE := "Shadow lift"

## One control for display settings and the PC stream's own settings.
static func shadow_lift_choice() -> Dictionary:
	return {"key": SHADOW_LIFT_KEY, "value": shadow_lift, "choices": [
		{"value": false, "label": "Off", "hint": "Same tones as the system player"},
		{"value": true, "label": "On", "hint": "Brighter shadows and midtones, lower contrast"}]}

static func load_shadow_lift(settings: ConfigFile) -> void:
	shadow_lift = bool(settings.get_value("video", SHADOW_LIFT_KEY, false))

## The exponent the decode applies: DISPLAY_GAMMA with the shadow lift on, otherwise none. Never on
## other headsets, whatever a settings file holds.
static func display_gamma() -> float:
	return DISPLAY_GAMMA if runtime and shadow_lift else 1.0
## Godot turns off the GPU's sRGB encode on write only through GL_EXT_sRGB_write_control. With it the
## decoded pictures land in the 8-bit eye buffer as linear values, which keep few dark levels (user,
## 2026-11-21: dark hair blurred until shadows were lifted), so they are dithered. Without it the GPU
## encodes the write and the stored values keep full precision.
static var linear_eye_buffer := false

static func display_dither() -> bool: return runtime and page_decode and linear_eye_buffer

## Web pages, PC streams and AirPlay take the same decode, lift and dither as video (color_grade.gd).
static func apply_page_decode(material: ShaderMaterial) -> void:
	material.set_shader_parameter("decode_srgb", runtime and page_decode)
	material.set_shader_parameter("decode_gamma", display_gamma())
	material.set_shader_parameter("decode_dither", display_dither())

## Menu plates, outlines and thumbnails take the pictures' decode too (shaders/qiyu_menu_decode.gdshaderinc):
## the factory runtime left them grey and washed. 0 everywhere else.
static func menu_decode_mode() -> int:
	if not (runtime and page_decode): return 0
	return 2 if linear_eye_buffer else 1

static func apply_menu_decode() -> void:
	RenderingServer.global_shader_parameter_set("qiyu_menu_decode", menu_decode_mode())

static func register(platform: Object) -> void:
	runtime = PlatformMethods.supports(platform, "video_layer_qiyu_passthrough") and bool(platform.video_layer_qiyu_passthrough())
	if runtime and PlatformMethods.supports(platform, "gl_extension"):
		var write_control := int(platform.gl_extension("GL_EXT_sRGB_write_control"))
		linear_eye_buffer = write_control != 0
		print("[QIYU] GL_EXT_sRGB_write_control=%d" % write_control)
	apply_menu_decode()
	# System screenshots of the app come out black on QIYU (2026-11-20): log what a capture sees.
	if runtime and PlatformMethods.supports(platform, "capture_probe_start"): platform.capture_probe_start()
