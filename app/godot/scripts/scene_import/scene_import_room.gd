extends RefCounted
## What stands around the viewer in an imported scene, for how sound behaves there: a small room, a hall, the
## open air. As a scene is read, what is solid near its entry is kept as a coarse block of cells, small enough
## to stay with it. From that, the room around any place in it is felt out later without touching a mesh.
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
const Data := preload("res://scripts/scene_import/scene_mesh_data.gd")
const CELLS := Vector3i(48, 48, 48)
## How far around the entry is looked at, in metres to each side, below and above. A wider hall is no different
## to hear; what is over a higher one counts as sky.
const REACH := Vector3(24, 4, 36)
const NARROWEST := 0.2
const RAYS := 240
## Of the lines that go well up, so many at most may end in the sky, and of the level ones so many must meet a
## wall, for a room to be one. Where many of all that rise leave the block, it is high and wide and could be
## either: not known.
const SKY := 0.45
const WALLED := 0.45
const UNSURE := 0.15

## {origin, cell, closed, bits}: `closed` has a bit for each side of the block beyond which the scene goes on
## (x low, x high, y, z). Empty when there is nothing to go by. `spawn` stands on the floor.
static func solid(root: Node3D, spawn: Vector3, core: AABB) -> Dictionary:
	var box := AABB(spawn - Vector3(REACH.x, REACH.y, REACH.x), Vector3(REACH.x * 2.0, REACH.y + REACH.z, REACH.x * 2.0))
	var near := box.intersection(core.grow(0.05))
	if near.size.x < NARROWEST or near.size.y < NARROWEST or near.size.z < NARROWEST or not near.is_finite(): return {}
	var cell := near.size / Vector3(CELLS)
	var bits := PackedByteArray()
	bits.resize(CELLS.x * CELLS.y * CELLS.z / 8)
	for item in Audit.drawables(root):
		var bounds: AABB = item.bounds
		if not item.node is MeshInstance3D or not item.mesh is ArrayMesh or not bounds.intersects(near) or _airy(item): continue
		var indices := 0
		for surface in item.mesh.get_surface_count(): indices += item.mesh.surface_get_array_index_len(surface)
		if indices > Layout.MAX_FLOOR_PROBE_INDICES: continue
		var shape := Data.shape(item.mesh)
		if shape != null: _mark(bits, near, cell, bounds, shape, Audit.to_root(item.node, root))
	var closed := 0
	for axis in 3:
		if near.position[axis] > core.position[axis] + cell[axis]: closed |= 1 << axis * 2
		if axis != 1 and near.end[axis] < core.end[axis] - cell[axis]: closed |= 2 << axis * 2
	return {"origin": near.position, "cell": cell, "closed": closed, "bits": bits}

## Leaves, grass and the like let sound through.
static func _airy(item: Dictionary) -> bool:
	for surface in item.mesh.get_surface_count():
		var material: Material = item.node.get_active_material(surface)
		var cut: bool = material is BaseMaterial3D and material.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.TRANSPARENCY_ALPHA_HASH] \
			or material is ShaderMaterial and material.get_shader_parameter("cutoff") != null # As scene_surface.gd writes it.
		if not cut: return false
	return true

