extends Node3D
## Edits are local rotation offsets from the pose the viewer froze when editing began.
const Frozen := preload("res://scripts/model_viewer/model_pose_snapshot.gd")
const DOT_SLOPE := 0.008
const RAY_REACH := 12.0
const NORMAL := Color(0.40, 0.79, 0.91)
const SELECTED := Color(1.0, 0.49, 0.80)
const AXIS_COLORS := [Color(1.0, 0.37, 0.32), Color(0.45, 0.9, 0.47), Color(0.4, 0.65, 1.0)]

var editing := false
var selected := -1
var _joints: Array[Dictionary] = []
var _originals: Dictionary = {}
var _angles: Dictionary = {}
var _entry := {}
var _before_editing := {}
var _entry_originals := {}
var _entry_angles := {}
var _had_preview := false
var _dots := MultiMeshInstance3D.new()
var _guides := MeshInstance3D.new()
var _positions := PackedVector3Array()
var _radii := PackedFloat32Array()
var _model: Node3D
var _view_dirty := true
var _last_eye := Vector3.INF
var _last_model := Transform3D.IDENTITY

func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	visible = false
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.vertex_color_use_as_albedo = true
	ink.no_depth_test = true
	ink.render_priority = 6
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 8
	sphere.rings = 4
	_dots.multimesh = MultiMesh.new()
	_dots.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_dots.multimesh.use_colors = true
	_dots.multimesh.mesh = sphere
	_dots.material_override = ink
	_dots.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_dots)
	_guides.mesh = ImmediateMesh.new()
	var guide_ink := ink.duplicate() as StandardMaterial3D
	guide_ink.render_priority = 5
	_guides.material_override = guide_ink
	_guides.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_guides)

func bind(model: Node3D) -> void:
	leave()
	_model = model
	_originals.clear()
	_angles.clear()
	_entry.clear()
	_before_editing.clear()
	_joints.clear()
	if not model: return
	var rigs: Array[Skeleton3D] = []
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if not mesh.skin: continue
		var rig := mesh.get_node_or_null(mesh.skeleton) as Skeleton3D
		if rig and model.is_ancestor_of(rig) and not rigs.has(rig): rigs.append(rig)
	for rig in rigs:
		var first := _joints.size()
		for bone in rig.get_bone_count():
			var parent := rig.get_bone_parent(bone)
			var label := str(rig.get_bone_name(bone)).strip_escapes()
			if rigs.size() > 1: label = "%s · %s" % [rig.name, label]
			_joints.append({"rig": rig, "bone": bone, "parent": first + parent if parent >= 0 else -1, "label": label})

func available() -> bool: return not _joints.is_empty()

func enter(eye: Vector3) -> void:
	if not available() or editing: return
	_entry = Frozen.capture(_model)
	_had_preview = not _before_editing.is_empty()
	if _before_editing.is_empty(): _before_editing = _entry
	_entry_originals = _originals.duplicate()
	_entry_angles = _angles.duplicate()
	editing = true
	visible = true
	_dots.multimesh.instance_count = _joints.size()
	_positions.resize(_joints.size())
	_radii.resize(_joints.size())
	for joint in _joints.size(): _dots.multimesh.set_instance_color(joint, NORMAL)
	_view_dirty = true
	update_view(eye)

func leave() -> void:
	editing = false
	visible = false
	selected = -1
	_entry = {}
	_entry_originals = {}
	_entry_angles = {}

func cancel() -> void:
	if editing:
		use_pose(_entry)
		_originals = _entry_originals.duplicate()
		_angles = _entry_angles.duplicate()
		if not _had_preview: _before_editing = {}
	leave()

func use_pose(pose: Dictionary) -> bool:
	if not Frozen.apply(_model, pose): return false
	_originals.clear()
	_angles.clear()
	_view_dirty = true
	return true

func resume_animation() -> void:
	if not _before_editing.is_empty():
		use_pose(_before_editing)
		_before_editing = {}

func select(joint: int) -> bool:
	if not editing or joint < 0 or joint >= _joints.size() or joint == selected: return false
	if selected >= 0: _dots.multimesh.set_instance_color(selected, NORMAL)
	selected = joint
	_dots.multimesh.set_instance_color(selected, SELECTED)
	_view_dirty = true
	return true

func rotate_axis(axis: int, degrees: float) -> void:
	if not editing or selected < 0 or axis < 0 or axis > 2 or not is_finite(degrees): return
	var row := _joints[selected]
	var rig: Skeleton3D = row.rig
	var angles: Vector3 = _angles.get(selected, Vector3.ZERO)
	angles[axis] = clampf(degrees, -180.0, 180.0)
	if angles.is_zero_approx():
		_restore(selected)
		return
	if not _originals.has(selected): _originals[selected] = rig.get_bone_pose_rotation(row.bone)
	_angles[selected] = angles
	var start: Quaternion = _originals[selected]
	rig.set_bone_pose_rotation(row.bone, (start * Quaternion.from_euler(angles * (PI / 180.0))).normalized())
	_view_dirty = true

