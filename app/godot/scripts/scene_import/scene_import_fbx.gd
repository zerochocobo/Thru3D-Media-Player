extends RefCounted
## What the engine's FBX reader leaves out: Blender writes a material's metal and roughness into the
## old Phong fields, and the reader takes them for plastic without a shine. Reads those two numbers
## straight from the binary file; anything it does not know it leaves alone.

const MAGIC := "Kaydara FBX Binary  "
const MOST_NODES := 200000

## {material name: Vector2(metal, roughness)}; empty unless Blender wrote the file.
static func surfaces(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 27 or file.get_buffer(MAGIC.length()).get_string_from_ascii() != MAGIC: return {}
	file.seek(23)
	var wide := file.get_32() >= 7500
	var top := _children(file, 27, file.get_length(), wide)
	var blender := false
	for node in top:
		if node.name == "Creator" and str(_first_text(file, node)).begins_with("Blender"): blender = true
	if not blender: return {}
	var found := {}
	for objects in top:
		if objects.name != "Objects": continue
		for node in _children(file, objects.inside, objects.end, wide):
			if node.name == "Material": _read(file, node, wide, found)
	return found

static func _read(file: FileAccess, node: Dictionary, wide: bool, found: Dictionary) -> void:
	# Its name is stored as "name", two bytes, "Material".
	var name: Variant = _first_text(file, node)
	if name == null: return
	# Blender leaves out what equals the defaults in its own template, and full metal does.
	var metal := 1.0
	var shine := 20.0
	for list in _children(file, node.inside, node.end, wide):
		if list.name != "Properties70": continue
		for entry in _children(file, list.inside, list.end, wide):
			if entry.name != "P": continue
			var field: Variant = _first_text(file, entry)
			if field != "ReflectionFactor" and field != "Shininess": continue
			# The number is the last of the entry's values.
			if entry.inside - entry.values < 9: continue
			file.seek(entry.inside - 9)
			if file.get_8() != 0x44: continue
			var value := file.get_double()
			if not is_finite(value): continue
			if field == "Shininess": shine = value
			else: metal = value
	found[name] = Vector2(clampf(metal, 0.0, 1.0), clampf(1.0 - sqrt(maxf(shine, 0.0)) / 10.0, 0.0, 1.0))

## The nodes between two places in the file: name, where its values start, where its children start, its end.
static func _children(file: FileAccess, from: int, to: int, wide: bool) -> Array[Dictionary]:
	var nodes: Array[Dictionary] = []
	var head := 25 if wide else 13
	while from + head <= to and nodes.size() < MOST_NODES:
		file.seek(from)
		var end := file.get_64() if wide else file.get_32()
		if wide: file.get_64()
		else: file.get_32()
		var values := file.get_64() if wide else file.get_32()
		var length := file.get_8()
		var start := from + head + length
		if end <= from or end > to or values < 0 or start + values > end: break
		nodes.append({"name": file.get_buffer(length).get_string_from_ascii(), "values": start, "inside": start + values, "end": end})
		from = end
	return nodes

## The first text among a node's values; ids in front of it are stepped over.
static func _first_text(file: FileAccess, node: Dictionary) -> Variant:
	file.seek(node.values)
	while file.get_position() + 5 <= node.inside:
		var kind := file.get_8()
		if kind == 0x4C or kind == 0x44: file.seek(file.get_position() + 8)
		elif kind == 0x49 or kind == 0x46: file.seek(file.get_position() + 4)
		elif kind == 0x53:
			var length := file.get_32()
			if length > node.inside - file.get_position(): return null
			var bytes := file.get_buffer(length)
			var stop := bytes.find(0)
			return (bytes if stop < 0 else bytes.slice(0, stop)).get_string_from_utf8()
		else: return null
	return null
