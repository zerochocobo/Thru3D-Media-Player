extends RefCounted
## Layout and trigger ownership for timestamps. All requests carry the captured media scope.
const ADD := 2000
const LIST := 2001
const CLOSE := 2003
const UP := 2004
const DOWN := 2005
const MODE_GLOBAL := 2006
const MODE_SPEED := 2007
const MODE_EXACT := 2008
const NEW_LOOP := 2009
const ALL_MARKERS := 2010
const CANCEL_EDIT := 2012
const SAVE := 2014
const EDIT_A := 2016
const EDIT_B := 2017
const LOOP_UP := 2019
const LOOP_DOWN := 2020
const PANEL_UNDO := 2021
const TAB_BOOKMARKS := 2022
const TAB_POINTS := 2023
## Moves an end of the edited loop: A earlier, A later, B earlier, B later.
const NUDGE := 2024
const NUDGE_MS := 100
## Held, a nudge goes on in larger steps; single presses then settle it.
const NUDGE_HELD_MS := 500
const NUDGE_DELAY_MS := 400
const NUDGE_REPEAT_MS := 125
const ROW := 2100
const GROUP := 2300
const DELETE_ROW := 2900
const LOOP_ROW := 3000
const LOOP_EDIT := 3100
const LOOP_END := 3200
const LOOP_DELETE := 3300
## The same − and + in a loop's own row, four a row in the order of NUDGE.
const LOOP_NUDGE := 3400
const LOOP_BAND := 3500
const LOOP_EXPORT := 4100
const ROWS := 5
const PANEL_SIZE := Vector2(1.16, 0.57)
## The loops' column, and in it the parts of a row.
const LOOPS := Vector2(-0.13, 0.555)
const STEP_WIDTH := 0.056
const TIME_WIDTH := 0.138
const LANE_Y := -0.142
const BAR_Y := -0.08
const TICK_PITCH := 0.008
const Timeline := preload("res://scripts/timeline_markers.gd")
const MIN_LOOP_MS := preload("res://scripts/bookmark_store.gd").MIN_LOOP_MS
const SeekPolicy := preload("res://scripts/seek_policy.gd")
const Points := preload("res://scripts/timeline_points.gd")
var menu: Node3D
var opened := false
var offset := 0
var subset: Array = []
var targets: Dictionary = {}
var capture: Dictionary = {}
var scope := ""
var scroll := 0.0
var notice := ""
var notice_until := 0
var flash_id := ""
var loop_offset := 0
var scroll_column := "markers"
var picker := ""
var editing: Dictionary = {}
## The left column lists personal bookmarks or the source's own points (chapters).
var listing := "bookmarks"
## A loop's row while an end is being moved there, with its times; letting go saves it.
var tuned: Dictionary = {}
## Row of each loop since the first move: a start moved past another loop's must not swap the rows
## under the ray.
var order: Dictionary = {}
## A draft the panel was closed on, waiting for the panel to open again on the same film.
var kept: Dictionary = {}

func _init(owner: Node3D) -> void:
	menu = owner

func reset() -> void:
	_drop_capture()
	if _draft_changed(): kept = {"scope": scope, "editing": editing.duplicate(true), "picker": picker}
	order.clear()
	opened = false; offset = 0; subset.clear(); capture.clear(); scroll = 0.0
	loop_offset = 0; scroll_column = "markers"; picker = ""; editing.clear(); listing = "bookmarks"

func notify(text: String, marker_id: String = "") -> void:
	notice = text
	flash_id = marker_id
	notice_until = Time.get_ticks_msec() + 3000
	menu.refresh()

func _markers() -> Array:
	var all: Array = menu._state.get("bookmarks", [])
	return all if subset.is_empty() else all.filter(func(item): return item.id in subset)

func _points() -> Array:
	var duration := int(menu._state.get("duration_ms", 0))
	return menu._state.get("timeline_points", []).filter(func(item): return int(item.position_ms) < duration)

## Loop endpoints and grouped markers are bookmarks; otherwise an empty bookmark list yields to chapters.
func _listing_points() -> bool:
	if not picker.is_empty() or not subset.is_empty() or _points().is_empty(): return false
	return listing == "points" or menu._state.get("bookmarks", []).is_empty()

func _entries(column: String = "markers") -> Array:
	if column == "loops": return _loops()
	return _points() if _listing_points() else _markers()

func _loops() -> Array:
	var saved: Array = menu._state.get("bookmark_loops", [])
	if order.is_empty(): return saved
	var rows := range(saved.size())
	rows.sort_custom(func(one, two):
		var first: int = order.get(saved[one].id, order.size() + one); var second: int = order.get(saved[two].id, order.size() + two)
		return first < second)
	return rows.map(func(index): return saved[index])

func _loop(loop_id: String) -> Dictionary:
	if tuned.get("id", "") == loop_id: return tuned
	for segment in menu._state.get("bookmark_loops", []):
		if segment.id == loop_id: return segment
	return {}

func _rows(column: String) -> int:
	return 3 if column == "loops" and not editing.is_empty() else ROWS

func _marker(marker_id: String) -> Dictionary:
	for marker in menu._state.get("bookmarks", []):
		if marker.id == marker_id: return marker
	return {}

## An end of the draft, where the viewer moved it to. The bookmark itself changes on Save.
func _draft_end(endpoint: String) -> Dictionary:
	var marker := _marker(str(editing.get(endpoint, ""))).duplicate()
	if not marker.is_empty() and editing.has(endpoint + "_ms"): marker.position_ms = int(editing[endpoint + "_ms"])
	return marker

## Both ends a − or + works between: those of its row ("loop"), or the draft's. −1 for one not chosen yet.
func _ends_of(item: Dictionary) -> Dictionary:
	if item.has("loop"):
		var segment := _loop(str(item.loop))
		return {"a": int(segment.get("a_ms", -1)), "b": int(segment.get("b_ms", -1))}
	return {"a": int(_draft_end("a").get("position_ms", -1)), "b": int(_draft_end("b").get("position_ms", -1))}

