extends RefCounted
## Library sources as one centred capsule. At rest it shows icons. A ray resting on it, or a page
## just chosen, draws it down over the panel's empty top margin until every icon has its name.
## Icons, columns and the top edge never move, so nothing slides from under a ray.
## PICO's own tab bar covers the window's top edge for that moment too and comes forward by 16 dp. At
## the menu's distance that is a thirtieth of a degree between the eyes, less than a pixel, so here
## its shadow on the panel says that it is in front.
## Its sizes are PICO's against its own 1280 dp window, on a board 2.12 m across: 64 dp high at rest and
## 88 open, 20 off the window, a source every 68. Each source is then over PICO's 56 dp for the eyes.
const I18n := preload("res://scripts/i18n.gd")
const Logo := preload("res://scripts/main_logo.gd")
const Cast := preload("res://scripts/cast_panel.gd")
const Palette := preload("res://scripts/ui_theme.gd")
const Shadow := preload("res://shaders/panel_shadow.gdshader")

const REST := 0.106
const TALL := 0.146
## Between the capsule at rest and the panel under it.
const GAP := 0.033
const PAD := 0.007
const ICON := 0.050
## From the top edge, in both states.
const ICON_DROP := 0.053
const NAME_DROP := 0.113
const NAME_SIZE := 18
const MARK_WIDTH := 0.214
## After the last source, whose name would otherwise touch the capsule's round end.
const TAIL := 0.010
const LOGO := 0.180
const RULE := 0.018
const MIN_PITCH := 0.112
## Inside the narrower board of the forms too, so that no icon moves between the two boards.
const MAX_WIDTH := 1.40
## The shadow under the open capsule: how far it reaches and how dark it is on light and dark panels.
const SHADE := 0.034
const SHADE_LIGHT := 0.30
const SHADE_DARK := 0.62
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
var _shade: MeshInstance3D
var _blocker := {}
var _items: Array[Dictionary] = []
var _top := 0.0

static func top(menu: Node3D) -> float:
	var board: MeshInstance3D = menu._backdrop
	return board.position.y + board.mesh.size.y * 0.5 + GAP + REST

## Nodes belong to the menu's layout; only the openness outlives a redraw.
func forget() -> void:
	_root = null; _plate = null; _shade = null; _blocker = {}; _items.clear()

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
	var spread := PAD * 2.0 + MARK_WIDTH + TAIL + rules * RULE
	var pitch := MIN_PITCH
	for entry in entries:
		if not entry.is_empty(): pitch = maxf(pitch, menu.text_width(I18n.t(entry.name), NAME_SIZE) + 0.020)
	pitch = minf(pitch, (MAX_WIDTH - spread) / count)
	var width := spread + pitch * count
	var x: float = menu._backdrop.position.x - width * 0.5
	# Only on the panel: over the open space between the two there is nothing to throw it on.
	_shade = menu._quad(Vector2(minf(width + SHADE * 2.0, menu._backdrop.mesh.size.x), SHADE + TALL - REST - GAP), Vector3(menu._backdrop.position.x, 0, 0.001), menu.PANEL, 10)
	var shadow := ShaderMaterial.new()
	shadow.shader = Shadow
	shadow.render_priority = 11
	shadow.set_shader_parameter("surface_size", _shade.mesh.size)
	shadow.set_shader_parameter("corner_radius", REST * 0.5)
	shadow.set_shader_parameter("blur", SHADE)
	_shade.material_override = shadow
	_shade.position.y = _top - REST - GAP - _shade.mesh.size.y * 0.5
	_root.add_child(_shade)
	_plate = menu._quad(Vector2(width, REST), Vector3(menu._backdrop.position.x, 0, 0.002), menu.PANEL, 10)
	menu._style_face(_plate, menu.Finish.SHELL)
	# Drawn over the panel once it is down, and its items over it.
	_plate.material_override.render_priority = 12
	_root.add_child(_plate)
	menu._block_rays(_plate, Vector2(width, REST))
	_blocker = menu._ray_blockers.back()
	x += PAD
	var logo := Logo.new(LOGO)
	logo.position = Vector3(0, _top - ICON_DROP, 0.006)
	logo.align_navigation(x + LOGO * 0.24, x + LOGO * 0.42)
	_root.add_child(logo)
	for mark in [logo] + logo.get_children(): mark.material_override.render_priority = 14
	x += MARK_WIDTH
	for entry in entries:
		if entry.is_empty():
			var rule: MeshInstance3D = menu._quad(Vector2(0.0015, 0.044), Vector3(x + RULE * 0.5, _top - ICON_DROP, 0.004), Palette.color("divider"), 13)
			_root.add_child(rule)
			x += RULE
			continue
		_item(menu, entry, x + pitch * 0.5, pitch)
		x += pitch
	pose(menu)

