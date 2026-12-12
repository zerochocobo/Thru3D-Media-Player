extends SceneTree
## Offline packing step for build_decor.py. Each visible material is one indexed surface.

const ASSETS := "res://environments/christmas_cabin/"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var mesh := ArrayMesh.new()
	var surfaces: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var triangles := 0
	for kind: String in surfaces:
		var source: Dictionary = surfaces[kind]
		var data := []
		data.resize(Mesh.ARRAY_MAX)
		data[Mesh.ARRAY_VERTEX] = PackedFloat32Array(source.xyz).to_byte_array().to_vector3_array()
		data[Mesh.ARRAY_TEX_UV] = PackedFloat32Array(source.uv).to_byte_array().to_vector2_array()
		data[Mesh.ARRAY_COLOR] = PackedFloat32Array(source.color).to_byte_array().to_color_array()
		data[Mesh.ARRAY_INDEX] = PackedInt32Array(source.index)
		triangles += data[Mesh.ARRAY_INDEX].size() / 3
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.vertex_color_is_srgb = true
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		material.texture_repeat = false
		var texture_name := "christmas_wrap.png"
		if kind == "fir":
			texture_name = "fir_boughs.png"
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			material.alpha_scissor_threshold = .30
		if kind == "glow":
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		else:
			material.albedo_texture = load(ASSETS + texture_name) as Texture2D
			if not material.albedo_texture:
				quit(1)
				return
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		mesh.surface_set_material(mesh.get_surface_count()-1, material)
	var err := ResourceSaver.save(mesh, args[1], ResourceSaver.FLAG_COMPRESS)
	print(args[1].get_file(), " / ", triangles, " triangles / ", mesh.get_surface_count(), " surfaces / ", mesh.get_aabb())
	quit(err)
