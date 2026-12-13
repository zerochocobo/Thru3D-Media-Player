extends RefCounted
## Coordinates are beach-space metres. Only the replacement ground items
## belong to this root. The grabber owns returned nodes until landing.
const MODELS := preload("res://environments/beach_v3/shore_models.res")
const Crab := preload("res://environments/beach_v3/shore_crab.gd")
const Finds := preload("finds.gdshader")
var _owner: Node3D
var _finishes := {}
const TYPES := ["scallop", "conch", "clam", "turret", "cowrie", "nautilus"]
const TINTS := [Color(1,.83,.77), Color(1,.97,.91), Color(.81,.93,1), Color(.88,.84,.73), Color(1,.76,.54)]
const EXTRAS := [
	["nautilus",7.32,-8.48,-.36], ["conch",7.62,-8.36,.8],
	["scallop",7.15,-8.76,-.52], ["cowrie",7.57,-8.59,.34],
	["turret",-1.08,7.06,-1.35], ["scallop",-.86,7.13,.4],
	["stick",7.89,-8.49,.48], ["stick",-.64,7.62,1.14], ["stick",-7.53,-6.42,-.8],
]
var items: Array[Dictionary] = []
var _root: Node3D
var _ground: Callable
var _originals: Array[Dictionary] = []
var _crabs: Array[Dictionary] = []
var _enabled := false
var _clock := 0.0
var _lod_time := 0.0
var _sun: DirectionalLight3D
var _light := Vector3.ZERO
var _strength := 0.
var _growth: Texture2D
var _contact: MultiMesh
var _marks: MultiMeshInstance3D
var _far: MeshInstance3D
var _batch: ArrayMesh
var _middle: MeshInstance3D
var _middle_dirty := true

func _finish(tint: Color,roughness: float,lines := false) -> ShaderMaterial:
	# Held and grounded objects share immutable finishes and the screen's
	# existing shadow uniforms. Repeated grabs must not register new surfaces.
	var key := Vector4(tint.r,tint.g,tint.b,roughness if lines else -roughness)
	if _finishes.has(key): return _finishes[key]
	var mat: ShaderMaterial = _owner._material(Finds)
	mat.set_shader_parameter("dye",Vector3(tint.r,tint.g,tint.b))
	mat.set_shader_parameter("roughness",roughness)
	if lines: mat.set_shader_parameter("growth",_growth)
	_finishes[key] = mat
	return mat

func setup(host: Node3D, parent: Node3D) -> void:
	if is_instance_valid(_root): dispose()
	_owner = host
	_ground = host.navigation.ground
	_sun = host._sun
	_growth = ImageTexture.create_from_image(MODELS.get_meta("growth"))
	_root = Node3D.new()
	_root.name = "ShoreFinds"
	_root.visible = false
	parent.add_child(_root)
	var details: Array = host.shore_props.details.nodes
	for source in [details[0],details[1]] + host.crabs.nodes:
		_originals.append({"node":source,"visible":source.visible})
	# Read the shipped scatter itself so art or terrain edits cannot silently
	# decouple the interactive shell positions from the control version.
	for index in 2:
		var group := details[index] as MultiMeshInstance3D
		for i in group.multimesh.instance_count:
			var pose := group.transform * group.multimesh.get_instance_transform(i)
			var item := _new_item(TYPES[items.size()%TYPES.size()], pose.origin, pose.basis.get_euler().y)
			item.size = clampf(pose.basis.x.length()*10.0,.80,1.16)
	for prop in EXTRAS:
		_new_item(prop[0], _floor_at(prop[1],prop[2]), prop[3])
	for i in host.Crabs.HOMES.size():
		var home: Vector2 = host.Crabs.HOMES[i]
		var item := _new_item("crab", _floor_at(home.x, home.y), PI)
		item.phase = float(i)*1.75
		item.start_phase = sin(item.phase)
		item.recoil = Vector2.ZERO
		item.cooldown = 0.0
		item.wait = 1.8
		item.rig = Crab.new()
		item.rig.name = "ShoreCrab%d" % i
		item.tint = [Color(1,.83,.6),Color(.85,.71,.52),Color(1,.95,.85)][i]
		item.rig.build(_finish(item.tint,.44),false)
		_root.add_child(item.rig)
		_crabs.append(item)
	_build_contacts()
	for item in items:
		var size: Vector3 = (MODELS.get_meta(item.shape+"_near") as Mesh).get_aabb().size * item.size
		item.radius = .055 if item.kind == "crab" else .24 if item.kind == "stick" else maxf(size.x,size.z)*.51
		item.lift = .016 if item.kind == "crab" else size.y*(.39 if item.kind == "shell" else .46)
		item.footprint = Vector3(size.x*1.44,1.,size.z*1.44)
		if item.kind == "crab": item.footprint = Vector3(.15,1.,.105)
		if item.kind == "stick": item.footprint = Vector3(.045,1.,.64)
		_place(item,item.home,item.yaw)
	_build_batch()
	_middle = MeshInstance3D.new()
	_middle.name = "ShoreWithinReach"
	_middle.material_override = _finish(Color.WHITE,.43,true)
	for item in items:
		if item.kind != "crab": _finish(item.tint,_roughness(item.shape),true)
	_middle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_middle)
	_middle_dirty = true

