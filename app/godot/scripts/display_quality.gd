extends RefCounted

const I18n := preload("res://scripts/i18n.gd")

const NAMES := ["×1.0", "×1.1", "×1.25", "×1.33", "×1.5"]
## Very high and Ultra: QIYU's 1440 recommended eye buffer sits well below its panels (user,
## 2026-11-19: 1920 and 2160 still look sharper than 1800); offered on every headset.
const SCALES := [1.0, 1.1, 1.25, 4.0 / 3.0, 1.5]
## -1 follows the device tier: Standard on low-end GPUs, Enhanced elsewhere.
const AUTO := -1
const DEFAULT := AUTO
const TIER_DEFAULT := 1
## Matches the compositor's two sharpening filters; the value is the shader strength off the layer.
const SHARPNESS := [0.0, 0.2, 0.6]
const SHARPNESS_NAMES := ["Off", "Normal", "Quality"]
## Photos keep gentle sharpening by default. Video starts without it: compositor sharpening on moving
## 8K made fine detail flicker and felt harsh (Quest 3 tester, 2026-10-25); Skybox/Pigasus do not sharpen.
## A saved choice still applies to both.
const DEFAULT_SHARPNESS := 0.2
const DEFAULT_VIDEO_SHARPNESS := 0.0
## Video output width: -1 follows the device tier, 0 keeps the source size.
const AUTO_OUTPUT := -1
## XR2 Gen1 class GPUs (Quest 2/Pro, PICO Neo3/4) lack the bandwidth to resample 8K60
## RGBA per eye pixel; 4K output and no sharpening keep their frame rate.
const LOW_END_OUTPUT_WIDTH := 4096
## Compositor supersampling of media layers: 0 off, 1 normal (the earlier fixed filter), 2 quality.
const SUPERSAMPLING_NAMES := ["Off", "Normal", "Quality"]
const DEFAULT_SUPERSAMPLING := 1

## Settings hover text: one sentence per setting, the numbers on each choice.
const SCALE_INFO := "Eye-buffer resolution for the 3D scene and shader-drawn media; normal video, photos and menus are unaffected."
const DYNAMIC_RESOLUTION_INFO := "Temporarily lowers scene resolution when the frame rate drops."
const SCENE_FOVEATION_INFO := "Reduces peripheral detail to improve performance on the beach at any refresh rate and in cinemas above 90 Hz."
## Each choice also names this headset's own eye-buffer size: the earlier fixed QIYU example (1440 → 2160)
## read as the ceiling on every headset (Space Pro, log ×1.5 there allocates 3888 × 3600 per eye).
const SCALE_HINTS := ["Headset's recommended eye-buffer size",
	"1.21× pixels",
	"1.56× pixels",
	"1.78× pixels",
	"2.25× pixels · highest GPU load"]
const SCALE_SIZE_HINT := "%d × %d per eye"
const SCALE_AUTO_HINT := "×1.0 on Quest 2 / PICO Neo3 class GPUs, ×1.1 otherwise"
const QIYU_SCALE_AUTO_HINT := "×1.25 per axis on QIYU"
const SUPERSAMPLING_INFO := "Compositor filtering of video and photo layers when scaled down; reduces shimmer."
const SUPERSAMPLING_HINTS := ["No filtering, lowest GPU cost", "System normal supersampling", "Stronger filtering, higher GPU cost"]
const SHARPNESS_INFO := "Edge sharpening for video and photos, independent of supersampling."
const SHARPNESS_HINTS := ["No sharpening", "System normal sharpening; shader strength 0.2", "System quality sharpening; shader strength 0.6"]
const OUTPUT_INFO := "Maximum decoded width for shader playback and Alpha on the compositor layer; plain compositor-layer playback ignores it."
const OUTPUT_HINTS := {AUTO_OUTPUT: "4096 px with the memory saver or on Quest 2 / PICO Neo3 class GPUs, source width otherwise", 0: "Source width",
	5760: "Max 5760 px wide", 4096: "Max 4096 px wide"}
const QIYU_OUTPUT_AUTO_HINT := "4096 px on QIYU"

