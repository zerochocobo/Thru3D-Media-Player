extends RefCounted
## A short, per-open vote over small, uncropped frames. No file access, renderer
## or scene state on the worker. Only the votes outlive each sample.
const Geometry := preload("res://scripts/video_geometry.gd")
const SIZE := Vector2i(160, 96)
const DETAIL_SIZE := Vector2i(640, 320)
# Relative playback time, never a seek. A large jump consumes missed windows.
const REVIEWS_US := [10000000, 30000000, 60000000]
# Initial intervals in ms, then at most three seconds between checks during a long fade.
const DELAYS := [0, 180, 370, 750, 1300, 2400]
const MAX_ATTEMPTS := 19
enum Shape { OTHER, TWO, SQUARE, WIDE }
enum Result { UNKNOWN, FLAT, VR180_SBS, VR180_MONO, VR360_TB, VR360_MONO, FLAT_SBS, AMBIGUOUS }

var shape: int
var next_ms := 0
var attempts := 0
var picture_attempts := 0
var series_hint := false
var votes := {}
var busy := false
var last_pts := -1
var manual := false
var fallback := {}
var origin_us := -1
var review_at := -1
var reviews := 0
var samples := 0
var details := 0
var saw_flat := false
var extended_review := false
var panorama_windows := 0

func ready(pts: int, paused: bool) -> bool:
	if samples == 0: origin_us = maxi(0, pts)
	if review_at < 0: return true
	if paused: return false
	# Treat a backwards seek as a new opportunity, without restarting the budget.
	if pts < last_pts: origin_us = pts - REVIEWS_US[reviews]
	if pts - origin_us < review_at: return false
	while reviews < REVIEWS_US.size() and pts - origin_us >= REVIEWS_US[reviews]:
		reviews += 1
	review_at = -1
	attempts = 0
	picture_attempts = 0
	votes.clear()
	return true

func wants_detail() -> bool:
	if shape != Shape.TWO: return false
	# First try the cheap probe. Read the decoder again, never enlarge a thumbnail.
	if manual or reviews > 0: return true
	return picture_attempts > 0 and picture_attempts <= 3

func defer_result(result: int, paused: bool) -> bool:
	if manual or paused or shape not in [Shape.TWO, Shape.SQUARE]: return false
	if result in [Result.VR180_SBS, Result.VR180_MONO, Result.VR360_TB]: return false
	if result == Result.VR360_MONO: panorama_windows += 1
	if result == Result.VR360_MONO and panorama_windows >= 2 and not saw_flat and reviews >= 2: return false
	var elapsed := last_pts - origin_us
	while reviews < REVIEWS_US.size() and REVIEWS_US[reviews] <= elapsed + 1000000:
		reviews += 1
	if reviews >= REVIEWS_US.size(): return false
	# Stop checking ordinary flat films after 30 s. Long black intros and
	# numbered VR titles justify extra observations, but never a layout guess.
	if reviews >= 2 and not extended_review: return false
	review_at = REVIEWS_US[reviews]
	return true

func confirmed(result: int) -> int:
	# A single wrap-like shot cannot turn a flat film into a panorama.
	if reviews > 0 and votes.get(result, 0) < 2: return Result.UNKNOWN
	if not manual and result == Result.VR360_MONO and (saw_flat or panorama_windows < 2):
		return Result.UNKNOWN
	return result

static func candidate(stated: Dictionary, width: int, height: int, format: Dictionary) -> int:
	if width <= 0 or height <= 0 or stated.has("geometry") or stated.has("stereo") or stated.has("alpha") \
			or stated.has("last_mode") or format.get("insv", false) \
			or format.get("spatial_video", false) or absf(float(format.get("pixel_aspect", 1.0)) - 1.0) > 0.02 \
			or str(format.get("stereo_mode", "")).to_lower() not in ["", "mono", "unknown", "none"]:
		return Shape.OTHER
	var aspect := float(width) / height
	if absf(aspect - 2.0) <= 0.02: return Shape.TWO
	if absf(aspect - 1.0) <= 0.04: return Shape.SQUARE
	if aspect >= 3.2: return Shape.WIDE
	return Shape.OTHER