func _item(menu: Node3D, entry: Dictionary, x: float, pitch: float) -> void:
	var current: bool = entry.get("current", false)
	menu._button(entry.target, I18n.t(entry.name), Vector2(x, _top - REST * 0.5),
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
	node.material_override.render_priority = 13
	node.material_override.set_shader_parameter("finish", menu.Finish.PLAIN)
	node.material_override.set_shader_parameter("rim", 0.0)
	node.material_override.set_shader_parameter("surface_color", button.base_color)
	var caption: Label3D = node.get_child(0)
	menu.set_label_size(caption, NAME_SIZE)
	caption.render_priority = 14
	# The columns share one width: a long name (Einstellungen) is written smaller in its own, and
	# only bold where that leaves it whole.
	var room := pitch - 0.005
	if current and menu.text_width(caption.text, menu.LEAST_CAPTION) < room * 0.94: caption.font = menu.ui_bold_font()
	menu._fit_label(caption, room)
	var glyph: MeshInstance3D = node.get_child(1)
	glyph.mesh.size = Vector2.ONE * ICON
	glyph.material_override.albedo_color = button.foreground
	glyph.material_override.render_priority = 14
	menu._tips[entry.target] = entry.tip
	var item := {"button": button, "caption": caption, "glyph": glyph, "x": x, "pitch": pitch}
	if entry.get("dot", false):
		var dot: MeshInstance3D = menu._quad(Vector2.ONE * 0.014, Vector3.ZERO, menu.ACCENT, 15)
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
	_shade.visible = open > 0.0
	_shade.material_override.set_shader_parameter("caster", Vector4(0, y - _shade.position.y, width, height))
	_shade.material_override.set_shader_parameter("strength", (SHADE_LIGHT if Palette.light() else SHADE_DARK) * open)
	_blocker.rect = Rect2(-Vector2(width, height) * 0.5, Vector2(width, height))
	_blocker.radius = REST * 0.5
	for item in _items:
		var button: Dictionary = item.button
		var node: MeshInstance3D = button.node
		var face := Vector2(item.pitch - 0.006, height - PAD * 2.0)
		node.position = Vector3(item.x, y, 0.004)
		node.mesh.size = face
		node.material_override.set_shader_parameter("surface_size", face)
		node.material_override.set_shader_parameter("corner_radius", lerpf(face.y * 0.5, 0.036, open))
		# The ray may rest anywhere in the column, gaps and edges included.
		button.rect = Rect2(Vector2(item.x, y) - Vector2(item.pitch, height) * 0.5, Vector2(item.pitch, height))
		item.glyph.position = Vector3(0, _top - ICON_DROP - y, 0.004)
		item.caption.position = Vector3(0, _top - NAME_DROP - y, 0.004)
		item.caption.modulate = Color(button.foreground, clampf(open * 2.0 - 1.0, 0.0, 1.0))
		item.caption.visible = open > 0.5
		if item.has("dot"): item.dot.position = item.glyph.position + Vector3(ICON * 0.5 + 0.002, ICON * 0.5 - 0.004, 0.002)