## The runtime's recommended eye-buffer size before the render scale; zero without a running XR session.
## Godot reports the allocated size, the recommended one times render_target_size_multiplier.
static func eye_buffer_base(xr: XRInterface = XRServer.primary_interface) -> Vector2i:
	if xr == null or not xr.is_initialized() or not ("render_target_size_multiplier" in xr): return Vector2i.ZERO
	var scale := float(xr.render_target_size_multiplier)
	var size := xr.get_render_target_size()
	if not is_finite(scale) or scale <= 0.0 or size.x <= 0.0 or size.y <= 0.0: return Vector2i.ZERO
	return Vector2i(roundi(size.x / scale), roundi(size.y / scale))

## [choice]'s hint, translated, with the per-eye size it gives on this headset when [base] is known.
## Auto names the size of the scale it resolves to here.
static func scale_hint(choice: int, base: Vector2i, low_end: bool = false, qiyu: bool = false) -> String:
	var hint: String = (QIYU_SCALE_AUTO_HINT if qiyu else SCALE_AUTO_HINT) if choice == AUTO else SCALE_HINTS[choice]
	var parts := I18n.t(hint).split(" · ")
	if base.x > 0 and base.y > 0:
		var scale := render_scale(choice, low_end, qiyu)
		parts.insert(1, I18n.t(SCALE_SIZE_HINT) % [roundi(base.x * scale), roundi(base.y * scale)])
	return " · ".join(parts)

static func load_quality(settings: ConfigFile) -> int:
	if settings.has_section_key("video", "display_quality"):
		return clampi(int(settings.get_value("video", "display_quality")), AUTO, SCALES.size() - 1)
	if settings.has_section_key("video", "render_scale"):
		var scale := float(settings.get_value("video", "render_scale"))
		return 0 if scale <= 1.0 else (1 if scale < 1.2 else 2)
	return DEFAULT

## QIYU keeps its menus in the eye buffer, whose 1440 recommended size left text soft (user, 2026-11-18).
const QIYU_AUTO := 2

static func render_scale(choice: int, low_end: bool, qiyu: bool = false) -> float:
	if choice == AUTO: return SCALES[QIYU_AUTO if qiyu else (0 if low_end else TIER_DEFAULT)]
	return SCALES[clampi(choice, 0, SCALES.size() - 1)]

## What the eye buffers are built with. launch.gd starts the session, the player takes it over: both
## ask here, because neither value can change once frames are drawn. Older GPUs (Quest 2, Neo3) take
## the cheaper 2x MSAA pass.
static func prepare_eyes(display: XrDisplay, settings: ConfigFile, low_end: bool, qiyu: bool = false) -> void:
	display.render_scale = render_scale(load_quality(settings), low_end, qiyu)
	if low_end: display.eye_msaa = Viewport.MSAA_2X
	# Debug A/B only: MSAA takes effect at startup (Quest ignores a later change).
	if OS.is_debug_build() and settings.has_section_key("debug", "eye_msaa"): display.eye_msaa = int(settings.get_value("debug", "eye_msaa"))

## Only a recognized Adreno selects either the XR2 Gen1 limits or the Gen2+ 4K default.
enum GpuTier { OTHER, ADRENO_BELOW_700, ADRENO_700_PLUS }

static func adreno_number(adapter: String) -> int:
	var found := RegEx.create_from_string("(?i)adreno\\D*(\\d{3})").search(adapter)
	return int(found.get_string(1)) if found else -1

static func gpu_tier(adapter: String) -> GpuTier:
	var number := adreno_number(adapter)
	if number < 0: return GpuTier.OTHER
	return GpuTier.ADRENO_BELOW_700 if number < 700 else GpuTier.ADRENO_700_PLUS

static func default_sharpness(low_end: bool) -> float:
	return 0.0 if low_end else DEFAULT_SHARPNESS

static func load_video_sharpness(settings: ConfigFile) -> float:
	if not settings.has_section_key("video", "sharpness"): return DEFAULT_VIDEO_SHARPNESS
	return load_sharpness(settings)

static func load_sharpness(settings: ConfigFile, low_end: bool = false) -> float:
	var fallback := default_sharpness(low_end)
	var value := float(settings.get_value("video", "sharpness", fallback))
	if not is_finite(value): return fallback
	# Earlier four levels fold in: Low stays Normal, Medium and High become Quality.
	return SHARPNESS[0 if value <= 0.0 else (1 if value < 0.4 else 2)]