static func layout(result: int) -> Dictionary:
	var geometry := Geometry.Geometry.FLAT
	if result in [Result.VR180_SBS, Result.VR180_MONO]: geometry = Geometry.Geometry.HALF_EQUIRECT
	if result in [Result.VR360_TB, Result.VR360_MONO]: geometry = Geometry.Geometry.EQUIRECT_360
	return {"geometry": geometry, "stereo": result in [Result.VR180_SBS, Result.VR360_TB, Result.FLAT_SBS],
		"top_bottom": result == Result.VR360_TB, "stereo_half": false, "swap": false}

func vote(result: int, paused: bool) -> int:
	attempts += 1
	samples += 1
	if result == Result.FLAT: saw_flat = true
	if result == Result.UNKNOWN and picture_attempts == 0:
		if attempts >= 5 or (reviews > 0 and attempts == 4): extended_review = true
		next_ms = Time.get_ticks_msec() + (DELAYS[attempts] if attempts < DELAYS.size() else 3000)
		return Result.UNKNOWN
	picture_attempts += 1
	next_ms = Time.get_ticks_msec() + DELAYS[1]
	if result == Result.UNKNOWN or result == Result.AMBIGUOUS: return Result.UNKNOWN
	votes[result] = int(votes.get(result, 0)) + 1
	# There is only one distinct picture when paused. Never count it twice.
	return result if paused or votes[result] >= 2 else Result.UNKNOWN

func expired(paused: bool) -> bool:
	if manual: return paused or attempts >= 5
	if reviews > 0: return attempts >= 4
	return picture_attempts >= 5 if picture_attempts > 0 else attempts >= MAX_ATTEMPTS

func unresolved_layout() -> Dictionary:
	if manual: return {} # Retain the user's existing choice on a failed recheck.
	# A flat vote blocks a size-only guess. Black frames do not establish a format.
	if saw_flat or (picture_attempts == 0 and not series_hint):
		return layout(Result.FLAT)
	return fallback

## Compare patches at corresponding positions in both eyes, allowing a local
## horizontal disparity. Ignore featureless walls, bars and one repeated logo.
static func _pair(pixels: PackedByteArray, tb: bool) -> float:
	var w := SIZE.x
	var eye_width := w if tb else w / 2
	var eye_height := SIZE.y / 2 if tb else SIZE.y
	var offset := w * eye_height if tb else eye_width
	var textured := 0
	var matches := 0
	var coverage := 0
	for row in 6:
		for col in 8:
			# Corner logos can belong to just one eye.
			if (col == 0 or col == 7) and (row < 2 or row >= 4): continue
			var x := 9 + col * (eye_width - 18) / 7
			var y := 4 + row * (eye_height - 9) / 5
			var start := (y - 3) * w + x - 3
			var sum := 0
			var squares := 0
			var horizontal := 0
			for j in 4:
				var line := start + j * 2 * w
				horizontal += absi(pixels[line] - pixels[line + 6])
				for i in 4:
					var v := pixels[line + i * 2]
					sum += v
					squares += v * v
			var variance := squares * 16 - sum * sum
			if variance < 16 * 16 * 36 or horizontal < 16: continue
			textured += 1
			var limit := 16 * 36 + variance / 32
			for shift in range(-5, 6):
				var error := 0
				for j in 4:
					var p := start + j * 2 * w
					for i in 4:
						var delta := pixels[p] - pixels[p + offset + shift]
						error += delta * delta
						p += 2
					if error > limit: break
				if error <= limit:
					matches += 1
					coverage |= 1 << ((row / 3) * 2 + col / 4)
					break
	if textured < 6: return -1.0
	if matches < 6 or coverage in [0, 1, 2, 4, 8]: return 0.0
	return float(matches) / textured

