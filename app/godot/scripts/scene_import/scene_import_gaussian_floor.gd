extends RefCounted
## Local support for teleportation, inferred from the centres of gravity-aligned
## Gaussians. The camera origin and metres come from ToolScan. Never modify the
## cloud or infer a floor across missing cells. Built on the import worker.

const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
const STEP := .20
const MAX_SLOPE_DEGREES := 30.0
# Tolerate rounding the normal of a plane exactly at the limit to float32.
const MIN_NORMAL_Y := cos(deg_to_rad(MAX_SLOPE_DEGREES)) - .000001
const LEVEL_DEGREES := 5.0
const MAX_POINTS := 240000
const MAX_COLUMNS := 24000
const FOOT_RADIUS := .22
const HEADROOM := 1.8

class Column:
	var samples := PackedFloat32Array()
	var level := INF
	var centre := Vector3.ZERO
	var normal := Vector3.ZERO
	var visited := false
	var connected := false

	func altitude(at: Vector3) -> float:
		return centre.y - (normal.x * (at.x - centre.x) + normal.z * (at.z - centre.z)) / normal.y

	## Lowest dense band, ignoring isolated outliers below a real floor.
	## Keep all heights for rejecting walls, furniture and overhangs.
	func measure() -> void:
		samples.sort()
		var count := samples.size()
		var need := maxi(3, ceili(count * .08))
		if count < need: return
		var start := 0
		for i in count:
			while samples[i] - samples[start] > .16: start += 1
			if i - start + 1 < need: continue
			var end := i
			while end + 1 < count and samples[end + 1] - samples[start] <= .16: end += 1
			level = (samples[(start + end) / 2] + samples[(start + end + 1) / 2]) * .5
			return

	func occupied(low: float, high: float) -> bool:
		if samples.size() < 2: return false
		var index := samples.bsearch(low)
		return index + 1 < samples.size() and samples[index + 1] <= high

var spawn := Transform3D.IDENTITY
var _columns := {}
var _flat := 0
var _ramps := 0

static func _key(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / STEP + .5), floori(p.z / STEP + .5))

static func build(points: PackedVector3Array, axes: Basis, eye: Vector3, metre: float = 1.0) -> RefCounted:
	if points.size() < 96 or not eye.is_finite() or not is_finite(metre) or metre <= 0: return null
	var ground := new()
	if not ground._collect(points, axes, eye): return null
	if not ground._find_floor(eye) or not ground._choose_spawn(metre): return null
	return ground

func summary() -> Dictionary:
	return {"flat_cells": _flat, "ramp_cells": _ramps, "cell_m": STEP}

func _collect(points: PackedVector3Array, axes: Basis, eye: Vector3) -> bool:
	# Deterministic stratification bounds import work without taking the same
	# scanline column every time when the number of rows divides the budget.
	var amount := mini(MAX_POINTS, points.size())
	var stride := float(points.size()) / amount
	var extent := 32.0
	for i in amount:
		var index := mini(points.size() - 1, int((i + ((i * 997) % 1021) / 1021.0) * stride))
		var p := axes * points[index]
		var delta := p - eye
		if not p.is_finite() or absf(delta.x) > extent or absf(delta.z) > extent or absf(delta.y) > 10: continue
		var key := _key(p)
		var column: Column = _columns.get(key)
		if column == null:
			# Keep nearby landings in a large scan even when the distant
			# samples exhaust the budget. At most 151 x 151 cells remain.
			if _columns.size() >= MAX_COLUMNS:
				extent = 15.0
				var radius := roundi(extent / STEP)
				var origin := _key(eye)
				for k: Vector2i in _columns.keys():
					if maxi(absi(k.x - origin.x), absi(k.y - origin.y)) > radius: _columns.erase(k)
				if absf(delta.x) > extent or absf(delta.z) > extent: continue
			column = Column.new()
			_columns[key] = column
		column.samples.append(p.y)
	for column: Column in _columns.values(): column.measure()
	return _columns.size() >= 32

