extends RefCounted
## Library sources as one centred capsule. At rest it shows icons. A ray resting on it, or a page
## just chosen, draws it down over the panel's empty top margin until every icon has its name.
## Icons, columns and the top edge never move, so nothing slides from under a ray.
const I18n := preload("res://scripts/i18n.gd")
const Logo := preload("res://scripts/main_logo.gd")
const Cast := preload("res://scripts/cast_panel.gd")
const Palette := preload("res://scripts/ui_theme.gd")

const REST := 0.074
const TALL := 0.112
## Between the capsule at rest and the panel under it.
const GAP := 0.018
const PAD := 0.007
const ICON := 0.040
## From the top edge, in both states.
const ICON_DROP := 0.037
const NAME_DROP := 0.080
const NAME_SIZE := 16
const MARK_WIDTH := 0.176
const MIN_PITCH := 0.088
const MAX_WIDTH := 1.46
## A pass across the capsule opens nothing; leaving it for a neighbour closes nothing.
const ENTER := 0.2
const LEAVE := 0.5
const MOVE := 0.16

## Short names, in the order of LibraryMenu.Section. The full ones stay in the tips.
const NAMES := ["Home", "Local", "SMB", "DLNA", "Cloud", "Settings", "Servers", "Web", "Tools"]
const CAST_NAME := "Cast"
const NEWS_NAME := "Updates"

var progress := 0.0
var wanted := false
var _inside := 0.0
var _outside := 0.0
var _root: Node3D
var _plate: MeshInstance3D
var _blocker := {}
var _items: Array[Dictionary] = []
var _top := 0.0

static func top(menu: Node3D) -> float:
	var board: MeshInstance3D = menu._backdrop
	return board.position.y + board.mesh.size.y * 0.5 + GAP + REST

## Nodes belong to the menu's layout; only the openness outlives a redraw.
func forget() -> void:
	_root = null; _plate = null; _blocker = {}; _items.clear()

func drawn() -> bool:
	return is_instance_valid(_root)

func rest() -> void:
	progress = 0.0; wanted = false; _inside = 0.0; _outside = 0.0

## A chosen source names itself even when the choice came before the ray had rested.
func confirm() -> void:
	wanted = true; _outside = 0.0

## The board can still change once the sources are drawn, for a form over the system keyboard.
func follow(menu: Node3D) -> void:
	if drawn(): _root.position.y = top(menu) - _top

func draw(menu: Node3D, sources: Array, news: String, receiver: bool) -> void:
	forget()
	_top = top(menu)
	_root = Node3D.new()
	menu.add_child(_root)
	menu._decorations.append(_root)
	var entries: Array[Dictionary] = []
	for source in sources:
		if source == menu.Section.TOOLBOX: entries.append({})
		var current: bool = source == menu.section
		var icon: String = menu.source_icon(source)
		entries.append({"target": menu.NAV_BASE + source, "name": NAMES[source], "icon": icon, "current": current,
			"tip": I18n.t(menu.NAV[source]) + (" · Beta" if source == menu.Section.WEB else ""),
			# Its name says everything the tip would, except that the web player is a beta.
			"named": source != menu.Section.WEB,
			"dot": source == menu.Section.LOCAL and menu.section == menu.Section.RECENT and menu._experience_browse_mode() \
				and menu.experience_seen_version < menu.Experience.GUIDE_VERSION})
	if receiver or not news.is_empty(): entries.append({})
	if receiver:
		var on := bool(menu.cast_state.get("enabled", false))
		entries.append({"target": Cast.TOGGLE, "name": CAST_NAME, "icon": "cast_solid" if on else "cast", "on": on,
			"tip": Cast.receiver_tooltip(menu.cast_state)})
	if not news.is_empty():
		entries.append({"target": menu.WHATS_NEW, "name": NEWS_NAME, "icon": "info", "dot": true,
			"tip": I18n.t("What's new in %s") % news})
	var count := entries.filter(func(entry): return not entry.is_empty()).size()
	var rules := entries.size() - count
	var spread := PAD * 2.0 + MARK_WIDTH + rules * 0.018
	var pitch := MIN_PITCH
	for entry in entries:
		if not entry.is_empty(): pitch = maxf(pitch, menu.text_width(I18n.t(entry.name), NAME_SIZE) + 0.020)
	pitch = minf(pitch, (MAX_WIDTH - spread) / count)
	var width := spread + pitch * count
	var x: float = menu._backdrop.position.x - width * 0.5
	_plate = menu._quad(Vector2(width, REST), Vector3(menu._backdrop.position.x, 0, 0.002), menu.PANEL, 10)
	menu._style_face(_plate, menu.Finish.SHELL)
	# Drawn over the panel once it is down, and its items over it.
	_plate.material_override.render_priority = 11
	_root.add_child(_plate)
	menu._block_rays(_plate, Vector2(width, REST))
	_blocker = menu._ray_blockers.back()
	x += PAD
	var logo := Logo.new(0.142)
	logo.position = Vector3(0, _top - ICON_DROP, 0.006)
	logo.align_navigation(x + 0.034, x + 0.060)
	_root.add_child(logo)
	for mark in [logo] + logo.get_children(): mark.material_override.render_priority = 13
	x += MARK_WIDTH
	for entry in entries:
		if entry.is_empty():
			var rule: MeshInstance3D = menu._quad(Vector2(0.0015, 0.032), Vector3(x + 0.009, _top - ICON_DROP, 0.004), Palette.color("divider"), 12)
			_root.add_child(rule)
			x += 0.018
			continue
		_item(menu, entry, x + pitch * 0.5, pitch)
		x += pitch
	pose(menu)