func _nudged(item: Dictionary, change: int) -> int:
	var ends := _ends_of(item)
	var from: int = ends[item.end]; var other: int = ends["b" if item.end == "a" else "a"]
	if from < 0: return -1
	var low := 0; var high := int(menu._state.get("duration_ms", 0)) - 1
	if other >= 0:
		if item.end == "a": high = mini(high, other - MIN_LOOP_MS)
		else: low = other + MIN_LOOP_MS
	return clampi(from + change, low, high) if low <= high else from

func _nudge(item: Dictionary, step_ms: int) -> void:
	var next := _nudged(item, int(item.step) * step_ms)
	if next < 0 or next == int(_ends_of(item)[item.end]): return
	if item.has("loop"):
		if order.is_empty():
			for segment in _entries("loops"): order[segment.id] = order.size()
		tuned = _loop(str(item.loop)).duplicate(true)
		tuned[str(item.end) + "_ms"] = next
	else: editing[str(item.end) + "_ms"] = next
	menu.refresh()
	_loop_action("preview", {"position_ms": next, "held": true}, str(capture.scope))

## The hand let go, or the ray, the panel or the bar went away: a row's end is written now, and the
## picture settles on the last place.
func _finish_nudge(pressed: Dictionary) -> void:
	var item: Dictionary = pressed.item
	var stands: int = _ends_of(item)[item.end]
	var moved := tuned
	tuned = {}
	if pressed.scope != _scope() or stands < 0: return
	if item.has("loop") and moved.get("id", "") == item.loop:
		if kept.get("editing", {}).get("id", "") == item.loop: kept.clear()
		_loop_action("save", {"id": moved.id, "a": moved.a, "b": moved.b, str(item.end) + "_ms": stands}, str(pressed.scope))
	_loop_action("preview", {"position_ms": stands, "held": false}, str(pressed.scope))

func _drop_capture() -> void:
	var dropped := capture
	capture = {}
	if dropped.get("item", {}).get("kind", "") == "nudge": _finish_nudge(dropped)

func _draft_changed() -> bool:
	if editing.is_empty(): return false
	if editing.has("a_ms") or editing.has("b_ms"): return true
	var saved := _loop(str(editing.id))
	return editing.a != saved.get("a", "") or editing.b != saved.get("b", "")

## Closing the panel, by a press beside it for one, is not giving the draft up; Cancel and going back are.
func _restore_draft() -> void:
	if not kept.is_empty() and kept.scope == _scope():
		editing = kept.editing; picker = kept.picker
		_show_loop(str(editing.id), _rows("loops"))
	kept = {}

func _show_loop(loop_id: String, rows: int) -> void:
	var entries := _entries("loops")
	for index in entries.size():
		if entries[index].id == loop_id: loop_offset = clampi(loop_offset, index - rows + 1, index); return

func _can_pick(marker: Dictionary, endpoint: String) -> bool:
	return _pick_error(marker, endpoint).is_empty()

func _pick_error(marker: Dictionary, endpoint: String) -> String:
	if not menu._state.get("bookmark_seekable", false) or int(marker.position_ms) >= int(menu._state.get("duration_ms", 0)): return "Loop unavailable"
	if endpoint == "a" and not _start_available(str(marker.id), str(editing.get("id", ""))): return "Start bookmark already used"
	var other := _draft_end("b" if endpoint == "a" else "a")
	if other.is_empty(): return ""
	var length_ms := int(other.position_ms) - int(marker.position_ms) if endpoint == "a" else int(marker.position_ms) - int(other.position_ms)
	return "" if length_ms >= MIN_LOOP_MS else "Invalid loop range"

func _valid_draft() -> bool:
	var a := _draft_end("a"); var b := _draft_end("b")
	return not a.is_empty() and not b.is_empty() and _can_pick(a, "a") and _can_pick(b, "b")

## To the tenth, the step of the − and + beside it.
func _fine(milliseconds: int) -> String:
	return menu._time(milliseconds) + ".%d" % (milliseconds / 100 % 10)

func _range(segment: Dictionary) -> String:
	return menu._time(int(segment.a_ms)) + " — " + menu._time(int(segment.b_ms))

func _starts(marker_id: String) -> Array:
	return menu._state.get("bookmark_loops", []).filter(func(item): return item.a == marker_id)

func _ends(marker_id: String) -> Array:
	return menu._state.get("bookmark_loops", []).filter(func(item): return item.b == marker_id)

func _start_available(marker_id: String, loop_id: String = "") -> bool:
	return not _starts(marker_id).any(func(item): return item.id != loop_id)

func _active(segment: Dictionary) -> bool:
	return menu._state.get("bookmark_loop_active", false) and menu._state.get("bookmark_loop", {}).get("id", "") == segment.id

func _endpoint(target: int, caption: String, centre: Vector2, size: Vector2, segment: Dictionary, at_start: bool, enabled: bool) -> void:
	menu._button(target, caption, centre, size, enabled or (not at_start and _active(segment)))
	menu._buttons.back().base_color = menu.SELECTED if _active(segment) else menu.TILE
	menu._tips[target] = menu.I18n.t("Enable A-B loop" if at_start else "Disable A-B loop") + " · " + _range(segment)
	targets[target] = {"kind": "loop_start" if at_start else "loop_end", "id": segment.id, "marker": segment.a if at_start else segment.b, "range": segment.duplicate(true), "column": "loops"}

func _loop_action(operation: String, payload: Dictionary, media_scope: String) -> void:
	menu.bookmark_loop_requested.emit(operation, payload, media_scope)

func _scope() -> String:
	return str(menu._state.get("bookmark_scope", ""))

