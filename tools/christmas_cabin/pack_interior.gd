extends SceneTree
## Run after build_interior.py, with --path app/godot --script <this file>.

func _initialize() -> void:
	var input := FileAccess.open("res://../../build/christmas-cabin/interior.bin", FileAccess.READ)
	if input == null:
		push_error("Run build_interior.py before packing the cabin interior.")
		quit(1)
		return
	var mesh := ArrayMesh.new()
	mesh.resource_name = "Cabin interior, baked lighting"
	var slots := ["planks", "grain", "stone", "plaid", "rug", "plain", "scenery", "fire"]
	if input.get_32() != slots.size():
		quit(1)
		return
	for slot: String in slots:
		var vertex_count := input.get_32()
		var index_count := input.get_32()
		var positions := PackedVector3Array()
		var texcoords := PackedVector2Array()
		var colors := PackedColorArray()
		positions.resize(vertex_count)
		texcoords.resize(vertex_count)
		colors.resize(vertex_count)
		for i in vertex_count:
			positions[i] = Vector3(input.get_float(), input.get_float(), input.get_float())
			texcoords[i] = Vector2(input.get_float(), input.get_float())
			colors[i] = Color8(input.get_8(), input.get_8(), input.get_8(), input.get_8())
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_TEX_UV] = texcoords
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = input.get_buffer(index_count * 4).to_int32_array()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_name(mesh.get_surface_count() - 1, slot)
	var result := ResourceSaver.save(mesh, "res://environments/christmas_cabin/interior.res", ResourceSaver.FLAG_COMPRESS)
	quit(result)
