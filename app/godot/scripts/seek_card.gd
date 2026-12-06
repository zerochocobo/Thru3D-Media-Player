extends RefCounted
## The still shown over the bar's button row for the position under the pointer.
## It is not a pointer target: the ray keeps hitting the seek bar beneath it.
const HEIGHT := 0.15
const MARGIN := 0.008
const CENTRE_Y := 0.045
const EDGE := 0.56
var back: MeshInstance3D
var image: MeshInstance3D
var time: Label3D
var _texture: Texture2D
var _plate := Vector2.ZERO

func shown() -> bool:
	return is_instance_valid(back) and back.visible

func hide() -> void:
	if is_instance_valid(back): back.visible = false

## No still, no card.
func show(menu: Node3D, texture: Texture2D, position_ms: int, duration_ms: int, mirror := Vector2i.ZERO) -> void:
	if texture == null or position_ms < 0 or duration_ms <= 0: hide(); return
	if not is_instance_valid(back): _build(menu)
	var offset := Vector3(mirror.x, mirror.y, 0)
	if image.material_override.uv1_offset != offset:
		image.material_override.uv1_scale = Vector3.ONE - 2.0 * offset
		image.material_override.uv1_offset = offset
	# Sweeping along the bar moves the card far more often than it changes its still.
	if texture != _texture:
		_texture = texture
		var size := texture.get_size()
		var picture := Vector2(HEIGHT * clampf(size.x / maxf(1.0, size.y), 0.75, 2.4), HEIGHT)
		image.material_override.albedo_texture = texture
		if not (picture + Vector2(MARGIN, MARGIN) * 2).is_equal_approx(_plate):
			_plate = picture + Vector2(MARGIN, MARGIN) * 2
			back.mesh.size = _plate; back.material_override.set_shader_parameter("surface_size", _plate)
			image.mesh.size = picture
	var x: float = -menu.BAR_SEEK / 2 + menu.BAR_SEEK * clampf(float(position_ms) / duration_ms, 0.0, 1.0)
	back.position = Vector3(clampf(x, -EDGE + _plate.x / 2, EDGE - _plate.x / 2), CENTRE_Y, 0.012)
	var text: String = menu._time(position_ms)
	if time.text != text: time.text = text
	back.visible = true

func _build(menu: Node3D) -> void:
	_texture = null; _plate = Vector2.ZERO
	back = menu._decoration(Vector2.ONE, Vector2.ZERO, menu.PANEL)
	back.material_override.render_priority = 20
	back.material_override.set_shader_parameter("rim", menu.PANEL_RIM)
	image = menu._quad(Vector2.ONE, Vector3(0, 0, 0.002), Color.WHITE, 21); back.add_child(image)
	image.material_override = menu._material(Color.WHITE, 21)
	var y := -HEIGHT / 2 + 0.022
	back.add_child(menu._quad(Vector2(0.075, 0.03), Vector3(0, y, 0.004), Color(0, 0, 0, 0.6), 22))
	time = menu._label("", Vector3(0, y, 0.006), 15, back)
	time.render_priority = 23; time.modulate = Color.WHITE
