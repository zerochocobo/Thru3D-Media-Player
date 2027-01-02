extends "res://scripts/ray_menu.gd"
## Attached to the bottom edge of the selected decoration. The picture stays
## in its own scene; only the controls use distance-adjusted menu units.
const Handles := preload("res://scripts/picture_handles.gd")
const Edges := preload("res://scripts/video_pip_edges.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const RESTORE := 100
const HANDS := ["left_hand", "right_hand"]
var app: Node
var decor: Node
var fields := preload("res://scripts/choice_fields.gd").new(self)
var _item := {}
var _handles := {}
var _span := Vector2.ZERO
var _state := []
var _drag := {}
var _aims := {}

func _ready() -> void:
	_connect_theme()
	press_held = _owns
	visible = false
	fields.previewed.connect(_change.bind(false))
	fields.changed.connect(_change.bind(true))

func setup(owner_app: Node, scene_decor: Node) -> void:
	app = owner_app
	decor = scene_decor
	ray_max_distance = decor.props.RAY_REACH

func _available() -> bool:
	return decor.decorating and decor.props.visible and not decor.props.holding() \
		and app.has_method("_picture_editing_available") and app._picture_editing_available()

func capturing() -> bool:
	return not _drag.is_empty() or not fields.capture.is_empty()

func cancel() -> void:
	if not visible and not capturing(): return
	# An interrupted slider must not leave an uncommitted preview in the
	# placement file, even if the next selection uses the same source image.
	visible = false
	_drag.clear()
	fields.reset()
	decor.cancel_picture_preview()
	_aims.clear()
	_item = {}
	_state.clear()
	clear_pointer_visuals()

func _sync() -> bool:
	if not _available():
		cancel()
		return false
	var picked: Dictionary = decor.props.selected
	if not picked.has("picture") or not is_instance_valid(picked.get("node")):
		cancel()
		return false
	if not is_same(_item, picked):
		cancel()
		_item = picked
	var node: Node3D = _item.node
	var extent: Vector3 = _item.extent
	var bottom := node.to_global(Vector3(0, -extent.y * 0.5, 0))
	var eye: Vector3 = app.xr_camera.global_position
	var unit := clampf(eye.distance_to(bottom) / 1.4, 0.45, 6.0)
	global_transform = Transform3D(node.global_basis.orthonormalized().scaled(Vector3.ONE * unit), bottom)
	var size := Vector2(extent.x, extent.y) * node.global_basis.get_scale().x / unit
	var config: Dictionary = _item.picture
	var next := [config.stereo, _item.stereo_supported, _item.stereo_status, config.crop != Handles.FULL, _modern_finish(), DepthEyes.current]
	visible = true
	if next != _state:
		_state = next
		_span = size
		refresh()
	elif not size.is_equal_approx(_span):
		_span = size
		_place_handles()
	return true

func tick(_delta: float) -> void:
	if not _sync(): return
	var hovered := []
	_aims.clear()
	for hand in HANDS:
		var ray: Variant = app._picture_editor_ray(hand)
		if ray == null:
			if _owns(hand):
				cancel()
				return
			update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
			continue
		if _drag.get("hand") == hand:
			_resize(ray, false)
		elif fields.capture.get("hand") == hand:
			fields.update(hand, ray[0], ray[1], true)
		update_pointer(hand, ray[0], ray[1], _drag.is_empty())
		if not _aims.has(hand):
			var at: Variant = project_pointer(ray[0], ray[1], Transform3D.IDENTITY)
			if at == null: continue
			var handle := _handle_at(at)
			if handle >= 0: hovered.append(handle)
			if handle >= 0 or _owns(hand): _aims[hand] = to_global(at)
	for key in _handles:
		Handles.highlight(_handles[key], true, not capturing() and hovered.has(key), key == _drag.get("handle", -1))

## The player's normal decorating ray already points at the prop. Give it
## this endpoint over the controls instead of drawing a second beam.
func _draw_pointer(hand: String, _origin: Vector3, endpoint: Vector3, valid: bool, hit: bool) -> void:
	if valid and hit: _aims[hand] = endpoint

func aim(hand: String) -> Variant:
	return _aims.get(hand)

func _draw() -> void:
	_clear_layout()
	_backdrop = null
	_handles.clear()
	if not visible or _item.is_empty(): return
	for key in [Handles.CORNER, 4, 5, 6, 7]:
		_handles[key] = Handles.create(self, Vector2.ZERO, Vector2.ONE * 0.018)
		Handles.highlight(_handles[key], true, false, false)
	_place_handles()
	var config: Dictionary = _item.picture
	fields.begin(str(_item.node.get_instance_id()))
	var y := -0.081
	_backdrop = _plate(y, 0.68)
	_label("3D", Vector3(-0.293, y, 0.005), TEXT_BODY)
	fields.field(null, {"key": "stereo", "value": config.stereo, "switch": true, "choices": [], "hint": "2D to 3D"},
		Vector2(-0.206, y), 0.11, 0.066)
	var toggle := _buttons.back() as Dictionary
	if not _item.stereo_supported or _item.stereo_status == "error":
		_tips[toggle.target] = I18n.t("3D unavailable")
		if not config.stereo and not _item.stereo_supported:
			toggle.enabled = false
			toggle.hover_disabled = true
	if _item.stereo_status == "working": _tips[toggle.target] = I18n.t("Processing…")
	_slider("feather", "Edge feather", Vector2(0.055, y), Vector3(0, 30, 1))
	_glyph(RESTORE, "undo", Vector2(0.29, y), 0.066, config.crop != Handles.FULL, I18n.t("Restore full image"))
	if config.stereo:
		var caption := "3D strength"
		if _item.stereo_status == "working": caption = "Processing…"
		if _item.stereo_status == "error": caption = "3D unavailable"
		_plate(y - 0.102, 0.46)
		_slider("strength", caption, Vector2(0, y - 0.102), Vector3(Picture.MIN_STRENGTH * 100, Picture.MAX_STRENGTH * 100, 1))
		_plate(y - 0.204, 0.68)
		_label(_fit_title(I18n.t(DepthEyes.TITLE), "", 0.15, TEXT_AUX), Vector3(-0.235, y - 0.204, 0.005), TEXT_AUX)
		fields.field(null, DepthEyes.choice(), Vector2(0.083, y - 0.204), 0.46, 0.066)
	fields.finish()

func _plate(y: float, width: float) -> MeshInstance3D:
	var rect := Rect2(-width / 2.0, y - 0.043, width, 0.086)
	var panel := _tray(rect, 10, null, 0.001, PANEL)
	_block_rays(panel, rect.size, rect.size.y / 2.0)
	return panel

func _slider(key: String, caption: String, centre: Vector2, limits: Vector3) -> void:
	_label(_fit_title(I18n.t(caption), "", 0.143, TEXT_AUX), Vector3(centre.x - 0.122, centre.y, 0.005), TEXT_AUX)
	fields.field(null, {"key": key, "slider": true, "value": roundf(_item.picture[key] * 100.0), "span": limits,
		"decimals": 0, "unit": "%", "value_width": 0.1, "hint": caption, "release_only": true}, centre + Vector2(0.075, 0), 0.24, 0.066)

func _place_handles() -> void:
	_handles[Handles.CORNER].node.position = Vector3(_span.x * 0.5, 0, 0)
	for edge in Handles.EDGES:
		var point := Handles.edge_point(edge, _span)
		var grip: Dictionary = _handles[4 + edge]
		grip.node.position = Vector3(point.x, point.y + _span.y * 0.5, 0)
		grip.mark.mesh.size = Vector2(minf(0.028, _span.x * 0.42), 0.008) if edge < 2 else Vector2(0.008, minf(0.028, _span.y * 0.42))

func _handle_at(point: Vector3) -> int:
	return Handles.hit(Vector2(point.x, point.y - _span.y * 0.5), _span, Handles.EDGES, true)

func _change(key: String, value: Variant, commit: bool) -> void:
	if not visible or not is_instance_valid(_item.get("node")): return
	if key == DepthEyes.KEY: # one choice for everything made 3D, not this picture's
		if commit: app._on_setting_changed(key, value)
		return
	var changes := {}
	changes[key] = value if key == "stereo" else float(value) / 100.0
	if not decor.edit_picture(_item, changes, _item.node.global_transform, commit): cancel()

func _owns(hand: String) -> bool:
	return _drag.get("hand") == hand or fields.capture.get("hand") == hand

func press(hand: String, action: String) -> bool:
	if action == "by_button" and capturing():
		if _owns(hand): cancel()
		return true
	if action != "trigger_click" or not _available(): return false
	if capturing(): return true
	var ray: Variant = app._picture_editor_ray(hand)
	if ray == null: return false
	if _sync():
		var hit := ray_hit(ray[0], ray[1])
		if not hit.is_empty():
			if not hit.get("enabled", false): return true
			if fields.press_hit(hand, hit): return true
			if hit.target == RESTORE: _restore()
			return true
		var point: Variant = project_pointer(ray[0], ray[1], Transform3D.IDENTITY)
		if point is Vector3 and ray[0].distance_to(to_global(point)) <= ray_max_distance:
			var handle := _handle_at(point)
			if handle >= 0:
				var node: Node3D = _item.node
				_drag = {"hand": hand, "handle": handle, "pose": node.global_transform, "crop": _item.picture.crop,
					"extent": Vector2(_item.extent.x, _item.extent.y), "start": node.to_local(to_global(point))}
				return true
	# A direct click selects a different picture; grips still take/move it.
	var found: Dictionary = decor.props.pick(hand)
	if not found.has("picture") or is_same(found, _item): return false
	decor.props.selected = found
	_sync()
	return true

func release(hand: String) -> bool:
	if not _owns(hand): return false
	var ray: Variant = app._picture_editor_ray(hand) if _available() else null
	if ray == null or not is_same(decor.props.selected, _item):
		cancel()
	elif not _drag.is_empty():
		_resize(ray, true)
		_drag.clear()
	else:
		fields.release(hand, ray[0], ray[1], true)
	return true

func _restore() -> void:
	var rect: Rect2 = _item.picture.crop
	var full := Vector2(_item.extent.x, _item.extent.y) / rect.size
	var pose := Edges.cropped_pose(_item.node.global_transform, -full, rect)
	var metres := maxf(full.x, full.y) * pose.basis.get_scale().x
	if metres > decor.props.SIZE_RANGE.y:
		pose.basis = pose.basis.scaled(Vector3.ONE * (decor.props.SIZE_RANGE.y / metres))
		pose.origin = _item.node.global_position
	decor.edit_picture(_item, {"crop": Handles.FULL}, pose, true)
	_sync()

func _resize(ray: Array, commit: bool) -> void:
	# Always intersect the plane saved at press time. The edited prop may have
	# arbitrary rotation and scale, including its imported scene's own scale.
	var pose: Transform3D = _drag.pose
	var inverse := pose.affine_inverse()
	var origin: Vector3 = inverse * ray[0]
	var direction: Vector3 = inverse.basis * ray[1]
	if origin.z <= 0 or direction.z >= -0.000001:
		cancel()
		return
	var delta: Vector3 = origin - direction * (origin.z / direction.z) - _drag.start
	var size: Vector2 = _drag.extent
	var bounds: Vector2 = decor.props.SIZE_RANGE
	var scale_x := pose.basis.get_scale().x
	var rect: Rect2 = _drag.crop
	if _drag.handle == Handles.CORNER:
		var diagonal := Vector3(size.x, -size.y, 0)
		var metres := maxf(size.x, size.y) * scale_x
		var factor := clampf(1.0 + delta.dot(diagonal) / diagonal.length_squared(), minf(1.0, bounds.x / metres), bounds.y / metres)
		pose.origin += pose.basis * (diagonal * (factor - 1.0) / 2.0)
		pose.basis = pose.basis.scaled(Vector3.ONE * factor)
	else:
		var edge := int(_drag.handle) - 4
		var axis := 1 if edge < 2 else 0
		var sign_axis := 1.0 if edge in [0, 3] else -1.0
		var full := size / rect.size
		var trimmed := Handles.trim(rect, edge, delta[axis] * sign_axis, full[axis], bounds.y / scale_x)
		var shift := (trimmed.get_center() - rect.get_center()) * full
		pose.origin += pose.basis * Vector3(shift.x, -shift.y, 0)
		rect = trimmed
	if not decor.edit_picture(_item, {"crop": rect}, pose, commit): cancel()
	else: _sync()
