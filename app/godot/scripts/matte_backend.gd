extends RefCounted
## Where the matting model of AI portrait passthrough (RVM) runs (user, 2026-12-09), the same way as
## depth_backend.gd: on the GPU, or on CPU threads. An XR2 Gen 1 GPU cannot matte beside the eye buffers
## (Quest 2, VR180 at 256x256: 5 masks a second, each 0.4 s behind its frame, the headset at 15 fps), while two
## CPU threads make 10 a second 0.09 s behind and leave the headset at 28; flat videos went from 10 masks and
## 29 fps to 15 and 50 (benchmarks/rvm_cpu_device.py). Those headsets (main.gd's low_end_gpu) default to the
## CPU; every other headset keeps the GPU, whose zero-copy path the CPU cannot use, and can move the load by
## choice. One preference for videos and web pages (still photos stay on the GPU), shown in the library and
## playback settings. Only a choice the user made is stored: without one the default follows the chip.
const KEY := "matte_backend"
const GPU := "gpu"
const CPU := "cpu"
const TITLE := "Matting model runs on"
const GPU_HINT := "The graphics chip cuts people out. Best on newer headsets."
const CPU_HINT := "The processor cuts people out and leaves the graphics chip to the picture. Best on older headsets; the headset runs a little warmer."
const INFO := "GPU: the graphics chip cuts people out. CPU: the processor does, which leaves the graphics chip to the picture; on older headsets the cut-out follows the picture more closely and playback is smoother, and the headset runs a little warmer. Applies to videos and web pages."

static func default_value(low_end_gpu: bool) -> String:
	return CPU if low_end_gpu else GPU

static func normalize(value: Variant, low_end_gpu: bool) -> String:
	return str(value) if value is String and value in [GPU, CPU] else default_value(low_end_gpu)

static func load_value(settings: ConfigFile, low_end_gpu: bool) -> String:
	return normalize(settings.get_value("alpha", KEY, ""), low_end_gpu)

static func choice(value: String) -> Dictionary:
	return {"key": KEY, "value": value, "choices": [
		{"value": GPU, "label": "GPU", "hint": GPU_HINT}, {"value": CPU, "label": "CPU", "hint": CPU_HINT}]}
