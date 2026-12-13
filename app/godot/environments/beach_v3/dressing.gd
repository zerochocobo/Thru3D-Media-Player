extends RefCounted
## Keep the original collision and shadow sources. The visible crowns and
## their single compressed leaf atlas come directly from the current bake.
const Grove := preload("grove.res")
const Leaves := preload("res://environments/layered_beach/crowns.gdshader")
const Timber := preload("timber.gdshader")
const Pendants := preload("pendants.gdshader")
const Hearth := preload("hearth.gdshader")
const Flame := preload("flames.gdshader")
const Finds := preload("finds.gdshader")
const Furniture := preload("furniture.gdshader")
const Night := preload("res://scripts/environments/private_beach_night_props.gd")
var _host: Node3D
var _pit: MeshInstance3D
var _paint: Dictionary
var _changes: Array[Dictionary] = []
var _materials: Array[ShaderMaterial] = []
var _enabled := false

func _change(node: Object, key: String, value: Variant) -> void:
	_changes.append({"node":node,"key":key,"original":node.get(key),"value":value})

func _material(shader: Shader, shadows := false) -> ShaderMaterial:
	var mat: ShaderMaterial = _host._material(shader)
	_materials.append(mat)
	if shadows: _host._shadow.bind(mat)
	return mat

func install_grove(host: Node3D) -> void:
	var layer := Node3D.new()
	layer.name = "LayeredBeach"
	host._content.add_child(layer)
	var image: Image = Grove.get_meta("atlas")
	if not OS.has_feature("etc2"):
		image = image.duplicate()
		if image.decompress()!=OK:
			push_error("Cannot decode beach foliage")
			return
	var leaves: ShaderMaterial = host._material(Leaves)
	leaves.set_shader_parameter("atlas",ImageTexture.create_from_image(image))
	for zone in ["Left","Rear","Right"]:
		var caster := host._content.find_child("Vegetation_"+zone,true,false) as MeshInstance3D
		caster.layers = 0
		var node := MeshInstance3D.new()
		node.name = "Crown_"+zone
		node.mesh = Grove.get_meta(node.name)
		node.material_override = leaves
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		layer.add_child(node)

func setup(host: Node3D,hills: RefCounted,sand: RefCounted) -> void:
	_host = host
	var roots := ImageTexture.create_from_image(Grove.get_meta("roots"))
	hills._material.set_shader_parameter("roots",roots)
	sand._surface.set_shader_parameter("roots",roots)
	if host.original_for_comparison:
		var layer := host._content.get_node("LayeredBeach") as Node3D
		for node in layer.find_children("Crown_*","MeshInstance3D",false,false):
			_change(node,"mesh",Grove.get_meta(node.name))
	var board := Grove.get_meta("board") as Image
	if not OS.has_feature("etc2"):
		board = board.duplicate()
		if board.decompress()!=OK: push_error("Beach board could not be decoded")
	_change(host.shore_props.board.material_override,"albedo_texture",ImageTexture.create_from_image(board))
	_paint = _changes.back()
	var wood := _material(Timber,true)
	wood.set_shader_parameter("wood_color",host.bundle.textures.wood_color)
	wood.set_shader_parameter("jetty_lamp",host.shore_props.lamp)
	var deck := host.shore_props.root.get_node("Study_Jetty_Deck") as MultiMeshInstance3D
	var original := deck.material_override
	for node in host.shore_props.root.get_children():
		if node is GeometryInstance3D and node.material_override == original:
			_change(node,"material_override",wood)
	_cable(host.night_props)
	_furniture()
	_hearth(host.night_props)
	var tide := _material(Finds)
	tide.set_shader_parameter("roughness",.82)
	# The original starfish and wrack store linear vertex colours.
	tide.set_shader_parameter("linear_tint",true)
	for node in host.shore_props.details.nodes.slice(2): _change(node,"material_override",tide)
	host._apply_lighting()

func _furniture() -> void:
	var materials := {}
	for name_ in ["Study_Table","Study_Table2","Study_Chair_0","Study_Chair_1","Study_Chair_2","Study_Lantern"]:
		var node := _host._content.find_child(name_,true,false) as MeshInstance3D
		if not node: continue
		for i in node.mesh.get_surface_count():
			var source := node.get_surface_override_material(i) as ShaderMaterial
			if not source: continue
			var kind: Variant = source.get_shader_parameter("surface_kind")
			if kind == null or int(kind) not in [0,1,2]: continue
			if not materials.has(kind):
				var mat := _material(Furniture,true)
				mat.set_shader_parameter("surface_kind",kind)
				mat.set_shader_parameter("wood_color",_host.bundle.textures.wood_color)
				mat.set_shader_parameter("fire_position",_host.night_props.fire)
				materials[kind] = mat
			_change(node,"surface_material_override/"+str(i),materials[kind])

