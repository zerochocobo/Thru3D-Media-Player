extends RefCounted
## Optional work admission. Frame time is observed, never inferred from free RAM or device name.
## Android GLES uses the existing bridge's EXT GPU timer when Godot has no GPU timestamps.
const Methods := preload("res://scripts/platform_methods.gd")
const MIB := 1024 * 1024
var frame_reserve := 0.30
## CPU-only preview work goes by delivered frames, compared with this headset's own frames while nothing
## is read: many never reach the full rate (2026-12-27; half of the Adreno 650 logs have slow frames above
## 17 ms, some above 30). Falling behind that never forbids the work. It is reported as "frame_budget" and
## the caller goes on with less. Heavy colour/depth work keeps the strict gate.
var frame_cadence_only := false
var preview_job_active := false
var protect_preview_frames := true
const IDLE_AFTER := 1.5
var _preview_idle := Vector2.ZERO # without reads: mean of the quicker nine tenths, and where the slowest tenth begins, ms
var _since_preview := INF
# A page change stalls one frame by itself; measured background photo inference on Quest 3 left
# stale frames at the idle level, so a short settle is enough and 2 s + 1 s only delayed every page.
var stable_seconds := 0.5
var cooldown_seconds := 0.25
const MIN_SAMPLES := 30
var policy := {}
var poll_at := 0
var stable := 0.0
var cooldown := 0.0
var samples := 0
var _viewport := RID()
var _cpu := PackedFloat32Array()
var _gpu := PackedFloat32Array()
var _frames := PackedFloat32Array()
var _assess_seconds := 0.0
var _last_frame_usec := 0
var _native_platform: Object
var _native_generation := 0
var _native_gpu := 0.0
var _native_gpu_at := 0
var _native_status := 0.0
var _native_updates := 0
# EXT_disjoint_timer_query allows one active elapsed-time query per context.
# Photos and all visible Gaussian nodes read the same measurement.
static var _timer_owner: WeakRef
var gpu_source := "unavailable"
var reason := "starting"
## frame_budget with frames delivered on time and CPU inside its reserve: only the GPU's 30% reserve
## is missing. A raised eye buffer (3381x3542 per eye on one Quest 3, 2026-12-01) sits here for
## the whole photo session, so callers may let work the reader is about to wait for anyway proceed.
var gpu_reserve_only := false

func tick(owner: Node, delta: float, enabled: bool) -> void:
	if not enabled or not Methods.supports(owner.platform, "background_resource_policy"):
		stop(); return
	if Time.get_ticks_msec() >= poll_at:
		poll_at = Time.get_ticks_msec() + 1000
		var value: Variant = JSON.parse_string(owner.platform.background_resource_policy())
		policy = value if value is Dictionary else {}
	var rate := refresh_rate()
	if not is_finite(rate) or rate <= 0.0: rate = 90.0
	var elapsed := frame_interval(delta)
	if frame_cadence_only:
		observe(0.0, 0.0, elapsed * 1000.0, 1000.0 / rate, elapsed)
		return
	var viewport: RID = owner.get_viewport().get_viewport_rid()
	if _viewport != viewport:
		stop_measurement()
		_viewport = viewport
		RenderingServer.viewport_set_measure_render_time(_viewport, true)
	var now := Time.get_ticks_usec()
	# TIME_PROCESS can include frame pacing/XR waits; use measured render CPU time instead.
	# Other main-thread congestion is caught by the actual frame intervals below.
	var times := render_times(_viewport)
	var gpu := times.y
	# Space Pro can report ~2^64 nanoseconds (hundreds of years) for a
	# missing GPU timestamp. Never let that disable the GLES timer fallback.
	if gpu > 0 and gpu < 1.0e12:
		gpu_source = "godot"; _stop_native()
	else:
		gpu = 0.0
		gpu = native_gpu_ms(owner.platform, now)
		if gpu > 0:
			gpu_source = "gles_timer"
		else: gpu_source = "unavailable"
	observe(times.x, gpu, elapsed * 1000.0,
		1000.0 / rate, elapsed)

## Memory only, for work that stays off the GPU: nothing is measured and [method can_start] stays closed.
func watch_memory(platform: Object) -> void:
	if not Methods.supports(platform, "background_resource_policy"): stop(); return
	if _viewport.is_valid() or _last_frame_usec > 0: stop()
	if Time.get_ticks_msec() < poll_at: return
	poll_at = Time.get_ticks_msec() + 1000
	var value: Variant = JSON.parse_string(platform.background_resource_policy())
	policy = value if value is Dictionary else {}

func render_times(viewport: RID) -> Vector2:
	return Vector2(RenderingServer.get_frame_setup_time_cpu() + RenderingServer.viewport_get_measured_render_time_cpu(viewport),
		RenderingServer.viewport_get_measured_render_time_gpu(viewport))

func frame_interval(delta: float) -> float:
	var now := Time.get_ticks_usec()
	var elapsed := (now - _last_frame_usec) / 1000000.0 if _last_frame_usec > 0 else delta
	_last_frame_usec = now
	return elapsed

