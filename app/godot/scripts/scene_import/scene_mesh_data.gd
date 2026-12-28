extends RefCounted
## The arrays of the meshes being imported. Asking a finished mesh for them goes through the renderer,
## and from a worker thread every such question waits for the next frame: a scene of 1500 objects
## asked about six times each took minutes. While a scene is read they are kept on the mesh itself.
const HELD := &"scene_import_arrays"

## Keeps what the engine's reader still has of every mesh it made.
static func hold(state: GLTFState) -> void:
	for entry: GLTFMesh in state.get_meshes():
		var source := entry.mesh if entry else null
		if source == null: continue
		var kept: Array[Array] = []
		for surface in source.get_surface_count(): kept.append(source.get_surface_arrays(surface))
		var made := source.get_mesh()
		if made != null and made.get_surface_count() == kept.size(): made.set_meta(HELD, kept)

static func arrays(mesh: Mesh, surface: int) -> Array:
	var kept: Array = mesh.get_meta(HELD) if mesh.has_meta(HELD) else []
	return kept[surface] if surface < kept.size() else mesh.surface_get_arrays(surface)

## A mesh of these surfaces ({primitive, arrays, material, name}), its arrays kept as well.
static func build(surfaces: Array[Dictionary]) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var kept: Array[Array] = []
	for surface in surfaces:
		mesh.add_surface_from_arrays(surface.primitive, surface.arrays, [], {}, surface.get("flags", 0))
		var index := mesh.get_surface_count() - 1
		mesh.surface_set_material(index, surface.material)
		if surface.has("name"): mesh.surface_set_name(index, surface.name)
		kept.append(surface.arrays)
	mesh.set_meta(HELD, kept)
	return mesh

## Has to be called before a scene is stored or shown: the arrays would stay with it.
static func release(root: Node) -> void:
	for node in [root] + root.find_children("*", "MeshInstance3D", true, false):
		if node is MeshInstance3D and node.mesh != null and node.mesh.has_meta(HELD): node.mesh.remove_meta(HELD)

## The triangles of a mesh, three corners each.
static func faces(mesh: Mesh) -> PackedVector3Array:
	var found := PackedVector3Array()
	for surface in mesh.get_surface_count():
		if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES: continue
		var from := arrays(mesh, surface)
		var corners: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
		var order: PackedInt32Array = from[Mesh.ARRAY_INDEX] if from[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if order.is_empty():
			found.append_array(corners.slice(0, corners.size() - corners.size() % 3))
			continue
		var start := found.size()
		found.resize(start + order.size() - order.size() % 3)
		for index in found.size() - start: found[start + index] = corners[order[index]]
	return found

static func shape(mesh: Mesh) -> TriangleMesh:
	var corners := faces(mesh)
	var made := TriangleMesh.new()
	return made if not corners.is_empty() and made.create_from_faces(corners) else null