## A close foreground can occlude most corresponding blocks. Check the background
## independently at both sides of the eyes, outside the top/bottom logo areas.
## Pool 2x4 pixels, then subtract each row's mean so a shared horizon or fade
## contributes no evidence. Correlation tolerates different eye exposure.
static func _side_correlation(pixels: PackedByteArray, x: int) -> float:
	var xx := 0
	var yy := 0
	var xy := 0
	var coverage := 0
	for row in 12:
		var sx := 0
		var sy := 0
		var ax := 0
		var ay := 0
		var cross := 0
		for col in 6:
			var p := (24 + row * 4) * SIZE.x + x + col * 2
			var a := 0
			var b := 0
			for j in 4:
				a += pixels[p] + pixels[p + 1]
				b += pixels[p + 80] + pixels[p + 81]
				p += SIZE.x
			sx += a
			sy += b
			ax += a * a
			ay += b * b
			cross += a * b
		ax = 6 * ax - sx * sx
		ay = 6 * ay - sy * sy
		cross = 6 * cross - sx * sy
		xx += ax
		yy += ay
		xy += cross
		if mini(ax, ay) >= 48 * 48 * 36 and cross > 0 and cross * cross > 0.49 * ax * ay:
			coverage |= 1 << (row / 4)
	if coverage not in [3, 5, 6, 7] or mini(xx, yy) * 4 < maxi(xx, yy): return 0.0
	return xy / sqrt(float(xx) * yy)

static func _paired_sides(pixels: PackedByteArray) -> bool:
	var left := _side_correlation(pixels, 0)
	if left < 0.72: return false
	var right := _side_correlation(pixels, 68)
	return right >= 0.72 and left + right >= 1.62

static func _row_deviation(pixels: PackedByteArray, y: int) -> float:
	var sum := 0
	var squares := 0
	for x in range(20, SIZE.x - 20):
		var v := pixels[y * SIZE.x + x]
		sum += v
		squares += v * v
	var count := SIZE.x - 40
	return sqrt(maxf(0.0, float(squares * count - sum * sum))) / count

## In an equirectangular picture each pole converges to one point. Test
## several rows in from the edges as well, to reject letterbox bars.
static func _poles(pixels: PackedByteArray) -> bool:
	var middle := 0.0
	for y in [30, 40, 48, 56, 66]: middle += _row_deviation(pixels, y) / 5.0
	if middle < 12.0: return false
	var growing := false
	for side in [0, SIZE.y - 1]:
		var step := 1 if side == 0 else -1
		var edge := _row_deviation(pixels, side)
		var near := _row_deviation(pixels, side + 3 * step)
		var inner := _row_deviation(pixels, side + 12 * step)
		if edge > middle * 0.47 or near > middle * 0.75: return false
		if near > 2.0 and inner > edge + 6.0 and near < inner * 0.95: growing = true
	return growing

static func _wraps(pixels: PackedByteArray) -> bool:
	var seam := 0
	var inside := 0
	for y in range(24, SIZE.y - 24):
		var a := y * SIZE.x
		var b := a + SIZE.x - 1
		seam += absi(pixels[a] - pixels[b])
		inside += absi(pixels[a] - pixels[a + 1]) + absi(pixels[b] - pixels[b - 1])
	return inside > 240 and seam < inside

static func _letterboxed(pixels: PackedByteArray) -> bool:
	var dark := 0
	for x in range(20, 140, 3):
		if pixels[3 * SIZE.x + x] < 20 and pixels[92 * SIZE.x + x] < 20: dark += 1
	return dark >= 38

## Repeated shapes in a flat film can match some of the blocks. If the picture
## has detail across the middle with no cut between eyes, veto the size guess.
static func _continuous_middle(pixels: PackedByteArray) -> bool:
	var middle := 0
	var neighbors := 0
	for y in range(16, 80):
		var p := y * SIZE.x + 80
		middle += absi(pixels[p] - pixels[p - 1])
		for offset in [-5, -2, 2, 5]:
			neighbors += absi(pixels[p + offset] - pixels[p + offset - 1])
	return neighbors > 4 * 64 * 3 and middle * 3 <= neighbors

