extends RefCounted
## Rows of the panels (playback settings, picture, danmaku, photo options). They read like the settings
## pages: a card, the title on the left, and every control ending at one line on the right. The classic
## layout draws its playback, subtitle, picture and photo settings this way (_card_pages) in its own
## finish; its other panels never open a card.
const UiTheme := preload("res://scripts/ui_theme.gd")
const Choices := preload("res://scripts/choice_fields.gd")
const SEAM := 0.004
const PAD := 0.028
const RADIUS := 0.024
const GAP := 0.018 # between two cards
const REACH := 0.066 # two degrees at a panel's distance: the least a ray has to find
const RESET := 0.036 # reset column: its centre, from the card's right edge
var menu: Node3D
var left := -0.51
var right := 0.51
var pitch := 0.085
var named: Label3D # title of the row drawn last
var edge := 0.0 # left edge of the control drawn last
var _card: Array[Dictionary] = [] # plates of the open card

func _init(owner: Node3D) -> void: menu = owner

func on() -> bool: return menu._modern_finish() or menu._card_pages()

## The panel the cards stand on.
func frame(size: Vector2, centre: Vector2) -> void:
	var panel: MeshInstance3D = menu._quad(size, Vector3(centre.x, centre.y, 0.001), Color(menu.PANEL, 0.96), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.045)
	menu.add_child(panel); menu._decorations.append(panel); menu._block_rays(panel, size)

## A panel's head: its name on the left, after the way back when it is a second page, and close on the right.
func header(text: String, y: float, close_target: int, back: int = 0) -> void:
	var x := left + 0.014
	if back != 0:
		menu._glyph(back, "previous", Vector2(left + 0.04, y), 0.058, true, menu.I18n.t("Back"))
		menu._buttons.back().base_color = menu.TILE
		x = left + 0.095
	var name: Label3D = menu._label(menu._fit_title(text, "", right - 0.09 - x, menu.TEXT_TITLE), Vector3(x, y, 0.004), menu.TEXT_TITLE)
	name.font = menu.ui_bold_font(); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if close_target != 0: menu._glyph(close_target, "close", Vector2(right - 0.04, y), 0.055, true, menu.I18n.t("Close"))

## Starts a card between [from] and [to]; rows added until close() belong to it.
func open(from: float = -0.51, to: float = 0.51, row_pitch: float = 0.085) -> void:
	left = from; right = to; pitch = row_pitch
	_card.clear()

## Rounds the outer corners of the card once its rows are known.
func close() -> void:
	if _card.is_empty(): return
	var top := -INF; var bottom := INF; var first := INF; var last := -INF
	for plate in _card:
		top = maxf(top, plate.rect.end.y); bottom = minf(bottom, plate.rect.position.y)
		first = minf(first, plate.rect.position.x); last = maxf(last, plate.rect.end.x)
	for plate in _card:
		var surface: ShaderMaterial = plate.node.material_override
		surface.set_shader_parameter("corner_radius", RADIUS)
		surface.set_shader_parameter("round_top", plate.rect.end.y > top - 0.002)
		surface.set_shader_parameter("round_bottom", plate.rect.position.y < bottom + 0.002)
		surface.set_shader_parameter("round_left", plate.rect.position.x < first + 0.002)
		surface.set_shader_parameter("round_right", plate.rect.end.x > last - 0.002)
	_card.clear()

static func card_color(menu: Node3D) -> Color: return menu._card_tone()

## Lays rows out downwards from [y], the middle of the first line. A row is [draw, columns, height]:
## rows marked 2 or 3 share a line with the ones next to them, so a panel stays low; a row left alone
## takes the whole line. [height] is left out by rows of the usual pitch. [draw] gets the line's height
## on the panel. Returns the middle of the next line.
func flow(rows: Array, y: float) -> float:
	var from := left; var to := right; var usual := pitch
	y += usual * 0.5
	for line: Array in _lines(rows):
		var width := (to - from + SEAM) / line.size()
		if line[0].size() > 2: pitch = line[0][2]
		var names: Array[Label3D] = []
		for column in line.size():
			left = from + width * column; right = left + width - SEAM
			named = null
			line[column][0].call(y - pitch * 0.5)
			if named != null: names.append(named)
		_even(names)
		left = from; right = to
		y -= pitch
		pitch = usual
	return y - usual * 0.5

