extends SceneTree
## Render the scene library's single 16:9 tile from the three public hall
## cameras. Read the new JPEGs directly so a stale import cannot restore an old still.
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const SIZE := Vector2i(512, 288)
const SCALE := 4

func _initialize() -> void:
	_render.call_deferred()

func _render() -> void:
	if DisplayServer.get_name() == "headless":
		quit(2)
		return
	var canvas := SubViewport.new()
	canvas.size = SIZE * SCALE
	canvas.disable_3d = true
	canvas.render_target_update_mode = SubViewport.UPDATE_ONCE
	root.add_child(canvas)
	var backdrop := ColorRect.new()
	backdrop.color = Color("0b0e12")
	backdrop.size = canvas.size
	canvas.add_child(backdrop)
	# Keep just the side aisles in the wings, so the film appears only once.
	_panel(canvas, Halls.SCOPE, 0, 103, 0, 68, 5)
	_panel(canvas, Halls.GRAND, 106, 406, 71, 441, 256)
	_panel(canvas, Halls.STUDIO, 409, 512, 444, 512, 510)
	await RenderingServer.frame_post_draw
	var card := canvas.get_texture().get_image()
	card.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
	var path := "res://backgrounds/previews/cinema.jpg"
	var status := card.save_jpg(path, .95)
	print("Cinema scene card ", card.get_size(), " ", error_string(status))
	quit(0 if status == OK else 1)

func _panel(canvas: SubViewport, hall: String, left: int, right: int, foot_left: int, foot_right: int, anchor: int) -> void:
	var panel := Polygon2D.new()
	var path := "res://backgrounds/previews/halls/" + hall + ".jpg"
	var photo := Image.load_from_file(ProjectSettings.globalize_path(path))
	panel.texture = ImageTexture.create_from_image(photo)
	var points := PackedVector2Array([Vector2(left, 0), Vector2(right, 0), Vector2(foot_right, SIZE.y), Vector2(foot_left, SIZE.y)])
	var uv := PackedVector2Array()
	var ratio := float(panel.texture.get_height()) / SIZE.y
	for p in points:
		uv.append(Vector2(anchor + (p.x - anchor) * ratio, p.y * ratio))
	panel.polygon = points
	panel.uv = uv
	panel.scale = Vector2.ONE * SCALE
	canvas.add_child(panel)