func refresh_rate() -> float:
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	return xr.display_refresh_rate if xr and xr.is_initialized() else 90.0

func native_gpu_ms(platform: Object, now: int) -> float:
	var observer: Variant = _timer_owner.get_ref() if _timer_owner else null
	if observer == null:
		_start_native(platform)
		observer = self
	if observer._native_platform != platform or now - observer._native_gpu_at >= 250000:
		return 0.0
	return observer._native_gpu

func _start_native(platform: Object) -> void:
	if _native_platform == platform or not Methods.supports(platform, "background_gpu_timing"): return
	_stop_native(); _native_platform = platform
	_timer_owner = weakref(self)
	RenderingServer.frame_pre_draw.connect(_frame_begin)
	RenderingServer.frame_post_draw.connect(_frame_end)

func _frame_begin() -> void: _queue_native(1)
func _frame_end() -> void: _queue_native(0)

func _queue_native(action: int) -> void:
	var platform := _native_platform
	var generation := _native_generation
	# Frame signals may be emitted on the main thread. Queue around the renderer's draw,
	# and deliver the result back to the main thread before touching budget state.
	RenderingServer.call_on_render_thread(func():
		if not is_instance_valid(platform): return
		var value := float(platform.background_gpu_timing(action))
		if action == 1: _accept_native.call_deferred(value, generation))

func _accept_native(value: float, generation: int) -> void:
	if generation != _native_generation: return
	_native_status = value; _native_updates += 1
	if is_finite(value) and value > 0:
		_native_gpu = value; _native_gpu_at = Time.get_ticks_usec()
	elif not is_finite(value) or value < 0: _native_gpu = 0; _native_gpu_at = 0

func _stop_native() -> void:
	if _native_platform == null: return
	if _timer_owner and _timer_owner.get_ref() == self: _timer_owner = null
	if RenderingServer.frame_pre_draw.is_connected(_frame_begin): RenderingServer.frame_pre_draw.disconnect(_frame_begin)
	if RenderingServer.frame_post_draw.is_connected(_frame_end): RenderingServer.frame_post_draw.disconnect(_frame_end)
	var platform := _native_platform
	_native_platform = null; _native_generation += 1; _native_gpu = 0; _native_gpu_at = 0
	_native_status = 0.0; _native_updates = 0
	RenderingServer.call_on_render_thread(func():
		if is_instance_valid(platform): platform.background_gpu_timing(-1))

func observe(cpu_ms: float, gpu_ms: float, frame_ms: float, target_ms: float, delta: float) -> void:
	if frame_cadence_only: _observe_cadence(frame_ms, target_ms, delta); return
	cooldown = maxf(0.0, cooldown - delta)
	var render_valid := is_finite(cpu_ms) and is_finite(gpu_ms) and cpu_ms > 0.0 and gpu_ms > 0.0
	var valid := render_valid and is_finite(frame_ms) and frame_ms > 0.0 and target_ms > 0.0
	if not valid or not policy.get("work", false) or frame_ms > target_ms * 2.0:
		gpu_reserve_only = false
		reason = "gpu_unavailable" if not is_finite(gpu_ms) or gpu_ms <= 0.0 else ("resources" if not policy.get("work", false) else "frame_stall")
		_cpu.clear(); _gpu.clear(); _frames.clear(); _assess_seconds = 0.0
		defer_work(); return
	_cpu.append(cpu_ms / target_ms); _gpu.append(gpu_ms / target_ms); _frames.append(frame_ms / target_ms)
	if _cpu.size() > 90:
		_cpu.remove_at(0); _gpu.remove_at(0); _frames.remove_at(0)
	_assess_seconds += delta; samples += 1
	if _cpu.size() < MIN_SAMPLES or _assess_seconds < 0.25: return
	var frames_cpu_ok := _p95(_frames) <= 1.25 and _p95(_cpu) <= 1.0 - frame_reserve
	var safe := frames_cpu_ok and _p95(_gpu) <= 1.0 - frame_reserve
	gpu_reserve_only = not safe and frames_cpu_ok
	if safe:
		stable += _assess_seconds; reason = "ready" if stable >= stable_seconds and cooldown <= 0 else "settling"
	else:
		reason = "frame_budget"; defer_work()
	_assess_seconds = 0.0

