extends RefCounted
## How web pages, sign-in pages, mirrors, videos and photos reach the display: on the compositor's own
## layers, or, once the viewer chooses "Compatible", drawn into the eye buffers with everything else.
##
## A PICO Space Pro showed every page and every video black while the pages loaded, the video decoded and
## the menus stood in front as always (VBMYDGBM, 6MUAQACJ, 2026-12-25): what those have in common is the
## layer beneath the eye buffers, and nothing an application can ask tells whether the system shows it.
## So the choice is the viewer's. The way round is not new: QIYU and HTC Wave have never had these layers.
## Web and sign-in pages are the exception: their text needs a layer of its own to be readable, so they are
## copied into an ordinary swapchain, the kind the menus show on (web_browser_layer.gd copies).
##
## Only that headset is offered the choice (user, 2026-12-26). Everywhere else the layers are known to show, films
## are less sharp without them and some functions stop, so a choice saved there earlier counts for nothing.
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const KEY := "layer_route"
enum { LAYERS, EYE_BUFFER }

## Nothing goes on a layer with an Android surface. Read by every place that would make or choose a layer; web_browser_page.gd and video_layer.gd first.
static var eye_buffer := false

static func offered(platform: Object) -> bool:
	return PlatformMethods.supports(platform, "is_space_pro") and bool(platform.call("is_space_pro"))

static func load_choice(settings: ConfigFile, platform: Object) -> int:
	if not offered(platform): return LAYERS
	var saved: Variant = settings.get_value("video", KEY, LAYERS)
	return EYE_BUFFER if (saved is int or saved is float) and int(saved) == EYE_BUFFER else LAYERS

static func apply(choice: int) -> void:
	var before := eye_buffer
	eye_buffer = choice == EYE_BUFFER
	if eye_buffer or before: DiagnosticLog.trail("layer.route", "eye_buffer" if eye_buffer else "layers")
