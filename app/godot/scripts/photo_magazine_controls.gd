extends "res://scripts/ray_menu.gd"

## Flat photos share one attached control region and the existing XR quad pool.
const Geometry := preload("res://scripts/video_geometry.gd")
const MoveHandle := preload("res://scripts/eye_move_handle.gd")
const OPERATIONS := ["magazine_previous", "magazine_next", "magazine_single"]
const PREVIOUS_IMAGE := 3
const ROTATE_IMAGE := 4
const NEXT_IMAGE := 5
const RETURN_TO_WALL := 6
const ROTATE_LEFT := 7
const ENTER_MS := 120
const LEAVE_MS := 650
const ROW_GAP := 0.20
const DIAMETER := 0.12
const ANGLE_DEGREES := 3.0
const SCALE_PER_METRE := 2.0 * tan(deg_to_rad(ANGLE_DEGREES * 0.5)) / DIAMETER
const ROW_OFFSET := Vector3(0, -0.13, 0.025)
## 5.75 degrees from the handle to the nearest centre. Allow for the handle's
## retention, the button radius and the button's own gaze retention (2.2 + 1.5 + 1.5).
const HANDLE_GAP := 0.23
const ACTION_STEP := 0.16
var app: Node3D
var _state_key: Array = []
var _single := false
var _magazine := false
var _return := false
var _enabled: Array[bool] = [false, false, false, false, false, false, false, false]
var _gaze := false
var _actions := MoveHandle.QuickActions.new()
var _opacity := 1.0
var _photo_scale := 0.0
var _entered_ms := -1
var _last_near_ms := -1

func setup(host: Node3D) -> void:
	app = host
	process_priority = 90 # after photo movement, before MenuComposition (100)
	refresh()
	dismiss()

func composition_root() -> Node3D: return self
func has_pointer_capture() -> bool: return false
func release_pointer(_hand: String, _origin: Vector3, _direction: Vector3, _tracked: bool) -> void: pass
func grab_hit(_origin: Vector3, _direction: Vector3) -> Dictionary: return {}
func _place_device_status(_centre: Vector2) -> void: pass

func dismiss() -> void:
	_actions.reset()
	_entered_ms = -1; _last_near_ms = -1
	_eye_target.clear(); _tip_dwell.clear()
	super.dismiss()

func eligible() -> bool:
	if not is_instance_valid(app): return false
	if app.get("scenery_menu") and app.scenery_menu.visible: return false
	var photo: Node3D = app.photo
	return app.photo_active and photo.geometry == Geometry.Geometry.FLAT and photo.index >= 0 and photo.panel.visible and not photo.gallery.overview() \
		and not photo.gallery.returning and not photo.inspect and app._input_focused() and not app._background_app_paused \
		and not app.photo_menu.visible and not app.recent_menu.visible and not app.music_menu.visible \
		and not (app.puzzle_game and app.puzzle_game.active)