## Quest 2 compositor, 4K HDR 24 fps in the cinema: Normal filtering 6.0 ms, off 3.6 ms per frame,
## 36 -> 66 fps at 72 Hz (2026-11-08). Low-end GPUs default to off; a saved choice is kept.
static func default_supersampling(low_end: bool) -> int:
	return 0 if low_end else DEFAULT_SUPERSAMPLING

static func load_supersampling(settings: ConfigFile, low_end: bool = false) -> int:
	return clampi(int(settings.get_value("video", "supersampling", default_supersampling(low_end))), 0, SUPERSAMPLING_NAMES.size() - 1)

## Playback refresh rate: the highest rate a video may raise the display to. Matching the video's
## frame rate shows every frame for the same number of refreshes; higher rates cost GPU time and heat.
## Default to the 72 Hz power-saving cap. Higher caps remain opt-in for steadier video cadence;
## saved choices are preserved when a runtime mode disappears.
const REFRESH_CAPS := [120, 90, 72]
const DEFAULT_REFRESH_CAP := 72
const REFRESH_NAMES := {120: "Up to 120 Hz", 90: "Up to 90 Hz", 72: "72 Hz · Power saving"}
const REFRESH_INFO := "Steadier motion at higher refresh rates, with a higher GPU load."
const REFRESH_HINTS := {120: "60 fps → 120 Hz, 30 fps → 90 Hz · steadiest picture, highest GPU load",
	90: "30 fps → 90 Hz, others 72 Hz · steadier picture, moderate GPU load",
	72: "Every video at 72 Hz · lowest GPU load, power and heat"}
## A 90 Hz cap on a panel that stops at 90 Hz (PICO): uneven frame rates take 90 too.
const REFRESH_TOP_90_HINT := "24 fps → 72 Hz, others 90 Hz · steadier picture, moderate GPU load"

## Power saving also keeps plain playback at sustained-low CPU/GPU levels (Alpha, 2D->3D and subtitle
## narration still request sustained-high for their inference).
const POWER_SAVING_CAP := 72

## PICO Neo 3 can expose its experimental 120 Hz mode on Adreno 650. Require the actual
## OpenXR mode on PICO. Other builds keep the XR2 Gen1 limit, including on Quest 2.
static func _allows_120_hz(low_end: bool, available: Array, pico: bool) -> bool:
	if pico: return XrDisplay.listed_refresh_rate(120.0, available) > 0.0
	return not low_end

static func load_refresh_cap(settings: ConfigFile, low_end: bool, available: Array = [], pico: bool = false) -> int:
	var value := int(settings.get_value("video", "refresh_cap", DEFAULT_REFRESH_CAP))
	if not REFRESH_CAPS.has(value): return DEFAULT_REFRESH_CAP
	if value == 120 and not _allows_120_hz(low_end, available, pico): return 90
	return value

static func refresh_choices(low_end: bool, available: Array = [], pico: bool = false) -> Array:
	var top := panel_top_rate(available)
	return REFRESH_CAPS.filter(func(cap):
		if cap == DEFAULT_REFRESH_CAP: return true
		if cap == 120 and not _allows_120_hz(low_end, available, pico): return false
		return top <= 0.0 or cap <= top + 0.5)

static func panel_top_rate(available: Array) -> float:
	var top := 0.0
	for rate in available: top = maxf(top, float(rate))
	return top

static func refresh_hint(cap: int, available: Array = []) -> String:
	var top := panel_top_rate(available)
	if cap == 90 and top > 0.0 and absf(top - 90.0) < 0.5: return REFRESH_TOP_90_HINT
	return REFRESH_HINTS[cap]

## The choice shown for a saved cap: a hidden higher cap acts like the highest one listed.
static func shown_refresh_cap(cap: int, choices: Array) -> int:
	for choice in choices:
		if int(choice) <= cap: return int(choice)
	return DEFAULT_REFRESH_CAP

static func load_output_choice(settings: ConfigFile) -> int:
	var value := int(settings.get_value("video", "output_width", AUTO_OUTPUT))
	return value if value == AUTO_OUTPUT or value in [0, 5760, 4096] else AUTO_OUTPUT