## Names sharing a line are set in one size, the smallest any of them needs.
static func _even(names: Array[Label3D]) -> void:
	if names.size() < 2: return
	var least: int = names[0].font_size
	for label in names: least = mini(least, label.font_size)
	for label in names: label.font_size = least

## The fill of a control on a card.
func fill() -> Color: return menu._card_fill() if on() else menu.TILE

## What cannot be changed for now looks the same on every row: the name in quiet ink with a lock after it.
func lock(name: Label3D, holder: Dictionary = {}) -> void:
	name.modulate = menu.MUTED
	if is_instance_valid(holder.get("lock_icon")): return
	var width: float = name.font.get_string_size(name.text, HORIZONTAL_ALIGNMENT_LEFT, -1, name.font_size).x * name.pixel_size
	holder["lock_icon"] = menu._icon("lock", name.position + Vector3(width + 0.030, 0, 0.002), 0.028, menu.MUTED, name.get_parent())

static func lines(rows: Array) -> int: return _lines(rows).size()

## The pitch that lets [rows] fit into [room], at most [most].
static func fit_pitch(rows: Array, room: float, most: float) -> float:
	var count := 0
	for line: Array in _lines(rows):
		if line[0].size() > 2: room -= line[0][2]
		else: count += 1
	return minf(most, room / maxi(1, count))

static func _lines(rows: Array) -> Array:
	var result := []
	for row: Array in rows:
		var last: Array = result.back() if not result.is_empty() else []
		if last.is_empty() or row[1] == 1 or last[0][1] != row[1] or last.size() >= row[1]: result.append([row])
		else: last.append(row)
	return result

func _span(from: float, to: float) -> Vector2: return Vector2(left if is_nan(from) else from, right if is_nan(to) else to)

## The surface under a row that only holds a control.
func plate(y: float, height: float = NAN, from: float = NAN, to: float = NAN) -> MeshInstance3D:
	var span := _span(from, to)
	var tall := (pitch if is_nan(height) else height) - SEAM
	var node: MeshInstance3D = menu._decoration(Vector2(span.y - span.x, tall), Vector2((span.x + span.y) * 0.5, y), card_color(menu))
	node.position.z = 0.002
	node.material_override.render_priority = 11
	node.sorting_offset = -1.0 # under the controls of the same priority, or it covers their hover
	node.set_meta("card_row", true)
	_card.append({"node": node, "rect": Rect2(span.x, y - tall * 0.5, span.y - span.x, tall)})
	return node

## A row that is itself the control: it takes the ray over its whole surface.
func button(target: int, title: String, y: float, enabled: bool = true, height: float = NAN, from: float = NAN, to: float = NAN) -> Dictionary:
	var span := _span(from, to)
	var tall := (pitch if is_nan(height) else height) - SEAM
	menu._button(target, title, Vector2((span.x + span.y) * 0.5, y), Vector2(span.y - span.x, tall), enabled)
	var row: Dictionary = menu._buttons.back()
	menu._style_face(row.node, menu.Finish.FIELD)
	row.base_color = card_color(menu)
	row["card_row"] = true
	row.node.material_override.set_shader_parameter("surface_color", row.base_color)
	var caption: Label3D = row.node.get_child(0)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	caption.position.x = (span.x - span.y) * 0.5 + PAD
	_card.append({"node": row.node, "rect": row.rect})
	return row

func title(text: String, y: float, room: float = 0.5, from: float = NAN) -> Label3D:
	var label: Label3D = menu._label("", Vector3((left if is_nan(from) else from) + PAD, y, 0.004), menu.TEXT_BODY)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	put(label, text, room)
	named = label
	return label