func _refresh_middle() -> void:
	if not _middle_dirty: return
	_middle_dirty = false
	var joined := SurfaceTool.new()
	var count := 0
	for item in items:
		if item.taken or not item.nearby or item.kind == "crab" or item.get("fine",false): continue
		var pose := Transform3D(item.basis.scaled(Vector3.ONE*item.size),item.position)
		joined.append_from(MODELS.get_meta(item.shape+"_mid"),0,pose)
		count += 1
	_middle.mesh = joined.commit() if count else null
	_middle.visible = count > 0

func _new_item(shape: String, point: Vector3, yaw: float) -> Dictionary:
	var item := {"kind":shape if shape in ["crab","stick"] else "shell", "shape":shape,
		"home":point, "yaw":yaw, "size":1.0, "visible":true, "taken":false,
		"id":items.size(), "tint":TINTS[items.size()%TINTS.size()], "nearby":false}
	items.append(item)
	return item

func _floor_at(x: float,z: float) -> Vector3:
	return Vector3(x,_ground.call(x,z),z)

func _build_batch() -> void:
	# One opaque pass for distant objects, including resting crabs. Positions
	# occupy a contiguous span per object, independent of normals and colours.
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var source := {}
	for item in items:
		var pose := Transform3D(item.basis,item.position)
		item.first = vertices.size()
		var local := PackedVector3Array()
		var normal := PackedVector3Array()
		var tint: Color = item.tint
		for shape in (["crab","feet_a","feet_b"] if item.kind=="crab" else [item.shape]):
			if not source.has(shape):
				var tier := "_distant" if _owner.low_end and item.kind=="shell" else "_far"
				source[shape] = MODELS.get_meta(shape+tier).surface_get_arrays(0)
			var arrays: Array = source[shape]
			var start := vertices.size()+local.size()
			for index in arrays[Mesh.ARRAY_INDEX]: indices.append(start+index)
			local.append_array(arrays[Mesh.ARRAY_VERTEX])
			normal.append_array(arrays[Mesh.ARRAY_NORMAL])
			for color in arrays[Mesh.ARRAY_COLOR]: colors.append(color*tint)
		item.local = Transform3D(Basis.from_scale(Vector3.ONE*item.size),Vector3.ZERO)*local
		item.normal = normal
		vertices.append_array(pose*item.local)
		normals.append_array(Transform3D(item.basis,Vector3.ZERO)*normal)
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = vertices
	data[Mesh.ARRAY_NORMAL] = normals
	data[Mesh.ARRAY_COLOR] = colors
	data[Mesh.ARRAY_INDEX] = indices
	_batch = ArrayMesh.new()
	_batch.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data,[],{},Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	_far = MeshInstance3D.new()
	_far.name = "ShoreObjects"
	_far.mesh = _batch
	_far.material_override = _finish(Color.WHITE,.45)
	_far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_far)

