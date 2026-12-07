extends RefCounted
## A frozen GLB frame contains the local transform of every bone and all morph weights.
## The holder's scene position, rotation and display scale belong to the placement.
const BONE_VALUES := 10

static func _parts(holder: Node3D) -> Array:
	var parts := []
	var model := holder.get_child(0) if holder and holder.get_child_count() else null
	if model:
		var nodes: Array = [model]
		nodes.append_array(model.find_children("*", "Node3D", true, false))
		for node in nodes:
			if node is Skeleton3D or (node is MeshInstance3D and node.mesh and node.get_blend_shape_count() > 0):
				parts.append(node)
	return parts

static func capture(holder: Node3D) -> Dictionary:
	var parts := {}
	for node in _parts(holder):
		var names := PackedStringArray()
		var values := PackedFloat32Array()
		if node is Skeleton3D:
			for i in node.get_bone_count():
				names.append(node.get_bone_name(i))
				var p: Vector3 = node.get_bone_pose_position(i)
				var q: Quaternion = node.get_bone_pose_rotation(i)
				var s: Vector3 = node.get_bone_pose_scale(i)
				values.append_array(PackedFloat32Array([p.x, p.y, p.z, q.x, q.y, q.z, q.w, s.x, s.y, s.z]))
		else:
			for i in node.get_blend_shape_count():
				names.append(node.mesh.get_blend_shape_name(i))
				values.append(node.get_blend_shape_value(i))
		parts[str(holder.get_child(0).get_path_to(node))] = [names, values]
	return parts

static func apply(holder: Node3D, pose: Dictionary) -> bool:
	var nodes := _parts(holder)
	if pose.is_empty() or nodes.size() != pose.size(): return false
	var streams := []
	for node in nodes:
		var part: Variant = pose.get(str(holder.get_child(0).get_path_to(node)))
		if not part is Array or part.size() != 2 or not part[0] is PackedStringArray or not part[1] is PackedFloat32Array: return false
		var rig := node as Skeleton3D
		var count: int = rig.get_bone_count() if rig else node.get_blend_shape_count()
		if part[0].size() != count or part[1].size() != count * (BONE_VALUES if rig else 1): return false
		for i in count:
			var name: StringName = rig.get_bone_name(i) if rig else node.mesh.get_blend_shape_name(i)
			if part[0][i] != name: return false
		for number in part[1]:
			if not is_finite(number): return false
		streams.append(part[1])
	# Validate the whole snapshot before touching any live bone.
	for n in nodes.size():
		var node: Node = nodes[n]
		var v: PackedFloat32Array = streams[n]
		if node is Skeleton3D:
			for i in node.get_bone_count():
				var k: int = i * BONE_VALUES
				node.set_bone_pose_position(i, Vector3(v[k], v[k + 1], v[k + 2]))
				node.set_bone_pose_rotation(i, Quaternion(v[k + 3], v[k + 4], v[k + 5], v[k + 6]))
				node.set_bone_pose_scale(i, Vector3(v[k + 7], v[k + 8], v[k + 9]))
		else:
			for i in v.size(): node.set_blend_shape_value(i, v[i])
	return true
