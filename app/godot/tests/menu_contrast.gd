extends RefCounted
## Finds words and icons that cannot be read on the surface under them, as the headset draws a menu:
## in its own composition layer every translucent plate is painted solid (menu_surface.gdshader), so a
## faint wash of white is a white plate there. The eye buffer, which keeps the wash, is measured as well.
const UiTheme := preload("res://scripts/ui_theme.gd")
const SURFACE := preload("res://shaders/menu_surface.gdshader")
const READABLE := 3.0 # words; what cannot be used now may be fainter
const FAINT := 1.8 # so may the large placeholder of a picture that is missing

static func faults(menu: Node3D, hovered := false, report := READABLE) -> Array[Dictionary]:
	if hovered:
		var all := {}
		for button in menu._buttons:
			if button.enabled: all[str(button.target)] = button.target
		menu._hover = all
	else: menu._hover = {}
	menu._update_highlights()
	var plates: Array[Dictionary] = []
	var inks: Array[Dictionary] = []
	_collect(menu, plates, inks)
	plates.sort_custom(func(a, b): return a.priority < b.priority if a.priority != b.priority else a.depth < b.depth)
	var disabled := {}
	for button in menu._buttons:
		if not button.enabled: disabled[button.node] = true
	var found: Array[Dictionary] = []
	for ink in inks:
		var worst := INF; var worst_plate := {}
		for point: Vector3 in ink.points:
			for solid in [true, false]:
				for room in [0.0, 1.0] if UiTheme.glass else [-1.0]:
					var result := _under(point, ink, plates, solid, room)
					if result.is_empty(): continue
					var ratio: float = UiTheme._contrast(Color(result.color.lerp(ink.color, ink.color.a), 1.0), result.color)
					if ink.outline.a > 0.5: ratio = maxf(ratio, UiTheme._contrast(Color(ink.outline, 1.0), Color(ink.color, 1.0)))
					if ratio < worst: worst = ratio; worst_plate = {"color": result.color, "solid": solid}
		if worst == INF: continue
		var off := false
		var node: Node = ink.node
		while node != null and node != menu:
			if disabled.has(node): off = true
			node = node.get_parent()
		if worst < (minf(report, FAINT) if off or ink.faint or ink.color.a < 0.6 or ink.color.is_equal_approx(UiTheme.color("disabled_ink")) else report):
			found.append({"what": ink.what, "ratio": worst, "ink": ink.color, "plate": worst_plate.color, "solid": worst_plate.solid, "off": off, "at": menu.to_local(ink.node.global_position), "icon": ink.icon})
	menu._hover = {}
	menu._update_highlights()
	return found

## Glass surfaces are measured before the darkest (room 0) and the brightest (1) scene, as the shader mixes them.
static func _face(color: Color, glass: bool, room: float) -> Color:
	if room < 0.0 or not glass or UiTheme._apart(color, UiTheme.color("panel")) > UiTheme.glass_reach() + 0.06: return color
	return UiTheme.glass_face(color, room)

static func _under(point: Vector3, ink: Dictionary, plates: Array[Dictionary], solid: bool, room := -1.0) -> Dictionary:
	var color := Color(_face(UiTheme.color("panel"), true, room), 1.0)
	var found := false
	for plate in plates:
		if plate.node == ink.node: continue
		var place: Vector3 = plate.inverse * point
		if absf(place.x) > plate.half.x or absf(place.y) > plate.half.y or absf(place.z) > 0.06: continue
		var above: bool = plate.priority > ink.priority or plate.priority == ink.priority and place.z < -0.0005
		if above:
			# Something stands in front: an open list, or a picture.
			if plate.unknown or plate.color.a > 0.5: return {}
			continue
		if plate.unknown: found = false; continue
		if plate.color.a <= 0.0: continue
		var opacity: float = 1.0 if solid and not plate.keeps else plate.color.a
		color = Color(color.lerp(_face(plate.color, plate.get("glass", false), room), opacity), 1.0)
		if opacity > 0.9 or not found: found = true
	return {"color": color} if found else {}

static func _collect(node: Node, plates: Array[Dictionary], inks: Array[Dictionary]) -> void:
	if node is Node3D and not node.visible: return
	if node is Label3D:
		if not node.text.strip_edges().is_empty() and node.modulate.a > 0.05:
			var box: AABB = node.get_aabb()
			var points: Array[Vector3] = []
			for along in [0.08, 0.5, 0.92]: points.append(node.global_transform * (box.position + Vector3(box.size.x * along, box.size.y * 0.5, 0)))
			inks.append({"node": node, "what": node.text.left(40).replace("\n", " / "), "color": node.modulate, "priority": node.render_priority, "points": points,
				"outline": node.outline_modulate if node.outline_size > 0 else Color.TRANSPARENT, "icon": false, "faint": false})
	elif node is MeshInstance3D and node.mesh is QuadMesh and node.material_override != null:
		var material: Material = node.material_override
		var plate := {"node": node, "half": node.mesh.size * 0.5, "inverse": node.global_transform.affine_inverse(), "priority": material.render_priority,
			"depth": node.global_position.z, "unknown": false, "keeps": false, "color": Color.TRANSPARENT}
		if material is ShaderMaterial and material.get_shader_parameter("surface_color") is Color:
			if material.shader.resource_path.ends_with("menu_outline.gdshader"): plate.half = Vector2.ZERO # Hollow: only its rim is drawn.
			plate.color = material.get_shader_parameter("surface_color")
			plate.glass = material.get_shader_parameter("glass") == true
			plate.keeps = material.get_shader_parameter("keep_opacity") == true or node.has_meta("menu_eye_buffer")
			plates.append(plate)
		elif material is StandardMaterial3D and material.albedo_texture == null:
			plate.color = material.albedo_color; plate.keeps = true
			plates.append(plate)
		elif material is StandardMaterial3D and node.mesh.size.x < 0.11 and node.mesh.size.x == node.mesh.size.y:
			# A mark in its own colours is not an ink.
			if material.albedo_color.a > 0.05 and not (node.has_meta("own_ink") and material.albedo_color.r == 1.0 and material.albedo_color.g == 1.0):
				inks.append({"node": node, "what": "icon " + material.albedo_texture.resource_path.get_file() + (" %.3f" % node.mesh.size.x), "color": material.albedo_color, "priority": material.render_priority,
					"points": [node.global_position] as Array[Vector3], "outline": Color.TRANSPARENT, "icon": true, "faint": node.mesh.size.x > 0.09})
		else:
			plate.unknown = true; plates.append(plate)
	elif node is GeometryInstance3D and not node is Label3D and not node is MeshInstance3D or node is MeshInstance3D and node.mesh != null and not node.mesh is QuadMesh:
		# A picture or drawing of its own shape: what stands on it is not judged here.
		var box: AABB = node.get_aabb()
		var material: Material = node.material_override
		plates.append({"node": node, "half": Vector2(box.size.x, box.size.y) * 0.5, "inverse": Transform3D(Basis(), -box.get_center()) * node.global_transform.affine_inverse(),
			"priority": material.render_priority if material != null else 12, "depth": node.global_position.z, "unknown": true, "keeps": true, "color": Color.TRANSPARENT})
	for child in node.get_children(): _collect(child, plates, inks)
