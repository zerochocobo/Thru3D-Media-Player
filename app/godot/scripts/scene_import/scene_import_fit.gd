extends RefCounted
## Makes a scene fit the headset with everything in it. What counts there is how many triangles and
## how many separate draws a scene has, and models from the web have too many of both: a supermarket
## came as 3600 objects. The far ones used to be left out, and with them roofs and table legs. Now
## dense meshes are thinned where it shows least, and objects that look alike are drawn together.
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Data := preload("res://scripts/scene_import/scene_mesh_data.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
## Meshes of fewer triangles are left alone.
const SMALLEST := 96
## How far a thinned surface may move at most, as a share of its distance from the viewer's place plus
## ARM metres: what is far away gives way first, what is at hand last.
const COARSEST := 0.03
const ARM := 2.0
## Together no larger than this: the pieces out of view are skipped one draw at a time, and walking
## leaves out meshes that are too large to test against.
const MAX_JOINED_INDICES := 900000
## What a mesh keeps its spare channels as, and nothing else of its format.
const CHANNELS := (1 << 28) - (1 << Mesh.ARRAY_FORMAT_CUSTOM_BASE)
## How finely the scene is divided, from the finest that is tried: [solid, see-through] parts along its
## longer side. See-through objects are sorted by their distance one draw at a time, so they are
## kept apart (0) until there is no other way.
const DIVISIONS := [[12, 0], [8, 0], [6, 0], [4, 0], [3, 0], [2, 0], [6, 12], [4, 8], [3, 6], [2, 4], [1, 2], [1, 1]]

## `report` is called with how far the work is (0..1). `origin` is the viewer's place.
static func fit(root: Node3D, origin: Vector3, limits: Dictionary, report: Callable = Callable()) -> Dictionary:
	var done := {"triangles_thinned": 0, "meshes_joined": 0}
	var items := Audit.drawables(root)
	var triangles := 0
	var batches := 0
	for item in items:
		triangles += item.triangles
		batches += item.batches
	if triangles > int(limits.triangles):
		done.triangles_thinned = _thin(root, items, origin, triangles, int(limits.triangles), report)
		items = Audit.drawables(root)
	if batches > int(limits.batches): done.meshes_joined = _join(root, items, batches, int(limits.batches), report)
	return done

# ---------------------------------------------------------------------------- thinning

## Works out coarser versions of every dense mesh and takes the ones that show least, one at a time
## over the whole scene, until it fits or the next one would show. Returns the triangles saved.
static func _thin(root: Node3D, items: Array[Dictionary], origin: Vector3, triangles: int, wanted: int, report: Callable) -> int:
	var uses := {}
	var work := 0
	for item in items:
		if not _still(item.node, item.mesh) or item.triangles < SMALLEST: continue
		if not uses.has(item.mesh):
			uses[item.mesh] = {"nodes": [], "moved": 0.0}
			work += item.triangles
		var use: Dictionary = uses[item.mesh]
		use.nodes.append(item.node)
		var size := Audit.to_root(item.node, root).basis.get_scale().abs()
		var box: AABB = item.bounds
		# What one unit of error in the mesh amounts to, seen from the viewer's place.
		use.moved = maxf(use.moved, maxf(size.x, maxf(size.y, size.z)) / (origin.distance_to(origin.clamp(box.position, box.end)) + ARM))
	var steps: Array[Dictionary] = []
	var done := 0
	for mesh: ArrayMesh in uses:
		var use: Dictionary = uses[mesh]
		for surface in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: continue
			var from := Data.arrays(mesh, surface)
			if from[Mesh.ARRAY_INDEX] == null or from[Mesh.ARRAY_INDEX].size() < SMALLEST * 3: continue
			var before: int = from[Mesh.ARRAY_INDEX].size() / 3
			done += before
			if report.is_valid(): report.call(float(done) / maxf(work, 1.0))
			var source := ImporterMesh.new()
			source.add_surface(Mesh.PRIMITIVE_TRIANGLES, _plain(from))
			source.generate_lods(60.0, 25.0, [])
			var cost := 0.0
			for level in source.get_surface_lod_count(0):
				var indices := source.get_surface_lod_indices(0, level)
				cost = maxf(cost, source.get_surface_lod_size(0, level) * use.moved)
				if cost > COARSEST or indices.size() / 3 >= before: break
				steps.append({"cost": cost, "mesh": mesh, "surface": surface, "indices": indices, "saved": (before - indices.size() / 3) * use.nodes.size()})
				before = indices.size() / 3
	steps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.cost < b.cost)
	var chosen := {}
	var left := triangles
	for step in steps:
		if left <= wanted: break
		left -= step.saved
		(chosen.get_or_add(step.mesh, {}) as Dictionary)[step.surface] = step.indices
	for mesh: ArrayMesh in chosen:
		var surfaces: Array[Dictionary] = []
		for surface in mesh.get_surface_count():
			var from := Data.arrays(mesh, surface)
			surfaces.append({"primitive": mesh.surface_get_primitive_type(surface), "material": mesh.surface_get_material(surface),
				"name": mesh.surface_get_name(surface), "flags": mesh.surface_get_format(surface) & CHANNELS,
				"arrays": _taken(from, chosen[mesh][surface]) if chosen[mesh].has(surface) else from})
		var made := Data.build(surfaces)
		made.resource_name = mesh.resource_name
		for node: MeshInstance3D in uses[mesh].nodes: _wear(node, made)
	return triangles - left