## Least-squares plane through neighbouring column medians. Requiring a spread
## in both directions rules out a thin wall. A step must not become a ramp.
func _fit(key: Vector2i, cell: Column, radius: int) -> void:
	if not is_finite(cell.level): return
	var n := 0
	var sum := Vector3.ZERO
	var square := Vector3.ZERO
	var cross := Vector3.ZERO
	for z in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var other: Column = _columns.get(key + Vector2i(x, z))
			if other == null or absf(other.level - cell.level) > .30 * radius: continue
			var v := Vector3(x * STEP, other.level - cell.level, z * STEP)
			sum += v
			square += v * v
			cross += Vector3(v.y * v.x, v.x * v.z, v.y * v.z)
			n += 1
	if n < (6 if radius == 1 else 15): return
	var mean := sum / float(n)
	square -= mean * sum
	cross -= Vector3(mean.y * sum.x, mean.x * sum.z, mean.y * sum.z)
	var det := square.x * square.z - cross.y * cross.y
	if det < .006: return
	var dx := (cross.x * square.z - cross.z * cross.y) / det
	var dz := (cross.z * square.x - cross.x * cross.y) / det
	var bias := mean.y - dx * mean.x - dz * mean.z
	var residual := square.y - dx * cross.x - dz * cross.z
	if absf(bias) > .065 or residual > n * .04 * .04: return
	var normal := Vector3(-dx, 1, -dz).normalized()
	# A larger neighbourhood smooths disparity noise. Do not turn a locally
	# steep face into a landing by averaging in the flat floor beside it.
	if radius > 1 and cell.normal.y < MIN_NORMAL_Y and normal.y >= MIN_NORMAL_Y: return
	cell.normal = normal
	cell.centre = Vector3(key.x * STEP, cell.level + bias, key.y * STEP)

func _find_floor(eye: Vector3) -> bool:
	for key: Vector2i in _columns:
		var cell: Column = _columns[key]
		_fit(key, cell, 1)
		if cell.normal.y > 0: _fit(key, cell, 2)
	# A table sometimes has a very clean plane too. Require a broad connected
	# region with enough evidence at plausible floor level below the camera.
	# Follow a gradual slope away from this band, including uphill above it.
	for start: Vector2i in _columns:
		var seed: Column = _columns[start]
		if seed.visited or seed.normal.y < MIN_NORMAL_Y: continue
		var patch: Array[Vector2i] = [start]
		seed.visited = true
		var head := 0
		var anchors := 0
		var bounds := Rect2i(start, Vector2i.ONE)
		while head < patch.size():
			var key := patch[head]
			head += 1
			var cell: Column = _columns[key]
			var below := eye.y - cell.centre.y
			if below >= 1.10 and below <= 2.55: anchors += 1
			bounds = bounds.expand(key)
			for offset: Vector2i in Layout.NEIGHBOURS:
				var next := key + offset
				var neighbour: Column = _columns.get(next)
				if neighbour == null or neighbour.visited or neighbour.normal.y < MIN_NORMAL_Y: continue
				if absf(cell.altitude(neighbour.centre) - neighbour.centre.y) > .08: continue
				neighbour.visited = true
				patch.append(next)
		if patch.size() < 32 or anchors < 8 or mini(bounds.size.x, bounds.size.y) < 4: continue
		for key in patch:
			var cell: Column = _columns[key]
			cell.connected = true
			if cell.normal.y >= cos(deg_to_rad(LEVEL_DEGREES)): _flat += 1
			else: _ramps += 1
	return _flat + _ramps > 0

