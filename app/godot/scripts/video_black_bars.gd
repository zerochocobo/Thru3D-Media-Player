extends RefCounted
## Display-space margins (left, top, right, bottom). Only explicit manual
## choices go to file mode memory. Zero is a valid override of global Auto.
const SAMPLE := Vector2i(320, 180)
const INTERVAL_MS := 500
const MIN_SPAN := 0.2
const STEP := 0.001
const SPAN := Vector3(0, 1, STEP)
const MANUAL := "manual"
const AUTO := "auto"
const OFF := "off"

var automatic := false
var manual := false
var saved := Vector4.ZERO
var detected := Vector4.ZERO
var editing := false
var draft := Vector4.ZERO
var edge := 0
var estimating := false
var estimate_failed := false
var epoch := 0
var _next_ms := 0
var _last_pts := -1
var _recheck := false
var _previous := Vector4.ZERO
var _hits := Vector2i.ZERO
var _protected := 0
var _early_detail := Vector4.ONE
var _changes := Vector2i.ZERO
var _failures := 0

static func valid(value: Variant) -> bool:
	if not value is Array or value.size() != 4: return false
	for v in value:
		if not (v is float or v is int) or not is_finite(float(v)) or float(v) < 0.0: return false
	return float(value[0]) + float(value[2]) <= 1.000001 - MIN_SPAN and float(value[1]) + float(value[3]) <= 1.000001 - MIN_SPAN

static func rect(margins: Vector4) -> Rect2:
	return Rect2(margins.x, margins.y, 1.0 - margins.x - margins.z, 1.0 - margins.y - margins.w)

## Convert display margins to the decoder's orientation (the inverse of
## raw_eye_uv when going from a raw observation to display coordinates).
static func turned(m: Vector4, degrees: int) -> Vector4:
	match posmod(degrees, 360):
		90: return Vector4(m.y, m.z, m.w, m.x)
		180: return Vector4(m.z, m.w, m.x, m.y)
		270: return Vector4(m.w, m.x, m.y, m.z)
	return m

static func mirrored(m: Vector4, axes: Vector2i) -> Vector4:
	if axes.x != 0: m = Vector4(m.z, m.y, m.x, m.w)
	if axes.y != 0: m = Vector4(m.x, m.w, m.z, m.y)
	return m

func restore(value: Variant = null) -> void:
	manual = valid(value)
	saved = Vector4(value[0], value[1], value[2], value[3]) if manual else Vector4.ZERO
	editing = false
	reset_tracking(true)

func reset_tracking(new_source := false) -> void:
	_next_ms = 0
	detected = Vector4.ZERO
	if new_source: _protected = 0
	seek()

## Keep the confirmed crop and subtitle guards across a seek. Invalidate
## in-flight results and let the first new frame verify the crop even on pause.
func seek() -> void:
	epoch += 1
	_recheck = detected != Vector4.ZERO
	_last_pts = -1
	estimating = false
	estimate_failed = false
	_failures = 0
	_previous = Vector4.ZERO
	_early_detail = Vector4.ONE
	_hits = Vector2i.ZERO
	_changes = Vector2i.ZERO

func mode() -> String:
	return MANUAL if manual else (AUTO if automatic else OFF)

func margins() -> Vector4:
	if editing: return Vector4.ZERO
	return saved if manual else (detected if automatic else Vector4.ZERO)

func ui() -> Dictionary:
	return {"mode": mode(), "editing": editing, "draft": draft, "edge": edge,
		"estimating": estimating, "failed": estimate_failed}

func begin_edit() -> void:
	if editing: return
	draft = margins()
	editing = true
	edge = 0
	epoch += 1
	estimate_failed = false

func cancel() -> void:
	editing = false
	estimating = false
	estimate_failed = false
	epoch += 1
	_next_ms = 0

func edit(action: String, value: Variant = null) -> bool:
	if not editing: return false
	epoch += 1 # A late one-shot result must never replace a user's adjustment.
	estimating = false
	estimate_failed = false
	match action:
		"edge": edge = clampi(int(value), 0, 3)
		"estimate":
			estimating = true
			_next_ms = 0
		"original": draft = Vector4.ZERO
		"reset": draft[edge] = 0.0
		"less", "more":
			var delta := STEP if action == "more" else -STEP
			draft[edge] = clampf(draft[edge] + delta, 0.0, 1.0 - MIN_SPAN - draft[(edge + 2) % 4])
		"x", "y":
			if not value is Vector2 or not value.is_finite() or value.x < 0.0 or value.y > 1.0 or value.y - value.x < MIN_SPAN - 0.000001: return false
			var axis := 0 if action == "x" else 1
			if absf(draft[axis] - value.x) > 0.00001: edge = axis
			elif absf(draft[axis+2] - (1.0-value.y)) > 0.00001: edge = axis + 2
			draft[axis] = value.x
			draft[axis+2] = 1.0 - value.y
		_: return false
	return true

func wants_sample() -> bool:
	return estimating if editing else (automatic and not manual)

func due(now: int, playing: bool, pts: int, layer: bool) -> bool:
	if not wants_sample() or now < _next_ms: return false
	if not estimating and not _recheck and (not playing or (not layer and pts >= 0 and pts == _last_pts)): return false
	_recheck = false
	_next_ms = now + INTERVAL_MS
	_last_pts = pts
	return true

static func sample_size(stereo: bool, top_bottom: bool) -> Vector2i:
	if not stereo: return SAMPLE
	return SAMPLE * (Vector2i(1, 2) if top_bottom else Vector2i(2, 1))