func _update_far(item: Dictionary, pose: Transform3D) -> void:
	if not _batch: return
	var hidden: bool = item.taken or item.nearby
	if hidden and item.get("collapsed",false): return
	item.collapsed = hidden
	if hidden: pose.basis = Basis.from_scale(Vector3.ZERO)
	var points: PackedVector3Array = pose*item.local
	_batch.surface_update_vertex_region(0,item.first*12,points.to_byte_array())

func _land_normals(item: Dictionary) -> void:
	# Uncompressed Godot 4 meshes store octahedral normals after positions.
	var normals: PackedVector3Array = Transform3D(item.basis,Vector3.ZERO)*item.normal
	var data := PackedByteArray()
	var stride := 8 if _batch.surface_get_format(0) & Mesh.ARRAY_FORMAT_TANGENT else 4
	data.resize(normals.size()*stride)
	for i in normals.size():
		var v := normals[i].octahedron_encode()
		data.encode_u16(i*stride,roundi(v.x*65535))
		data.encode_u16(i*stride+2,roundi(v.y*65535))
	_batch.surface_update_vertex_region(0,_batch.surface_get_array_len(0)*12+item.first*stride,data)

func _visibility(eye: Vector3) -> void:
	var camera := _root.get_viewport().get_camera_3d()
	var planes: Array[Plane] = []
	if camera and not camera is XRCamera3D: planes = camera.get_frustum()
	var bounds := AABB()
	var count := 0
	var marks := false
	for item in items:
		if item.taken: continue
		var p: Vector3 = item.position
		var dist := p.distance_squared_to(eye)
		if dist < 5.76: marks = true
		if item.nearby: continue
		var inside := true
		var world := _root.to_global(p)
		for plane in planes:
			if plane.distance_to(world) > item.radius+.4:
				inside = false
				break
		if not inside: continue
		bounds = bounds.expand(p) if count else AABB(p,Vector3.ZERO)
		count += 1
	_far.visible = count > 0
	if count: _far.custom_aabb = bounds.grow(.4)
	_marks.visible = marks

func _roughness(shape: String) -> float:
	return .84 if shape == "stick" else .26 if shape in ["cowrie","clam"] else .47

func _build_contacts() -> void:
	var shade := StandardMaterial3D.new()
	shade.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shade.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var grad := Gradient.new()
	shade.vertex_color_use_as_albedo = true
	grad.colors = PackedColorArray([Color(.029,.018,.013,.74), Color(.043,.026,.019,0)])
	grad.add_point(.48,Color(.031,.02,.016,.39))
	var soft := GradientTexture2D.new()
	soft.width = 32
	soft.height = 32
	soft.gradient = grad
	soft.fill = GradientTexture2D.FILL_RADIAL
	soft.fill_from = Vector2(.5,.5)
	soft.fill_to = Vector2(1,.5)
	shade.albedo_texture = soft
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE
	_contact = MultiMesh.new()
	_contact.transform_format = MultiMesh.TRANSFORM_3D
	_contact.mesh = plane
	_contact.use_colors = true
	_contact.instance_count = items.size()*2
	for i in items.size(): _contact.set_instance_color(i,Color.WHITE)
	var node := MultiMeshInstance3D.new()
	node.name = "ShoreContacts"
	_marks = node
	_marks.visible = false
	node.multimesh = _contact
	node.material_override = shade
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(node)

func set_enabled(active: bool) -> void:
	if not is_instance_valid(_root) or _enabled == active: return
	_enabled = active
	_root.visible = active
	_lod_time = 0.0
	for source in _originals:
		if not is_instance_valid(source.node): continue
		if active: source.visible = source.node.visible
		source.node.visible = false if active else source.visible

