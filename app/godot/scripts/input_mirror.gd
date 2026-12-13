extends RefCounted
## A single active 3D field mirrors either the system editor or an append-only ray keyboard.
## Keep input (especially a revealed password) out of the menu's shared title cache.
var surface: Node
var target := -1
var bar: MeshInstance3D
var highlight: MeshInstance3D
var selection := Vector3i.ZERO
var elapsed := 0.0
var poll_elapsed := 0.0
var follows_editor := false

func present() -> bool:
	return is_instance_valid(bar) and bar.is_inside_tree() and is_instance_valid(surface)

func points_at(owner: Node, id: int) -> bool:
	return present() and surface == owner and id == target

func clear() -> void:
	if is_instance_valid(bar): bar.visible = false
	if is_instance_valid(highlight): highlight.visible = false
	bar = null
	highlight = null
	surface = null

func poll_due(delta: float) -> bool:
	poll_elapsed += delta
	if poll_elapsed < 0.08: return false
	poll_elapsed = 0.0
	return true

static func _range(editor: LineEdit) -> Vector3i:
	var caret := editor.caret_column
	return Vector3i(caret, editor.get_selection_from_column(), editor.get_selection_to_column()) if editor.has_selection() else Vector3i(caret, caret, caret)

func tick(delta: float, editor: LineEdit) -> void:
	if follows_editor and editor and selection != _range(editor):
		surface.refresh()
		return
	elapsed = fmod(elapsed + delta, 1.1)
	var lit := elapsed < 0.65
	if bar.visible != lit:
		bar.visible = lit
		surface._repainted([bar])

# Fit around the insertion point, leaving room for context to its right in the middle.
static func _window(menu: Node, text: String, caret: int, width: float, size: int) -> Vector2i:
	var left := 0
	var right := text.length()
	if menu.text_width(text, size) <= width: return Vector2i(left, right)
	var low := 0
	var high := caret
	var before := width - minf(width * 0.32, menu.text_width(text.substr(caret), size))
	while low < high:
		var mid := (low + high) / 2
		if menu.text_width(text.substr(mid, caret - mid), size) <= before: high = mid
		else: low = mid + 1
	left = low
	low = caret
	high = right
	while low < high:
		var mid := (low + high + 1) / 2
		if menu.text_width(text.substr(left, mid - left), size) <= width: low = mid
		else: high = mid - 1
	return Vector2i(left, low)

static func tail(menu: Node, text: String, width: float, size: int) -> String:
	return text.substr(_window(menu, text, text.length(), width, size).x)

static func preview(menu: Node, editor: LineEdit) -> String:
	var text := "•".repeat(editor.text.length()) if editor.secret else editor.text
	var bounds := _window(menu, text, editor.caret_column, 1.00, menu.KEY_FONT_SIZE)
	return text.substr(bounds.x, bounds.y - bounds.x).insert(editor.caret_column - bounds.x, "│")

func draw(menu: Node, button: Dictionary, label: Label3D, text: String, width: float, size: int, editor: LineEdit = null) -> void:
	clear()
	surface = menu
	target = button.target
	button.caption_grown = true
	follows_editor = editor != null
	selection = _range(editor) if editor else Vector3i.ONE * text.length()
	var caret := mini(selection.x, text.length())
	var bounds := _window(menu, text, caret, width - 0.01, size)
	label.text = text.substr(bounds.x, bounds.y - bounds.x)
	menu.set_label_size(label, size)
	if label.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER: label.position.x = -width * 0.5
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var pos := label.position
	var height: float = size * menu.TEXT_RASTER_SCALE * menu.TEXT_PIXEL_SIZE * 1.08
	if selection.y != selection.z:
		var start: float = menu.text_width(label.text.left(maxi(0, selection.y - bounds.x)), size)
		var end: float = menu.text_width(label.text.left(maxi(0, selection.z - bounds.x)), size)
		if end > start:
			# Keep selection above the button (11) but below the text, including opaque XR captures.
			highlight = menu._quad(Vector2(end - start, height), pos + Vector3((start + end) / 2, 0, -0.001), Color(label.modulate, 0.32), label.render_priority)
			highlight.material_override.set_shader_parameter("keep_opacity", true)
			highlight.material_override.set_shader_parameter("corner_radius", 0.002)
			label.render_priority += 1
			button.node.add_child(highlight)
	var offset: float = menu.text_width(label.text.left(caret - bounds.x), size)
	bar = menu._quad(Vector2(0.004, height), pos + Vector3(offset, 0, 0.001), label.modulate, 13)
	bar.material_override.set_shader_parameter("corner_radius", 0.001)
	button.node.add_child(bar)
	elapsed = 0.0