## Writes a row's name as large as fits beside its control, a little smaller than usual on a crowded
## line; it is cut only after that.
const SQUEEZE := 0.84
func put(label: Label3D, text: String, room: float) -> void:
	var width: float = menu.text_width(text, menu.TEXT_BODY)
	var scale := maxf(SQUEEZE, minf(1.0, room / maxf(0.001, width)))
	for step: float in menu.CAPTION_STEPS:
		if width * step > room: continue
		scale = step
		break
	label.font_size = roundi(label.font_size * scale)
	label.text = menu._fit_title(text, "", room / minf(scale, 1.0), menu.TEXT_BODY)

func _put_row(row: Dictionary, text: String, room: float) -> void:
	var label: Label3D = row.node.get_child(0)
	put(label, text, room)
	if label.text != text: row["whole_caption"] = text
	row["caption_grown"] = true

## A caption over a card, naming what its rows have in common.
func caption(text: String, y: float) -> void:
	var label: Label3D = menu._label(text, Vector3(left + PAD, y, 0.004), menu.TEXT_AUX)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.modulate = menu.MUTED

## Draws a button that stands on a row above the row's own surface.
func lift(button: Dictionary) -> void:
	if not on(): return
	button.node.material_override.render_priority = 13
	for child in button.node.get_children():
		if child is Label3D: child.render_priority = 16; child.outline_render_priority = 15
		elif child is MeshInstance3D and child.material_override: child.material_override.render_priority = 15

## The surface a row goes back to after a state colour.
func rest(row: Dictionary) -> Color:
	if row.has("card_row"): return card_color(menu)
	return Color(menu.TILE, 0.0) if row.has("segment") and menu._modern_finish() else row.get("fill", menu.TILE)

## The whole row switches between [on_target] and [off_target].
func toggle(on_target: int, off_target: int, text: String, value: bool, y: float, enabled: bool = true, icon: String = "", from: float = NAN, to: float = NAN) -> Dictionary:
	var span := _span(from, to)
	var room := span.y - span.x - PAD * 2.0 - Choices.SWITCH_SIZE.x - 0.02 - (0.05 if not icon.is_empty() else 0.0)
	var row := button(off_target if value else on_target, "", y, enabled, NAN, from, to)
	_put_row(row, text, room)
	_lead(row, icon)
	menu.choices._switch_pill(row.node, (span.y - span.x) * 0.5 - PAD - Choices.SWITCH_SIZE.x * 0.5, value, enabled)
	named = row.node.get_child(0); edge = span.y - PAD - Choices.SWITCH_SIZE.x
	return row

## Sets a captioned button's icon before its name, the two of them in the middle.
func lead_icon(button: Dictionary) -> void:
	var label: Label3D = button.node.get_child(0)
	var room: float = button.rect.size.x - 0.070
	var width: float = menu.text_width(label.text, menu.TEXT_BODY)
	menu.set_label_size(label, menu.TEXT_BODY)
	var whole := label.text
	if menu._fit_label(label, room): button["whole_caption"] = whole
	width = minf(width, room)
	var start := -(width + 0.040) * 0.5
	button.node.get_child(1).position = Vector3(start + 0.014, 0, 0.004)
	label.position = Vector3(start + 0.040 + width * 0.5, 0, 0.004)
	button["caption_grown"] = true

func _lead(row: Dictionary, icon: String) -> void:
	if icon.is_empty(): return
	var edge: float = -row.rect.size.x * 0.5
	row.node.get_child(0).position.x = edge + PAD + 0.052
	menu._icon(icon, Vector3(edge + PAD + 0.016, 0, 0.004), 0.034, menu.MUTED, row.node)
	row["fixed_ink"] = true