func _place(item: Dictionary, p: Vector3, yaw: float) -> void:
	var normal := Vector3.UP
	if absf(float(_ground.call(p.x,p.z))-p.y) < .03:
		var r := .03 if item.kind == "crab" else .10
		var dx := float(_ground.call(p.x+r,p.z))-float(_ground.call(p.x-r,p.z))
		var dz := float(_ground.call(p.x,p.z+r))-float(_ground.call(p.x,p.z-r))
		normal = Vector3(-dx,2*r,-dz).normalized()
	item.position = p + Vector3.UP * item.lift
	item.basis = Basis(Quaternion(Vector3.UP,normal)) * Basis(Vector3.UP,yaw)
	_refresh(item)

# Two soft ellipses in one submission. Only update the static cast shadows
# when lighting changes. The second footprint follows the local slope.
func _shade(item: Dictionary) -> void:
	var i: int = item.id
	var j := i + items.size()
	var b: Basis = item.basis
	var floor_point: Vector3 = item.position-Vector3.UP*(item.lift-.0018)
	var zero := Transform3D(Basis.from_scale(Vector3.ONE*.00001),floor_point-Vector3.UP*.12)
	if item.taken:
		_contact.set_instance_transform(i,zero)
		_contact.set_instance_transform(j,zero)
		return
	var size: Vector3 = item.footprint
	_contact.set_instance_transform(i,Transform3D(b*Basis.from_scale(size),floor_point))
	if _strength < .025 or _light.dot(b.y) < .02:
		_contact.set_instance_transform(j,zero)
		return
	var local := b.transposed()*_light
	var shift := -Vector3(local.x,0,local.z)*float(item.lift)/maxf(.34,local.y)
	# Stretch the existing footprint along the projection on the sand.
	var cast := b*Basis.from_scale(size+shift.abs()*1.2)
	_contact.set_instance_transform(j,Transform3D(cast,floor_point+b*shift*.82))
	_contact.set_instance_color(j,Color(1.,1.,1.,_strength*.53))

func _refresh(item: Dictionary) -> void:
	var pose := Transform3D(item.basis,item.position)
	_shade(item)
	_update_far(item,pose)
	if item.kind == "crab":
		item.rig.visible = item.nearby and not item.taken
		item.rig.transform = pose
		return
	if item.has("detail"):
		item.detail.visible = item.get("fine",false) and not item.taken
		item.detail.transform = pose

func _near_object(item: Dictionary) -> Node3D:
	if item.kind == "crab":
		var rig := Crab.new()
		rig.build(item.rig.parts[0].material_override, true)
		return rig
	var carrier := Node3D.new()
	var mesh := MeshInstance3D.new()
	mesh.mesh = MODELS.get_meta(item.shape+"_near")
	mesh.scale = Vector3.ONE * item.size
	mesh.material_override = _finish(item.tint,_roughness(item.shape),true)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	carrier.add_child(mesh)
	return carrier

func grab(item: Dictionary) -> Node3D:
	if not _enabled or item.taken: return null
	item.taken = true
	item.visible = false
	_refresh(item)
	if item.kind != "crab" and item.nearby:
		_middle_dirty = true
		_refresh_middle()
	return _near_object(item)

func land(item: Dictionary, p: Vector3, yaw: float) -> void:
	item.taken = false
	item.visible = true
	item.home = p
	item.yaw = yaw
	if item.kind == "crab":
		item.wait = .86
		item.start_phase = sin(item.phase)
		item.recoil = Vector2.ZERO
		item.cooldown = 0.0
	_place(item,p,yaw)
	_land_normals(item)
	if item.kind != "crab": _middle_dirty = true
	_lod_time = 0.0

