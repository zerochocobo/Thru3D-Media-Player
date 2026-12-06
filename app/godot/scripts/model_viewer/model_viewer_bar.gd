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
static var SELECTED: Color:
	get: return UiTheme.color("selected")
const PREVIOUS_MODEL := 1
const SHELF := 2
const NEXT_MODEL := 3
const SIZES := 10
const RESET := 20
const STRAIGHTEN := 21
const TURNTABLE := 22
const CLAY := 30
const LIGHT := 40
const PERSON := 41
const BOX := 42
const KEEP := 50
const EXIT := 51
const SHELF_BACK := 60
const TABS := 61
const ANIMATION_PLAY := 70
const ANIMATION_RESET := 71
const ANIMATION_SPEED_RESET := 72
const CARD := 100
const SIZE_MODES := [["10x", "10:1", "Ten times"], ["real", "1:1", "Actual size"], ["hand", "palm", "Hand size"], ["10", "1:10", "One tenth"], ["100", "1:100", "One hundredth"]]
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
var _time: Label3D
var _last_position := -1.0

func _ready() -> void:
	super()
	_choices.changed.connect(func(key: String, value: Variant) -> void: command.emit(key, value))
	_choices.previewed.connect(_preview_control)
	visible = false

func _preview_control(key: String, value: Variant) -> void:
	if key == "animation_speed":
		command.emit(key, value)
		composition_nodes_changed.emit([_choices.sliders[_speed_target].node])
	else: command.emit("animation_preview", value)

func composition_root() -> Node3D: return self

func _redraw_theme() -> void:
	refresh()

func _reset_navigation() -> void:
	view = "bar"
	page = 0

func _draw() -> void:
	_state = state_provider.call() if state_provider.is_valid() else {}
	_seek_target = -1
	_speed_target = -1
	_time = null
	_clear_layout()
	var extra := TRANSPORT_HEIGHT if view == "bar" and not _state.get("animation", {}).is_empty() else 0.0
	_choices.begin(str(_state.get("id", "")) + "/" + view, Vector2(-BAR_HEIGHT / 2 - extra, BAR_HEIGHT / 2))
	if view == "shelf": _draw_shelf()
	else: _draw_bar(extra)
	_choices.finish()
	# The footer every menu shares, under the panel.
	place_session_controls(Vector2(0, -(SHELF_HEIGHT if view == "shelf" else BAR_HEIGHT) * 0.5 - extra - 0.085))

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

## Buttons that are one choice among several, sharing one pill: the chosen one is filled.
func _segments(base: int, options: Array, chosen: String, left: float, y: float, width: float) -> float:
	# Under the buttons, not over them: a control plate below the button tiles.
	var pill := _quad(Vector2(width * options.size() + 0.012, ROUND + 0.006), Vector3(left + width * options.size() * 0.5, y, 0.001), TILE, 11)
	pill.material_override.render_priority = 10
	pill.material_override.set_shader_parameter("corner_radius", (ROUND + 0.006) * 0.5)
	add_child(pill)
	_decorations.append(pill)
	var limited: Array = _state.get("limited_sizes", [])
	for index in options.size():
		var option: Array = options[index]
		var centre := Vector2(left + width * (index + 0.5), y)
		var on := str(option[0]) == chosen
		var capped := limited.has(option[0])
		var maximum: bool = option[0] == "10x" and capped
		var glyph := str(option[1])
		# The largest usable preset replaces 10:1 when the model's file units are too large.
		var text_only := glyph.contains(":")
		var caption := I18n.t("Maximum") if maximum else glyph if text_only else ""
		_button(base + index, caption, centre, Vector2(width - 0.006, ROUND - 0.006), not capped or maximum, "" if text_only else glyph, on)
		if maximum: set_label_size(_buttons.back().node.get_child(0), TEXT_AUX)
		_buttons.back().node.material_override.set_shader_parameter("corner_radius", (ROUND - 0.006) * 0.5)
		if not on:
			# Flat on the shared plate from the first frame, not only once a pointer has passed.
			_buttons.back().base_color = Color(TILE, 0.0)
			_buttons.back().node.material_override.set_shader_parameter("surface_color", Color(TILE, 0.0))
		_tips[base + index] = I18n.t("Maximum" if maximum else str(option[2]))
	return left + width * options.size()