func list_visible() -> bool:
	return not menu._state.get("bookmarks", []).is_empty() or menu._state.get("bookmark_undo", false) or not _points().is_empty()

## Chapters mark the bar itself and take no pointer: the seek control keeps its whole width.
func _draw_ticks() -> void:
	if menu._state.get("cast", {}).get("live_mirror", false): return
	for group in Timeline.groups(_points(), int(menu._state.get("duration_ms", 0)), menu.BAR_SEEK, TICK_PITCH):
		if int(group.markers[0].position_ms) <= 0: continue
		var tick: MeshInstance3D = menu._decoration(Vector2(0.003, 0.017), Vector2(group.x, BAR_Y), menu.MUTED)
		tick.material_override.render_priority = 13

func draw(show_list_button: bool = true) -> void:
	if scope != _scope():
		reset(); notice = ""; scope = _scope()
	# Validate before drawing the timeline as well as the inline editor.
	if not editing.is_empty() and not str(editing.id).is_empty() and not _entries("loops").any(func(item): return item.id == editing.id):
		editing.clear(); picker = ""
	targets.clear()
	var has_video: bool = menu._state.get("has_video", false)
	menu._glyph(ADD, "bookmark_add", Vector2(-0.22, 0.025), 0.06,
		menu._state.get("bookmark_ready", false) and menu._seek_hand.is_empty(), menu.I18n.t("Add bookmark"))
	var all: Array = menu._state.get("bookmarks", [])
	if show_list_button and list_visible():
		menu._round(LIST, "bookmark", Vector2(-0.42, 0.215), 0.08, has_video, false, menu.I18n.t("Bookmarks"))
		if not all.is_empty(): menu._bookmark_caption(str(all.size()), Vector3(-0.375, 0.245, 0.004), 13)
	var inline_notice: bool = opened and menu._state.get("bookmark_undo", false) and notice in [menu.I18n.t("Bookmark deleted"), menu.I18n.t("Loop deleted")]
	if Time.get_ticks_msec() < notice_until and not inline_notice:
		menu._bookmark_caption(notice, Vector3(0, 0.152, 0.005), 14)
	_draw_ranges()
	_draw_ticks()
	var groups := Timeline.groups(all, int(menu._state.get("duration_ms", 0)), menu.BAR_SEEK)
	for index in groups.size():
		var group: Dictionary = groups[index]
		var target := GROUP + index
		var ids: Array = group.markers.map(func(item): return item.id)
		var starts: Array = menu._state.get("bookmark_loops", []).filter(func(item): return item.a in ids)
		var ends: Array = menu._state.get("bookmark_loops", []).filter(func(item): return item.b in ids)
		var caption := ("B/A" if ids.size() == 1 else "A–B") if not starts.is_empty() and not ends.is_empty() else ("A" if not starts.is_empty() else ("B" if not ends.is_empty() else ""))
		if not picker.is_empty() and ids.size() == 1:
			if ids[0] == editing.a: caption = "A"
			elif ids[0] == editing.b: caption = "B"
		if caption.is_empty() and ids.size() > 1: caption = str(ids.size())
		var enabled: bool = menu._state.get("bookmark_seekable", false)
		if not picker.is_empty(): enabled = group.markers.any(func(marker): return _can_pick(marker, picker))
		menu._button(target, caption, Vector2(group.x, LANE_Y), Vector2.ONE * Timeline.MARKER_WIDTH, enabled, "bookmark" if caption.is_empty() else "")
		menu.set_label_size(menu._buttons.back().node.get_child(0), 11 if caption in ["A–B", "B/A"] else 18)
		var highlighted: bool = (starts + ends).any(func(item): return _active(item)) or (Time.get_ticks_msec() < notice_until and group.markers.any(func(item): return item.id == flash_id))
		if not editing.is_empty() and ids.any(func(id): return id in [editing.a, editing.b]):
			highlighted = true; menu._buttons.back()["fixed_current"] = true
		menu._buttons.back().base_color = menu.SELECTED if highlighted else Color(menu.TILE, 0)
		menu._decoration(Vector2(0.002, 0.024), Vector2(group.x, -0.105), menu.ACCENT)
		menu._tips[target] = menu._time(int(group.markers[0].position_ms)) if group.markers.size() == 1 else menu.I18n.t("Bookmarks") + " · " + str(group.markers.size())
		if ids.size() == 1 and starts.size() == 1 and ends.is_empty(): menu._tips[target] = menu.I18n.t("Enable A-B loop") + " · " + _range(starts[0])
		elif ids.size() == 1 and starts.is_empty() and not ends.is_empty(): menu._tips[target] = menu.I18n.t("Disable A-B loop") + " · " + menu._time(int(group.markers[0].position_ms))
		if not picker.is_empty():
			var choice_tip: String = menu.I18n.t("Choose start bookmark" if picker == "a" else "Choose end bookmark")
			var time_tip: String = menu._time(int(group.markers[0].position_ms)) if ids.size() == 1 else menu.I18n.t("Bookmarks") + " · " + str(ids.size())
			menu._tips[target] = choice_tip + " · " + time_tip
			if not enabled:
				menu._buttons.back()["hover_disabled"] = true
				menu._tips[target] = menu.I18n.t(_pick_error(group.markers[0], picker))
		targets[target] = {"kind": "group", "ids": ids, "starts": starts.duplicate(true), "ends": ends.duplicate(true), "end": picker, "draft": editing.duplicate(true)}
	if not opened: return
	menu._draw_popup(_draw_list)

