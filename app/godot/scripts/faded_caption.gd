extends MeshInstance3D
## Eye-buffer display of flat text using the same high-resolution capture as the compositor.
## Label3D blends its outline and fill separately, so the outline would show through the fill.
## Kept as a child of the label: hiding the label hides this quad as well.

var _version := -1
var _pixel_size := 0.0
var _eye := -1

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

func show_caption(source: Label3D, canvas: Node, eye := 0, with_backdrop := false) -> bool:
	visible = source.visible and not source.text.is_empty() and canvas.request(source, eye, with_backdrop)
	if not visible: return false
	if eye != _eye:
		_eye = eye
		material_override.set_shader_parameter("subtitle_eye", eye)
	# The parent already follows the screen and stereo depth. Keep the quad in
	# label-local coordinates so moving the viewer never rebuilds its mesh.
	if _version != canvas.version or _pixel_size != source.pixel_size:
		_version = canvas.version
		_pixel_size = source.pixel_size
		var center: Vector2 = canvas.rect.get_center()
		position = Vector3(center.x, center.y, 0.0) * _pixel_size
		(mesh as QuadMesh).size = canvas.rect.size * _pixel_size
		material_override.set_shader_parameter("bitmap_subtitle_texture", canvas.viewport.get_texture())
	return true