func sync(now: int = -1) -> void:
	if not is_instance_valid(app): return
	var photo: Node3D = app.photo
	if not eligible():
		dismiss()
		return
	var gaze: bool = app._photo_gaze_mode()
	if gaze != _gaze and not app.interface_move.capture.get("photo_dot", false):
		dismiss()
		_gaze = gaze
		_opacity = 1.0
		set_meta("menu_capture_tight", _gaze)
		# A hovered handle normally keeps its local anchor. A new input layout has a new one.
		if app.eye_move_handle and app.eye_move_handle.menu == self: app.eye_move_handle.hover.clear()
	_magazine = photo.magazine.active()
	_return = photo.gallery.mode in [2, 3] and photo.gallery.focus >= 0
	# Keep the row level as the photo rotates. Tilt toward the eye at the lower
	# edge so the circles don't flatten when a tall photo is brought close.
	var pose: Transform3D = photo.global_transform * photo.flat_pose
	var inverse := pose.affine_inverse()
	var eye: Vector3 = inverse * app.xr_camera.global_position
	var bottom := 0.0
	var front := 0.0
	# Anchor to the viewing frame, including the empty space around a fitted photo.
	var frame: Vector2 = photo.screen_frame_size()
	for corner in 4:
		var point: Vector3 = inverse * photo.panel.to_global(photo.screen_corner(corner, frame))
		bottom = minf(bottom, point.y)
		front = maxf(front, point.z)
	var edge := Vector3(0, bottom, 0)
	var facing := Basis(Vector3.RIGHT, -atan2(eye.y - bottom, maxf(eye.z, 0.001)))
	# Curved corners can project below the centre of the lower edge.
	edge += facing.y * minf(0.0, front * facing.y.z)
	# Include the gap below the picture in the eye-to-row distance. Ignore tiny head
	# movements so the compositor needn't recapture the controls on every frame.
	var gap := facing * ROW_OFFSET
	var factor := maxf(0.01, eye.distance_to(edge) * SCALE_PER_METRE)
	for i in 2:
		factor = maxf(0.01, eye.distance_to(edge + gap * factor) * SCALE_PER_METRE)
	var resized := absf(factor - _photo_scale) > 0.015 * _photo_scale
	if resized: _photo_scale = factor
	global_transform = pose * Transform3D(facing.scaled(Vector3.ONE * _photo_scale), edge + gap * _photo_scale)
	ray_max_distance = maxf(MAX_RAY_METRES, global_position.distance_to(app.xr_camera.global_position) + 2.0 * _photo_scale)
	if resized:
		composition_layout_changed.emit()
	# Input routing calls sync several times a frame; do not poll native status via snapshot().
	var moving := _moving_image()
	var busy := moving or _changing_image()
	var position: int = photo.pending_index if photo.pending_index >= 0 else photo.index
	var loop: bool = photo.queue_complete
	var can_previous: bool = position > 0 if _magazine else photo.queue.size() > 1 and (loop or position > 0)
	var can_next: bool = position >= 0 and photo.magazine.target(1) < photo.queue.size() if _magazine \
		else photo.queue.size() > 1 and (loop or (position >= 0 and position + 1 < photo.queue.size()))
	# A pinch and a page turn change availability, not the geometry or icon textures.
	var key: Array = [photo.magazine.single(photo.index), I18n.language, _magazine, _return, photo.gallery.mode, _gaze, photo.turns_left()]
	var enabled: Array[bool] = [not busy and photo.index > 0, not busy and photo.index + 1 < photo.queue.size(), not busy,
		not busy and can_previous, not busy, not busy and can_next, not moving, not busy]
	if key != _state_key:
		_state_key = key
		_single = key[0]
		_enabled = enabled
		refresh()
	elif enabled != _enabled:
		_enabled = enabled
		for button in _buttons: _set_button_enabled(button, _enabled[button.target])
	if now < 0: now = Time.get_ticks_msec()
	if _gaze:
		_sync_quick_actions(now, moving)
		return
	var near: bool = app.interface_move.capture.get("photo_dot", false)
	for ray in _rays():
		if _near_photo_or_controls(ray[0], ray[1]): near = true; break
	if near:
		_last_near_ms = now
		if _entered_ms < 0: _entered_ms = now
		if now - _entered_ms >= ENTER_MS: visible = true
	else:
		_entered_ms = -1
		if _last_near_ms < 0 or now - _last_near_ms >= LEAVE_MS: dismiss()

func _sync_quick_actions(now: int, moving: bool) -> void:
	var dot: Node3D = app.eye_move_handle
	if moving or not dot.visible or dot.menu != self:
		if visible: dismiss()
		else: _actions.reset()
		return
	# A held pinch follows the hand. A blink can keep the row open, but the
	# cached gaze from before the blink must not finish the opening dwell.
	var ray: Variant = app.gaze_pinch.ray if visible else app.gaze_pinch.live_ray()
	var degrees: float = dot.degrees_from(ray) if ray != null else INF
	var over := visible and ray != null and _near_actions(ray[0], ray[1])
	var opacity := _actions.update(now, degrees, over)
	if opacity == 0.0:
		if visible: dismiss()
		return
	var opening := not visible
	visible = true
	if opening or _opacity != opacity:
		_opacity = opacity
		# Keep the same button meshes and HD capture throughout the fade. Surface
		# alpha has to be explicit as captured menus are normally forced opaque.
		for button in _buttons:
			button.node.material_override.set_shader_parameter("keep_opacity", opacity < 1.0)
			var ink: Color = button.foreground if button.enabled else MUTED
			for child in button.node.get_children():
				if child is MeshInstance3D and child.material_override is BaseMaterial3D:
					child.material_override.albedo_color = Color(ink, ink.a * opacity)
		_update_highlights()
		composition_changed.emit()

func _surface_color(_button: Dictionary, color: Color) -> Color:
	return Color(color, color.a * _opacity) if _gaze else color