## The engine forgets a node's own materials when its mesh changes.
static func _wear(node: MeshInstance3D, mesh: Mesh) -> void:
	var own: Array[Material] = []
	for surface in node.get_surface_override_material_count(): own.append(node.get_surface_override_material(surface))
	node.mesh = mesh
	for surface in mini(own.size(), node.get_surface_override_material_count()): node.set_surface_override_material(surface, own[surface])

## Neither bones nor shapes move it, so its corners can be changed.
static func _still(node: Node, mesh: Mesh) -> bool:
	return node is MeshInstance3D and mesh is ArrayMesh and mesh.get_blend_shape_count() == 0 and node.skin == null

## The arrays the simplifier looks at.
static func _plain(from: Array) -> Array:
	var kept := []
	kept.resize(Mesh.ARRAY_MAX)
	for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_COLOR, Mesh.ARRAY_INDEX]: kept[slot] = from[slot]
	return kept

## The corners `indices` still use, and only those.
static func _taken(from: Array, indices: PackedInt32Array) -> Array:
	var count: int = from[Mesh.ARRAY_VERTEX].size()
	var place := PackedInt32Array()
	place.resize(count)
	place.fill(-1)
	var order := PackedInt32Array()
	order.resize(indices.size())
	var used := PackedInt32Array()
	used.resize(count)
	var next := 0
	for at in indices.size():
		var corner := indices[at]
		var now := place[corner]
		if now < 0:
			now = next
			place[corner] = now
			used[now] = corner
			next += 1
		order[at] = now
	used.resize(next)
	var kept := []
	kept.resize(Mesh.ARRAY_MAX)
	for slot in Mesh.ARRAY_INDEX:
		if from[slot] == null or from[slot].is_empty(): continue
		var given: Variant = from[slot]
		var values: Variant = given.duplicate()
		var each: int = given.size() / count
		values.resize(next * each)
		if each == 1:
			for at in next: values[at] = given[used[at]]
		else:
			for at in next: for part in each: values[at * each + part] = given[used[at] * each + part]
		kept[slot] = values
	kept[Mesh.ARRAY_INDEX] = order
	return kept

# ---------------------------------------------------------------------------- joining