func _hearth(night: Dictionary) -> void:
	# Merge only the fixed solids. Keep existing flame animation, particles,
	# collision bounds, original shadow casters and the player's audio loop.
	var batch := SurfaceTool.new()
	batch.begin(Mesh.PRIMITIVE_TRIANGLES)
	var start := 0
	var seed := 0
	for node in night.root.get_children():
		if not node is MeshInstance3D: continue
		var kind := -1
		if node.name.begins_with("Study_FirePit_Stone"): kind = 0
		elif node.name.begins_with("Study_FirePit_Log"): kind = 1
		elif node.name == &"FirePit_Ash": kind = 2
		if kind < 0: continue
		_change(node,"layers",0)
		# C paints ash into the grain of the beach. No raised disc.
		if kind == 2: continue
		var arrays: Array = node.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var coords: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var pose: Transform3D = node.transform
		var normal := pose.basis.inverse().transposed()
		var variation := fposmod(float(seed)*.618034,1.)
		for i in vertices.size():
			var v := vertices[i]
			# Distort in local coordinates so shared pole and seam vertices
			# coincide exactly even when the original UVs are discontinuous.
			if kind == 0:
				v.y -= .068
				v.x *= 1.+.105*sin(seed+v.z*5.)
				v.z *= 1.+.16*cos(2.*seed+v.x*4.)
				v.y *= .78+.31*variation
				v.y += .083*sin(4.*v.x+seed)*cos(5.*v.z-seed)
			else:
				var knots := 1.+.12*sin(47.*v.x+v.y*16.+seed)
				v.x *= knots
				v.z *= knots
				v.y *= .86+.14*variation
			batch.set_uv(coords[i])
			batch.set_uv2(Vector2(kind,variation))
			batch.set_normal((normal*normals[i]).normalized())
			batch.add_vertex(pose*v)
		for index in arrays[Mesh.ARRAY_INDEX]: batch.add_index(start+index)
		start += vertices.size()
		seed += 1
	var mat := _material(Hearth)
	mat.set_shader_parameter("limited",_host.low_end)
	mat.set_shader_parameter("fire_position",night.fire)
	mat.set_shader_parameter("stone_scan",_host.bundle.textures.rock_color)
	mat.set_shader_parameter("bark",_host.bundle.textures.wood_color)
	_pit = MeshInstance3D.new()
	_pit.name = "Hearth"
	_pit.visible = false
	_pit.mesh = batch.commit()
	_pit.material_override = mat
	_pit.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	night.root.add_child(_pit)
	_change(_pit,"visible",true)
	var noise := PackedByteArray()
	var rng := RandomNumberGenerator.new()
	rng.seed = 3582
	noise.resize(32*32)
	for i in noise.size(): noise[i] = rng.randi() & 255
	var image := Image.create_from_data(32,32,false,Image.FORMAT_R8,noise)
	image.generate_mipmaps()
	var flow := ImageTexture.create_from_image(image)
	for node in night.flames:
		var flame := ShaderMaterial.new()
		flame.shader = Flame
		flame.set_shader_parameter("flow",flow)
		flame.set_shader_parameter("flame_seed",node.material_override.get_shader_parameter("flame_seed"))
		_change(node,"material_override",flame)
	if _host.low_end: _change(night.flames.back(),"layers",0)

func _cable(night: Dictionary) -> void:
	var bulbs := _material(Pendants)
	var wire := ImmediateMesh.new()
	wire.surface_begin(Mesh.PRIMITIVE_LINES)
	# Sag at exactly the existing support points. Each drop ends inside
	# the diffuser, including the notch between the two lobes of a heart.
	var tops: Array[Vector3] = []
	for i in Night.POLES.size():
		var pole := night.root.get_node("Study_LightPole_"+str(i)) as MeshInstance3D
		tops.append(pole.position + Vector3.UP*(pole.mesh as CylinderMesh).height*.5)
	for i in tops.size()-1:
		var a := tops[i]
		var b := tops[i+1]
		var count := maxi(1,floori(a.distance_to(b)/Night.BULB_SPACING))
		var previous := a
		for j in count:
			var t := (j+.5)/count
			var anchor := a.lerp(b,t)-Vector3.UP*(Night.SAG*4.*t*(1.-t))
			wire.surface_add_vertex(previous)
			wire.surface_add_vertex(anchor)
			wire.surface_add_vertex(anchor)
			wire.surface_add_vertex(anchor-Vector3.UP*.070)
			previous = anchor
		wire.surface_add_vertex(previous)
		wire.surface_add_vertex(b)
	wire.surface_end()
	_change(night.root.get_node("LightWire"),"mesh",wire)
	for node in night.fixtures:
		if node.material_override == night.bulb:
			_change(node,"material_override",bulbs)

func set_enabled(active: bool) -> void:
	if _enabled == active: return
	_enabled = active
	for entry in _changes:
		if not is_instance_valid(entry.node): continue
		if active: entry.original = entry.node.get(entry.key)
		entry.node.set(entry.key,entry.value if active else entry.original)

func resume() -> void:
	# The host repaints the board on presentation. Keep that fresh paint
	# for A/B and show the C inlay again when returning from a menu.
	if _enabled and _paint.node.albedo_texture != _paint.value:
		_paint.original = _paint.node.albedo_texture
		_paint.node.albedo_texture = _paint.value

func dispose() -> void:
	set_enabled(false)
	for mat in _materials:
		_host._surfaces.erase(mat)
		if _host._shadow: _host._shadow.materials.erase(mat)
	if is_instance_valid(_pit): _pit.free()
	_changes.clear()
	_paint = {}
	_materials.clear()
	_host = null