func _rays() -> Array:
	var result := []
	for hand in ["left_hand", "right_hand"]:
		var ray: Variant = app._ray(hand)
		if ray != null: result.append(ray)
	if app.display.preview:
		var mouse: Vector2 = app.get_viewport().get_mouse_position()
		result.append([app.xr_camera.project_ray_origin(mouse), app.xr_camera.project_ray_normal(mouse)])
	return result

func _near_photo_or_controls(origin: Vector3, direction: Vector3) -> bool:
	if not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001: return false
	var photo: Node3D = app.photo
	var local_origin: Vector3 = photo.panel.to_local(origin)
	if local_origin.z > 0 and photo.screen_hit(origin, direction) != null: return true
	return _near_actions(origin, direction)

func _near_actions(origin: Vector3, direction: Vector3) -> bool:
	# Independent wake region: hidden RayMenu buttons deliberately cannot be hit.
	var inverse := global_transform.affine_inverse()
	var start: Vector3 = inverse * origin
	var ray: Vector3 = inverse.basis * direction
	if ray.z >= -0.00001 or start.z <= 0: return false
	var point: Vector3 = start + ray * (-start.z / ray.z)
	var at := Vector2(point.x, point.y)
	if _gaze:
		# Only the row and its gaps keep it open. Looking back at the picture must let it close.
		for button in _buttons:
			if button.rect.grow(0.065).has_point(at): return true
	elif Rect2(Vector2(-0.36, -0.40 if _magazine else -0.20), Vector2(0.76 if _return else 0.72, 0.56 if _magazine else 0.36)).has_point(at):
		return true
	# Keep the row awake across the dot's whole hover area, including below the row.
	var dot: Node3D = app.get("eye_move_handle")
	if visible and dot and dot.menu == self and dot.degrees_from([origin, direction]) <= dot.KEEP_DEGREES: return true
	if visible and _tooltip and _tooltip.visible:
		var tip: Vector3 = _tooltip.to_local(global_transform * point)
		if absf(tip.x) <= _tooltip.mesh.size.x * 0.5 + 0.04 and absf(tip.y) <= _tooltip.mesh.size.y * 0.5 + 0.04: return true
	return false

func move_dot_point() -> Variant:
	if not eligible() or _moving_image(): return null
	# Turning a page disables the controls in place. Keep the revealed group
	# around the same dot for a second turn without another dwell.
	if _gaze: return Vector3.ZERO if visible or not _changing_image() else null
	if not visible or _changing_image(): return null
	# Between the tooltip and the optional puzzle entry, in the row's angular scale.
	return Vector3(0, -0.19 - (ROW_GAP if _magazine else 0.0), 0)

func can_move_by_dot() -> bool:
	return not _changing_image() and move_dot_point() != null

func puzzle_pose() -> Transform3D:
	# Reserve tooltip room even before hover, so the puzzle target never jumps under a ray.
	return global_transform * Transform3D(Basis.IDENTITY, Vector3(0, _last_row() - 0.30, 0))

func _last_row() -> float:
	if _gaze: return -HANDLE_GAP if _magazine or _return else 0.0
	return -ROW_GAP if _magazine else 0.0

func _process(_delta: float) -> void:
	sync()
	if not visible: return
	for hand in ["left_hand", "right_hand"]:
		var ray: Variant = app._ray(hand)
		if ray != null and owns_ray(ray[0], ray[1]): update_pointer(hand, ray[0], ray[1], true)
		else: cancel_pointer(hand)

func _moving_image() -> bool:
	return not app._grab.is_empty() or not app.interface_move.capture.is_empty() or not app.photo_hands.owners.is_empty() or app.photo.gallery.has_capture()

func _changing_image() -> bool:
	var photo: Node3D = app.photo
	return photo.loading or photo._presentation_pending or photo._transition_active \
		or photo.gallery._swap_phase != 0 or (photo._directory_reorder and photo.directory.loading)

func owns_ray(origin: Vector3, direction: Vector3) -> bool:
	if _moving_image() or (app.photo_menu.visible and app.photo_menu.has_pointer_capture()): return false
	var hit := ray_hit(origin, direction)
	if hit.is_empty(): return false
	var other: Dictionary = app.photo_menu.pointer_hit(origin, direction) if app.photo_menu.visible else {}
	return other.is_empty() or float(hit.distance) < float(other.distance)