func _draw_ranges() -> void:
	var duration := int(menu._state.get("duration_ms", 0))
	if duration <= 0: return
	# Every saved range occupies the existing marker lane. Paint the active one last.
	var segments: Array = menu._state.get("bookmark_loops", []).duplicate()
	segments.sort_custom(func(a, b):
		if _active(a) != _active(b): return not _active(a)
		return int(a.b_ms) - int(a.a_ms) > int(b.b_ms) - int(b.a_ms))
	for index in segments.size():
		var segment: Dictionary = segments[index]
		if int(segment.a_ms) < 0 or int(segment.b_ms) >= duration: continue
		var left: float = -menu.BAR_SEEK / 2 + menu.BAR_SEEK * float(segment.a_ms) / duration
		var right: float = -menu.BAR_SEEK / 2 + menu.BAR_SEEK * float(segment.b_ms) / duration
		var active := _active(segment)
		var fill: Color = menu.TILE.lerp(menu.ACCENT, 0.32 if active else 0.09)
		var target := LOOP_BAND + index
		menu._button(target, "", Vector2((left + right) / 2, LANE_Y), Vector2(right - left, 0.032), picker.is_empty() and menu._state.get("bookmark_seekable", false))
		var button: Dictionary = menu._buttons.back()
		button.base_color = fill; button.hover_color = fill.lightened(0.18)
		button["exact"] = true # marks on the time line leave the line around them to seeking
		var band: MeshInstance3D = button.node
		# Hit the visibly top range where ranges overlap, with endpoints in front.
		band.position.z = 0.001 + 0.0005 * float(index + 1) / segments.size()
		band.material_override.render_priority = 10
		band.set_meta("bookmark_loop_id", segment.id)
		menu._tips[target] = menu.I18n.t("Enable A-B loop") + " · " + _range(segment)
		targets[target] = {"kind": "loop_range", "id": segment.id, "range": segment.duplicate(true)}

func _draw_list() -> void:
	# Both collections retain their identity and position throughout editing.
	var modern: bool = menu.cards.on()
	var panel = menu._quad(PANEL_SIZE, Vector3(0, 0.565, 0.001), menu.PANEL, 10)
	if modern: panel.material_override.set_shader_parameter("corner_radius", 0.045)
	menu.add_child(panel); menu._decorations.append(panel)
	# A press between the buttons, or on one that is out for the moment, is no press on the film behind.
	menu._block_rays(panel, PANEL_SIZE)
	if picker.is_empty() and subset.is_empty() and not _points().is_empty():
		for option in [[TAB_BOOKMARKS, "Bookmarks", -0.44, false], [TAB_POINTS, "Chapters", -0.285, true]]:
			menu._button(option[0], menu.I18n.t(option[1]), Vector2(option[2], 0.8), Vector2(0.145, 0.05))
			menu.set_label_size(menu._buttons.back().node.get_child(0), 17)
			menu._buttons.back().base_color = menu.SELECTED if _listing_points() == option[3] else menu.TILE
			targets[option[0]] = {"kind": "listing", "listing": "points" if option[3] else "bookmarks"}
		menu.cards.segments(2, 0.32, -0.36)
	else:
		var marker_heading = _heading("Bookmarks", -0.36, -0.505 if subset.is_empty() else -0.46)
		if not picker.is_empty(): marker_heading.modulate = menu.ACCENT
	_heading("Loop segments", 0.12, -0.105)
	menu._glyph(NEW_LOOP, "plus", Vector2(0.43, 0.8), 0.055, editing.is_empty() and menu._state.get("bookmark_seekable", false) and menu._state.get("bookmarks", []).size() >= 2, menu.I18n.t("New loop segment"))
	menu._glyph(CLOSE, "close", Vector2(0.52, 0.8), 0.055, true, menu.I18n.t("Close"))
	if not modern: menu._decoration(Vector2(0.001, 0.39), Vector2(-0.145, 0.57), Color(menu.MUTED, 0.25))
	_draw_markers()
	_draw_loops()
	_draw_seek_options()
	if menu._state.get("bookmark_undo", false):
		if editing.is_empty(): menu._label(menu.I18n.t("Deleted"), Vector3(0.22, 0.379, 0.01), 14).modulate = menu.MUTED
		menu._button(PANEL_UNDO, menu.I18n.t("Undo"), Vector2(0.455, 0.379), Vector2(0.19, 0.044))
		menu.set_label_size(menu._buttons.back().node.get_child(0), 15)

func _heading(text: String, x: float, modern_x: float) -> Label3D:
	var modern: bool = menu.cards.on()
	var label: Label3D = menu._label(menu.I18n.t(text), Vector3(modern_x if modern else x, 0.8, 0.01), 20)
	if modern:
		label.font = menu.ui_bold_font()
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	return label