## Match distinctive patches across the two eyes. The horizontal search spans
## 20% of one eye. Reject a repeating texture when another offset fits as well.
## Central rows only, well away from credits, corner logos and horizontal bars.
static func _detail_pair(pixels: PackedByteArray, bars: bool) -> bool:
	const W := DETAIL_SIZE.x
	const EYE := W / 2
	var textured := 0
	var matched := 0
	var shifted := 0
	var min_shift := 64
	var max_shift := -64
	var coverage := 0
	for row in 6:
		for col in 8:
			var x := 20 + col * 40
			var y := 60 + row * 40
			var start := y * W + x
			var contrast := 0
			# Select a local corner rather than a uniform wall or horizon.
			for dy in range(-10, 11, 10):
				for dx in range(-10, 11, 10):
					var p := (y + dy) * W + x + dx
					var h := absi(pixels[p-3] - pixels[p+3])
					var v := absi(pixels[p-3*W] - pixels[p+3*W])
					var strength := mini(h, v) * 2 + maxi(h, v)
					if strength > contrast:
						contrast = strength
						start = p
			if contrast < 36: continue
			var sum := 0
			var squares := 0
			for j in 4:
				var line := start + (j * 2 - 3) * W - 3
				for k in 4:
					var value := pixels[line + k * 2]
					sum += value
					squares += value * value
			var variance := squares * 16 - sum * sum
			if variance < 256 * 64: continue
			textured += 1
			var limit := 16 * 25 + variance / 48
			var best := limit * 2
			var alternative := best
			var disparity := 0
			var u := start % W
			for shift in range(maxi(-64, 3-u), mini(64, EYE-4-u) + 1):
				var error := 0
				for j in 4:
					var p := start + (j * 2 - 3) * W - 3
					for k in 4:
						var delta := pixels[p] - pixels[p + EYE + shift]
						error += delta * delta
						p += 2
					if error >= alternative: break
				if error < best:
					if absi(shift - disparity) > 3: alternative = best
					best = error
					disparity = shift
				elif absi(shift - disparity) > 3 and error < alternative:
					alternative = error
			if best > limit or alternative < best * 1.6 + 100: continue
			matched += 1
			min_shift = mini(min_shift, disparity)
			max_shift = maxi(max_shift, disparity)
			if absi(disparity) >= 1: shifted += 1
			coverage |= 1 << ((row / 3) * 2 + col / 4)
	# Some VR encodes are padded too. Demand support in every quadrant,
	# with parallax, before overruling the letterbox protection.
	if bars and (coverage != 15 or shifted < 8 or max_shift - min_shift < 3): return false
	return matched >= 8 and matched * 4 >= textured and shifted >= 4 and coverage in [7, 11, 13, 14, 15]

static func classify_detail(image: Image, reviewing := false) -> int:
	if image == null or image.get_size() != DETAIL_SIZE: return Result.UNKNOWN
	image.convert(Image.FORMAT_L8)
	var pixels := image.get_data()
	image.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_BILINEAR)
	var coarse := classify(image, Shape.TWO)
	var small := image.get_data()
	var bars := _letterboxed(small)
	if _detail_pair(pixels, bars): return Result.VR180_SBS
	if bars: return Result.FLAT if coarse != Result.UNKNOWN else Result.UNKNOWN
	# A delayed switch from flat to stereo requires fine features on both
	# frames, even if the downsampled patches happened to line up.
	if reviewing and coarse == Result.VR180_SBS: return Result.AMBIGUOUS
	# Repeated buildings and patterns can agree after downsampling. Respect a
	# continuous flat picture if the finer search did not confirm stereo.
	if coarse == Result.VR180_SBS and _continuous_middle(small) and not _poles(small):
		return Result.FLAT
	return coarse

static func classify(image: Image, kind: int) -> int:
	if image == null or image.get_size() != SIZE or kind == Shape.OTHER: return Result.UNKNOWN
	image.convert(Image.FORMAT_L8)
	var pixels := image.get_data()
	var visible := 0
	for y in range(24, 72, 2):
		for x in range(0, SIZE.x, 4):
			if pixels[y * SIZE.x + x] > 24: visible += 1
	if visible < 96: return Result.UNKNOWN # No active picture outside the logo/subtitle margins.
	var score := _pair(pixels, kind == Shape.SQUARE)
	if score >= 0.58:
		if kind == Shape.SQUARE: return Result.VR360_TB
		return Result.VR180_SBS if kind == Shape.TWO else Result.FLAT_SBS
	if kind == Shape.TWO and _paired_sides(pixels): return Result.VR180_SBS
	if _letterboxed(pixels): return Result.FLAT
	if score < 0.0: return Result.UNKNOWN
	if score > 0.30:
		if kind == Shape.TWO and not _poles(pixels) and _continuous_middle(pixels): return Result.FLAT
		return Result.AMBIGUOUS
	if kind != Shape.WIDE and _poles(pixels):
		if kind == Shape.SQUARE: return Result.VR180_MONO
		if _wraps(pixels): return Result.VR360_MONO
	return Result.FLAT