## A wall or a low ceiling can split the same floor into separate rooms. Only
## count landings with full clearance when choosing the largest open stretch.
func _choose_spawn(metre: float) -> bool:
	var open := {}
	var detail := Vector3.ZERO
	var weight := 0
	for key: Vector2i in _columns:
		var cell: Column = _columns[key]
		if cell.connected and standable(cell.centre, metre): open[key] = true
		# As with triangle counts on meshes, look toward the model's detail.
		# Discount the floor itself so a dense patch at the feet cannot win.
		var count := cell.samples.size()
		if cell.connected: count -= cell.samples.bsearch(cell.centre.y + .24)
		detail += Vector3(key.x * STEP, 0, key.y * STEP) * count
		weight += count
	if open.is_empty(): return false
	var largest := {}
	var centre := Vector2.ZERO
	for start: Vector2i in open.keys():
		if not open.erase(start): continue
		var queue: Array[Vector2i] = [start]
		var inside := {}
		var sum := Vector2.ZERO
		var head := 0
		while head < queue.size():
			var key := queue[head]
			head += 1
			inside[key] = true
			sum += Vector2(key)
			var cell: Column = _columns[key]
			for offset: Vector2i in Layout.NEIGHBOURS:
				var next := key + offset
				if not open.has(next): continue
				var other: Column = _columns[next]
				if absf(cell.altitude(other.centre) - other.centre.y) > .08: continue
				open.erase(next)
				queue.append(next)
		if inside.size() > largest.size():
			largest = inside
			centre = sum / float(inside.size())
	var best := INF
	var point := Vector3.ZERO
	var edge_cost := pow(64.0 / STEP + 1.0, 2.0) * 4.0
	for key: Vector2i in largest:
		var score := Layout.interior_score(key, centre, largest, edge_cost)
		if score < best:
			point = _columns[key].centre
			best = score
	spawn = Layout.floor_spawn(point, detail / weight if weight > 0 else point)
	return true

## Check the whole footprint, including the support under the marker's rim.
## The scene may have been resized, the viewer and clearance have not.
func standable(point: Vector3, metre: float = 1.0) -> bool:
	var cell: Column = _columns.get(_key(point))
	if cell == null or not cell.connected or absf(cell.altitude(point) - point.y) > .08: return false
	var radius := FOOT_RADIUS * metre
	var reach := ceili(radius / STEP + .5)
	if reach > 16: return false
	var centre := _key(point)
	for z in range(-reach, reach + 1):
		for x in range(-reach, reach + 1):
			var key := centre + Vector2i(x, z)
			var px := maxf(0, absf(key.x * STEP - point.x) - STEP * .5)
			var pz := maxf(0, absf(key.y * STEP - point.z) - STEP * .5)
			if px * px + pz * pz > radius * radius: continue
			var other: Column = _columns.get(key)
			if other == null or not other.connected: return false
			var expected := cell.altitude(other.centre)
			if absf(other.centre.y - expected) > .08: return false
			if other.occupied(other.centre.y + maxf(.16, .24 * metre), point.y + HEADROOM * metre): return false
	return true

## Traverse exactly the XZ cells touched by the arc segment. No per-frame
## point-cloud scans, no triangulation across an unobserved gap.
func segment(a: Vector3, b: Vector3, metre: float = 1.0) -> Dictionary:
	var delta := b - a
	var key := _key(a)
	var direction := Vector2i(int(signf(delta.x)), int(signf(delta.z)))
	var tx := ((key.x + .5 * direction.x) * STEP - a.x) / delta.x if direction.x else INF
	var tz := ((key.y + .5 * direction.y) * STEP - a.z) / delta.z if direction.y else INF
	var step_x := STEP / absf(delta.x) if direction.x else INF
	var step_z := STEP / absf(delta.z) if direction.y else INF
	var t := 0.0
	while t < 1.0:
		var end := minf(1.0, minf(tx, tz))
		var cell: Column = _columns.get(key)
		if cell != null and end > t:
			var hit := _intersect(cell, a + t * delta, a + end * delta, metre)
			if not hit.is_empty(): return hit
		if tx <= end:
			tx += step_x
			key.x += direction.x
		if tz <= end:
			tz += step_z
			key.y += direction.y
		t = end
	return {}

func _intersect(cell: Column, a: Vector3, b: Vector3, metre: float) -> Dictionary:
	var surface := cell.normal.y > 0.0
	var tolerance := clampf(.045 * metre, .035, .095)
	var low := minf(a.y, b.y) - tolerance
	var high := maxf(a.y, b.y) + tolerance
	# Do not treat floor samples as obstacles. A vertical wall, furniture
	# above that floor or a low ceiling must stop the arc before the landing.
	if surface: low = maxf(low, cell.centre.y + .16)
	if high > low and cell.occupied(low, high):
		return {"position": a, "normal": Vector3.ZERO, "surface": false}
	if surface:
		var start := (a - cell.centre).dot(cell.normal)
		var stop := (b - cell.centre).dot(cell.normal)
		if start >= -.001 and stop <= .001 and stop < start:
			return {"position": a.lerp(b, clampf(start / (start - stop), 0, 1)), "normal": cell.normal, "surface": true}
	return {}