## Only a ray over a button reserves menu input; the rest of the image keeps its gestures.
func input_menu() -> Node3D:
	sync()
	if not visible: return null
	for hand in ["left_hand", "right_hand"]:
		var ray: Variant = app._ray(hand)
		if ray != null and owns_ray(ray[0], ray[1]): return self
	if app.display.preview:
		var mouse: Vector2 = app.get_viewport().get_mouse_position()
		if owns_ray(app.xr_camera.project_ray_origin(mouse), app.xr_camera.project_ray_normal(mouse)): return self
	return null

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if not tracked or not eligible() or not owns_ray(origin, direction): return false
	var handled := super.press_pointer(hand, origin, direction, tracked)
	if handled and hand in ["left_hand", "right_hand"]:
		app._controller_consumed[hand + "/trigger_click"] = true
	return handled

func _draw() -> void:
	_clear_layout(); _set_backdrop(Vector2.ONE * 0.001); _backdrop.visible = false
	var shift := -0.075 if _return and not _gaze else 0.0
	var step := HANDLE_GAP if _gaze else 0.15
	var turn := HANDLE_GAP + ACTION_STEP if _gaze else shift
	if _gaze: _action(ROTATE_LEFT, "photo_rotate_left", Vector2(-turn, 0), "Rotate counterclockwise")
	# The arrow points at the page it brings: right-to-left books have the next one on the left.
	var leftward: bool = app.photo.turns_left()
	_action(NEXT_IMAGE if leftward else PREVIOUS_IMAGE, "previous", Vector2(shift - step, 0), "Next image" if leftward else "Previous image")
	_action(ROTATE_IMAGE, "photo_rotate", Vector2(turn, 0), "Rotate clockwise")
	_action(PREVIOUS_IMAGE if leftward else NEXT_IMAGE, "next", Vector2(shift + step, 0), "Previous image" if leftward else "Next image")
	if _return:
		var back := Vector2(0, _last_row()) if _gaze else Vector2(0.275, 0)
		_action(RETURN_TO_WALL, "arrow_up" if _gaze else "up", back,
			"Back to photo wall" if app.photo.gallery.mode == 2 else "Back to memory wall")
	if not _magazine: return
	var icons := ["pair_previous", "pair_next", "magazine" if _single else "single_page"]
	var tips := ["Shift pairing back by one image", "Shift pairing forward by one image", "Two pages" if _single else "Show this image alone; continue with pairs on the next turn"]
	for i in 3:
		_action(i, icons[i], Vector2((i - 1) * (ACTION_STEP if _gaze else 0.15), _last_row()), tips[i], i == 2 and _single)

func _action(target: int, icon: String, point: Vector2, tip: String, selected: bool = false) -> void:
	_round(target, icon, point, DIAMETER, _enabled[target], selected, I18n.t(tip))
	_buttons.back()["hover_disabled"] = true
	_buttons.back()["tip_below"] = true
	var ring := _quad(Vector2.ONE * (DIAMETER + 0.012), Vector3(0, 0, -0.001), UiTheme.color("hover_border"), 10)
	ring.material_override.set_shader_parameter("corner_radius", (DIAMETER + 0.012) * 0.5)
	ring.visible = false
	_buttons.back().node.add_child(ring)
	_buttons.back()["hover_marks"] = [ring]
	# A floating button has no backdrop. Supply just enough surface for RayMenu's
	# gaze snap and retention. owns_ray still requires a button, never this surface.
	var radius := DIAMETER * 0.5 + tan(deg_to_rad(KEEP_DEGREES)) / SCALE_PER_METRE
	_hover_regions.append({"node": _buttons.back().node, "target": NONE, "enabled": false,
		"hover_disabled": true, "rect": Rect2(-Vector2.ONE * radius, Vector2.ONE * 2.0 * radius), "radius": radius})

func _update_tooltip() -> void:
	super._update_tooltip()
	if _tooltip and _tooltip.visible:
		_tooltip.position.y = _last_row() - 0.077 - _tooltip.mesh.size.y * 0.5

func _icon(key: String, location: Vector3, size: float, color: Color, parent: Node = self) -> MeshInstance3D:
	var glyph := super._icon(key, location, size * 1.2, color, parent)
	glyph.material_override.albedo_texture = Icons.texture(key, 256)
	return glyph

func _activate(target: int) -> void:
	if target < 0 or target >= _enabled.size() or not _enabled[target]: return
	if target < 3: app._on_photo_action(OPERATIONS[target])
	else:
		app._on_photo_action({PREVIOUS_IMAGE: "photo_previous", ROTATE_IMAGE: "photo_rotate", ROTATE_LEFT: "photo_rotate_left",
			NEXT_IMAGE: "photo_next", RETURN_TO_WALL: "photo_return_to_wall"}[target])
	sync()
