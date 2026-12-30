extends RefCounted

const BASE := 28200
const ITEMS := [
	{"kind": "pc", "icon": "desktop", "title": "Connect to PC", "detail": "Connect to a PC running Sunshine or a similar host", "beta": true},
	{"kind": "ps5", "icon": "gamepad", "title": "PS5 Streaming", "detail": "Remote Play · LAN", "beta": true},
	{"kind": "translation", "icon": "globe", "title": "Subtitle translation", "detail": "Whole-film subtitles · your own AI model"},
	{"kind": "ruler", "icon": "tool_rule", "title": "Spatial ruler", "detail": "Measure between two points"},
	{"kind": "stereo", "icon": "tool_stereo", "title": "Spatial camera", "detail": "Take a 3D photo"},
	{"kind": "panorama", "icon": "tool_panorama", "title": "Panorama camera", "detail": "2D panoramas · Beta"},
	{"kind": "doodle", "icon": "tool_doodle", "title": "Spatial drawing", "detail": "Draw in 3D and save a model"},
]

const COMPACT_SIZE := Vector2(0.414, 0.33)

static func draw(menu) -> void:
	if not menu._draw_page_title(menu.I18n.t("Toolbox")):
		var header: Label3D = menu._label(menu.I18n.t("Toolbox"), Vector3(0.13, 0.47, 0.004), 28)
		header.font = menu.ui_bold_font()
	var columns := 4 if ITEMS.size() > 6 else 2 if ITEMS.size() <= 4 else 3
	var place: Vector3 = menu._tool_card_place()
	if columns == 4:
		place.y *= .75
		place.z = place.y - .024
	for index in ITEMS.size():
		var item: Dictionary = ITEMS[index]
		var column := index % columns
		var count := mini(columns, ITEMS.size() - index + column)
		var center := Vector2(place.x + place.y * (column - (count - 1) * 0.5), 0.17 if index < columns else -0.28)
		card(menu, BASE + index, item, center, false, place.z)

static func card(menu, target: int, item: Dictionary, center: Vector2, compact := false, width := 0.434) -> void:
	menu._button(target, menu.I18n.t(item.title), center, Vector2(width, COMPACT_SIZE.y) if compact else Vector2(width, 0.42))
	var button: Dictionary = menu._buttons.back()
	button.caption_grown = true
	var title: Label3D = button.node.get_child(0)
	title.position.y = -0.02 if compact else -0.027
	title.font = menu.ui_bold_font()
	menu.set_label_size(title, menu.TEXT_TITLE if compact else menu.TEXT_PAGE_TITLE)
	menu._icon(item.icon, Vector3(0, 0.076 if compact else 0.09, 0.004), 0.085 if compact else 0.12, menu.ACCENT, button.node)
	if item.get("beta", false):
		var badge: Label3D = menu._label(menu.I18n.t("Beta"), Vector3(0,.116 if compact else .156,.007), 20, button.node)
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		badge.position.x = width * .5 - .034
		badge.font = menu.ui_bold_font()
		badge.modulate = menu.ACCENT
	var detail: Label3D = menu._label(menu.I18n.t(item.detail), Vector3(0, -0.086 if compact else -0.10, 0.004), menu.TEXT_BODY, button.node)
	detail.modulate = menu.MUTED.lerp(button.foreground, 0.32)
	detail.width = (width - (0.024 if compact else 0.044)) / detail.pixel_size
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