func _item(menu: Node3D, entry: Dictionary, x: float, pitch: float) -> void:
	var current: bool = entry.get("current", false)
	menu._button(entry.target, menu._fit_title(I18n.t(entry.name), "", pitch - 0.012, NAME_SIZE), Vector2(x, _top - REST * 0.5),
		Vector2(pitch, REST), true, entry.icon + ("_solid" if current else ""), false, _root)
	var button: Dictionary = menu._buttons.back()
	# The page being shown is the one solid pill of the capsule: shape, weight and fill all say it.
	button.base_color = Color(Palette.color("text"), 1.0) if current else Color(menu.TILE, 0.0)
	button.foreground = Color(menu.PANEL, 1.0) if current else menu.ACCENT if entry.get("on", false) else Palette.color("text")
	if current:
		button["hover_color"] = button.base_color.lerp(menu.ACCENT, 0.22)
		button["current_source"] = true
	button["caption_grown"] = true
	button["radius"] = REST * 0.5
	button["tip_muted"] = entry.get("named", false)
	var node: MeshInstance3D = button.node
	node.material_override.render_priority = 12
	node.material_override.set_shader_parameter("finish", menu.Finish.PLAIN)
	node.material_override.set_shader_parameter("rim", 0.0)
	node.material_override.set_shader_parameter("surface_color", button.base_color)
	var caption: Label3D = node.get_child(0)
	menu.set_label_size(caption, NAME_SIZE)
	caption.render_priority = 13
	if current: caption.font = menu.ui_bold_font()
	var glyph: MeshInstance3D = node.get_child(1)
	glyph.mesh.size = Vector2.ONE * ICON
	glyph.material_override.albedo_color = button.foreground
	glyph.material_override.render_priority = 13
	menu._tips[entry.target] = entry.tip
	var item := {"button": button, "caption": caption, "glyph": glyph, "x": x, "pitch": pitch}
	if entry.get("dot", false):
		var dot: MeshInstance3D = menu._quad(Vector2.ONE * 0.012, Vector3.ZERO, menu.ACCENT, 14)
		node.add_child(dot)
		item["dot"] = dot
	_items.append(item)

func _process_hover(menu: Node3D, delta: float) -> void:
	var over := false
	# A drag that crosses the capsule is not a look at it.
	if not menu.has_pointer_capture():
		var targets: Array = menu._hover.values()
		over = _items.any(func(item): return targets.has(item.button.target))
	if over:
		_outside = 0.0
		_inside += delta
		if _inside >= ENTER: wanted = true
	else:
		_inside = 0.0
		_outside += delta
		if _outside >= LEAVE: wanted = false

func tick(menu: Node3D, delta: float) -> void:
	if not drawn(): return
	if not menu.is_visible_in_tree():
		if progress > 0.0 or wanted: rest(); pose(menu)
		return
	_process_hover(menu, delta)
	var goal := 1.0 if wanted else 0.0
	if progress == goal: return
	progress = move_toward(progress, goal, delta / MOVE)
	pose(menu)
	menu._repainted([_root])

## Every size is a function of the openness, the hit areas with the faces they belong to.
func pose(menu: Node3D) -> void:
	var open := 1.0 - pow(1.0 - progress, 3.0)
	var height := lerpf(REST, TALL, open)
	var y := _top - height * 0.5
	var width: float = _plate.mesh.size.x
	_plate.mesh.size.y = height
	_plate.position.y = y
	_plate.material_override.set_shader_parameter("surface_size", Vector2(width, height))
	_plate.material_override.set_shader_parameter("corner_radius", REST * 0.5)
	_blocker.rect = Rect2(-Vector2(width, height) * 0.5, Vector2(width, height))
	_blocker.radius = REST * 0.5
	for item in _items:
		var button: Dictionary = item.button
		var node: MeshInstance3D = button.node
		var face := Vector2(item.pitch - 0.006, height - PAD * 2.0)
		node.position = Vector3(item.x, y, 0.004)
		node.mesh.size = face
		node.material_override.set_shader_parameter("surface_size", face)
		node.material_override.set_shader_parameter("corner_radius", lerpf(face.y * 0.5, 0.026, open))
		# The ray may rest anywhere in the column, gaps and edges included.
		button.rect = Rect2(Vector2(item.x, y) - Vector2(item.pitch, height) * 0.5, Vector2(item.pitch, height))
		item.glyph.position = Vector3(0, _top - ICON_DROP - y, 0.004)
		item.caption.position = Vector3(0, _top - NAME_DROP - y, 0.004)
		item.caption.modulate = Color(button.foreground, clampf(open * 2.0 - 1.0, 0.0, 1.0))
		item.caption.visible = open > 0.5
		if item.has("dot"): item.dot.position = item.glyph.position + Vector3(ICON * 0.5 + 0.002, ICON * 0.5 - 0.004, 0.002)
