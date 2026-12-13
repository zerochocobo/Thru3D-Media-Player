extends RefCounted
## One shader and two compact pages for the same four original terrain meshes.
const PAGE := "res://environments/beach_v3/hills.res"
const SURFACE := preload("res://environments/beach_v3/hills.gdshader")

var _host: Node3D
var _parts: Array = []
var _material: ShaderMaterial

func setup(host: Node3D, _parent: Node3D) -> void:
	if _material: return
	_host = host
	for side in ["Left","Right","Rear","Sea"]:
		var node := host._content.find_child("Beach_Perimeter_" + side,true,false) as MeshInstance3D
		if not node or not node.transform.is_equal_approx(Transform3D.IDENTITY) or not node.material_override is ShaderMaterial:
			push_error("Missing V3 perimeter mesh " + side)
			dispose()
			return
		_parts.append({"node":node, "original":node.material_override})
	var page := preload(PAGE)
	var textures := {}
	for key in ["albedo","detail","grain","ridge"]:
		var image := page.get_meta(key) as Image if page else null
		if not image:
			push_error("Missing V3 terrain page " + key)
			dispose()
			return
		if image.is_compressed() and not OS.has_feature("etc2"):
			image = image.duplicate() as Image
			if image.decompress() != OK:
				push_error("Cannot decode V3 terrain page")
				dispose()
				return
		textures[key] = ImageTexture.create_from_image(image)
	_material = host._material(SURFACE)
	var original := _parts[0].original as ShaderMaterial
	for entry in SURFACE.get_shader_uniform_list():
		var value: Variant = original.get_shader_parameter(entry.name)
		if value != null: _material.set_shader_parameter(entry.name,value)
	_material.set_shader_parameter("hill_color",textures.albedo)
	_material.set_shader_parameter("hill_detail",textures.detail)
	_material.set_shader_parameter("hill_grain",textures.grain)
	_material.set_shader_parameter("ridge_height",textures.ridge)
	host._animated.append(_material)
	host._shadow.bind(_material)
	host._shadow.bind_receiver(_material)

func set_enabled(active: bool) -> void:
	if not _material: return
	_material.set_shader_parameter("simple_stone",_host.low_end)
	for part in _parts:
		if is_instance_valid(part.node):
			part.node.material_override = _material if active else part.original

func dispose() -> void:
	if _material:
		for part in _parts:
			if is_instance_valid(part.node) and part.node.material_override == _material:
				part.node.material_override = part.original
		if is_instance_valid(_host):
			_host._animated.erase(_material)
			_host._surfaces.erase(_material)
			if _host._shadow:
				_host._shadow.materials.erase(_material)
				_host._shadow.receiver_materials.erase(_material)
	_material = null
	_parts.clear()
	_host = null