## A single readback keeps both eyes on the same frame. The closest picture
## or subtitle in either eye limits the common crop, regardless of eye order.
static func measure_frame(image: Image, stereo: bool, top_bottom: bool) -> Dictionary:
	if not stereo: return measure(image)
	var size := sample_size(true, top_bottom)
	if image == null or image.get_size() != size: return {}
	var first := measure(image.get_region(Rect2i(Vector2i.ZERO, SAMPLE)))
	var second := measure(image.get_region(Rect2i(size - SAMPLE, SAMPLE)))
	for field in first:
		var a: Vector4 = first[field]
		var b: Vector4 = second[field]
		first[field] = a.min(b)
	return first

## Worker only. The caller supplies the full untrimmed, single-eye RGBA
## thumbnail. Check both ends independently. Dark scenes and one-sided
## shadows cannot establish a crop. Keep isolated detail for the guard.
static func measure(image: Image) -> Dictionary:
	if image == null or image.is_empty(): return {}
	if image.get_format() != Image.FORMAT_RGBA8:
		image = image.duplicate()
		image.convert(Image.FORMAT_RGBA8)
	var data := image.get_data()
	var size := image.get_size()
	var bars := Vector4.ZERO
	var detail := Vector4.ONE
	var picture := Vector4.ONE
	for side in 4:
		var axis := side % 2
		var n := size[axis]
		var along := size[1 - axis]
		var stride := size.x if axis == 0 else 1
		var step := 1 if axis == 0 else size.x
		for line in range(1 + int(n * 0.35)):
			var first := (line if side < 2 else n - 1 - line) * step
			var lit := 0
			var bright := 0
			for j in 48:
				var at := 4 * (first + int((j + 0.5) * along / 48.0) * stride)
				var v := maxi(data[at], maxi(data[at+1], data[at+2]))
				if v > 9: lit += 1
				if v > 36: bright += 1
			# A short label can sit entirely between the 48 level samples.
			# Check narrow strokes in the black band before advancing inward.
			if lit < 2 and bright == 0:
				for p in range(1, along, 2):
					var at := 4 * (first + p * stride)
					if maxi(data[at], maxi(data[at+1], data[at+2])) > 36:
						bright = 1
						break
			if bright > 0 or lit >= 2:
				detail[side] = minf(detail[side], float(line) / n)
			if lit >= 2:
				if bars[side] == 0.0 and line >= 2 and detail[side] >= float(line-1) / n:
					bars[side] = float(line) / n
				if lit >= 12: picture[side] = float(line) / n
				break
	# Reject fades where the middle is also near black.
	var centre_lit := 0
	for y in 6:
		for x in 10:
			var i := 4 * (int((y + 0.5) * size.y / 6.0) * size.x + int((x + 0.5) * size.x / 10.0))
			if maxi(data[i], maxi(data[i+1], data[i+2])) > 20: centre_lit += 1
	for axis in 2:
		if centre_lit < 5 or minf(bars[axis], bars[axis+2]) == 0 or absf(bars[axis]-bars[axis+2]) * size[axis] > 1.01:
			bars[axis] = 0
			bars[axis+2] = 0
	return {"bars": bars, "detail": detail, "picture": picture}

func accept(result: Dictionary, generation: int, rotation: int, mirror: Vector2i) -> void:
	if generation != epoch or not wants_sample(): return
	var candidate := mirrored(turned(result.get("bars", Vector4.ZERO), -rotation), mirror)
	if estimating:
		estimating = false
		estimate_failed = candidate == Vector4.ZERO
		if not estimate_failed: draft = candidate
		return
	if result.is_empty():
		_failures += 1
		_hits = Vector2i.ZERO
		if _failures >= 3: detected = Vector4.ZERO
		return
	_failures = 0
	var detail := mirrored(turned(result.detail, -rotation), mirror)
	var picture := mirrored(turned(result.picture, -rotation), mirror)
	var resolution := Vector2(SAMPLE) if rotation % 180 == 0 else Vector2(SAMPLE.y,SAMPLE.x)
	for axis in 2:
		var other := axis + 2
		# A wide subtitle can be as bright as a returning picture. Only
		# classify a format change if both sides expand, or an entire edge
		# is already filled from the first line.
		var expanded := picture[axis] < detected[axis] - 0.001 and picture[other] < detected[other] - 0.001
		var occupied := false
		for side in [axis, other]:
			if detected[side] <= 0.0:
				# Compare early marks with this same edge once a stable band
				# exists. A shadow on the opposite side says nothing about it.
				if detail[side] > 0.0:
					_early_detail[side] = minf(_early_detail[side], detail[side])
				continue
			occupied = true
			var limit := detected[side] - 0.001
			if expanded or picture[side] == 0.0:
				detected[axis] = 0.0
				detected[other] = 0.0
				_early_detail[axis] = 1.0
				_early_detail[other] = 1.0
				_changes[axis] += 1
				break
			if detail[side] < limit:
				if (detected[side] - detail[side]) * resolution[axis] <= 1.01:
					detected[side] = detail[side]
				else:
					_protected |= 1 << side
					detected[side] = 0.0
		if occupied or _changes[axis] >= 2 or candidate[axis] == 0:
			_hits[axis] = 0
			continue
		var same := candidate[axis] == _previous[axis] and candidate[other] == _previous[other]
		_hits[axis] = _hits[axis] + 1 if same else 1
		if _hits[axis] >= 3:
			for side in [axis, other]:
				if (candidate[side] - _early_detail[side]) * resolution[axis] > 1.01:
					_protected |= 1 << side
				if not (_protected & (1 << side)):
					detected[side] = minf(candidate[side], _early_detail[side])
	_previous = candidate