func _draw_markers() -> void:
	var modern: bool = menu.cards.on()
	menu.cards.open(-0.53, -0.16, 0.066)
	var entries := _entries()
	offset = clampi(offset, 0, maxi(0, entries.size() - ROWS))
	if not subset.is_empty():
		menu._glyph(ALL_MARKERS, "previous" if modern else "back", Vector2(-0.51, 0.8), 0.045, true, menu.I18n.t("All bookmarks"))
	if entries.is_empty(): menu._label(menu.I18n.t("No bookmarks"), Vector3(-0.35, 0.6, 0.01), 16).modulate = menu.MUTED
	if _listing_points():
		# Source points are read-only: one wide row each, time then name, no delete.
		var current := str(Points.at(entries, int(menu._state.get("position_ms", 0))).get("id", ""))
		for row in mini(ROWS, entries.size() - offset):
			var item: Dictionary = entries[offset + row]
			var caption: String = menu._time(int(item.position_ms)) + ("  " + str(item.title) if not str(item.title).is_empty() else "")
			if modern: menu.cards.button(ROW + row, menu._fit_title(caption, "", 0.31, 16), 0.7 - row * 0.066, menu._state.get("bookmark_seekable", false))
			else: menu._button(ROW + row, menu._fit_title(caption, "", 0.31, 16), Vector2(-0.335, 0.7 - row * 0.066), Vector2(0.33, 0.058), menu._state.get("bookmark_seekable", false))
			menu.set_label_size(menu._buttons.back().node.get_child(0), 16)
			if item.id == current: menu._buttons.back().base_color = menu.SELECTED
			menu._tips[ROW + row] = caption
			targets[ROW + row] = {"kind": "seek", "id": item.id, "column": "markers"}
		menu.cards.close()
		_draw_paging("markers", entries.size(), offset, ROWS)
		return
	for row in mini(ROWS, entries.size() - offset):
		var item: Dictionary = entries[offset + row]
		var y := 0.7 - row * 0.066
		var enabled: bool = menu._state.get("bookmark_seekable", false) and int(item.position_ms) < int(menu._state.get("duration_ms", 0))
		if not picker.is_empty(): enabled = _can_pick(item, picker)
		if modern: menu.cards.button(ROW + row, menu._time(int(item.position_ms)), y, enabled, NAN, -0.53, -0.232)
		else: menu._button(ROW + row, menu._time(int(item.position_ms)), Vector2(-0.365, y), Vector2(0.265, 0.058), enabled)
		menu.set_label_size(menu._buttons.back().node.get_child(0), 17)
		# Keep both chosen endpoints visible, even when A is unavailable as a B candidate.
		if not editing.is_empty() and item.id in [editing.a, editing.b]:
			menu._buttons.back().base_color = menu.SELECTED
			menu._buttons.back()["fixed_current"] = true
		if not picker.is_empty() and not enabled:
			menu._buttons.back()["hover_disabled"] = true
			menu._tips[ROW + row] = menu.I18n.t(_pick_error(item, picker))
		targets[ROW + row] = {"kind": "seek" if picker.is_empty() else "pick", "id": item.id, "column": "markers", "end": picker}
		var count: int = _starts(str(item.id)).size() + _ends(str(item.id)).size()
		var deletion: String = menu.I18n.t("Delete bookmark") if count == 0 else menu.I18n.t("Delete bookmark and %d loops") % count
		if modern: menu.cards.plate(y, NAN, -0.232, -0.16)
		menu._glyph(DELETE_ROW + row, "trash", Vector2(-0.196 if modern else -0.2, y), 0.058 if modern else 0.05, editing.is_empty(), deletion)
		menu.cards.lift(menu._buttons.back())
		targets[DELETE_ROW + row] = {"kind": "delete", "id": item.id, "column": "markers"}
	menu.cards.close()
	_draw_paging("markers", entries.size(), offset, ROWS)

func _draw_loops() -> void:
	var entries := _entries("loops")
	var rows := _rows("loops")
	loop_offset = clampi(loop_offset, 0, maxi(0, entries.size() - rows))
	if entries.is_empty() and editing.is_empty(): menu._label(menu.I18n.t("No loop segments"), Vector3(0.17, 0.6, 0.01), 17).modulate = menu.MUTED
	menu.cards.open(LOOPS.x, LOOPS.y, 0.066)
	var tall := 0.05 if menu.cards.on() else 0.058
	# One size for the whole list, from the longest time it can show.
	var type_size := 19
	while type_size > 13 and menu.text_width("A " + _fine(int(menu._state.get("duration_ms", 0))), type_size) > TIME_WIDTH - 0.014: type_size -= 1
	for row in mini(rows, entries.size() - loop_offset):
		var first: int = menu._buttons.size()
		var item: Dictionary = _loop(str(entries[loop_offset + row].id))
		var y := 0.7 - row * 0.066
		var enabled: bool = menu._state.get("bookmark_seekable", false) and int(item.b_ms) < int(menu._state.get("duration_ms", 0))
		var capture_state: Dictionary = menu._state.get("capture", {})
		var exports: Dictionary = capture_state.get("loop_exports", {})
		var exporting: bool = exports.has(item.id)
		var x := LOOPS.x + 0.004
		for end: String in ["a", "b"]:
			var at_start := end == "a"
			var times: float = x + STEP_WIDTH + TIME_WIDTH * 0.5
			for side in 2:
				_step_button(LOOP_NUDGE + row * 4 + (0 if at_start else 2) + side, {"loop": item.id, "end": end, "step": -1 if side == 0 else 1, "column": "loops"},
					Vector2(times + (TIME_WIDTH + STEP_WIDTH) * (side - 0.5), y), Vector2(STEP_WIDTH - 0.002, tall), enabled and editing.is_empty() and not exporting)
				# The three read as one control: − time +.
				menu._buttons.back().node.material_override.set_shader_parameter("round_right" if side == 0 else "round_left", false)
			_endpoint(LOOP_ROW + row if at_start else LOOP_END + row, end.to_upper() + " " + _fine(int(item[end + "_ms"])), Vector2(times, y), Vector2(TIME_WIDTH, tall), item, at_start, enabled)
			menu.set_label_size(menu._buttons.back().node.get_child(0), type_size)
			menu._buttons.back()["caption_grown"] = true
			menu._buttons.back().node.material_override.set_shader_parameter("corner_radius", 0.0)
			x += STEP_WIDTH * 2 + TIME_WIDTH + 0.012
		menu._glyph(LOOP_EDIT + row, "edit", Vector2(0.415, y), 0.05, editing.is_empty() and not exporting, menu.I18n.t("Edit"))
		if editing.get("id", "") == item.id: menu._buttons.back().base_color = menu.SELECTED
		targets[LOOP_EDIT + row] = {"kind": "edit", "item": item.duplicate(true), "column": "loops"}
		menu._glyph(LOOP_DELETE + row, "trash", Vector2(0.47, y), 0.05, editing.is_empty() and not exporting, menu.I18n.t("Delete loop segment"))
		targets[LOOP_DELETE + row] = {"kind": "loop_delete", "id": item.id, "column": "loops"}
		if exporting:
			menu._button(LOOP_EXPORT + row, str(exports[item.id]) + "%", Vector2(0.525, y), Vector2.ONE * 0.05, false)
			menu.set_label_size(menu._buttons.back().node.get_child(0), 12)
			menu._buttons.back().node.get_child(0).modulate = menu.ACCENT
		else:
			menu._glyph(LOOP_EXPORT + row, "film_cut", Vector2(0.525, y), 0.05, enabled and editing.is_empty() and capture_state.get("loop_available", false) and not capture_state.get("clip_busy", false), menu.I18n.t("Save loop clip") + " · " + _range(item))
		targets[LOOP_EXPORT + row] = {"kind": "loop_export", "id": item.id, "column": "loops"}
		if menu.cards.on():
			menu.cards.plate(y)
			for button in menu._buttons.slice(first): menu.cards.lift(button)
	menu.cards.close()
	_draw_paging("loops", entries.size(), loop_offset, rows)
	if not editing.is_empty(): _draw_editor()

