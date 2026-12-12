extends SceneTree

# Pack one shared material and one mesh per collectible. No runtime JSON parsing.
const DEST := "res://environments/christmas_cabin/"

func _initialize() -> void:
	var surfaces: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://../../build/christmas-cabin/toys.json"))
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	var root_node := Node3D.new()
	root_node.name = "GiftCollection"
	for key in surfaces:
		var surface: Dictionary = surfaces[key]
		var data := []
		data.resize(Mesh.ARRAY_MAX)
		data[Mesh.ARRAY_VERTEX] = PackedFloat32Array(surface.xyz).to_byte_array().to_vector3_array()
		data[Mesh.ARRAY_COLOR] = PackedFloat32Array(surface.color).to_byte_array().to_color_array()
		data[Mesh.ARRAY_INDEX] = PackedInt32Array(surface.index)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		mesh.surface_set_material(0, paint)
		print(key, " ", mesh.get_aabb(), " triangles ", data[Mesh.ARRAY_INDEX].size() / 3)
		var toy := MeshInstance3D.new()
		toy.name = key
		toy.mesh = mesh
		toy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root_node.add_child(toy)
		toy.owner = root_node
	var scene := PackedScene.new()
	var err := scene.pack(root_node)
	root_node.free()
	if err == OK:
		err = ResourceSaver.save(scene, DEST + "gifts.scn", ResourceSaver.FLAG_COMPRESS)
	quit(err)
