extends RefCounted
## Where the 2D to 3D depth model runs (user plan, 2026-12-08): on the GPU with the slightly larger graph
## (384x224), or on CPU threads with the slightly smaller one (320x192; VideoDepthProfiles.kt). An XR2 Gen 1
## GPU cannot carry a depth map per film frame beside the eye buffers (PICO 4, 1080p24: 3-4 maps a second at
## 70 fps, or 19 with the headset at 30), while its CPU makes one for every frame, so those headsets
## (main.gd's low_end_gpu) default to the CPU; every other headset keeps the GPU and can move the load to the
## CPU by choice. One preference for videos, web pages, animated pictures and the quick depth map of still
## pictures (ZipDepth 512x512 on either side: PhotoDepthRuntime.kt), shown in the library, playback and web
## settings. Only a choice the user made is stored: without one the default follows the chip.
const KEY := "depth_backend"
const GPU := "gpu"
const CPU := "cpu"
const TITLE := "Depth model runs on"
const GPU_LABEL := "GPU · larger"
const CPU_LABEL := "CPU · smaller"
const GPU_HINT := "The graphics chip runs a slightly larger depth model. Best on newer headsets."
const INFO := "GPU: a slightly larger depth model on the graphics chip. CPU: a slightly smaller one on the processor, which leaves the graphics chip to the picture; older headsets play smoother with it and run a little warmer. Applies to videos, web pages and the quick conversion of pictures."
const CPU_HINT := "The processor runs a slightly smaller depth model and leaves the graphics chip to the picture. Best on older headsets; the headset runs a little warmer."

static func default_value(low_end_gpu: bool) -> String:
	return CPU if low_end_gpu else GPU

static func normalize(value: Variant, low_end_gpu: bool) -> String:
	return str(value) if value is String and value in [GPU, CPU] else default_value(low_end_gpu)

static func load_value(settings: ConfigFile, low_end_gpu: bool) -> String:
	return normalize(settings.get_value("video", KEY, ""), low_end_gpu)

static func choice(value: String) -> Dictionary:
	return {"key": KEY, "value": value, "choices": [
		{"value": GPU, "label": GPU_LABEL, "hint": GPU_HINT}, {"value": CPU, "label": CPU_LABEL, "hint": CPU_HINT}]}

static func caption(value: String) -> String:
	return CPU_LABEL if value == CPU else GPU_LABEL