## The parent maps rotations from bone-local to world space. Freeze its orientation at press.
func drag_frame() -> Dictionary:
	var row := _joints[selected]
	var rig: Skeleton3D = row.rig
	var parent := rig.get_bone_parent(row.bone)
	var frame := rig.global_basis
	if parent >= 0: frame = frame * rig.get_bone_global_pose(parent).basis
	return {"parent": frame.orthonormalized(), "rotation": rig.get_bone_pose_rotation(row.bone)}

func drag_rotate(frame: Dictionary, turn: Basis) -> void:
	var row := _joints[selected]
	var rig: Skeleton3D = row.rig
	var parent: Basis = frame.parent
	var local_turn := (parent.transposed() * turn * parent).get_rotation_quaternion()
	var rotation := (local_turn * (frame.rotation as Quaternion)).normalized()
	if not _originals.has(selected): _originals[selected] = frame.rotation
	var original: Quaternion = _originals[selected]
	rig.set_bone_pose_rotation(row.bone, rotation)
	_angles[selected] = (original.inverse() * rotation).get_euler() * (180.0 / PI)
	_view_dirty = true

func selected_angles() -> Vector3: return _angles.get(selected, Vector3.ZERO)

func reset_selected() -> void:
	if editing: _restore(selected)

func restore() -> void:
	for joint in _originals.keys(): _restore(joint)

func _restore(joint: int) -> void:
	if not _originals.has(joint): return
	var row := _joints[joint]
	(row.rig as Skeleton3D).set_bone_pose_rotation(row.bone, _originals[joint])
	_originals.erase(joint)
	_angles.erase(joint)
	_view_dirty = true

func _world_pose(row: Dictionary) -> Transform3D:
	var rig: Skeleton3D = row.rig
	return rig.global_transform * rig.get_bone_global_pose(row.bone)

func update_view(eye: Vector3) -> void:
	if not editing: return
	var model_transform := _model.global_transform
	if not _view_dirty and model_transform.is_equal_approx(_last_model) and eye.distance_squared_to(_last_eye) < 0.0004: return
	_view_dirty = false
	_last_model = model_transform
	_last_eye = eye
	for joint in _joints.size():
		var point := _world_pose(_joints[joint]).origin
		_positions[joint] = point
		_radii[joint] = maxf(0.002, eye.distance_to(point) * DOT_SLOPE)
		var radius := _radii[joint] * (1.35 if joint == selected else 1.0)
		_dots.multimesh.set_instance_transform(joint, Transform3D(Basis.from_scale(Vector3.ONE * radius), point))
	_draw_guides()

func _draw_guides() -> void:
	var guides := _guides.mesh as ImmediateMesh
	guides.clear_surfaces()
	if selected < 0 and not _joints.any(func(row): return row.parent >= 0): return
	guides.surface_begin(Mesh.PRIMITIVE_LINES)
	guides.surface_set_color(NORMAL.darkened(0.32))
	for joint in _joints.size():
		var parent: int = _joints[joint].parent
		if parent < 0: continue
		guides.surface_add_vertex(_positions[parent])
		guides.surface_add_vertex(_positions[joint])
	if selected >= 0:
		var pose := _world_pose(_joints[selected]).orthonormalized()
		for axis in 3:
			guides.surface_set_color(AXIS_COLORS[axis])
			guides.surface_add_vertex(pose.origin)
			guides.surface_add_vertex(pose.origin + pose.basis[axis] * _radii[selected] * 5.0)
	guides.surface_end()

## Marks show through the skin. Pick the closest to the ray centre, then the frontmost at a tie.
func hit(origin: Vector3, direction: Vector3) -> int:
	if not editing or not origin.is_finite() or not direction.is_finite() or direction.is_zero_approx(): return -1
	var ray := direction.normalized()
	var best := -1
	var best_error := INF
	var best_depth := INF
	for joint in _positions.size():
		var offset := _positions[joint] - origin
		var depth := offset.dot(ray)
		if depth <= 0.0 or depth > RAY_REACH: continue
		var error := (offset - ray * depth).length_squared() / (_radii[joint] * _radii[joint])
		if error > 1.8 or error > best_error or (is_equal_approx(error, best_error) and depth >= best_depth): continue
		best = joint
		best_error = error
		best_depth = depth
	return best

func point_at(joint: int) -> Vector3: return _positions[joint]

func snapshot() -> Dictionary:
	var choices: Array = []
	if editing:
		for joint in _joints.size(): choices.append({"label": _joints[joint].label, "value": joint, "literal": true})
	return {"available": available(), "selected": selected, "choices": choices, "angles": selected_angles()}
