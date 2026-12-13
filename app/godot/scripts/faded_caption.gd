extends MeshInstance3D
## Eye-buffer display of a semi-transparent, backed or single-eye Label3D through its canvas capture.
## Label3D blends its outline and fill separately, so the outline would show through the fill.
## Kept as a child of the label: hiding the label hides this quad as well.

func _init() -> void:
	name = "FadedCaption"
	mesh = QuadMesh.new()
	cast_shadow = SHADOW_CASTING_SETTING_OFF
	visible = false
	var appearance := ShaderMaterial.new()
	appearance.shader = preload("res://shaders/subtitle_surface.gdshader")
	appearance.render_priority = 1
	appearance.set_shader_parameter("bitmap_subtitle_rect", Vector4(0, 0, 1, 1))
	appearance.set_shader_parameter("bitmap_subtitle_enabled", true)
	material_override = appearance

static func needs_canvas(source: Label3D, eye: int, with_backdrop: bool) -> bool:
	return eye != 0 or with_backdrop or source.modulate.a < 1.0

func show_caption(source: Label3D, canvas: Node, image_limit: Vector2i, eye := 0, with_backdrop := false) -> bool:
	visible = source.visible and not source.text.is_empty() and needs_canvas(source, eye, with_backdrop) \
		and canvas.request(source, image_limit, eye, with_backdrop)
	if not visible: return false
	material_override.set_shader_parameter("subtitle_eye", eye)
	(mesh as QuadMesh).size = canvas.physical_size(source)
	global_transform = canvas.pose(source)
	global_basis = global_basis.orthonormalized()
	material_override.set_shader_parameter("bitmap_subtitle_texture", canvas.viewport.get_texture())
	return true