func _draw_paging(column: String, count: int, current: int, rows: int) -> void:
	if count <= rows: return
	var is_loop := column == "loops"
	for option in [[LOOP_UP if is_loop else UP, -1], [LOOP_DOWN if is_loop else DOWN, 1]]:
		var target: int = option[0]
		var centre := Vector2(0.285 if option[1] == -1 else 0.345, 0.8) if is_loop else Vector2(-0.46 if option[1] == -1 else -0.24, 0.367)
		menu._button(target, "↑" if option[1] == -1 else "↓", centre, Vector2.ONE * 0.05, current > 0 if option[1] == -1 else current + rows < count)
		targets[target] = {"kind": "page", "column": column, "step": option[1] * rows}

## A − or + of an end: a tenth of a second for a press, half seconds while held.
func _step_button(target: int, item: Dictionary, centre: Vector2, size: Vector2, usable: bool) -> void:
	var back := int(item.step) < 0
	menu._button(target, "−" if back else "+", centre, size, usable and _nudged(item, int(item.step) * NUDGE_MS) != int(_ends_of(item)[item.end]))
	menu.set_label_size(menu._buttons.back().node.get_child(0), 22)
	menu._tips[target] = str(item.end).to_upper() + " · " + menu.I18n.t("0.1 s earlier, hold to go faster" if back else "0.1 s later, hold to go faster")
	targets[target] = {"kind": "nudge"}.merged(item)

func _draw_editor() -> void:
	var can_save := _valid_draft()
	if picker.is_empty():
		menu._label(menu.I18n.t("New loop segment" if str(editing.id).is_empty() else "Edit"), Vector3(0.165, 0.49, 0.01), 15).modulate = menu.MUTED
	else:
		var hint = menu._label("← " + menu.I18n.t("Choose start bookmark" if picker == "a" else "Choose end bookmark"), Vector3(-0.115, 0.49, 0.01), 15)
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		hint.modulate = menu.ACCENT
	for option in [[EDIT_A, "a", -0.015], [EDIT_B, "b", 0.205]]:
		var endpoint: String = option[1]
		var marker := _draft_end(endpoint)
		var caption: String = endpoint.to_upper() + "  " + ("—" if marker.is_empty() else _fine(int(marker.position_ms)))
		menu._button(option[0], caption, Vector2(option[2], 0.445), Vector2(0.205, 0.05))
		menu.set_label_size(menu._buttons.back().node.get_child(0), 17)
		menu._buttons.back().base_color = menu.SELECTED if picker == endpoint or not marker.is_empty() else menu.TILE
		menu._tips[option[0]] = menu.I18n.t("Choose start bookmark" if endpoint == "a" else "Choose end bookmark")
		targets[option[0]] = {"kind": "endpoint", "end": endpoint}
		for side in 2:
			var step := -1 if side == 0 else 1
			_step_button(NUDGE + (0 if endpoint == "a" else 2) + side, {"end": endpoint, "step": step},
				Vector2(option[2] + step * 0.0525, 0.392), Vector2(0.1, 0.044), not marker.is_empty() and menu._state.get("bookmark_seekable", false))
	var save_tip := "Save"
	if not can_save:
		var a := _draft_end("a"); var b := _draft_end("b")
		if a.is_empty(): save_tip = "Choose start bookmark"
		elif b.is_empty(): save_tip = "Choose end bookmark"
		else:
			save_tip = _pick_error(a, "a")
			if save_tip.is_empty(): save_tip = _pick_error(b, "b")
	menu._round(SAVE, "check", Vector2(0.35, 0.445), 0.05, can_save, can_save, menu.I18n.t(save_tip))
	menu._buttons.back()["hover_disabled"] = true
	menu._glyph(CANCEL_EDIT, "close", Vector2(0.425, 0.445), 0.05, true, menu.I18n.t("Cancel"))
	# Snapshot the draft to prevent a held trigger saving a subsequently changed pair.
	targets[SAVE] = {"kind": "save", "draft": editing.duplicate(true)}

func _draw_seek_options() -> void:
	var y := 0.33 if menu.cards.on() else 0.315
	var caption: Label3D = menu._label(menu.I18n.t("Video time positioning"), Vector3(-0.505 if menu.cards.on() else -0.355, y, 0.01), menu.TEXT_BODY if menu.cards.on() else 13)
	if menu.cards.on():
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		caption.text = ""; menu.cards.put(caption, menu.I18n.t("Video time positioning"), 0.34)
	else: caption.modulate = menu.MUTED
	var choice := SeekPolicy.bookmark_override(menu._state.get("bookmark_seek_mode", SeekPolicy.GLOBAL))
	for option in [[MODE_GLOBAL, SeekPolicy.GLOBAL, "Follow global", -0.07, 0.22],
		[MODE_SPEED, SeekPolicy.SPEED, "Speed", 0.135, 0.16], [MODE_EXACT, SeekPolicy.EXACT, "Precise", 0.315, 0.16]]:
		var target: int = option[0]
		menu._button(target, menu.I18n.t(option[2]), Vector2(option[3], y), Vector2(option[4], 0.048))
		menu.set_label_size(menu._buttons.back().node.get_child(0), 13)
		menu._buttons.back().base_color = menu.SELECTED if choice == option[1] else menu.TILE
		targets[target] = {"kind": "seek_mode", "mode": option[1]}
		menu._tips[target] = menu.I18n.t("Follow global setting") + " · " + menu.I18n.t(SeekPolicy.caption(menu._state.get("seek_mode", SeekPolicy.SPEED))) \
			if option[1] == SeekPolicy.GLOBAL else menu.I18n.t("Faster jumps, less precise" if option[1] == SeekPolicy.SPEED else "Accurate jumps, may take longer")
	menu.cards.segments(3, 0.60, 0.17)

