extends Node3D
## Editor-only geometry. Never a child of the exported stroke meshes.
var _axis := MeshInstance3D.new()
var _bounds := MeshInstance3D.new()
var _ghost := MeshInstance3D.new()
var _box := AABB()
var mirror_pose := Transform3D.IDENTITY

func _ready() -> void:
	for guide in [_axis, _bounds, _ghost]:
		add_child(guide)
		guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color("6be6eb")
		guide.material_override = material
		guide.hide()
	var dash := ImmediateMesh.new()
	dash.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-12,13):
		dash.surface_add_vertex(Vector3.UP * (.016 * i - .005))
		dash.surface_add_vertex(Vector3.UP * (.016 * i + .005))
	dash.surface_end()
	_axis.mesh = dash
	var dot := SphereMesh.new()
	dot.radial_segments = 12
	dot.rings = 6
	_ghost.mesh = dot

func set_mirror(head: Transform3D, world: Transform3D) -> Plane:
	# Use the current view's vertical centreline. Keep it in drawing space when
	# the user steps to one side, flies or rotates the whole work.
	var right := head.basis.x.slide(Vector3.UP)
	if right.length_squared() < .001: right = Vector3.RIGHT
	var axis := Basis(right.normalized(), Vector3.UP, right.normalized().cross(Vector3.UP))
	var center := head.origin - head.basis.z * (.55 * XRServer.world_scale)
	return anchor_mirror(Transform3D(axis.scaled(Vector3.ONE * XRServer.world_scale), center), world)

func anchor_mirror(axis: Transform3D, world: Transform3D) -> Plane:
	mirror_pose = world.affine_inverse() * axis
	return Plane(mirror_pose.basis.x.normalized(), mirror_pose.origin)

func set_bounds(box: AABB) -> void:
	_box = box
	_bounds.mesh = null

func _corners() -> void:
	var lines := ImmediateMesh.new()
	var padded := _box.grow(.012)
	lines.surface_begin(Mesh.PRIMITIVE_LINES)
	for index in 8:
		var start := padded.get_endpoint(index)
		for axis in 3:
			var length := minf(.026, padded.size[axis] * .22)
			var end := start
			end[axis] += length * signf(padded.get_center()[axis] - start[axis])
			lines.surface_add_vertex(start)
			lines.surface_add_vertex(end)
	lines.surface_end()
	_bounds.mesh = lines

func update_guides(canvas: Node3D, tip: MeshInstance3D, editing: bool) -> void:
	global_transform = canvas.global_transform
	_bounds.visible = editing and not canvas.is_empty()
	if _bounds.visible and not _bounds.mesh: _corners()
	_axis.visible = canvas.mirror and not editing and canvas.brush != "eraser"
	_axis.transform = mirror_pose
	_ghost.visible = _axis.visible and tip.visible
	if _ghost.visible:
		var point := to_local(tip.global_position)
		var plane: Plane = canvas.mirror_plane
		var scale_at_tip := tip.global_basis.get_scale().x / global_basis.get_scale().x
		_ghost.transform = Transform3D(Basis.from_scale(Vector3.ONE * scale_at_tip), point - 2.0 * plane.distance_to(point) * plane.normal)
		_ghost.material_override.albedo_color = tip.material_override.albedo_color
