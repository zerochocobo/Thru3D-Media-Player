extends RefCounted
## This tab owns no history or provider rows. Shortcuts go through the same
## selection and navigation paths as the rest of the library.
const Chrome := preload("res://scripts/modern_ui/library_chrome.gd")
const I18n := preload("res://scripts/i18n.gd")
const Books := preload("res://scripts/book_reader.gd")
const Attic := preload("res://backgrounds/previews/magic_cottage.jpg")
const PLAY := 989540
const PHOTO := 989541
const SCENE := 989542
const BOOK := 989543
const MODEL := 989544
const OPEN := 989545
const BACK := 989546
const SOURCE := 989547
const SAMPLES := {"pottery-studio": PLAY, "greenhouse-after-rain": PHOTO, "star-lantern-owl": MODEL}

static func sources(menu: Node3D) -> Array:
	var available: Array = menu._navigation_items()
	var items := [
		{"section": menu.Section.LOCAL, "title": "Local files", "detail": "Device or USB drive"},
		{"section": menu.Section.CLOUD, "title": "Cloud drives", "detail": "Stream from the cloud"},
		{"section": menu.Section.SMB, "title": "PC or NAS", "detail": "Shared folders (SMB)"},
		{"section": menu.Section.WEB, "title": "Web videos", "detail": "Sites and links"},
		{"section": menu.Section.MEDIA_SERVER, "title": "Media servers", "detail": "Emby · Jellyfin · Plex"},
		{"section": menu.Section.DLNA, "title": "Nearby devices", "detail": "Discover DLNA devices"},
	]
	return items.filter(func(item): return item.section in available and (item.section != menu.Section.WEB or menu.Distribution.web_browser_enabled()))

static func _draw_sources(menu: Node3D) -> void:
	menu._button(BACK, "", Vector2(menu._cover_span().x + 0.045, 0.322), Vector2(0.09, 0.075), true, "back")
	menu._tips[BACK] = I18n.t("Back")
	menu._label(I18n.t("Where are your videos?"), Vector3(0.135, 0.322, 0.005), menu.TEXT_PAGE_TITLE).font = menu.ui_bold_font()
	var items := sources(menu)
	var span: Vector2 = menu._cover_span()
	var pitch := (span.y + 0.024) / 3.0
	for index in items.size():
		var item: Dictionary = items[index]
		item.icon = menu.source_icon(item.section)
		var column := index % 3
		var count := mini(3, items.size() - index + column)
		var x := span.x + span.y * 0.5 + (column - (count - 1) * 0.5) * pitch
		menu.ToolCards.card(menu, SOURCE + item.section, item, Vector2(x, 0.058 if index < 3 else -0.30), true, pitch - 0.024)

static func draw(menu: Node3D) -> Dictionary:
	if menu.collections.choosing_source:
		_draw_sources(menu)
		return {}
	# Load only on this tab. Existing users don't need the promotional art on startup.
	Chrome.cover(menu, 0.173, 0.43, load("res://assets/guide/cinema.png"))
	var left: float = menu._cover_span().x
	var width: float = menu._cover_span().y
	var heading: Label3D = menu._label(I18n.t("Big-screen movies"), Vector3(left + 0.05, 0.28, 0.005), menu.TEXT_PAGE_TITLE)
	heading.font = menu.ui_bold_font()
	var detail: Label3D = menu._label(I18n.t("2D to 3D · 180° / 360° VR"), Vector3(left + 0.05, 0.20, 0.005), menu.TEXT_BODY)
	for label in [heading, detail]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.render_priority = 13
		label.modulate = menu.UiTheme.color("hud_text")
	Chrome.feature_button(menu, PLAY, I18n.t("Pottery demo · 40 s"), "play", Vector2(left + 0.222, 0.077), 0.344)
	var pending := {PLAY: menu._buttons.back()}
	pending[PHOTO] = Chrome.picture_action(menu, PHOTO, I18n.t("Turn photos into 3D"), Chrome.Landscape, Vector2(left + width * 0.25 - 0.0055, -0.205))
	Chrome.picture_action(menu, SCENE, I18n.t("Change your scenery"), Attic, Vector2(left + width * 0.75 + 0.0055, -0.205), menu._session_controls().get("scenery_enabled", true))
	var actions := [[MODEL, "View a 3D model", "cube"], [OPEN, "Open my videos", "folder"]]
	if Books.offered(): actions.push_front([BOOK, "Read an e-book", "book"])
	var pitch := (width + 0.016) / actions.size()
	for i in actions.size():
		var item: Array = actions[i]
		var x := left + width * 0.5 + (i - (actions.size() - 1) * 0.5) * pitch
		menu._button(item[0], I18n.t(item[1]), Vector2(x, -0.439), Vector2(pitch - 0.028, 0.123), true, item[2])
		if item[0] != OPEN: pending[item[0]] = menu._buttons.back()
	if not menu.experience.preparing():
		finish(menu, pending)
		return {}
	pending[PLAY].node.get_child(0).text = I18n.t("Loading…")
	for button in pending.values(): menu._set_button_enabled(button, false)
	return pending

static func _samples(menu: Node3D) -> Dictionary:
	var result := {}
	for entry in menu.experience.entries(I18n.language, Books.offered()):
		if not entry.enabled: continue
		# The catalog chooses one edition in the current language.
		if entry.kind == "book": result[BOOK] = entry
		elif entry.experience_id in SAMPLES: result[SAMPLES[entry.experience_id]] = entry
	return result

static func finish(menu: Node3D, pending: Dictionary) -> void:
	var samples := _samples(menu)
	pending[PLAY].node.get_child(0).text = I18n.t("Pottery demo · 40 s")
	for target in pending:
		var button: Dictionary = pending[target]
		var entry: Dictionary = samples.get(target, {})
		menu._set_button_enabled(button, not entry.is_empty())
		if entry.is_empty():
			menu._tips[target] = I18n.t("Sample unavailable")
			if target == PLAY: button.node.get_child(0).text = I18n.t("Sample unavailable")
			continue
		menu._tips[target] = entry.title
		if target == PHOTO:
			var picture: Texture2D = menu.experience.thumbnail(entry.experience_thumbnail)
			if picture: button.picture.material_override.set_shader_parameter("panorama", picture)

static func action(menu: Node3D, target: int) -> void:
	if target in [OPEN, BACK]:
		menu.collections.choosing_source = target == OPEN
		menu.refresh()
	elif target == SCENE:
		if menu._session_controls().get("scenery_enabled", true): menu._activate_footer(menu.SCENERY)
	elif target in [PLAY, PHOTO, BOOK, MODEL]:
		if menu.experience.preparing(): return
		var entry: Dictionary = _samples(menu).get(target, {})
		if entry.is_empty(): return
		# Play one example and return to the guide. Do not replace the last local
		# directory or add any unrelated titles to the playback queue.
		var row: Dictionary = menu._entry_row(entry)
		row.location = {"type":"local", "path":menu.Experience.FOLDER, "stack":[menu._experience_folder()]}
		if target == MODEL: row.bytes = entry.size
		menu._choose(row)
	else:
		for item in sources(menu):
			if target != SOURCE + item.section: continue
			if item.section == menu.Section.LOCAL and menu._local_path() == menu.Experience.FOLDER:
				menu._local_stack.clear()
			menu._activate(menu.NAV_BASE + item.section)
			return