## A row that opens a page or does one thing: its state on the right, then the icon saying which.
func link(target: int, text: String, y: float, value: String = "", end: String = "next", enabled: bool = true, icon: String = "") -> Dictionary:
	var width := right - left
	var value_room := width * 0.5
	var shown: String = menu._fit_title(value, "", value_room, menu.TEXT_AUX)
	var free: float = width - PAD * 2.0 - (0.035 if width < 0.4 else 0.06) - (0.052 if not icon.is_empty() else 0.0)
	var room: float = free - (menu.text_width(shown, menu.TEXT_AUX) * menu.CAPTION_GROW + 0.03 if not shown.is_empty() else 0.0)
	# On a shared line the name comes first; the page it opens shows the value.
	if width < 0.6 and menu.text_width(text, menu.TEXT_BODY) > room: shown = ""; room = free
	var row := button(target, "", y, enabled)
	_put_row(row, text, room)
	_lead(row, icon)
	named = row.node.get_child(0)
	var end_x := width * 0.5 - PAD
	menu._icon(end, Vector3(end_x - (0.010 if end == "next" else 0.016), 0, 0.004), 0.034, menu.MUTED, row.node)
	row["fixed_ink"] = true
	if not shown.is_empty():
		var label: Label3D = menu._label(shown, Vector3(end_x - 0.046, 0, 0.004), menu.TEXT_AUX, row.node)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; label.modulate = menu.MUTED
		label.font_size = roundi(label.font_size * menu.CAPTION_GROW)
		row["value_label"] = label
	return row

## One setting with its choices, drawn by the same rules as a settings page: on/off is the row's
## switch, short choices stand side by side, longer ones open a list.
func setting(text: String, choice: Dictionary, y: float, icon: String = "", from: float = NAN, to: float = NAN) -> Node3D:
	var span := _span(from, to)
	var width := span.y - span.x
	var row := choice.duplicate()
	if not Choices.toggle_options(row).is_empty():
		var face := button(-1, "", y, bool(row.get("enabled", true)), NAN, from, to)
		menu.choices.toggle_row(face, row, width * 0.5 - PAD)
		var tip: String = menu.choices.toggle_tip(row)
		if not tip.is_empty(): menu._tips[face.target] = tip
		var room := width - PAD * 2.0 - Choices.SWITCH_SIZE.x - 0.02 - (0.052 if not icon.is_empty() else 0.0)
		_put_row(face, text, room)
		_lead(face, icon)
		named = face.node.get_child(0); edge = span.y - PAD - Choices.SWITCH_SIZE.x
		return face.node
	row["title"] = text
	var node := plate(y, NAN, from, to)
	var start: float = menu.choices.setting(node, row, width * 0.5 - PAD)
	edge = (span.x + span.y) * 0.5 + start
	var lead := 0.0 if icon.is_empty() else 0.052
	title(text, y, width * 0.5 + start - PAD - lead - 0.02, span.x + lead)
	if lead > 0.0: menu._icon(icon, Vector3(span.x + PAD + 0.016, y, 0.006), 0.034, menu.MUTED)
	return node

## Where a slider row puts its parts. [track] is the length of its track.
func slider(track: float = 0.36) -> Dictionary:
	var value := right - RESET - 0.036
	return {"title_x": left + PAD, "title_size": menu.TEXT_BODY, "value_x": value, "value_size": menu.TEXT_BODY,
		"left": value - 0.110 - track, "width": track, "hit": 0.04, "height": minf(0.065, pitch - SEAM), "thickness": 0.007, "knob": 0.022,
		"reset_x": right - RESET, "reset_size": 0.05, "card": true}

