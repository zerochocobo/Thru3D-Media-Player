extends RefCounted
## Adapt to measured headset load, leaving space for video, menus and tracking.
## One missed frame must not change the visible set. Recovery is deliberately
## slower than retreat so the camera can move without an oscillating point cap.
const Timing := preload("res://scripts/background_resource_budget.gd")
const MIN_POINTS := 32_768
const FULL_RADIUS := 2.4
const MIN_RADIUS := 1.55
# Below MIN_RADIUS the shader shortens only expensive projected footprints.
const CLOSE_RADIUS := 1.0
# A compact support of sqrt(2.4²/2) can still carry the whole integral
# with a monotonic falloff. Keep a small margin before reducing detail.
const DETAIL_RADIUS := 1.75
var radius := FULL_RADIUS
var detail_radius := DETAIL_RADIUS
var _area := 0.0
var _approaching := 0
var _retreating := 0
# Mobile GPU clocks can settle just above the normal growth threshold
# even after returning to a previously inexpensive view.
var _steady := 0
var _proven_points := 0
var _proven_area := 0.0
var limit := 0
var maximum := 0
var gpu_ms := 0.0
var frame_ms := 0.0
var target_ms := 1000.0 / 72.0
var changes := 0
var adaptive := false
var _timing := Timing.new()
var _last := 0
var _next_rate := 0
var _settle := 0
var _frames := 0
var _missed := 0
var _slow := 0
var _samples := 0
var _sum := 0.0
var _stable := 0
var _platform: Object
var _viewer := false
var viewer_minimum := 1
var _window_ms := 0.0
var _window_drawn := 0

# The viewer can spend two refresh intervals. An explicit slider setting
# bypasses feedback, including all decoration-only footprint adjustments.
func start_viewer(points: int, automatic: bool) -> void:
	_viewer = true
	adaptive = automatic and OS.get_name() == "Android"
	limit = clampi(points, 1, maximum)
	_window_ms = 0.0
	_window_drawn = 0
	_settle = 5
	_clear()

func observe_viewer(elapsed: float, gpu: float, drawn: int, eligible: int) -> void:
	if not adaptive: return
	if elapsed <= 0 or elapsed > 250 or not is_finite(elapsed) or drawn <= 0 or _settle > 0:
		_settle = maxi(0, _settle - 1)
		_window_ms = 0
		_clear()
		return
	frame_ms = elapsed
	gpu_ms = gpu if is_finite(gpu) and gpu > 0.05 and gpu < 250.0 else 0.0
	if _frames == 0: _window_drawn = drawn
	_window_drawn = mini(_window_drawn, drawn)
	_window_ms += elapsed
	_frames += 1
	if gpu_ms > 0:
		_samples += 1
		_sum += gpu_ms
	if _window_ms < 850 or _frames < 8: return
	var target := target_ms * 2.0
	var measured := _samples * 2 >= _frames
	var cost := _sum / maxi(1, _samples) if measured else _window_ms / _frames
	var next := limit
	# Do not shrink the budget after looking away or on a CPU-bound frame.
	if cost > target * 1.09 and _window_drawn >= limit * .92:
		next = maxi(viewer_minimum, roundi(limit * clampf(target / cost, .75, .92)))
	elif cost < target * (.84 if measured else .9) and eligible > limit:
		next = mini(maximum, roundi(limit * clampf(target * .9 / maxf(cost, .01), 1.06, 1.25)))
	if next != limit:
		limit = next
		changes += 1
		_settle = 5
	_window_ms = 0.0
	_clear()

func setup(start: int, cap: int) -> void:
	forget_view()
	maximum = cap
	limit = clampi(start, 1, cap)
	adaptive = OS.get_name() == "Android"
	if adaptive and Engine.has_singleton("QuestPlayer"):
		_platform = Engine.get_singleton("QuestPlayer")

# One projected vertex per sample, compared with four for the old broad
# grid. Grow only on spare frames. These are starting points, never floors.
func start_grid(low_gpu: bool) -> void:
	limit = mini(maximum, 180_000 if low_gpu else 240_000)
	detail_radius = 1.70
	radius = detail_radius

# A different set of decorations or refresh rate invalidates the
# previous timing window, but can keep the current conservative limit.
func forget_view() -> void:
	_proven_points = 0
	_proven_area = 0.0
	_stable = 0
	_settle = 0
	_clear()
	_motion(0.0)

# A rapid increase in projected area precedes the delayed GPU timing
# spike. Briefly leave a little more headroom. Require measured spare
# time before growing again, including after backing away from a wall.
func _motion(area: float) -> void:
	_approaching = maxi(0, _approaching - 1)
	_retreating = maxi(0, _retreating - 1)
	if area <= 0.0 or not is_finite(area):
		_steady = 0
		_area = 0.0
		_approaching = 0
		_retreating = 0
	elif _area == 0.0:
		_steady = 0
		_area = area
	elif area > _area * 1.045:
		_approaching = 12
		_retreating = 0
		_steady = 0
		_area = area
	elif area < _area * .955:
		_retreating = 48
		_approaching = 0
		_steady = 0
		_area = area
	else:
		_steady = mini(1000, _steady + 1)