## low_end: an XR2 Gen1 class GPU or the memory saver. QIYU has no compositor video layer, so every
## video is shader-drawn: Auto keeps it at 4096 for frame rate and 5760 or the source width stay a choice
## (user, 2026-11-25; 8K in the eye buffer ran 18-31 FPS on A091). A wider output looked no sharper there,
## since the eye buffer caps detail (log 2026-11-29).
static func output_width(choice: int, low_end: bool, qiyu: bool = false) -> int:
	if choice != AUTO_OUTPUT: return choice
	return LOW_END_OUTPUT_WIDTH if low_end or qiyu else 0

## Memory: the saver holds AI passthrough's waiting frames as compact copies instead of decoded
## frames, keeps a smaller network cache with AI and caps Auto output at 4096. Quest 3, 8K 10 bit:
## each held decoded frame is 65 MB; AI used about 1.2 GB more than plain playback (2026-10-27).
const MEMORY_AUTO := -1
const MEMORY_STANDARD := 0
const MEMORY_SAVER := 1
## Automatic saver below this much RAM (Quest 2 and PICO Neo3 have 6 GB; Quest 3 reports 7.6 GB).
const MEMORY_SAVER_BELOW_MB := 7000
const MEMORY_INFO := "Mainly lowers AI portrait passthrough memory; 2D→3D only gets a smaller network cache; plain playback is unchanged."
const MEMORY_HINTS := {MEMORY_AUTO: "Saver on headsets under 7 GB or with Quest 2 / PICO Neo3 class GPUs",
	MEMORY_STANDARD: "Most memory, original output size", MEMORY_SAVER: "AI passthrough uses about half its extra memory; smaller network cache, Auto output 4K"}

## AI precision (RVM on the GPU): FP16 is fast; FP32 computes in full precision for GPUs whose
## FP16 cut-out comes out empty or wrong. Auto stays FP16 until a headset is known to need FP32.
const ALPHA_PRECISION_AUTO := -1
const ALPHA_PRECISION_FAST := 0
const ALPHA_PRECISION_PRECISE := 1
const ALPHA_PRECISION_INFO := "FP32 is about 1.6× slower than FP16: fewer cut-outs per second and the picture may drop frames (Quest 3: 12 → 8 per second, 72 → 58 FPS). It can fix an empty or wrong cut-out on some headsets. The first switch to a precision compiles the model, about 1 minute."
const ALPHA_PRECISION_HINTS := {ALPHA_PRECISION_AUTO: "FP16 on every headset for now",
	ALPHA_PRECISION_FAST: "FP16, fastest", ALPHA_PRECISION_PRECISE: "FP32, about 1.6× slower; for an empty or wrong cut-out"}

static func load_alpha_precision(settings: ConfigFile) -> int:
	var value := int(settings.get_value("alpha", "precision", ALPHA_PRECISION_AUTO))
	return value if value in [ALPHA_PRECISION_AUTO, ALPHA_PRECISION_FAST, ALPHA_PRECISION_PRECISE] else ALPHA_PRECISION_AUTO

## Hidden (2026-10-27): FP32 did not help the PICO 4 Pro report and costs Quest 3 a quarter of
## its frame rate. While hidden every saved choice runs FP16, so nobody is stuck on FP32 unseen.
const ALPHA_PRECISION_SHOWN := false

static func alpha_fp32(choice: int) -> bool:
	return ALPHA_PRECISION_SHOWN and choice == ALPHA_PRECISION_PRECISE

static func load_memory_choice(settings: ConfigFile) -> int:
	var value := int(settings.get_value("video", "memory_mode", MEMORY_AUTO))
	return value if value in [MEMORY_AUTO, MEMORY_STANDARD, MEMORY_SAVER] else MEMORY_AUTO

## total_mb: the headset's RAM, 0 when unknown.
static func memory_saver(choice: int, low_end: bool, total_mb: int) -> bool:
	if choice != MEMORY_AUTO: return choice == MEMORY_SAVER
	return low_end or (total_mb > 0 and total_mb < MEMORY_SAVER_BELOW_MB)