## Lines through the middle of every cell, along each axis: a wall is met by those that run across it.
static func _mark(bits: PackedByteArray, near: AABB, cell: Vector3, bounds: AABB, shape: TriangleMesh, to_scene: Transform3D) -> void:
	var to_mesh := to_scene.affine_inverse()
	for axis in 3:
		var one := (axis + 1) % 3
		var two := (axis + 2) % 3
		var way := Vector3.ZERO
		way[axis] = 1.0
		var along := (to_mesh.basis * way).normalized()
		var start := maxf(near.position[axis], bounds.position[axis] - cell[axis])
		var end := minf(near.end[axis], bounds.end[axis] + cell[axis])
		var first := Vector2i(maxi(floori((bounds.position[one] - near.position[one]) / cell[one]), 0), maxi(floori((bounds.position[two] - near.position[two]) / cell[two]), 0))
		var last := Vector2i(mini(floori((bounds.end[one] - near.position[one]) / cell[one]), CELLS[one] - 1), mini(floori((bounds.end[two] - near.position[two]) / cell[two]), CELLS[two] - 1))
		for a in range(first.x, last.x + 1):
			for b in range(first.y, last.y + 1):
				var from := Vector3.ZERO
				from[axis] = start
				from[one] = near.position[one] + (a + 0.5) * cell[one]
				from[two] = near.position[two] + (b + 0.5) * cell[two]
				while from[axis] < end:
					var hit := shape.intersect_ray(to_mesh * from, along)
					if hit.is_empty(): break
					var at := floori(((to_scene * (hit.position as Vector3))[axis] - near.position[axis]) / cell[axis])
					if at >= CELLS[axis]: break
					var place := Vector3i.ZERO
					place[axis] = maxi(at, 0); place[one] = a; place[two] = b
					var index := (place.y * CELLS.z + place.z) * CELLS.x + place.x
					bits[index >> 3] |= 1 << (index & 7)
					# On with the next cell: one meeting in each is enough.
					from[axis] = near.position[axis] + (maxi(at, 0) + 1.001) * cell[axis]

## The room around `eye`, both in the scene's own space: {open}, with the cubic `volume` seen from there when it
## is not. Empty when the block does not reach there. Plain data in and out, so a worker can do it.
static func around(block: Dictionary, eye: Vector3) -> Dictionary:
	if block.is_empty(): return {}
	var cell: Vector3 = block.cell
	var bits: PackedByteArray = block.bits
	var from: Vector3 = (eye - (block.origin as Vector3)) / cell
	if from.x < 0.0 or from.y < 0.0 or from.z < 0.0 or from.x >= CELLS.x or from.y >= CELLS.y or from.z >= CELLS.z: return {}
	var step := cell[cell.min_axis_index()] * 0.5
	var up := [0, 0, 0] # Lines that ended in the sky, met something, left the block: 0, 1, -1.
	var slant := [0, 0, 0]
	var level := [0, 0, 0]
	var cubes := 0.0
	var met := 0
	for ray in RAYS: # Evenly over the whole sphere.
		var y := 1.0 - (ray + 0.5) * 2.0 / RAYS
		var turn := ray * 2.399963
		var far := _march(bits, from, Vector3(cos(turn) * sqrt(1.0 - y * y), y, sin(turn) * sqrt(1.0 - y * y)) * step / cell, int(block.closed), step)
		if y > 0.6: up[int(signf(far))] += 1
		elif y > 0.35: slant[int(signf(far))] += 1
		elif y > -0.35: level[int(signf(far))] += 1
		if far != 0.0: cubes += absf(far * far * far); met += 1
	if up[0] > (up[0] + up[1]) * SKY or level[0] > (level[0] + level[1] + level[2]) * (1.0 - WALLED): return {"open": true}
	if up[-1] + slant[-1] > RAYS * (1.0 - 0.35) / 2.0 * UNSURE: return {}
	return {"open": false, "volume": cubes / met * TAU * 2.0 / 3.0}

## How far until something solid; to where the block ends though the scene goes on, as a negative number; 0 for
## out into the open.
static func _march(bits: PackedByteArray, from: Vector3, by: Vector3, closed: int, step: float) -> float:
	# The viewer may sit in a chair: the first cell and a half do not count.
	var skip := 1.5 / maxf(absf(by.x), maxf(absf(by.y), absf(by.z)))
	var count := ceili(skip)
	while true:
		var at := from + by * count
		for axis in 3:
			if at[axis] < 0.0: return -step * count if closed & (1 << axis * 2) else 0.0
			if at[axis] >= CELLS[axis]: return -step * count if closed & (2 << axis * 2) else 0.0
		var index := (int(at.y) * CELLS.z + int(at.z)) * CELLS.x + int(at.x)
		if bits[index >> 3] & (1 << (index & 7)): return step * count
		count += 1
	return 0.0
