extends RefCounted
## Shared HSV controls. The owner supplies the current color and decides when to save it.
## Values stay in HSV during a drag, so a white/black sample never loses its chosen hue.
const PICKER := preload("res://shaders/color_picker.gdshader")
const STRIP_HEIGHT := 0.07
const GAP := 0.025

static func decorate(menu: Node3D, button: Dictionary, size: Vector2, strip: bool) -> MeshInstance3D:
	var surface: MeshInstance3D = button.node
	# RayMenu can already have cached the plain button shader for depth
	# restoration. Rebind the new surface before applying the same overlay policy.
	if surface.has_meta("menu_original_shader"): surface.remove_meta("menu_original_shader")
	var material := ShaderMaterial.new()
	material.shader = PICKER
	material.render_priority = surface.material_override.render_priority
	material.set_shader_parameter("surface_color", button.base_color)
	material.set_shader_parameter("surface_size", size)
	material.set_shader_parameter("hue_strip", strip)
	surface.material_override = material
	menu._apply_overlay_node(surface)
	button.hover_color = button.base_color
	var marker_size := Vector2(0.012, size.y + 0.01) if strip else Vector2(0.025, 0.025)
	var marker: MeshInstance3D = menu._quad(marker_size, Vector3(0, 0, 0.004), Color.WHITE, 14)
	surface.add_child(marker)
	if not strip:
		marker.name = "PickerMarker"
		marker.material_override.set_shader_parameter("corner_radius", 0.013)
	marker.material_override.set_shader_parameter("marker_outline", Color.BLACK)
	marker.material_override.set_shader_parameter("marker_outline_width", 0.002)
	return marker

static func show_hsv(field: MeshInstance3D, dot: MeshInstance3D, line: MeshInstance3D, hsv: Vector3) -> void:
	field.material_override.set_shader_parameter("hue", hsv.x)
	dot.position.x = (hsv.y - 0.5) * field.mesh.size.x
	dot.position.y = (hsv.z - 0.5) * field.mesh.size.y
	line.position.x = (hsv.x - 0.5) * line.get_parent().mesh.size.x

static func pick(hsv: Vector3, point: Vector3, size: Vector2, strip: bool) -> Vector3:
	if strip:
		hsv.x = clampf(point.x / size.x + 0.5, 0.0, 0.9999)
	else:
		hsv.y = clampf(point.x / size.x + 0.5, 0.0, 1.0)
		hsv.z = clampf(point.y / size.y + 0.5, 0.0, 1.0)
	return hsv