func _observe_cadence(frame_ms: float, target_ms: float, delta: float) -> void:
	var rested := _since_preview
	_since_preview = 0.0 if preview_job_active else _since_preview + delta
	if rested < 0.25 and _since_preview >= 0.25: _frames.clear() # the last frames of the reads
	if not policy.get("work", false):
		reason = "resources"
		_frames.clear(); _assess_seconds = 0.0
		return
	if not protect_preview_frames: reason = "ready"; return
	if not is_finite(frame_ms) or frame_ms <= 0.0 or target_ms <= 0.0: return
	_frames.append(frame_ms / target_ms)
	if _frames.size() > 90: _frames.remove_at(0)
	_assess_seconds += delta; samples += 1
	if _assess_seconds < 0.25 or _frames.size() < (8 if _assess_seconds < 1.0 else 4): return
	_assess_seconds = 0.0
	var ordered := _frames.duplicate()
	ordered.sort()
	# A single long frame, such as drawing a new page, is in neither number. A median would jump on
	# headsets that alternate between two frame lengths.
	var last := int((ordered.size() - 1) * 0.9)
	var sum := 0.0
	for i in last + 1: sum += ordered[i]
	var now := Vector2(sum / (last + 1), ordered[last]) * target_ms
	if _since_preview >= IDLE_AFTER or _preview_idle == Vector2.ZERO: _preview_idle = now
	var slower := now.x > _preview_idle.x + target_ms * 0.5 or now.y > _preview_idle.y + target_ms * 1.25
	reason = "frame_budget" if slower or _preview_idle.x > 50.0 else "ready"

static func _p95(values: PackedFloat32Array) -> float:
	var sorted := values.duplicate(); sorted.sort()
	return sorted[mini(sorted.size() - 1, int(sorted.size() * 0.95))]

func defer_work() -> void:
	stable = 0.0; samples = 0; cooldown = cooldown_seconds

## Memory admission only: for the next stage of work already admitted moments ago.
func can_continue(peak_bytes: int, resident_addition: int = 0) -> bool:
	return policy.get("work", false) and peak_bytes > 0 and int(policy.get("spare_bytes", 0)) >= peak_bytes + resident_addition

## A picture that is decoded either way, now or when the reader turns to it: memory decides, heat does not.
func can_read_ahead(peak_bytes: int, resident_addition: int = 0) -> bool:
	return policy.get("ahead", policy.get("work", false)) and peak_bytes > 0 and int(policy.get("spare_bytes", 0)) >= peak_bytes + resident_addition

func can_hold(resident_bytes: int) -> bool:
	return policy.get("retain", false) and resident_bytes <= int(policy.get("cache_limit", 0))

func can_start(peak_bytes: int, resident_addition: int = 0) -> bool:
	if not can_continue(peak_bytes, resident_addition): return false
	if frame_cadence_only: return reason in ["ready", "frame_budget"]
	return stable >= stable_seconds and samples >= MIN_SAMPLES and cooldown <= 0.0

func resident_limit(current_bytes: int) -> int:
	if not policy.get("retain", false): return 0
	# Existing residents are already charged to availMem; avoid counting them a second time.
	return mini(int(policy.get("cache_limit", 0)), current_bytes + int(policy.get("spare_bytes", 0)) / 4)

func report() -> Dictionary:
	return {"reason":reason,"gpu_source":gpu_source,"frame_cadence_only":frame_cadence_only,"stable_s":snappedf(stable,.01),"gpu_reserve_only":gpu_reserve_only,"cooldown_s":snappedf(cooldown,.01),
		"preview_baseline_ms":snappedf(_preview_idle.y,.01),"preview_mean_ms":snappedf(_preview_idle.x,.01),
		"native_status":_native_status,"native_updates":_native_updates,
		"samples":samples,"cpu_p95":_p95(_cpu) if not _cpu.is_empty() else 0,"gpu_p95":_p95(_gpu) if not _gpu.is_empty() else 0,
		"frame_p95":_p95(_frames) if not _frames.is_empty() else 0,
		"spare_bytes":int(policy.get("spare_bytes",0)),"work":bool(policy.get("work",false)),"retain":bool(policy.get("retain",false)),
		"ahead":bool(policy.get("ahead",false)),"thermal":int(policy.get("thermal",-1))}

## [model]: charge building the photo model; Android reports photo_model_ready while it is resident.
static func photo_cost(width: int, height: int, model: bool = true) -> Dictionary:
	if width <= 0 or height <= 0: return {}
	var ratio := minf(1.0, minf(4096.0 / maxi(width, height), sqrt(8.0 * MIB / float(width) / height)))
	var pixels := maxi(1, int(width * ratio)) * maxi(1, int(height * ratio))
	# Matches BackgroundResourceBudget.photoPeak: measured ~130 MB for an 8 MP spread, charged 2-3x.
	return {"peak":(512 * MIB if model else 0) + pixels * 48, "resident":ceili(pixels * 32.0 / 3.0) + 2 * MIB}

func stop_measurement() -> void:
	_stop_native()
	if _viewport.is_valid(): RenderingServer.viewport_set_measure_render_time(_viewport, false)
	_viewport = RID()

func stop() -> void:
	stop_measurement()
	policy = {}; poll_at = 0; stable = 0.0; samples = 0; cooldown = 0.0; gpu_reserve_only = false
	_cpu.clear(); _gpu.clear(); _frames.clear(); _assess_seconds = 0.0
	_last_frame_usec = 0
	# Scrolling pauses the measurement while pictures are being read; the last idle frames still count then.
	_since_preview = 0.0 if preview_job_active else INF
	if frame_cadence_only: reason = "starting"