func advance(delta: float, eye: Vector3, hands: Dictionary) -> void:
	if not _enabled: return
	_clock += delta
	_lod_time -= delta
	if _lod_time <= 0.0:
		_lod_time = .12
		var direction := _sun.basis.z.normalized()
		var strength := clampf(_sun.light_energy*_sun.light_color.v,0.,1.)
		if direction.distance_squared_to(_light) > .0001 or absf(strength-_strength) > .02:
			_light = direction
			_strength = strength
			for item in items: _shade(item)
		for item in items:
			if item.taken: continue
			var range_sq := eye.distance_squared_to(item.position)
			var close := range_sq < (2.56 if item.nearby else 1.96)
			if item.kind == "crab": close = range_sq < (1.32 if item.nearby else 1.0)
			var fine: bool = item.kind != "crab" and range_sq < (.36 if item.get("fine",false) else .25)
			if close == item.nearby and fine == item.get("fine",false): continue
			item.nearby = close
			if item.kind == "crab":
				item.rig.set_detail(close)
				_refresh(item)
				continue
			item.fine = fine
			_middle_dirty = true
			if fine and not item.has("detail"):
				item.detail = _near_object(item)
				_root.add_child(item.detail)
			_refresh(item)
		_refresh_middle()
		_visibility(eye)
	for crab in _crabs:
		if not crab.taken:
			crab.elapsed = crab.get("elapsed",0.0)+delta
			if crab.nearby or crab.elapsed >= .12 or eye.distance_squared_to(crab.position)<4:
				_scuttle(crab,crab.elapsed,eye,hands)
				crab.elapsed = 0.0

func _scuttle(item: Dictionary,delta: float,eye: Vector3,hands: Dictionary) -> void:
	var home: Vector3 = item.home
	var pos: Vector3 = item.position
	item.wait = maxf(0.0,item.wait-delta)
	item.cooldown = maxf(0.0,item.cooldown-delta)
	if item.cooldown <= 0 and item.wait <= 0:
		var away := Vector2.ZERO
		var to_eye := Vector2(pos.x-eye.x,pos.z-eye.z)
		if to_eye.length() < .42: away = to_eye
		for pose in hands.values():
			if not pose is Transform3D: continue
			var d: Vector3 = pos - pose.origin
			if d.length() < .26: away = Vector2(d.x,d.z)
		if away.length_squared() > .000001:
			item.recoil = away.normalized()*.27
			item.cooldown = 2.2
	if item.wait > 0:
		item.rig.step(delta,.1)
		return
	var startled: bool = item.cooldown > 1.68
	var walking := fposmod(_clock+float(item.id)*1.3,7.0) < 4.0
	if walking: item.phase += delta*.92
	var offset := Vector2((sin(item.phase)-item.start_phase)*.18, sin(item.phase*2.0)*.037)
	offset += item.recoil
	if not startled: item.recoil = item.recoil.move_toward(Vector2.ZERO,delta*.12)
	var flat := Vector2(pos.x,pos.z).move_toward(Vector2(home.x,home.z)+offset,delta*(.62 if startled else .20))
	var at := _floor_at(flat.x,flat.y)
	# If a host deliberately places a crab on a tabletop, don't drop it
	# through the surface on the next frame.
	if home.y > float(_ground.call(home.x,home.z))+.05: at = home
	var moved := Vector2(pos.x,pos.z).distance_squared_to(Vector2(at.x,at.z))
	if moved > .00000001: _place(item,at,item.yaw+.09*sin(item.phase))
	item.rig.step(delta, 1.0 if startled else .58 if moved > .00000001 else .08)

func dispose() -> void:
	set_enabled(false)
	if is_instance_valid(_owner):
		for mat in _finishes.values(): _owner._surfaces.erase(mat)
	_finishes.clear()
	_owner = null
	if is_instance_valid(_root): _root.free()
	items.clear()
	_originals.clear()
	_crabs.clear()
	_contact = null
	_sun = null
	_light = Vector3.ZERO
	_growth = null
	_batch = null
	_ground = Callable()
	_clock = 0.0
