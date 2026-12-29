extends Node
## A button that acts once it has been held down: for what touches many things at once and cannot be
## taken back. The fill creeping over its face is how far the hold has come. Letting go, moving off or
## losing the ray starts over, and the other hand cannot finish it.
## Any menu: draw the button, then call RayMenu._hold_button with what it does.
const SECONDS := 2.0
## An eye or an unsteady hand may slip off the button this long; the time stands still meanwhile.
const GRACE := 0.25
## A stutter must not count as holding.
const LONGEST_FRAME := 0.1
var menu: Node3D
var hand := ""
var target := 0
var elapsed := 0.0
var _off := 0.0

func _init(owner: Node3D) -> void:
	menu = owner
	set_process(false)

func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]: reset()

func active() -> bool: return not hand.is_empty()

func arm(button: Dictionary, done: Callable) -> void:
	var node: MeshInstance3D = button.node
	button["hold"] = done
	# Between the face and what is written on it.
	for child in node.get_children():
		if child is Label3D: child.render_priority = 13
		elif child is GeometryInstance3D and child.material_override: child.material_override.render_priority = 13
	var fill: MeshInstance3D = menu._quad(button.rect.size, Vector3(0, 0, 0.002), Color(button.foreground, 0.30), 12)
	fill.material_override.set_shader_parameter("rim", 0.0)
	fill.visible = false
	node.add_child(fill)
	button["hold_fill"] = fill

func _find(id: int) -> Dictionary:
	for button in menu._buttons:
		if button.target == id and button.has("hold"): return button
	return {}

## True when the press landed on such a button, which then does nothing yet.
func press(hit: Dictionary) -> bool:
	if _find(int(hit.target)).is_empty(): return false
	if hand.is_empty() and not str(hit.get("hand", "")).is_empty():
		hand = str(hit.hand); target = int(hit.target); elapsed = 0.0; _off = 0.0
		set_process(true)
	return true

func release(which: String) -> void:
	if which == hand: reset()

func reset() -> void:
	if hand.is_empty(): return
	hand = ""; elapsed = 0.0; _off = 0.0
	set_process(false)
	_show(_find(target))

func _process(delta: float) -> void: tick(delta)

func tick(delta: float) -> void:
	if hand.is_empty(): return
	var button := _find(target)
	if button.is_empty() or not button.enabled or not menu.is_visible_in_tree() \
			or (menu.press_held.is_valid() and not menu.press_held.call(hand)):
		reset(); return
	delta = minf(delta, LONGEST_FRAME)
	if menu._hover.get(hand) != target:
		_off += delta
		if _off > GRACE: reset()
		return
	_off = 0.0
	elapsed += delta
	if elapsed < SECONDS: _show(button); return
	var done: Callable = button.hold
	reset()
	done.call()

func _show(button: Dictionary) -> void:
	var fill: Variant = button.get("hold_fill")
	if not is_instance_valid(fill): return
	var part := clampf(elapsed / SECONDS, 0.0, 1.0)
	if part <= 0.0 and not fill.visible: return
	var face: Vector2 = button.rect.size
	var size := Vector2(maxf(0.002, face.x * part), face.y)
	fill.visible = part > 0.0
	fill.mesh.size = size
	fill.position.x = (size.x - face.x) * 0.5
	var corner: Variant = button.node.material_override.get_shader_parameter("corner_radius")
	fill.material_override.set_shader_parameter("surface_size", size)
	fill.material_override.set_shader_parameter("corner_radius", minf(float(corner) if corner != null else 0.0, size.x * 0.5))
	menu._repainted([fill])