func observe(elapsed_ms: float, measured_ms: float, drawn: int, eligible: int, area: float = 0.0) -> void:
	if elapsed_ms <= 0.0 or elapsed_ms > 250.0 or not is_finite(elapsed_ms) or drawn <= 0:
		_clear()
		_motion(0.0)
		_stable = 0
		return
	_motion(area)
	frame_ms = elapsed_ms
	# An unfocused XR session may return a timer for an empty command
	# buffer while the compositor still reports the display refresh rate.
	gpu_ms = measured_ms if is_finite(measured_ms) and measured_ms > 0.05 and measured_ms < 250.0 else 0.0
	if _settle > 0:
		_settle -= 1
		if _settle >= 3 or _approaching == 0 or gpu_ms < target_ms * .94: return
		_settle = 0
	_frames += 1
	if elapsed_ms > target_ms * 1.36: _missed += 1
	if gpu_ms > 0.0:
		_samples += 1
		_sum += gpu_ms
		if gpu_ms > .94 * target_ms: _slow += 1
	var urgent := _frames >= 5 and (_missed * 2 > _frames or _slow == _frames)
	var mean := _sum / maxi(_samples, 1)
	var reliable := _samples * 2 >= _frames
	var rising := _approaching > 0 and _frames >= 8 and reliable and mean > .845 * target_ms
	if _frames < 20 and not urgent and not rising: return
	var regain := _retreating > 0 and reliable
	var growing := eligible > limit and limit < maximum and radius >= detail_radius
	if (reliable and _steady * target_ms >= 250.0 and _missed == 0 and _slow <= 1
			and mean < target_ms * .875 and radius >= detail_radius):
		var proven := mini(drawn, limit)
		if proven > _proven_points:
			_proven_points = proven
			_proven_area = _area
	# Probe only after the footprint has settled, never while approaching
	# or below the emergency support. Stop at an actually observed level.
	var revisit := (reliable and _steady * target_ms >= 750.0 and _area <= _proven_area * 1.15
		and radius >= MIN_RADIUS and eligible > limit and limit < _proven_points)
	var spare := .68 if _approaching > 0 else .84 if revisit else .80 if growing else .72
	# After a retreat the headset can keep a lower clock at 85–87%
	# utilization. Probe only a stable, previously rendered view with
	# full timing data, normal coverage and no slow samples.
	if revisit and radius >= detail_radius and _steady * target_ms >= 1500.0 and _samples == _frames and _slow == 0:
		spare = .875
	var next := limit
	var support := radius
	if urgent or rising or _missed >= 3 or (reliable and (_slow >= 4 or mean > target_ms * .90)):
		if revisit: _proven_points = 0
		var factor := .65 if urgent else .84
		if reliable and mean > target_ms: factor = clampf(.80 * target_ms / mean, .45, .78)
		# A close wall can shade tens of millions of fragments with only
		# a few thousand centres. Cutting the point cap then has no effect.
		# First reduce the costly tails, keeping every sparse centre.
		var floor_points := mini(maximum, MIN_POINTS)
		if limit <= floor_points and radius <= MIN_RADIUS and drawn >= 2048:
			support = maxf(CLOSE_RADIUS, radius * sqrt(factor))
		elif drawn < 65000 or limit <= floor_points:
			support = maxf(minf(radius, MIN_RADIUS), radius * sqrt(factor))
		elif radius > detail_radius:
			support = maxf(detail_radius, radius * sqrt(factor))
		if (drawn >= 65000 or support <= MIN_RADIUS) and limit > floor_points:
			var retained := factor * radius * radius / (support * support)
			if retained < .999:
				next = maxi(floor_points, int(mini(limit, drawn) * retained))
		_stable = 0
	elif _missed == 0 and (not reliable or (mean < target_ms * spare and _slow <= 1)):
		_stable += _frames
		# Lift the emergency limit first when leaving a very near surface.
		# Without motion, wait for two complete sample windows.
		var relieved := radius < MIN_RADIUS and reliable
		if _stable >= (20 if relieved or regain else 40 if reliable else 80):
			if relieved:
				support = minf(MIN_RADIUS, radius + .20)
			elif radius < detail_radius:
				support = minf(detail_radius, radius + (.06 if revisit else .12))
			elif revisit and mean >= .80 * target_ms:
				# Limit projected work to 89% of one refresh interval.
				var step := minf(1.10, .89 * target_ms / mean)
				next = mini(maximum, mini(_proven_points, int(limit * step)))
			elif eligible > limit and limit < maximum:
				var growth := 1.12
				if reliable and mean < .74 * target_ms: growth = 1.3 if regain else 1.2
				next = mini(maximum, maxi(limit + 4096, int(limit * growth)))
			elif radius < FULL_RADIUS:
				support = minf(FULL_RADIUS, radius + .12)
			_stable = 0
	else:
		_stable = 0
	if next != limit or not is_equal_approx(support, radius):
		changes += 1
		radius = support
		limit = next
		_settle = 8
	_clear()

func _clear() -> void:
	_frames = 0
	_missed = 0
	_slow = 0
	_samples = 0
	_sum = 0.0

func tick(viewport: Viewport, drawn: int, eligible: int, area: float = 0.0) -> void:
	if not adaptive or drawn <= 0:
		stop()
		return
	var now := Time.get_ticks_usec()
	if now >= _next_rate:
		var xr := XRServer.primary_interface as OpenXRInterface
		var hz := xr.display_refresh_rate if xr and xr.is_initialized() else 0.0
		var interval := 1000.0 / (hz if hz >= 30 and hz <= 240 else 72.0)
		if not is_equal_approx(target_ms, interval):
			target_ms = interval
			forget_view()
		_next_rate = now + 1000000
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid())
	if (gpu <= 0.0 or gpu > 250.0 or not is_finite(gpu)) and _platform:
		gpu = _timing.native_gpu_ms(_platform, now)
	if _last > 0:
		if _viewer: observe_viewer(float(now - _last) * .001, gpu, drawn, eligible)
		else: observe(float(now - _last) * .001, gpu, drawn, eligible, area)
	_last = now

func stop() -> void:
	if not _last: return
	_timing.stop_measurement()
	_last = 0
	_motion(0.0)
	_stable = 0
	_clear()