func _draw_bar(extra: float) -> void:
	_set_backdrop(Vector2(WIDTH, BAR_HEIGHT + extra), Vector2(0, -extra / 2))
	var top := BAR_HEIGHT * 0.5
	var left := -WIDTH * 0.5 + 0.035
	var label: Color = UiTheme.color("label")
	# Name, then the dimensions on display, the ratio to the asset and how heavy it is.
	_left(str(_state.get("title", "")), Vector2(left, top - 0.045), TEXT_TITLE, 0.46, label)
	var size: Array = _state.get("size", [])
	var facts: Array = []
	var scale := float(_state.get("scale", 1.0))
	if size.size() == 3: facts.append("%s × %s × %s" % [_length(float(size[0]) * scale), _length(float(size[1]) * scale), _length(float(size[2]) * scale)])
	if not is_equal_approx(scale, 1.0): facts.append(_ratio(scale))
	var line := " · ".join(PackedStringArray(facts))
	# While it is copied in or read, or when it could not be, that is what the line says.
	var status := str(_state.get("status", ""))
	if not status.is_empty():
		line = I18n.t(status)
		if float(_state.get("progress", -1.0)) > 0.0: line += " %d%%" % roundi(float(_state.progress) * 100.0)
	_left(line, Vector2(left, top - 0.092), TEXT_AUX, 0.5, MUTED)
	if status.is_empty() and int(_state.get("triangles", 0)) > 0:
		# Over what this headset draws smoothly, the count says so by its colour.
		var heavy: bool = _state.get("heavy", false)
		var count := (" · " if not line.is_empty() else "") + I18n.t("%s triangles") % _count(int(_state.triangles))
		_left(count, Vector2(left + text_width(line, TEXT_AUX), top - 0.092), TEXT_AUX, 0.2, UiTheme.color("warning") if heavy else MUTED)
	var gaussian := bool(_state.get("gaussian", false))
	if status.is_empty() and int(_state.get("splats", 0)) > 0:
		var count := "%.0fK" % (float(_state.splats) / 1000.0) if int(_state.splats) >= 1000 else str(_state.splats)
		if int(_state.get("drawn", 0)) > 0:
			count = "%.0fK / %s" % [float(_state.drawn) / 1000.0, count]
		_left(" · " + I18n.t("%s splats") % count, Vector2(left + text_width(line, TEXT_AUX), top - 0.092), TEXT_AUX, 0.3, MUTED)
	var kept: bool = _state.get("kept", false)
	if not gaussian:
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
	_segments(SIZES, SIZE_MODES, str(_state.get("scale_mode", "real")), group, y, 0.082)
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
	_divider(look + PITCH * 1.5 + 0.004, y)
	var tools := look + PITCH * 2 + 0.008
	_round(PERSON, "human", Vector2(tools, y), ROUND, true, _state.get("person", true), I18n.t("1.70 m person for scale"))
	_round(BOX, "dimensions", Vector2(tools + PITCH, y), ROUND, true, _state.get("box", true), I18n.t("Dimensions"))
	if extra > 0.0: _draw_transport(_state.animation, left, y - 0.078)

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

func dismiss() -> void:
	reset_animation_input()
	super()

func _draw_shelf() -> void:
	var height := SHELF_HEIGHT
	_set_backdrop(Vector2(SHELF_WIDTH, height))
	var top := height * 0.5
	var left := -SHELF_WIDTH * 0.5 + 0.035
	_round(SHELF_BACK, "back", Vector2(left + 0.03, top - 0.055), 0.062, true, false, I18n.t("Back"))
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
	_button(target, "", centre, SHELF_CARD, true, "", current)
	var node: Node3D = _buttons.back().node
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
		RESET: command.emit("reset", null)
		STRAIGHTEN: command.emit("straighten", null)
		TURNTABLE: command.emit("turntable", not _state.get("turntable", false))
		CLAY: command.emit("display", "texture" if str(_state.get("display", "texture")) == "clay" else "clay")
		LIGHT: command.emit("light", null)
		PERSON: command.emit("person", not _state.get("person", true))
		BOX: command.emit("box", not _state.get("box", true))
		ANIMATION_PLAY: command.emit("animation_play", null)
		ANIMATION_RESET: command.emit("animation_reset", null)
		ANIMATION_SPEED_RESET: command.emit("animation_speed_reset", null)
		KEEP: command.emit("keep", null)
		EXIT: command.emit("exit", null)
		PREVIOUS:
			page -= 1; refresh()
		NEXT:
			page += 1; refresh()
		_:
			if target >= SIZES and target < SIZES + SIZE_MODES.size(): command.emit("size", SIZE_MODES[target - SIZES][0])
			elif target >= TABS and target < TABS + SHELF_TABS.size():
				shelf_tab = SHELF_TABS[target - TABS][0]; page = 0; refresh()
			elif target >= CARD and target < CARD + _cards.size():
				command.emit("open", _cards[target - CARD])
				view = "bar"

## B: the shelf closes first, then the viewer. False when there was nothing to step back from here.
func back() -> bool:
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