func _belongs(target: int) -> bool:
	return target in [ADD, LIST, CLOSE, NEW_LOOP, ALL_MARKERS, CANCEL_EDIT, PANEL_UNDO] or targets.has(target)

func press(hand: String, hit: Dictionary) -> bool:
	if not capture.is_empty(): return true
	var target := int(hit.get("target", -1))
	if not _belongs(target): return false
	if not hit.get("enabled", false): return true
	capture = {"hand": hand, "target": target, "scope": scope, "item": targets.get(target, {}).duplicate(true),
		"start": menu.control_point(hit), "plane": menu.control_plane(target), "offset": loop_offset if targets.get(target, {}).get("column") == "loops" else offset, "moved": false}
	if capture.item.get("kind") == "nudge":
		capture["next_ms"] = Time.get_ticks_msec() + NUDGE_DELAY_MS
		_nudge(capture.item, NUDGE_MS)
	return true

func update(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if tracked:
		var hovered: int = int(menu._hover.get(hand, -1))
		if targets.get(hovered, {}).has("column"): scroll_column = targets[hovered].column
	if capture.is_empty() or capture.hand != hand: return
	if not tracked or not menu.visible or capture.scope != _scope():
		_drop_capture(); return
	if capture.item.get("kind") == "nudge":
		# Off the button the repeat waits, like the − and + of the screen sliders.
		var now := Time.get_ticks_msec()
		if now >= int(capture.next_ms) and int(menu.ray_hit(origin, direction).get("target", -1)) == int(capture.target):
			capture.next_ms = now + NUDGE_REPEAT_MS
			_nudge(capture.item, NUDGE_HELD_MS)
		return
	var point: Variant = menu.project_pointer(origin, direction, capture.plane)
	if point == null: capture.clear(); return
	var delta: Vector2 = Vector2(point.x - capture.start.x, point.y - capture.start.y)
	if delta.length() > 0.018: capture.moved = true
	if capture.moved and capture.item.has("column") and capture.item.get("kind") != "page":
		var column: String = capture.item.column
		var next := clampi(int(capture.offset) + roundi(delta.y / 0.066), 0, maxi(0, _entries(column).size() - _rows(column)))
		if next != (loop_offset if column == "loops" else offset):
			if column == "loops": loop_offset = next
			else: offset = next
			menu.refresh()

func cancel() -> void:
	_drop_capture()

func release(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if capture.is_empty() or capture.hand != hand: return
	if capture.item.get("kind") == "nudge": _drop_capture(); return
	var pressed := capture.duplicate(true)
	capture.clear()
	if not tracked or not menu.visible or pressed.scope != _scope() or pressed.moved: return
	var hit: Dictionary = menu.ray_hit(origin, direction)
	if not hit.get("enabled", false): return
	if int(hit.get("target", -1)) != int(pressed.target) or targets.get(pressed.target, {}) != pressed.item: return
	var point: Vector3 = menu.control_point(hit)
	if Vector2(point.x - pressed.start.x, point.y - pressed.start.y).length() > 0.018: return
	_activate(int(pressed.target), pressed.item, str(pressed.scope))

func _activate(target: int, item: Dictionary, media_scope: String) -> void:
	if target == ADD:
		if menu._state.get("bookmark_ready", false): menu.bookmark_requested.emit("add", "", media_scope)
	elif target == PANEL_UNDO:
		menu.bookmark_requested.emit("undo", "", media_scope); menu.refresh()
	elif target == LIST:
		var show_list := not opened
		reset(); opened = show_list; _close_other_popups()
		if opened: _restore_draft()
		menu.refresh()
	elif target == CLOSE:
		reset(); menu.refresh()
	elif target == ALL_MARKERS:
		subset.clear(); offset = 0; menu.refresh()
	elif target == NEW_LOOP:
		editing = {"id": "", "a": "", "b": ""}; picker = "a"; subset.clear(); scroll_column = "markers"; menu.refresh()
	elif target == CANCEL_EDIT:
		picker = ""; editing.clear(); menu.refresh()
	elif item.get("kind") == "page":
		if item.column == "loops": loop_offset += int(item.step)
		else: offset += int(item.step)
		menu.refresh()
	elif item.get("kind") == "listing":
		listing = str(item.listing); offset = 0; scroll_column = "markers"; menu.refresh()
	elif item.get("kind") == "seek_mode":
		menu.bookmark_mode_requested.emit(str(item.mode), media_scope); menu.refresh()
	elif item.get("kind") == "delete":
		menu.bookmark_requested.emit("delete", str(item.id), media_scope); menu.refresh()
	elif item.get("kind") in ["loop_start", "loop_end", "loop_delete", "loop_export"]:
		_loop_action(str(item.kind).trim_prefix("loop_"), item, media_scope); menu.refresh()
	elif item.get("kind") == "loop_range":
		_loop_action("start", {"id": item.id}, media_scope); menu.refresh()
	elif item.get("kind") == "edit":
		editing = {"id": item.item.id, "a": item.item.a, "b": item.item.b}; picker = "b"; subset.clear(); scroll_column = "markers"
		_show_loop(str(editing.id), _rows("loops"))
		menu.refresh()
	elif item.get("kind") == "endpoint":
		picker = str(item.end); scroll_column = "markers"; menu.refresh()
	elif item.get("kind") == "pick":
		_pick_marker(str(item.id), str(item.end))
	elif item.get("kind") == "save" and _valid_draft():
		var draft: Dictionary = item.draft
		_loop_action("save", draft, media_scope); menu.refresh()
		# Keep the editor open if the controller rejects a stale or conflicting draft.
		var entries := _entries("loops")
		for index in entries.size():
			var segment: Dictionary = entries[index]
			if _holds(segment, draft):
				picker = ""; editing.clear()
				loop_offset = clampi(loop_offset, index - ROWS + 1, index)
				menu.refresh(); break
	elif item.get("kind") == "seek":
		menu.bookmark_requested.emit("seek", str(item.id), media_scope)
	elif item.get("kind") == "group":
		if not picker.is_empty():
			if item.ids.size() == 1: _pick_marker(str(item.ids[0]), picker)
			else:
				# Disambiguate the group in the same editor; keep the selected endpoint.
				subset = item.ids.duplicate(); offset = 0; scroll_column = "markers"
				opened = true; _close_other_popups(); menu.refresh()
			return
		if item.ids.size() == 1 and item.starts.size() == 1 and item.ends.is_empty():
			_loop_action("start", {"id": item.starts[0].id}, media_scope); menu.refresh()
		elif item.ids.size() == 1 and item.starts.is_empty() and not item.ends.is_empty():
			_loop_action("end", {"marker": item.ids[0]}, media_scope); menu.refresh()
		elif item.ids.size() == 1 and item.starts.is_empty() and item.ends.is_empty(): menu.bookmark_requested.emit("seek", str(item.ids[0]), media_scope)
		else:
			reset(); opened = true; subset = item.ids.duplicate()
			var related: Array = item.starts + item.ends
			var entries := _entries("loops")
			for index in entries.size():
				if related.any(func(segment): return segment.id == entries[index].id): loop_offset = index; break
			_close_other_popups(); menu.refresh()

## A saved loop has the draft's ends. A moved end is known by its time: it may have got its own bookmark.
func _holds(segment: Dictionary, draft: Dictionary) -> bool:
	if not str(draft.id).is_empty() and segment.id != draft.id: return false
	for end in ["a", "b"]:
		if draft.has(end + "_ms"):
			if int(segment[end + "_ms"]) != int(draft[end + "_ms"]): return false
		elif segment[end] != draft[end]: return false
	return true

func _pick_marker(marker_id: String, endpoint: String) -> void:
	if editing.is_empty() or endpoint not in ["a", "b"]: return
	var marker := _marker(marker_id)
	if marker.is_empty() or not _can_pick(marker, endpoint): return
	editing[endpoint] = marker_id
	editing.erase(endpoint + "_ms")
	if endpoint == "a" and str(editing.b).is_empty(): picker = "b"
	# A timeline choice may be outside the currently visible page or group.
	if not subset.is_empty() and marker_id not in subset: subset.clear()
	var entries := _markers()
	for index in entries.size():
		if entries[index].id == marker_id:
			offset = clampi(offset, index - ROWS + 1, index); break
	menu.refresh()

## One step back, for the modern layout: out of choosing an end, out of the editor, out of a group of
## bookmarks. False when only the panel itself is left to close.
func back() -> bool:
	if not picker.is_empty() and not str(editing.get("a", "")).is_empty() and not str(editing.get("b", "")).is_empty(): picker = ""
	elif not editing.is_empty(): picker = ""; editing.clear()
	elif not subset.is_empty(): subset.clear(); offset = 0
	else: return false
	return true

func _close_other_popups() -> void:
	if menu.editing_picture():
		menu._finish_adjustment()
		menu._adjustment = ""
		menu.section = 0
	menu.choices.reset()
	menu._subtitle_open = false; menu._mode_open = false; menu._volume_open = false
	menu._close_depth_slider()
	menu._pip_open = false
	menu._audio_open = false; menu._danmaku_open = false
	menu.disc_titles.reset()

func stick_scroll(y: float, delta: float) -> void:
	if not opened or not capture.is_empty() or not is_finite(y) or absf(y) < 0.3: return
	scroll -= y * delta * 8
	if absf(scroll) >= 1:
		if scroll_column == "loops": loop_offset += int(scroll)
		else: offset += int(scroll)
		scroll -= int(scroll); menu.refresh()

## The length places the marks along the bar, and nothing else that is drawn once. A stream without a
## declared length (a live cast) grows all the time and would redraw the whole bar every second.
func _marked_duration() -> int:
	if not opened and ["bookmarks", "bookmark_loops", "timeline_points"].all(func(name): return menu._state.get(name, []).is_empty()): return 0
	return int(menu._state.get("duration_ms", 0))

func key() -> Array:
	return [menu._state.get("bookmark_scope", ""), menu._state.get("bookmark_revision", 0),
		menu._state.get("bookmark_undo", false), menu._state.get("bookmark_ready", false),
		menu._state.get("bookmark_seekable", false), _marked_duration(),
		menu._state.get("seek_mode", SeekPolicy.SPEED), menu._state.get("bookmark_seek_mode", SeekPolicy.GLOBAL),
		menu._state.get("bookmark_loop", {}), menu._state.get("bookmark_loop_active", false),
		menu._state.get("capture", {}).get("loop_available", false), menu._state.get("capture", {}).get("clip_busy", false), menu._state.get("capture", {}).get("loop_exports", {}),
		Time.get_ticks_msec() < notice_until, menu._state.get("timeline_points", []).size(),
		str(Points.at(_points(), int(menu._state.get("position_ms", 0))).get("id", "")) if opened else ""]
