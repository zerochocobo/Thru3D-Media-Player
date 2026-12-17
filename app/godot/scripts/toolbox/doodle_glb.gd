extends RefCounted
## Only CPU data. GLTFDocument.append_from_scene reads mesh buffers through
## the renderer, which deadlocks if the main thread joins a worker on exit.
## Our subset is indexed opaque triangles, normals and solid PBR colors.
const Ink := preload("res://scripts/toolbox/doodle_mesh.gd")
const LABELS := {"round":"Round", "neon":"Neon", "ribbon":"Ribbon", "stars":"Stardust",
	"lightning":"Lightning", "butterflies":"Butterflies"}
const FAILED := {"error":"Could not save. Try again."}

## Conservative thinning: preserve both endpoints, every corner and every
## actual star. Tubes additionally use a hexagonal cross section.
static func _simpler(s: Dictionary) -> Dictionary:
	if s.brush in Ink.SCATTER or s.brush == "lightning" or s.points.size() < 3: return s
	var copy := Ink.stroke(s.id, s.brush, s.color, s.diameter)
	if s.has("reflection"): copy.reflection = s.reflection
	var pts: PackedVector3Array = s.points
	Ink.push(copy, pts[0], s.widths[0])
	var j := 1
	while j < pts.size():
		# Preserve the initial ribbon axis and the direction at lift-off.
		# A straight centreline can still have a narrow waist or a pressure peak.
		if j > 1 and j+2 < pts.size() and s.dirs[j-1].dot(s.dirs[j]) > 0.85 \
				and s.widths[j-1] == s.widths[j] and s.widths[j] == s.widths[j+1]:
			var closest := Geometry3D.get_closest_point_to_segment(pts[j], pts[j-1], pts[j+1])
			if closest.distance_to(pts[j]) < s.diameter*0.12: j += 1
		Ink.push(copy, pts[j], s.widths[j])
		j += 1
	return copy if copy.tris <= s.tris else s

static func _build(rows: Array, simplify: bool) -> Dictionary:
	var parts := {}
	for stroke in rows:
		if not parts.has(stroke.brush): parts[stroke.brush] = Ink.new()
		parts[stroke.brush].add(_simpler(stroke) if simplify else stroke, 0, -1, simplify)
	var min_point := Vector3.INF
	var max_point := -Vector3.INF
	var triangles := 0
	for part in parts.values():
		for surface in part.surfaces.values():
			for p in surface.vertices:
				min_point = min_point.min(p)
				max_point = max_point.max(p)
			triangles += surface.faces.size()/3
	var center := (min_point + max_point)*0.5
	var archive := Archive.new()
	for key in parts:
		var primitives := []
		var part: RefCounted = parts[key]
		for label in part.surfaces:
			archive.add_surface(primitives, label, part.surfaces[label], center)
		archive.add_mesh(LABELS[key], primitives)
	return {"bytes":archive.encode(), "center":center, "triangles":triangles}

class Archive:
	var bin := PackedByteArray()
	var header := {"asset":{"version":"2.0","generator":"Thru3D Drawing 2"},
		"scene":0, "scenes":[{"nodes":[0]}], "nodes":[{"name":"Doodle", "children":[]}],
		"meshes":[], "materials":[], "bufferViews":[], "accessors":[]}

	func add_mesh(label: String, primitives: Array) -> void:
		header.nodes[0].children.append(header.nodes.size())
		header.nodes.append({"name":label, "mesh":header.meshes.size()})
		header.meshes.append({"name":label, "primitives":primitives})

	func _block(bytes: PackedByteArray, count: int, indices: bool = false, kind: String = "VEC3") -> int:
		var id: int = header.bufferViews.size()
		header.bufferViews.append({"buffer":0, "byteOffset":bin.size(), "byteLength":bytes.size(),
			"target":34963 if indices else 34962})
		header.accessors.append({"bufferView":id, "componentType":5125 if indices else 5126,
			"count":count, "type":"SCALAR" if indices else kind})
		bin.append_array(bytes)
		return id

	func add_surface(primitives: Array, label: String, surface: Ink.Surface, center: Vector3) -> void:
		var points := surface.vertices
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for i in points.size():
			points[i] -= center
			lo = lo.min(points[i])
			hi = hi.max(points[i])
		var pos := _block(points.to_byte_array(), points.size())
		header.accessors[pos]["min"] = [lo.x,lo.y,lo.z]
		header.accessors[pos]["max"] = [hi.x,hi.y,hi.z]
		var normals := _block(surface.normals.to_byte_array(), points.size())
		var indices := surface.faces
		# glTF uses counterclockwise winding, unlike the live Godot mesh.
		for i in range(0, indices.size(), 3):
			var t := indices[i+1]
			indices[i+1] = indices[i+2]
			indices[i+2] = t
		var faces := _block(indices.to_byte_array(), indices.size(), true)
		var attributes := {"POSITION":pos, "NORMAL":normals}
		if not surface.uv.is_empty(): attributes.TEXCOORD_0 = _block(surface.uv.to_byte_array(),points.size(),false,"VEC2")
		if not surface.uv2.is_empty(): attributes.TEXCOORD_1 = _block(surface.uv2.to_byte_array(),points.size(),false,"VEC2")
		primitives.append({"attributes":attributes,
			"indices":faces, "material":header.materials.size()})
		var swatch := Ink.colors(label)
		var base: Color = swatch[0].srgb_to_linear()
		var mat := {"name":label, "pbrMetallicRoughness":{"metallicFactor":0, "roughnessFactor":1,
			"baseColorFactor":[base.r, base.g, base.b, 1]}}
		if label.begins_with("Wing_") or label in ["Pearl","Velvet"]: mat.doubleSided = true
		# Godot 4.7.2's generic exporter changes self-lit swatches.
		if swatch.size() > 1:
			var emission: Color = swatch[1].srgb_to_linear()
			mat.emissiveFactor = [emission.r, emission.g, emission.b]
		header.materials.append(mat)

	func encode() -> PackedByteArray:
		header.buffers = [{"byteLength":bin.size()}]
		# The prop cache only samples the first, middle and last MiB.
		# Put a digest of all geometry and materials in the first KiB.
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(JSON.stringify(header, "", false, true).to_utf8_buffer())
		hash.update(bin)
		header.nodes[0].name = "Doodle_" + hash.finish().hex_encode()
		var text := JSON.stringify(header, "", false, true).to_utf8_buffer()
		while text.size()%4: text.append(32)
		var result := PackedInt32Array([0x46546c67,2,28+text.size()+bin.size(),text.size(),0x4e4f534a]).to_byte_array()
		result.append_array(text)
		result.append_array(PackedInt32Array([bin.size(),0x004e4942]).to_byte_array())
		result.append_array(bin)
		return result

static func write(data: Dictionary, path: String, simplify: bool) -> Dictionary:
	if path.get_extension().to_lower() != "glb" or FileAccess.file_exists(path): return FAILED
	var rows := Ink.read(data)
	if rows.is_empty(): return FAILED
	var model := _build(rows, simplify)
	var bytes: PackedByteArray = model.bytes
	if bytes.is_empty(): return FAILED
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file: return FAILED
	file.store_buffer(bytes)
	file.flush()
	var ok := file.get_error() == OK and file.get_length() == bytes.size()
	file.close()
	var saved := FileAccess.open(path, FileAccess.READ)
	if not ok or not saved or saved.get_buffer(bytes.size()) != bytes:
		if saved: saved.close()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return FAILED
	return {"center":model.center, "triangles":model.triangles}