## Draws together what is made of the same material and stands in the same part of the scene. The
## scene is divided as finely as the limit allows. Returns the meshes that went into others.
static func _join(root: Node3D, items: Array[Dictionary], batches: int, wanted: int, report: Callable) -> int:
	var kept_apart := _marked(root)
	var bounds := AABB()
	var pieces: Array[Dictionary] = []
	var kinds := {}
	var looks := {}
	var reads := {}
	for item in items:
		var node: Node3D = item.node
		if not _still(node, item.mesh) or node.material_override != null or node.material_overlay != null or kept_apart.has(node) or not _seen(node, root): continue
		var surfaces: Array[Dictionary] = []
		for surface in item.mesh.get_surface_count():
			var material := _worn(node, item.mesh, surface) as ShaderMaterial
			if material == null or not material.has_meta(Surface.KIND) or material.shader == null: break
			if not reads.has(material.shader): reads[material.shader] = _reads(material.shader)
			var needs: Dictionary = reads[material.shader]
			var primitive: int = item.mesh.surface_get_primitive_type(surface)
			if needs.odd or primitive not in [Mesh.PRIMITIVE_TRIANGLES, Mesh.PRIMITIVE_LINES]: break
			if not looks.has(material): looks[material] = kinds.get_or_add(_look(material, needs), material)
			surfaces.append({"item": item, "surface": surface, "material": looks[material], "needs": needs, "primitive": primitive,
				"normal": bool(item.mesh.surface_get_format(surface) & Mesh.ARRAY_FORMAT_NORMAL)})
		# All of a mesh or nothing: what is left of it would still be a draw of its own.
		if surfaces.size() != item.mesh.get_surface_count(): continue
		bounds = item.bounds if pieces.is_empty() else bounds.merge(item.bounds)
		pieces.append_array(surfaces)
	if pieces.is_empty(): return 0
	var others := batches - pieces.size()
	var core := Layout.core_of(items, bounds)
	var groups := {}
	for division in DIVISIONS:
		groups = _grouped(pieces, core, division[0], division[1])
		if groups.size() + others <= wanted: break
	var total := 0
	for piece in pieces: total += piece.item.triangles
	var done := 0
	var emptied := {}
	var made: Array[MeshInstance3D] = []
	for key in groups:
		var group: Array = groups[key]
		for piece in group: emptied[piece.item.node] = true
		for part in _parts(group):
			var node := MeshInstance3D.new()
			node.name = "Joined%d" % made.size()
			node.mesh = Data.build([{"primitive": part[0].primitive, "arrays": _together(root, part), "material": part[0].material}] as Array[Dictionary])
			made.append(node)
			for piece in part: done += piece.item.triangles
			if report.is_valid(): report.call(float(done) / maxf(total, 1.0))
	for node: MeshInstance3D in emptied: _empty(node, root)
	for node in made: root.add_child(node, true)
	return emptied.size()

static func _worn(node: MeshInstance3D, mesh: Mesh, surface: int) -> Material:
	var own := node.get_surface_override_material(surface)
	return own if own else mesh.surface_get_material(surface)

static func _seen(node: Node, root: Node) -> bool:
	while node != null and node != root:
		if node is Node3D and not node.visible: return false
		node = node.get_parent()
	return true

## Marker nodes, what is under them and what they are in: the layout finds these by their path.
static func _marked(root: Node) -> Dictionary:
	var found := {}
	for node in root.find_children("*", "Node3D", true, false):
		if not String(node.name).to_lower().begins_with("thru3d_"): continue
		found[node] = true
		for below in node.find_children("*", "Node3D", true, false): found[below] = true
	return found

## What of a mesh a surface's shader looks at; `odd` when it is something that cannot be put together here.
static func _reads(shader: Shader) -> Dictionary:
	var words := {}
	var word := RegEx.create_from_string("\\b(UV2|UV|COLOR|TANGENT|CUSTOM[0-3])\\b")
	for found in word.search_all(shader.code): words[found.get_string()] = true
	var names: Array[StringName] = []
	for uniform in shader.get_shader_uniform_list(): names.append(uniform.name)
	return {"uv": words.has("UV"), "uv2": words.has("UV2"), "colour": words.has("COLOR"), "tangent": words.has("TANGENT"),
		"blended": shader.code.contains("ALPHA =") or shader.code.contains("blend_add"), "names": names,
		"odd": words.has("CUSTOM0") or words.has("CUSTOM1") or words.has("CUSTOM2") or words.has("CUSTOM3")}

## The same for two materials that look the same, whatever they are called.
static func _look(material: ShaderMaterial, needs: Dictionary) -> Array:
	var look := [material.shader, material.render_priority, material.get_meta(Surface.KIND)]
	for name in needs.names: look.append(material.get_shader_parameter(name))
	return look

static func _grouped(pieces: Array[Dictionary], core: AABB, solid: int, see_through: int) -> Dictionary:
	var groups := {}
	var longest := maxf(maxf(core.size.x, core.size.z), 0.0001)
	for index in pieces.size():
		var piece := pieces[index]
		var parts: int = see_through if piece.needs.blended else solid
		var at: Variant = index
		if parts > 0: at = Vector3i(((piece.item.bounds.get_center() - core.position) / longest * parts).floor().clampf(-1.0, parts))
		(groups.get_or_add([piece.material, piece.primitive, piece.normal, at], []) as Array).append(piece)
	return groups

