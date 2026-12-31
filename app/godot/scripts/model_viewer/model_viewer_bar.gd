extends "res://scripts/ray_menu.gd"
## The model viewer's own menu (docs/design/MODEL_VIEWER_PLAN_20261204_CN.md): the model's name and
## measurements, two rows of round buttons, and under the panel the footer every menu shares
## (status, follow, temporary passthrough, scenes). The shelf opens in its place: recently viewed,
## My items and the folder the model came from, as cards.
##
## It opens beside the model, not over it (main.gd places it): a model stands on the floor, which
## is where the other menus open, and what the buttons change has to stay in sight.
##
## What it shows comes from `state_provider` (a Dictionary, see `_state`); what it asks for goes out
## through `command`. It draws nothing of the model itself.
signal command(operation: String, value: Variant)
const ChoiceFields := preload("res://scripts/choice_fields.gd")
const ModelAnimation := preload("res://scripts/model_viewer/model_animation.gd")
const ModelPose := preload("res://scripts/model_viewer/model_pose.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
static var SELECTED: Color:
	get: return UiTheme.color("selected")
const PREVIOUS_MODEL := 1
const SHELF := 2
const NEXT_MODEL := 3
const HAND := 10
const RESET := 20
const STRAIGHTEN := 21
const TURNTABLE := 22
const CLAY := 30
const LIGHT := 40
const PERSON := 41
const BOX := 42
const LOCK := 43
const KEEP := 50
const EXPORT_SPLAT := 52
const GAUSSIAN_PLACE := 53
const GAUSSIAN_ENTER := 54
const DETAIL_HEIGHT := 0.092
const LOW_FPS := 40
const LOW_FPS_MS := 700 # Two short application frame-rate windows.
const POST_DRAG_MS := 2000
const SceneLibrary := preload("res://scripts/scene_import/scene_import_library.gd")
const EXIT := 51
const SHELF_BACK := 60
const TABS := 61
const ANIMATION_PLAY := 70
const ANIMATION_RESET := 71
const ANIMATION_SPEED_RESET := 72
const JOINT_EDIT := 73
const JOINT_DONE := 74
const JOINT_RESET := 75
const JOINT_RESET_ALL := 76
const POSE_SAVE := 77
const POSE_CANCEL := 78
const POSE_NAME := 79
const POSE_CONFIRM := 80
const POSE_NAME_BACK := 81
const CARD := 100
const SHELF_TABS := [["recent", "Recently viewed"], ["items", "My items"], ["folder", "This folder"]]
const WIDTH := 0.74
const SHELF_WIDTH := 0.88
const ROUND := 0.072
const PITCH := 0.084
const SHELF_COLUMNS := 4
const SHELF_ROWS := 2
const SHELF_CARD := Vector2(0.19, 0.17)
const BAR_HEIGHT := 0.33
const TRANSPORT_HEIGHT := 0.215
const SHELF_HEIGHT := 0.62
var state_provider: Callable
var view := "bar"
var shelf_tab := "recent"
var page := 0
var _state := {}
var _cards: Array = []
var _choices := ChoiceFields.new(self)
var _seek_target := -1
var _speed_target := -1
var _joint_sliders: Array[int] = []
var editor := TextInput.new(self)
var pose_draft := ""
var _time: Label3D
var _last_position := -1.0
var _splat_readout: Label3D
var _fps_readout: Label3D
var _detail_heading: Label3D
var _warned_id: Variant = null
var _warn_until := 0
var _showing_warning := false
## The hint over the title: which model it is about, and what it says.
var _hint_id: Variant = null
var _hint_text := ""
var _watch_fps_until := 0
var _slow_since := -1
var _limit_label: Label3D
var _limit_target := -1
var _scale_target := -1
var _shown_scale := 0.0
var _size_readout: Label3D
var _count_readout: Label3D
var _prior_limit := -1

func _ready() -> void:
	super()
	_choices.changed.connect(_choose)
	_choices.previewed.connect(_preview_control)
	visible = false

func _choose(key: String, value: Variant) -> void:
	if key != "gaussian_quality":
		command.emit(key, value)
		return
	if not _valid_slider(value): return
	# Reset is a regular ChoiceFields action and has no drag preview.
	var is_reset := _prior_limit < 0
	var proposed := _point_value(float(value.value))
	_prior_limit = -1
	var use_default := is_reset or proposed == int(_state.default_limit)
	if use_default or proposed <= int(_state.point_limit):
		_stop_load_watch()
	else:
		_watch_fps_until = Time.get_ticks_msec() + POST_DRAG_MS
	_set_limit(0 if use_default else proposed, false)

func _valid_slider(value: Variant) -> bool:
	return view == "bar" and _has_levels() and value is Dictionary and value.get("source_uri") == _state.id

func _set_limit(points: int, preview: bool) -> void:
	command.emit("gaussian_preview" if preview else "gaussian_quality", {"source_uri": _state.id, "value": points})

func _point_value(raw: float) -> int:
	# Snap in points. The endpoint is the actual resident count even
	# when it is not an integral multiple of the step.
	if raw >= float(_state.available) - 0.5: return int(_state.available)
	if _state.available - _state.minimum < 1000: return clampi(roundi(raw), _state.minimum, _state.available)
	return clampi(roundi(snappedf(raw, 1000.0)), int(_state.minimum), int(_state.available))

func _stop_load_watch() -> void:
	_watch_fps_until = 0
	_slow_since = -1
	_warn_until = 0

func _warn_once(now: int, low_fps := false) -> void:
	if _warned_id == _state.id: return
	_warned_id = _state.id
	_hint(now, I18n.t("Low FPS. Try fewer points") if low_fps else I18n.t("High point count may reduce FPS"))

func _hint(now: int, text: String) -> void:
	_hint_id = _state.id
	_hint_text = text
	_warn_until = now + 3500
	_showing_warning = false # One hint can follow another before the title is back.

## The model was too slow with the points it opened with and now has these. Not one of the warnings
## about raising them, which may still come once.
func tell_lowered() -> void:
	if not _has_levels(): return
	_hint(Time.get_ticks_msec(), I18n.t("Low FPS. Lowered to %s points") % _count_label(int(_state.point_limit)))
	_show_load_hint()

# The initial view may already be below 40 FPS. Only monitor an upward
# edit and the short delay needed for the new selection and frame rate.
func _observe_detail_fps(fps: int, now: int) -> void:
	if _watch_fps_until == 0 or _warned_id == _state.id: return
	if _prior_limit < 0 and now > _watch_fps_until:
		_watch_fps_until = 0
		_slow_since = -1
	elif fps <= 0 or fps > LOW_FPS:
		_slow_since = -1
	elif _slow_since < 0:
		_slow_since = now
	elif now - _slow_since >= LOW_FPS_MS:
		_warn_once(now, true)

func _warning(now: int) -> bool:
	return _hint_id == _state.get("id", "") and now < _warn_until

func _show_load_hint() -> void:
	var visible_now := _warning(Time.get_ticks_msec())
	if not is_instance_valid(_detail_heading) or _showing_warning == visible_now: return
	_showing_warning = visible_now
	_detail_heading.text = _hint_text if visible_now else str(_state.get("title", ""))
	set_label_size(_detail_heading, TEXT_TITLE)
	_fit_label(_detail_heading, 0.365)
	_detail_heading.modulate = UiTheme.color("warning" if visible_now else "label")
	composition_nodes_changed.emit([_detail_heading])

func _has_levels() -> bool:
	return int(_state.get("gaussian_limit", -1)) >= 0 and int(_state.get("available", 0)) >= int(_state.get("minimum", 1)) and str(_state.get("status", "")).is_empty()

func _preview_control(key: String, value: Variant) -> void:
	if key == "gaussian_quality":
		if not _valid_slider(value): return
		var proposed := _point_value(float(value.value))
		if _choices.capture.is_empty():
			# A release-only slider publishes the old value on lost tracking.
			if _prior_limit >= 0:
				_set_limit(_prior_limit, true)
			_prior_limit = -1
			proposed = int(_state.point_limit)
			_stop_load_watch()
		else:
			if _prior_limit < 0:
				_prior_limit = int(_state.gaussian_limit)
			_set_limit(proposed, true)
			if proposed > int(_state.point_limit):
				var now := Time.get_ticks_msec()
				_watch_fps_until = now + POST_DRAG_MS
				if proposed >= lerpf(float(_state.minimum), float(_state.available), .8):
					_warn_once(now)
			else:
				_stop_load_watch()
		_show_load_hint()
		_limit_label.text = _count_label(proposed)
		var slider: Dictionary = _choices.sliders[_limit_target]
		composition_nodes_changed.emit([slider.node, slider.reset.node])
		return
	if key == "scale":
		command.emit("scale_preview", value)
		_name_scale(scale_at(float(value.value)))
		return
	if key == "animation_speed" or key.begins_with("joint_rotate_"):
		command.emit(key, value)
		var slider: Dictionary = _choices.sliders.get(_choices.capture.get("target", -1), {})
		if key.begins_with("joint_rotate_"):
			_state.joints.angles["xyz".find(key.right(1))] = value.value
		if not slider.is_empty(): composition_nodes_changed.emit([slider.node])
	else: command.emit("animation_preview", value)

func composition_root() -> Node3D: return self

func _redraw_theme() -> void:
	refresh()

func _reset_navigation() -> void:
	cancel_pose_name()
	view = "bar"
	page = 0

func _draw() -> void:
	_state = state_provider.call() if state_provider.is_valid() else {}
	_seek_target = -1
	_speed_target = -1
	_joint_sliders.clear()
	_time = null
	_splat_readout = null
	_fps_readout = null
	_limit_label = null
	_limit_target = -1
	_scale_target = -1
	_size_readout = null
	_count_readout = null
	_detail_heading = null
	_showing_warning = false
	_clear_layout()
	var extra := TRANSPORT_HEIGHT if view == "bar" and not _state.get("animation", {}).is_empty() else 0.0
	if view == "bar" and _has_levels(): extra = DETAIL_HEIGHT
	var bottom := -(SHELF_HEIGHT if view == "shelf" else BAR_HEIGHT) * 0.5 - extra
	if view == "joints": bottom = -0.42 if int(_state.joints.selected) >= 0 or not _choices.opened.is_empty() else -0.16
	if view == "pose_name": bottom = -0.18
	_choices.begin(str(_state.get("id", "")) + "/" + view, Vector2(bottom, BAR_HEIGHT / 2))
	if view == "shelf": _draw_shelf()
	elif view == "joints": _draw_joints(bottom)
	elif view == "pose_name": _draw_pose_name(bottom)
	else: _draw_bar(extra)
	_choices.finish()
	# The footer every menu shares, under the panel.
	place_session_controls(Vector2(0, bottom - 0.085))

func _left(text: String, point: Vector2, size: int, width: float, ink: Color) -> Label3D:
	var label := _label(_fit_title(text, "", width, size), Vector3(point.x, point.y, 0.009), size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.render_priority = 13
	label.modulate = ink
	return label

func _right(text: String, point: Vector2, size: int, ink: Color) -> Label3D:
	var label := _label(text, Vector3(point.x, point.y, 0.009), size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.render_priority = 13
	label.modulate = ink
	return label

## A thin upright line between groups of buttons.
func _divider(x: float, y: float) -> void:
	_decoration(Vector2(0.002, ROUND * 0.62), Vector2(x, y), Color(UiTheme.color("label"), 0.16))

## The slider runs in hundredths of a power of ten, so a hand's breadth is as many times larger
## anywhere along it, and nought is actual size.
static func scale_at(value: float) -> float:
	return pow(10.0, value / 100.0)

static func scale_value(scale: float) -> float:
	var value := 100.0 * log(maxf(scale, 0.000001)) / log(10.0)
	# A model's own numbers are single precision: 1 has to read as 1, for the reset to know it is there.
	return roundf(value) if absf(value - roundf(value)) < 0.01 else value

func _draw_scale(centre: Vector2, width: float) -> void:
	var limits: Variant = _state.get("scale_range")
	var known := limits is Vector2
	var span := Vector3(scale_value(limits.x), scale_value(limits.y), 1) if known else Vector3(0, 0, 1)
	_shown_scale = float(_state.get("scale", 1.0))
	_choices.field(null, {"key": "scale", "slider": true, "span": span, "value": clampf(scale_value(_shown_scale), span.x, span.y),
		"ticks": [0] if known and span.y > 0.0 else [], "unit": "", "value_width": 0.092, "source_uri": _state.get("id", ""),
		"reset_value": scale_value(float(_state.get("scale_reset", 1.0)))}, centre, width, 0.068)
	for target in _choices.sliders:
		if _choices.targets[target].key == "scale": _scale_target = target
	# Its hint goes under it: above are the lengths, which are what a drag is watched by.
	for button in _buttons:
		if button.target == _scale_target: button["tip_below"] = true
	if known: _tips[_scale_target] = I18n.t("Size") + "\n" + I18n.t("Or pull with both hands: hold both grips, or pinch")
	_name_scale(scale_at(float(_choices.capture.value)) if _scaling() else _shown_scale)

func _scaling() -> bool:
	return _choices.capture.get("item", {}).get("key", "") == "scale" and _choices.capture.has("value")

## The number beside the slider, written the way a scale model says it.
func _name_scale(scale: float) -> void:
	var slider: Dictionary = _choices.sliders.get(_scale_target, {})
	if slider.is_empty(): return
	slider.label.text = _ratio(scale)
	composition_nodes_changed.emit([slider.node, slider.reset.node])

## Two hands, a stick or the slider changed the size: the slider and the measurements follow in
## place, since redrawing the menu every frame of it would be felt.
func update_scale(scale: float) -> void:
	if view != "bar" or not _choices.sliders.has(_scale_target) or is_equal_approx(scale, _shown_scale): return
	_shown_scale = scale
	if not _scaling():
		var span: Vector3 = _choices.sliders[_scale_target].span
		_choices._refresh_slider(_scale_target, clampf(scale_value(scale), span.x, span.y))
		_name_scale(scale)
	if not is_instance_valid(_size_readout): return
	_state.scale = scale
	_size_readout.text = _measurements(_state.size, scale)
	var changed: Array = [_size_readout]
	if is_instance_valid(_count_readout):
		_count_readout.position.x = -WIDTH * 0.5 + 0.035 + text_width(_size_readout.text, TEXT_AUX)
		changed.append(_count_readout)
	composition_nodes_changed.emit(changed)

func _measurements(size: Array, scale: float, common_unit: bool = false) -> String:
	var facts: Array = []
	if size.size() == 3:
		var lengths := PackedStringArray([_length(float(size[0]) * scale), _length(float(size[1]) * scale), _length(float(size[2]) * scale)])
		var unit := lengths[2].get_slice(" ", 1)
		if common_unit and lengths[0].ends_with(" " + unit) and lengths[1].ends_with(" " + unit):
			for i in 2: lengths[i] = lengths[i].get_slice(" ", 0)
		facts.append(" × ".join(lengths))
	if not is_equal_approx(scale, 1.0): facts.append(_ratio(scale))
	return " · ".join(facts)

static func _splat_count(points: int) -> String:
	return "%.0fK" % (float(points) / 1000.0) if points >= 1000 else str(points)

## Keep the two counts clear of the favourite / save button, even in a narrow translation.
func _count_label(points: int) -> String:
	if points < 10000 or not _has_levels(): return _splat_count(points)
	if _state.available > _state.minimum and _state.available - _state.minimum < 1000: return str(points)
	# Use the existing 10K display unit in locales that count in ten-thousands.
	var pattern := I18n.t("%d0K")
	if pattern.contains("%d0"): return _splat_count(points)
	var tens := roundi(points / 1000.0)
	return pattern.replace("%d", str(roundi(tens * .1)) if tens % 10 == 0 else String.num(tens * .1, 1))

func _splat_line(size: Array, scale: float, drawn: int, total: int) -> String:
	var line := _measurements(size, scale, true)
	var count := _count_label(total)
	if drawn > 0 or _has_levels(): count = _count_label(drawn) + " / " + count
	var suffix := ("" if line.is_empty() else " · ") + I18n.t("%s splats") % count
	if text_width(line + suffix, TEXT_AUX) > 0.5:
		line = line.replace(" × ", "×")
		suffix = suffix.replace(" / ", "/")
	return _fit_title(line, suffix, 0.5, TEXT_AUX)

## Resizing and camera culling change the readout, not the pointer targets.
func update_gaussian_measurements(scale_now: float, drawn: int, fps: int = 0, limit: int = 0) -> void:
	if is_instance_valid(_fps_readout): _observe_detail_fps(fps, Time.get_ticks_msec())
	_show_load_hint()
	if is_instance_valid(_limit_label) and limit > 0 and _choices.capture.is_empty() and int(_state.point_limit) != limit:
		_state.point_limit = limit
		var slider: Dictionary = _choices.sliders[_limit_target]
		_choices._refresh_slider(_limit_target, limit)
		_limit_label.text = _count_label(limit)
		composition_nodes_changed.emit([slider.node, slider.reset.node])
	if is_instance_valid(_fps_readout) and fps != int(_state.get("fps", 0)):
		_state.fps = fps
		_fps_readout.text = _rate(fps)
		composition_nodes_changed.emit([_fps_readout])
	if not is_instance_valid(_splat_readout) or (is_equal_approx(float(_state.scale), scale_now) and int(_state.drawn) == drawn): return
	_state.scale = scale_now
	_state.drawn = drawn
	var text := _splat_line(_state.size, scale_now, drawn, int(_state.splats))
	if text == _splat_readout.text: return
	_splat_readout.text = text
	composition_nodes_changed.emit([_splat_readout])

static func _rate(fps: int) -> String:
	return "%d FPS" % fps if fps > 0 else "— FPS"

func _draw_detail(left: float, y: float) -> void:
	var fixed: bool = _state.minimum == _state.available
	_left(I18n.t("Splat detail"), Vector2(left, y), TEXT_BODY, 0.145, MUTED if fixed else UiTheme.color("label"))
	var start := _buttons.size()
	_choices.field(null, {"key": "gaussian_quality", "slider": true, "span": Vector3(_state.minimum, _state.available, 1),
		"value": _state.point_limit, "unit": "", "value_width": 0.15, "reset_value": _state.default_limit,
		"source_uri": _state.id, "release_only": true}, Vector2(0.074, y), 0.522, 0.068)
	_limit_target = _buttons[start].target
	if fixed: _tips[_limit_target] = I18n.t("Maximum")
	var slider: Dictionary = _choices.sliders[_limit_target]
	var shown := _point_value(slider.value) if not _choices.capture.is_empty() else int(_state.point_limit)
	_limit_label = slider.label
	_limit_label.text = _count_label(shown)

func _draw_bar(extra: float) -> void:
	_set_backdrop(Vector2(WIDTH, BAR_HEIGHT + extra), Vector2(0, -extra / 2))
	var top := BAR_HEIGHT * 0.5
	var left := -WIDTH * 0.5 + 0.035
	var label: Color = UiTheme.color("label")
	var has_joints: bool = _state.get("joints", {}).get("available", false)
	# Name, then the dimensions on display, the ratio to the asset and how heavy it is.
	_detail_heading = _left(str(_state.get("title", "")), Vector2(left, top - 0.045), TEXT_TITLE, 0.365 if _has_levels() else 0.42 if has_joints else 0.46, label)
	if _has_levels():
		_show_load_hint()
		_fps_readout = _right(_rate(int(_state.get("fps", 0))), Vector2(left + 0.49, top - 0.045), TEXT_BODY, label)
	var size: Array = _state.get("size", [])
	var scale := float(_state.get("scale", 1.0))
	var total := int(_state.get("splats", 0))
	# While it is copied in or read, or when it could not be, that is what the line says.
	var status := str(_state.get("status", ""))
	var line := ""
	if not status.is_empty():
		line = I18n.t(status)
		if float(_state.get("progress", -1.0)) > 0.0: line += " %d%%" % roundi(float(_state.progress) * 100.0)
	elif total > 0:
		line = _splat_line(size, scale, int(_state.get("drawn", 0)), total)
	else:
		line = _measurements(size, scale)
	var readout := _left(line, Vector2(left, top - 0.092), TEXT_AUX, 0.5, MUTED)
	if status.is_empty():
		if total > 0: _splat_readout = readout
		elif size.size() == 3: _size_readout = readout
	if status.is_empty() and int(_state.get("triangles", 0)) > 0:
		# Over what this headset draws smoothly, the count says so by its colour.
		var heavy: bool = _state.get("heavy", false)
		var count := (" · " if not line.is_empty() else "") + I18n.t("%s triangles") % _count(int(_state.triangles))
		_count_readout = _left(count, Vector2(left + text_width(line, TEXT_AUX), top - 0.092), TEXT_AUX, 0.2, UiTheme.color("warning") if heavy else MUTED)
	var gaussian := bool(_state.get("gaussian", false))
	var kept: bool = _state.get("kept", false)
	if has_joints:
		_round(JOINT_EDIT, "joints", Vector2(WIDTH * 0.5 - 0.035 - PITCH * 2 - ROUND * 0.5, top - 0.065), ROUND,
			true, false, I18n.t("Edit joints"))
	if _state.get("can_export_photo", false):
		var saved: bool = _state.get("photo_saved", false)
		_round(EXPORT_SPLAT, "check" if saved else "download", Vector2(WIDTH * 0.5 - 0.035 - PITCH - ROUND * 0.5, top - 0.065), ROUND,
			not saved and not _state.get("photo_saving", false), saved, I18n.t("Save .splat to Downloads"))
	elif not _state.get("generated", false):
		_round(KEEP, "star_filled" if kept else "star", Vector2(WIDTH * 0.5 - 0.035 - PITCH - ROUND * 0.5, top - 0.065), ROUND, not kept and not str(_state.get("id", "")).is_empty(), false,
			I18n.t("In My items" if kept else "Add to My items"))
	_round(EXIT, "close", Vector2(WIDTH * 0.5 - 0.035 - ROUND * 0.5, top - 0.065), ROUND, true, false, I18n.t("Close the model viewer"))
	# First row: which model, and how big.
	var y := top - 0.165
	var x := left + ROUND * 0.5
	var group := x + PITCH * 3 - ROUND * 0.5 + 0.004
	_round(PREVIOUS_MODEL, "previous", Vector2(x, y), ROUND, _state.get("has_previous", false), false, I18n.t("Previous model"))
	_round(SHELF, "grid", Vector2(x + PITCH, y), ROUND, true, false, I18n.t("Models"))
	_round(NEXT_MODEL, "next", Vector2(x + PITCH * 2, y), ROUND, _state.get("has_next", false), false, I18n.t("Next model"))
	_divider(x + PITCH * 2.5 + 0.004, y)
	var near: bool = str(_state.get("scale_mode", "")) == "hand"
	_draw_scale(Vector2((group - x - ROUND * 0.5 - 0.008) * 0.5, y), -x - ROUND * 0.5 - 0.008 - group)
	_round(HAND, "palm", Vector2(-x, y), ROUND, _state.has("scale_range"), near, I18n.t("Put it back where it was" if near else "Hand size"))
	# Second row: how it stands, how it is lit, what is drawn round it.
	y -= PITCH + 0.004
	_round(RESET, "recenter", Vector2(x, y), ROUND, true, false, I18n.t("Put it back in front of you"))
	_round(STRAIGHTEN, "upright", Vector2(x + PITCH, y), ROUND, true, false, I18n.t("Straighten it and set it down"))
	_round(TURNTABLE, "turntable", Vector2(x + PITCH * 2, y), ROUND, true, _state.get("turntable", false), I18n.t("Turntable"))
	_divider(x + PITCH * 2.5 + 0.004, y)
	var look := group + ROUND * 0.5 + 0.006
	if not gaussian:
		_round(CLAY, "clay", Vector2(look, y), ROUND, true, str(_state.get("display", "texture")) == "clay", I18n.t("Clay"))
		_round(LIGHT, "light", Vector2(look + PITCH, y), ROUND, true, false, I18n.t("Turn the light"))
	else:
		var ready := bool(_state.get("gaussian_ready", false))
		_round(GAUSSIAN_PLACE, "cube", Vector2(look if SceneLibrary.GAUSSIAN_SCENES else look + PITCH * .5, y), ROUND, ready, false, I18n.t("Place in this scene"))
		if SceneLibrary.GAUSSIAN_SCENES:
			_round(GAUSSIAN_ENTER, "entry_point", Vector2(look + PITCH, y), ROUND, ready, false, I18n.t("Enter as a scene"))
	_divider(look + PITCH * 1.5, y)
	var tools := look + PITCH * 2
	_round(PERSON, "human", Vector2(tools, y), ROUND, true, _state.get("person", true), I18n.t("1.70 m person for scale"))
	_round(BOX, "dimensions", Vector2(tools + PITCH, y), ROUND, true, _state.get("box", true), I18n.t("Dimensions"))
	var locked: bool = _state.get("locked", false)
	_round(LOCK, "lock" if locked else "unlock", Vector2(-x, y), ROUND, true, locked, I18n.t("Unlock the model" if locked else "Lock the model"))
	if _has_levels(): _draw_detail(left, y - DETAIL_HEIGHT)
	elif extra > 0.0: _draw_transport(_state.animation, left, y - 0.078)

func _draw_joints(bottom: float) -> void:
	var top := BAR_HEIGHT * 0.5
	var left := -WIDTH * 0.5 + 0.035
	var header := top - 0.052
	var state: Dictionary = _state.joints
	_set_backdrop(Vector2(WIDTH, top - bottom), Vector2(0, (top + bottom) * 0.5))
	_round(JOINT_DONE, _back_icon(), Vector2(left + 0.031, header), 0.062, true, false, I18n.t("Done"))
	_left(I18n.t("Edit joints"), Vector2(left + 0.081, header), TEXT_TITLE, 0.37, UiTheme.color("label"))
	_button(JOINT_RESET_ALL, I18n.t("Reset pose"), Vector2(0.233, header), Vector2(0.20, 0.054))
	_choices.field(null, {"key": "joint_select", "value": state.selected, "display_value": I18n.t("Select joint"),
		"choices": state.choices, "dropdown": true, "width": 0.67, "rows": 4},
		Vector2(0, 0.03), 0.67, 0.06)
	var tools_y := -0.35 if state.selected >= 0 else -0.076
	var options := []
	for pose in _state.get("pose_names", []): options.append({"label": pose, "value": pose, "literal": true})
	if not options.is_empty():
		_choices.field(null, {"key": "pose_pick", "value": _state.pose_name, "display_value": I18n.t("Saved poses"),
			"choices": options, "dropdown": true, "rows": 4}, Vector2(-0.182, tools_y), 0.30, 0.058)
	_button(POSE_CANCEL, I18n.t("Cancel"), Vector2(0.046, tools_y), Vector2(0.14, 0.058))
	_button(POSE_SAVE, I18n.t("Save pose"), Vector2(0.220, tools_y), Vector2(0.19, 0.058))
	if not str(_state.get("status", "")).is_empty():
		_left(I18n.t(_state.status), Vector2(left, tools_y-0.047), TEXT_AUX, 0.65, MUTED)
	if state.selected < 0: return
	for axis in 3:
		var y := -0.045 - 0.069 * axis
		_left("XYZ"[axis], Vector2(left, y), TEXT_BODY, 0.06, ModelPose.AXIS_COLORS[axis])
		_choices.field(null, {"key": "joint_rotate_" + "xyz"[axis], "value": state.angles[axis], "slider": true,
			"span": Vector3(-180, 180, 1), "ticks": [0], "unit": "°", "source_uri": state.selected},
			Vector2(0.044, y), 0.58, 0.061)
		_joint_sliders.append(_buttons.back().target)
	_button(JOINT_RESET, I18n.t("Reset joint"), Vector2(0.206, -0.275), Vector2(0.25, 0.058))

func _draw_pose_name(bottom: float) -> void:
	var top := BAR_HEIGHT * 0.5
	_set_backdrop(Vector2(WIDTH, top-bottom), Vector2(0, (top+bottom)*0.5))
	_left(I18n.t("Pose name"), Vector2(-0.32, 0.10), TEXT_TITLE, 0.6, UiTheme.color("label"))
	_button(POSE_NAME, pose_draft, Vector2(0, 0.027), Vector2(0.65, 0.06))
	var update: bool = pose_draft.strip_edges() == str(_state.pose_name) and not _state.pose_name.is_empty()
	_button(POSE_NAME_BACK, I18n.t("Cancel"), Vector2(-0.18, -0.075), Vector2(0.26, 0.065))
	_button(POSE_CONFIRM, I18n.t("Update pose" if update else "Save pose"), Vector2(0.145, -0.075), Vector2(0.30, 0.065), not pose_draft.strip_edges().is_empty())
	if not str(_state.status).is_empty(): _left(I18n.t(_state.status), Vector2(-0.32, -0.14), TEXT_AUX, 0.65, MUTED)

func cancel_pose_name() -> void:
	editor.cancel("pose_name")
	if view == "pose_name": view = "joints"

func text_entry_active() -> bool: return editor.active()

func _draw_transport(state: Dictionary, left: float, y: float) -> void:
	if state.clips.size() > 1:
		var options: Array = [{"label": "Random", "value": "random"}]
		for clip in state.clips:
			options.append({"label": str(clip).strip_escapes(), "value": "clip:" + clip, "literal": true})
		_choices.field(null, {"key": "animation_clip", "value": "random" if state.random else "clip:" + state.clip, "choices": options,
			"dropdown": true, "rows": 4, "width": 0.40}, Vector2(left + 0.20, y), 0.40, 0.052)
		if state.random:
			var button: Dictionary = _buttons.back()
			var caption := I18n.t("Random") + " · " + str(state.clip).strip_escapes()
			button.select_caption.text = _fit_title(caption, "", 0.31, TEXT_BODY)
			_tips[button.target] = caption
	else:
		_left(str(state.clip).strip_escapes(), Vector2(left, y), TEXT_BODY, 0.40, UiTheme.color("label"))
	_time = _right("", Vector2(-left, y), TEXT_AUX, MUTED)
	y -= 0.063
	var playing: bool = state.playing
	_round(ANIMATION_PLAY, "pause" if playing else "play", Vector2(left + 0.029, y), 0.058, true, true, I18n.t("Pause" if playing else "Play"))
	_choices.field(null, {"key": "animation_seek", "slider": true, "span": Vector3(0, state.duration, minf(0.001, state.duration * 0.001)),
		"value": state.position, "unit": "", "hide_value": true, "source_uri": _state.id}, Vector2(0, y), 0.51, 0.055)
	_seek_target = _buttons.back().target
	_round(ANIMATION_RESET, "refresh", Vector2(-left - 0.029, y), 0.058, true, false, I18n.t("Reset"))
	_last_position = -1.0
	update_animation_clock(state.position)
	y -= 0.065
	_left(I18n.t("Speed"), Vector2(left, y), TEXT_BODY, 0.17, UiTheme.color("label"))
	_choices.field(null, {"key": "animation_speed", "slider": true, "span": ModelAnimation.SPEED_RANGE,
		"value": state.get("speed", ModelAnimation.DEFAULT_SPEED), "unit": "×", "source_uri": _state.id}, Vector2(0.05, y), 0.40, 0.055)
	_speed_target = _buttons.back().target
	_round(ANIMATION_SPEED_RESET, "refresh", Vector2(-left - 0.029, y), 0.058, true, false, I18n.t("Reset") + " · 1×")

## Keep the knobs and their composition-layer copies in step with a world-space drag.
func update_joint_angles(angles: Vector3) -> void:
	var changed: Array = []
	for axis in _joint_sliders.size():
		var target := _joint_sliders[axis]
		var value := roundf(angles[axis])
		if roundf(_state.joints.angles[axis]) == value: continue
		_choices._refresh_slider(target, value)
		changed.append(_choices.sliders[target].node)
	_state.joints.angles = angles
	if not changed.is_empty(): composition_nodes_changed.emit(changed)

func update_animation_clock(seconds: float) -> void:
	if _time == null or is_equal_approx(_last_position, seconds): return
	_last_position = seconds
	if _choices.capture.get("target", -1) != _seek_target: _choices._refresh_slider(_seek_target, seconds)
	var changed: Array = [_choices.sliders[_seek_target].node]
	var text := "%s / %s" % [_clock(seconds), _clock(float(_state.animation.duration))]
	if _time.text != text:
		_time.text = text
		changed.append(_time)
	composition_nodes_changed.emit(changed)

static func _clock(seconds: float) -> String:
	var tenths := roundi(seconds * 10)
	return "%d:%02d.%d" % [tenths / 600, (tenths / 10) % 60, tenths % 10]

func has_pointer_capture() -> bool: return not _choices.capture.is_empty()

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	return _choices.press(hand, origin, direction, tracked) or super(hand, origin, direction, tracked)

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	super(hand, origin, direction, tracked)
	_choices.update(hand, origin, direction, tracked)

func release_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	app_actions.release(hand)
	_choices.release(hand, origin, direction, tracked)

func cancel_pointer(hand: String) -> void:
	_choices.cancel(hand)
	super(hand)

func stick_scroll(y: float, delta: float) -> void:
	_choices.stick_scroll(y, delta)

func reset_animation_input() -> void:
	_choices.reset()
	_prior_limit = -1
	_warned_id = ""
	_stop_load_watch()

func dismiss() -> void:
	cancel_pose_name()
	reset_animation_input()
	super()

func _draw_shelf() -> void:
	var height := SHELF_HEIGHT
	_set_backdrop(Vector2(SHELF_WIDTH, height))
	var top := height * 0.5
	var left := -SHELF_WIDTH * 0.5 + 0.035
	_round(SHELF_BACK, _back_icon(), Vector2(left + 0.03, top - 0.055), 0.062, true, false, I18n.t("Back"))
	var x := left + 0.085
	for index in SHELF_TABS.size():
		var tab: Array = SHELF_TABS[index]
		var text := I18n.t(str(tab[1]))
		var width := text_width(text, TEXT_BODY) + 0.05
		_button(TABS + index, text, Vector2(x + width * 0.5, top - 0.055), Vector2(width, 0.062), true, "", str(tab[0]) == shelf_tab)
		_buttons.back().node.material_override.set_shader_parameter("corner_radius", 0.031)
		x += width + 0.012
	var rows: Array = _state.get("shelf", {}).get(shelf_tab, [])
	var per_page := SHELF_COLUMNS * SHELF_ROWS
	var pages := maxi(1, ceili(rows.size() / float(per_page)))
	page = clampi(page, 0, pages - 1)
	_cards.clear()
	if rows.is_empty():
		_left(I18n.t("Nothing here yet"), Vector2(left, top - 0.25), TEXT_BODY, 0.8, MUTED)
	var pitch := Vector2((SHELF_WIDTH - 0.07) / SHELF_COLUMNS, SHELF_CARD.y + 0.02)
	for index in range(page * per_page, mini(rows.size(), page * per_page + per_page)):
		var slot := index - page * per_page
		var centre := Vector2(left + pitch.x * (slot % SHELF_COLUMNS + 0.5) - 0.003, top - 0.115 - SHELF_CARD.y * 0.5 - (slot / SHELF_COLUMNS) * pitch.y)
		_card(rows[index], centre)
	if pages > 1:
		var y := -top + 0.05
		_glyph(PREVIOUS, "previous", Vector2(-0.10, y), 0.055, page > 0)
		_glyph(NEXT, "next", Vector2(0.10, y), 0.055, page < pages - 1)
		_label("%d / %d" % [page + 1, pages], Vector3(0, y, 0.009), TEXT_AUX)

func _card(row: Dictionary, centre: Vector2) -> void:
	_cards.append(row)
	var target := CARD + _cards.size() - 1
	var current := str(row.get("id", "")) == str(_state.get("id", "_"))
	_button(target, "", centre, SHELF_CARD)
	var node: Node3D = _buttons.back().node
	if current: # The selection fill: the card's words stay readable on it, as on the cards around it.
		_buttons.back().base_color = UiTheme.color("selected")
		_style_face(node, Finish.CURRENT_CHOICE)
		node.material_override.set_shader_parameter("surface_color", _buttons.back().base_color)
	var picture: Variant = row.get("texture")
	var frame := Vector2(SHELF_CARD.x - 0.02, SHELF_CARD.y - 0.06)
	if picture is Texture2D:
		var image := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		var shape := float((picture as Texture2D).get_width()) / maxf(1.0, float((picture as Texture2D).get_height()))
		mesh.size = Vector2(frame.y * shape, frame.y) if shape < frame.x / frame.y else Vector2(frame.x, frame.x / shape)
		image.mesh = mesh
		image.position = Vector3(0, 0.022, 0.006)
		image.material_override = _material(Color.WHITE, 12)
		image.material_override.albedo_texture = picture
		node.add_child(image)
	else: _icon("cube", Vector3(0, 0.022, 0.007), 0.05, MUTED, node)
	var caption := _label(_fit_title(str(row.get("title", "")), "", SHELF_CARD.x - 0.03, TEXT_AUX), Vector3(0, -SHELF_CARD.y * 0.5 + 0.022, 0.009), TEXT_AUX, node)
	caption.render_priority = 13
	if row.get("kept", false) and shelf_tab != "items":
		_icon("star_filled", Vector3(SHELF_CARD.x * 0.5 - 0.022, SHELF_CARD.y * 0.5 - 0.022, 0.012), 0.026, ACCENT, node).material_override.render_priority = 15
	if int(row.get("triangles", 0)) > 0:
		var chip := _label(_count(int(row.triangles)), Vector3(-SHELF_CARD.x * 0.5 + 0.014, SHELF_CARD.y * 0.5 - 0.02, 0.012), 13, node)
		chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		chip.render_priority = 15
		chip.modulate = Color(UiTheme.color("label"), 0.8)
	_tips[target] = str(row.get("title", ""))

func _activate(target: int) -> void:
	match target:
		PREVIOUS_MODEL: command.emit("previous", null)
		NEXT_MODEL: command.emit("next", null)
		SHELF:
			view = "shelf"; page = 0; refresh()
		SHELF_BACK:
			view = "bar"; refresh()
		HAND: command.emit("hand", str(_state.get("scale_mode", "")) != "hand")
		RESET: command.emit("reset", null)
		STRAIGHTEN: command.emit("straighten", null)
		TURNTABLE: command.emit("turntable", not _state.get("turntable", false))
		CLAY: command.emit("display", "texture" if str(_state.get("display", "texture")) == "clay" else "clay")
		LIGHT: command.emit("light", null)
		PERSON: command.emit("person", not _state.get("person", true))
		BOX: command.emit("box", not _state.get("box", true))
		LOCK: command.emit("lock", not _state.get("locked", false))
		ANIMATION_PLAY: command.emit("animation_play", null)
		ANIMATION_RESET: command.emit("animation_reset", null)
		ANIMATION_SPEED_RESET: command.emit("animation_speed_reset", null)
		JOINT_EDIT: command.emit("joint_edit", null)
		JOINT_DONE: command.emit("joint_done", null)
		JOINT_RESET: command.emit("joint_reset", null)
		JOINT_RESET_ALL: command.emit("joint_reset_all", null)
		POSE_CANCEL: command.emit("joint_cancel", null)
		POSE_SAVE:
			pose_draft = str(_state.pose_name)
			if pose_draft.is_empty():
				var n := 1
				while _state.pose_names.has(I18n.t("Pose %d") % n): n += 1
				pose_draft = I18n.t("Pose %d") % n
			view = "pose_name"
			refresh()
		POSE_NAME:
			var id := str(_state.id)
			editor.begin("pose_name", pose_draft, 80, func(v: String): pose_draft = v; refresh(),
				func(v: String): pose_draft = v; command.emit("pose_save", v), Callable(),
				func(): return visible and view == "pose_name" and str(_state.id) == id)
		POSE_NAME_BACK: cancel_pose_name(); refresh()
		POSE_CONFIRM: command.emit("pose_save", editor.finish("pose_name", pose_draft))
		EXPORT_SPLAT: command.emit("save_splat", null)
		GAUSSIAN_PLACE: command.emit("gaussian_place", null)
		GAUSSIAN_ENTER:
			if SceneLibrary.GAUSSIAN_SCENES: command.emit("gaussian_enter", null)
		KEEP: command.emit("keep", null)
		EXIT: command.emit("exit", null)
		PREVIOUS:
			page -= 1; refresh()
		NEXT:
			page += 1; refresh()
		_:
			if target >= TABS and target < TABS + SHELF_TABS.size():
				shelf_tab = SHELF_TABS[target - TABS][0]; page = 0; refresh()
			elif target >= CARD and target < CARD + _cards.size():
				command.emit("open", _cards[target - CARD])
				view = "bar"

## B: the shelf closes first, then the viewer. False when there was nothing to step back from here.
func back() -> bool:
	if view == "pose_name":
		cancel_pose_name()
		refresh()
		return true
	if not _choices.opened.is_empty():
		_choices.reset()
		refresh()
		return true
	if view == "shelf":
		view = "bar"; refresh(); return true
	return false

static func _length(metres: float) -> String:
	return preload("res://scripts/model_viewer/model_viewer_space.gd").length_text(metres)

## The scale shown, the way a scale model says it: 1:3.3 smaller, 4:1 larger.
static func _ratio(scale: float) -> String:
	var times := 1.0 / scale if scale < 1.0 else scale
	var number := ("%d" % roundi(times)) if times >= 20.0 or absf(times - roundf(times)) < 0.05 else ("%.1f" % times)
	return "1:" + number if scale < 1.0 else number + ":1"

static func _count(triangles: int) -> String:
	return I18n.t("%d0K") % roundi(triangles / 10000.0)