## Takes the ray a little around controls drawn smaller than REACH (close, back, reset, - and +), up to
## half the gap to the next control. What is drawn stays as it is.
func reach() -> void:
	var boxes: Array[Rect2] = []
	var groups: Array[Node] = [] # controls are measured against those laid out with them
	for button in menu._buttons:
		var there: bool = is_instance_valid(button.node)
		var at: Vector3 = button.node.position if there else Vector3.ZERO
		groups.append(button.node.get_parent() if there else null)
		boxes.append(Rect2(Vector2(at.x, at.y) - button.rect.size * 0.5, button.rect.size))
	for index in boxes.size():
		var own := boxes[index]
		if minf(own.size.x, own.size.y) >= REACH or groups[index] == null or menu._buttons[index].has("exact"): continue
		var add := (Vector2.ONE * REACH - own.size).max(Vector2.ZERO) * 0.5
		var wide := own.grow_individual(add.x, add.y, add.x, add.y)
		for other in boxes.size():
			if other == index or groups[other] != groups[index] or not wide.intersects(boxes[other]) or own.intersects(boxes[other]): continue
			var gap := Vector2(maxf(boxes[other].position.x - own.end.x, own.position.x - boxes[other].end.x), maxf(boxes[other].position.y - own.end.y, own.position.y - boxes[other].end.y))
			# Give way along the side the neighbour is on.
			if gap.x >= gap.y: add.x = minf(add.x, maxf(gap.x, 0.0) * 0.5)
			else: add.y = minf(add.y, maxf(gap.y, 0.0) * 0.5)
			wide = own.grow_individual(add.x, add.y, add.x, add.y)
		menu._buttons[index].rect = Rect2(menu._buttons[index].rect.position - add, own.size + add * 2.0)

## Joins the last [count] buttons, drawn side by side, into one control: a tray, and the current
## choice as the only filled one.
func segments(count: int, width: float = 0.0, centre_x: float = NAN) -> void:
	if not on() or count < 2: return
	var cells: Array = menu._buttons.slice(menu._buttons.size() - count)
	var area: Rect2 = cells[0].rect
	for cell in cells: area = area.merge(cell.rect)
	if width > 0.0:
		var middle := area.get_center().x if is_nan(centre_x) else centre_x
		area = Rect2(middle - width * 0.5, area.position.y, width, area.size.y)
	# On a card row the choices leave the row's surface showing above and below them.
	var surface_fill: Color = menu.TILE
	for plate in _card:
		if plate.rect.has_point(Vector2(plate.rect.get_center().x, area.get_center().y)):
			surface_fill = fill()
			var tall: float = minf(area.size.y, plate.rect.size.y * Choices.ROW_FILL)
			area = Rect2(area.position.x, area.get_center().y - tall * 0.5, area.size.x, tall)
			break
	var parent: Node3D = cells[0].node.get_parent()
	# The classic layout's choices are capsules of their own, like those of its settings pages.
	var gap := 0.0 if menu._modern_finish() else 0.012
	if menu._modern_finish(): menu._tray(area.grow(0.004), 12, null if parent == menu else parent, 0.002, surface_fill).set_meta("segments", count)
	var cell_width := (area.size.x + gap) / count
	for index in count:
		var cell: Dictionary = cells[index]
		var size := Vector2(cell_width - gap, area.size.y)
		var centre := Vector2(area.position.x + cell_width * index + size.x * 0.5, area.get_center().y)
		cell.node.position = Vector3(centre.x, centre.y, 0.004)
		cell.node.mesh.size = size
		cell.rect = Rect2(centre - size * 0.5, size)
		var surface: ShaderMaterial = cell.node.material_override
		surface.set_shader_parameter("surface_size", size)
		cell["segment"] = true
		cell["fill"] = surface_fill
		lift(cell)
		face(cell, cell.base_color == UiTheme.color("selected") or cell.base_color == menu.ACCENT)

## The resting look of one choice of a segmented control; also used when a value changes in place.
func face(cell: Dictionary, current: bool) -> void:
	var modern: bool = menu._modern_finish()
	cell.base_color = UiTheme.color("selected") if current else Color(cell.get("fill", menu.TILE), 0.0 if modern else 1.0)
	var surface: ShaderMaterial = cell.node.material_override
	surface.set_shader_parameter("corner_radius", cell.node.mesh.size.y * 0.5)
	menu._style_face(cell.node, menu.Finish.BUTTON if not current else menu.Finish.CURRENT_TAB if modern else menu.Finish.CURRENT_CHOICE)
	surface.set_shader_parameter("surface_color", cell.base_color)
	var label: Label3D = cell.node.get_child(0)
	cell.foreground = UiTheme.color("text")
	if cell.enabled: label.modulate = cell.foreground
	label.font = menu.ui_font()
	if modern and current: menu._embolden(label, cell.rect.size.x - 0.02)
