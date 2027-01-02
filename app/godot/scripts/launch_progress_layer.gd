extends "res://scripts/logo_layer.gd"
## The words under the startup logo and the outline of its bar, as sharp as the logo above them. In the
## eye buffers both came out soft, as the logo once did (user, 2027-01-02).
##
## A layer's picture is drawn only once (see draw), and the bar moves. So this is a black plate, like the
## black all around it, with the words on it and an opening in the shape of the bar. The eye buffers draw
## only the filling, a little larger than the opening: its own soft edges stay behind the plate.

## As dense as the logo's picture.
const PIXEL := 0.9 / 1024.0
const PLATE := Vector2i(1138, 250)
## The plate's upper edge above the middle of the bar, in metres. The logo ends further up.
const TOP := 0.02

var progress: Node3D
var _lines: Array[Label] = []

## Null, with everything left to the eye buffers, wherever the logo has no layer either.
static func under(target: Node3D, base: Node3D, tested := false) -> OpenXRCompositionLayerQuad:
	if not wanted or base == null: return null
	var layer = new()
	if not tested and not layer.is_natively_supported():
		layer.free()
		return null
	layer._build_plate(target)
	base.add_child(layer)
	layer.take_over()
	return layer

func _build_plate(target: Node3D) -> void:
	name = "LaunchProgressLayer"
	progress = target
	var plate := ColorRect.new()
	var material := ShaderMaterial.new()
	material.shader = _plate_shader()
	material.set_shader_parameter("size", Vector2(PLATE))
	material.set_shader_parameter("middle", Vector2(PLATE.x * 0.5, TOP / PIXEL))
	material.set_shader_parameter("half_bar", target.BAR * 0.5 / PIXEL)
	plate.material = material
	for source: Label3D in [target._words, target._note]:
		var line := Label.new()
		line.add_theme_font_override("font", source.font)
		line.add_theme_font_size_override("font_size", roundi(source.font_size * source.pixel_size / PIXEL))
		line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.position = Vector2(0, (TOP - source.position.y) / PIXEL)
		line.size = Vector2(PLATE.x, 0)
		plate.add_child(line)
		_lines.append(line)
	_submit(plate, PLATE, Vector2(PLATE) * PIXEL)

func take_over() -> void:
	if not is_instance_valid(progress): return
	var middle := Vector3(0, TOP - PLATE.y * PIXEL * 0.5, 0)
	transform = (get_parent() as Node3D).global_transform.affine_inverse() * progress.global_transform.translated_local(middle)
	if not drawn and not progress._words.text.is_empty() and _eyes_drawn(): draw()
	# Other words would need a second picture.
	elif drawn and (_lines[0].text != progress._words.text or _lines[1].text != progress._note.text): give_back()

func draw() -> void:
	drawn = true
	for index in 2:
		var source: Label3D = [progress._words, progress._note][index]
		_lines[index].text = source.text
		_lines[index].modulate = source.modulate
	layer_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	progress.share(true)

func give_back() -> void:
	if is_instance_valid(progress): progress.share(false)
	queue_free()

static func _plate_shader() -> Shader:
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
uniform vec2 size;
uniform vec2 middle;
uniform vec2 half_bar;
void fragment() {
	vec2 p = UV * size - middle;
	float straight = half_bar.x - half_bar.y;
	float outside = length(vec2(p.x - clamp(p.x, -straight, straight), p.y)) - half_bar.y;
	COLOR = vec4(0.0, 0.0, 0.0, clamp(outside + 0.5, 0.0, 1.0));
}"""
	return shader