## A group in pieces that are not too large.
static func _parts(group: Array) -> Array[Array]:
	var parts: Array[Array] = [[]]
	var size := 0
	for piece in group:
		var count: int = piece.item.mesh.surface_get_array_index_len(piece.surface)
		if count == 0: count = piece.item.mesh.surface_get_array_len(piece.surface)
		if size > 0 and size + count > MAX_JOINED_INDICES:
			parts.append([])
			size = 0
		parts[-1].append(piece)
		size += count
	return parts

## One set of arrays for all of these surfaces, in the scene's own space.
static func _together(root: Node3D, pieces: Array) -> Array:
	var needs: Dictionary = pieces[0].needs
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colours := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var order := PackedInt32Array()
	for piece in pieces:
		var from := Data.arrays(piece.item.mesh, piece.surface)
		var to_scene := Audit.to_root(piece.item.node, root)
		var basis := to_scene.basis
		var size := basis.determinant()
		# Flattened to nothing: there is no side to it that could be seen.
		if size == 0.0: continue
		var base := points.size()
		var corners: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
		points.append_array(to_scene * corners)
		if piece.normal: normals.append_array(Transform3D(basis.inverse().transposed(), Vector3.ZERO) * (from[Mesh.ARRAY_NORMAL] as PackedVector3Array))
		if needs.tangent: _add_tangents(tangents, from[Mesh.ARRAY_TANGENT], basis, corners.size())
		if needs.colour: _add(colours, from[Mesh.ARRAY_COLOR], corners.size(), Color.WHITE)
		if needs.uv: _add(uvs, from[Mesh.ARRAY_TEX_UV], corners.size(), Vector2.ZERO)
		if needs.uv2: _add(uv2s, from[Mesh.ARRAY_TEX_UV2], corners.size(), Vector2.ZERO)
		var given: PackedInt32Array = from[Mesh.ARRAY_INDEX] if from[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if given.is_empty(): given = PackedInt32Array(range(corners.size()))
		var start := order.size()
		order.resize(start + given.size())
		if size < 0.0 and piece.primitive == Mesh.PRIMITIVE_TRIANGLES:
			# Mirrored: the corners go round the other way.
			for at in range(0, given.size() - 2, 3):
				order[start + at] = given[at] + base
				order[start + at + 1] = given[at + 2] + base
				order[start + at + 2] = given[at + 1] + base
		else:
			for at in given.size(): order[start + at] = given[at] + base
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = order
	if not normals.is_empty(): arrays[Mesh.ARRAY_NORMAL] = normals
	if not tangents.is_empty(): arrays[Mesh.ARRAY_TANGENT] = tangents
	if not colours.is_empty(): arrays[Mesh.ARRAY_COLOR] = colours
	if not uvs.is_empty(): arrays[Mesh.ARRAY_TEX_UV] = uvs
	if not uv2s.is_empty(): arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	return arrays

static func _add(to: Variant, values: Variant, count: int, fallback: Variant) -> void:
	if values != null and values.size() == count:
		to.append_array(values)
		return
	var start: int = to.size()
	to.resize(start + count)
	for at in count: to[start + at] = fallback

static func _add_tangents(to: PackedFloat32Array, values: Variant, basis: Basis, count: int) -> void:
	var start := to.size()
	to.resize(start + count * 4)
	if values == null or values.size() != count * 4:
		for at in range(start, to.size(), 4): to[at] = 1.0
		return
	var given: PackedFloat32Array = values
	var side := signf(basis.determinant())
	for at in range(0, count * 4, 4):
		var along := (basis * Vector3(given[at], given[at + 1], given[at + 2])).normalized()
		to[start + at] = along.x
		to[start + at + 1] = along.y
		to[start + at + 2] = along.z
		to[start + at + 3] = given[at + 3] * side

## Takes a mesh out of the tree, with the nodes above it that were only there to hold it.
static func _empty(node: Node, root: Node) -> void:
	(node as MeshInstance3D).mesh = null
	while node != root and node.get_child_count() == 0 and (node is MeshInstance3D or node.get_class() == "Node3D"):
		if node is MeshInstance3D and node.mesh != null or String(node.name).to_lower().begins_with("thru3d_"): return
		var above := node.get_parent()
		above.remove_child(node)
		node.free()
		node = above
