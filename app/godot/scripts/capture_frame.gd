extends "res://scripts/ray_menu.gd"
## The edges of a picture about to be taken of the view ahead. Nothing on it can be pointed at: the trigger or a
## pinch takes the picture, B or any menu puts the frame away.
const View := preload("res://scripts/capture_view.gd")
const DISTANCE := 2.0 # far enough for both eyes to agree on the edges
const CORNER := 0.12
const LINE := 0.007
const RIM := Color(0, 0, 0, 0.7) # white alone is lost on snow and sky
var _uri := ""

func _ready() -> void:
	super()
	position = Vector3(0, 0, -DISTANCE)
	scale = Vector3.ONE * DISTANCE # so the frame keeps its size to the eye
	set_scene_overlay(true)
	visible = false

func open(uri: String) -> void:
	_uri = uri
	visible = true
	refresh()

func refresh() -> void:
	_clear_layout()
	_backdrop.visible = false
	for side: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		var corner := View.TANGENT * side
		for along: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
			var length := Vector2(CORNER if along.x else LINE, CORNER if along.y else LINE)
			var centre := corner - side * (length * 0.5)
			_shade(length + Vector2.ONE * LINE, centre)
			_decoration(length, centre, Color.WHITE)
	var hint := _label(I18n.t("Pinch or trigger to shoot"), Vector3(0, -View.TANGENT.y + 0.06, 0.004), 26)
	hint.modulate = Color.WHITE
	_shade(Vector2(text_width(hint.text, 26) + 0.05, 0.055), Vector2(hint.position.x, hint.position.y))
	apply_scene_overlay()

## Behind every line and letter, whichever was made first.
func _shade(size: Vector2, centre: Vector2) -> void:
	var node := _quad(size, Vector3(centre.x, centre.y, 0.001), RIM, 11)
	add_child(node)
	_decorations.append(node)

func close() -> void:
	visible = false
	_uri = ""

## Only while the same film can still be shot this way and no menu has come up over it.
func sync(uri: String, wanted: bool) -> void:
	if visible and (not wanted or uri != _uri): close()

func _redraw_theme() -> void:
	if visible: refresh()

func update_pointer(_hand: String, _origin: Vector3, _direction: Vector3, _tracked: bool) -> void:
	pass
