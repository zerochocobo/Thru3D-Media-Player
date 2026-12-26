extends RefCounted
## Detect one persistent vertical registration error in a native stereo VR180 source.
## Analyse the film straight ahead, independent of gaze, roll, zoom and rendered overlays.
## Neither an individual object nor a single frame can move the picture.
const StereoView := preload("res://scripts/stereo_view.gd")
const SIZE := Vector2i(1000, 160)
const CROP := Vector4(0.1875, 0.4, 0.625, 0.2)
const EYE := 800.0 # uncropped eye height in sample pixels
const MIN_ERROR := 1.8 # ~0.4 degrees. Prefer missing small errors to moving a good picture.
const MAX_ERROR := 6.8
const MAX_READS := 16
const REQUIRED := 4

var top_bottom := false
var busy := false
var last_pts := -1
var next_ms := 0
var reads := 0
var done := false
var percent := 0.0 # raw second eye minus first, as for StereoView
var votes: Array[float] = []

static func crop(tb: bool) -> Vector4:
	return Vector4(CROP.y, CROP.x, CROP.w, CROP.z) if tb else CROP

static func size_for(tb: bool) -> Vector2i:
	return Vector2i(SIZE.y, SIZE.x) if tb else SIZE

func ready(pts: int, now: int) -> bool:
	if busy or done or now < next_ms or pts < 0 or (last_pts >= 0 and absi(pts - last_pts) < 180000): return false
	last_pts = pts
	# Don't spend the entire sample budget on black frames or a title sequence.
	# Once a usable scene appears, confirm it without waiting through another cut.
	next_ms = now + (1800 if reads >= 2 and votes.is_empty() else 450)
	reads += 1
	busy = true
	return true

## An unreadable sample (INF) abstains. A good match with no error is a vote to keep zero.
func observe(error: float) -> void:
	busy = false
	if done: return
	done = reads >= MAX_READS
	if not is_finite(error) or absf(error) > MAX_ERROR: return
	votes.append(error)
	if votes.size() < REQUIRED: return
	var sorted: Array[float] = votes.duplicate()
	sorted.sort()
	var median := (sorted[(sorted.size() - 1) >> 1] + sorted[sorted.size() >> 1]) * 0.5
	var agree := 0
	for value in votes:
		if absf(value - median) <= 0.65: agree += 1
	if agree < REQUIRED or agree * 5 < votes.size() * 4: return
	done = true
	if absf(median) >= MIN_ERROR:
		percent = snappedf(median * 100.0 / EYE, StereoView.VERTICAL_STEP)

## In equirectangular pictures a horizontal stereo pair has curved epipolar lines.
## Equal world height/depth implies tan(latitude) / cos(longitude) is the same
## in both eyes. Subtract this expected row change before voting on a shift.
static func natural_dy(x: float, y: float, dx: float) -> float:
	var unit := PI / EYE
	return atan(tan(y * unit) * cos((x + dx) * unit) / cos(x * unit)) / unit - y

## Worker only. Use the same two centres and 160x160 windows for either packing.
static func measure(image: Image, tb: bool) -> float:
	if image == null or image.get_size() != size_for(tb): return INF
	image.convert(Image.FORMAT_L8)
	var first := image.get_region(Rect2i(0 if tb else 20, 20 if tb else 0, 160, 160))
	var second := image.get_region(Rect2i(0 if tb else 820, 820 if tb else 0, 160, 160))
	var left := first.get_data()
	var right := second.get_data()
	first.resize(80, 80, Image.INTERPOLATE_BILINEAR)
	second.resize(80, 80, Image.INTERPOLATE_BILINEAR)
	var small_l := first.get_data()
	var small_r := second.get_data()
	var matches: Array[Vector3] = []
	var errors: Array[float] = []
	for y in [-44, 0, 44]:
		for x in [-42, -14, 14, 42]:
			var offset := _match(small_l, small_r, left, right, x, y)
			if not is_finite(offset.y): continue
			var error := offset.y - natural_dy(x, y, offset.x)
			matches.append(Vector3(x, y, error))
			errors.append(error)
	if errors.size() < 4: return INF
	errors.sort()
	var median := (errors[(errors.size() - 1) >> 1] + errors[errors.size() >> 1]) * 0.5
	var count := 0
	var lo := Vector2(80, 80)
	var hi := -lo
	for hit in matches:
		if absf(hit.z - median) > 0.85: continue
		var where := Vector2(hit.x, hit.y)
		lo = lo.min(where)
		hi = hi.max(where)
		count += 1
	if count < 4 or count * 4 < matches.size() * 3 or hi.x - lo.x < 56 or hi.y == lo.y: return INF
	return median

## Coarse exhaustive search on a half-size patch, then refine only a distinct peak.
## All positions are relative to the corresponding optical centre, positive y down.
static func _match(a: PackedByteArray, b: PackedByteArray, left: PackedByteArray, right: PackedByteArray, x: int, y: int) -> Vector2:
	var origin := (40 + (y >> 1)) * 80 + 40 + (x >> 1)
	var best := -1.0
	var peak := Vector2i.ZERO
	var scores := PackedFloat32Array()
	var min_dx := maxi(-29, -34 - (x >> 1))
	var max_dx := mini(10, 34 - (x >> 1))
	var width := max_dx - min_dx + 1
	for dy in range(-4, 5):
		for dx in range(min_dx, max_dx + 1):
			var score := _score(a, b, origin, origin + dy * 80 + dx, 80, 6)
			scores.append(score)
			if score > best:
				peak = Vector2i(dx, dy)
				best = score
	if best < 0.68: return Vector2.INF
	for row in 9:
		for col in width:
			if absi(col + min_dx - peak.x) <= 2 and absi(row - 4 - peak.y) <= 1: continue
			if scores[row * width + col] >= best - 0.06: return Vector2.INF
	origin = (80 + y) * 160 + 80 + x
	peak *= 2
	var at := peak
	best = -1.0
	for dy in range(peak.y - 2, peak.y + 3):
		for dx in range(peak.x - 2, peak.x + 3):
			if absi(x + dx) > 68: continue
			var score := _score(left, right, origin, origin + dy * 160 + dx, 160, 12)
			if score > best:
				at = Vector2i(dx, dy)
				best = score
	if best < 0.76 or absi(at.y) >= 8: return Vector2.INF
	var index := origin + at.y * 160 + at.x
	var above := _score(left, right, origin, index - 160, 160, 12)
	var below := _score(left, right, origin, index + 160, 160, 12)
	var bend := 2.0 * best - above - below
	if bend < 0.012 or above > best or below > best: return Vector2.INF
	# An exact match already gives the peak. Fitting it to asymmetrically
	# sampled neighbours would bias a perfect integer translation.
	if best >= 0.99999: return Vector2(at)
	return Vector2(at.x, at.y + 0.5 * (below - above) / bend)

## Normalised correlation. Flat blocks have no usable registration.
static func _score(a: PackedByteArray, b: PackedByteArray, i: int, j: int, stride: int, radius: int) -> float:
	var sa := 0
	var sb := 0
	var aa := 0
	var bb := 0
	var ab := 0
	for y in range(-radius, radius, 2):
		var row := y * stride
		for x in range(-radius, radius, 2):
			var u := a[i + row + x]
			var v := b[j + row + x]
			sa += u
			sb += v
			aa += u * u
			bb += v * v
			ab += u * v
	var n := radius * radius # step 2
	var va := aa * n - sa * sa
	var vb := bb * n - sb * sb
	if mini(va, vb) < 25 * n * n: return -1.0
	return (ab * n - sa * sb) / sqrt(float(va) * vb)
