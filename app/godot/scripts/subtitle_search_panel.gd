extends RefCounted
## Local UI state only. The session owns all asynchronous work and the verified file list.
const I18n := preload("res://scripts/i18n.gd")
const InputField := preload("res://scripts/system_text_input.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const ENTRY := 22306
const EDIT := 22400
const FIND := 22401
const LANG := 22402
const LIBRARY := 22403
const PREVIOUS := 22404
const NEXT := 22405
const MORE := 22406
const BACK := 22407
const SEASON := 22408
const EPISODE := 22409
const CONFIRM := 22410
const ROW := 22420
const EXPORT := 22430
const PAGE := 4
const ROW_PITCH := 0.071
const ERRORS := {"empty": "No subtitles found", "limited": "Try again later", "expired": "Search again to download",
	"network_hour": "Network limit · retry at %s", "service_day": "Daily limit · retry at %s",
	"invalid": "Check the title or subtitle file", "offline": "Check your network connection",
	"budget": "Subtitle service unavailable", "storage": "Unable to save subtitle", "unavailable": "Subtitle service unavailable",
	"export_disabled": "Enable file management in General", "export_source": "No writable video folder",
	"export_read_only": "This source is read-only", "export_drive": "This drive cannot upload subtitles",
	"export_name": "Invalid file name", "export_missing": "Download the subtitle again",
	"export_denied": "No permission to write here", "export_exists": "A subtitle with this name already exists",
	"export_changed": "File changed; refresh the folder", "export_folder": "Check folder and write permissions",
	"export_check": "Copy result uncertain. Check destination", "export_failed": "Unable to save subtitle",
	"export_space": "Not enough storage space", "export_login": "Please sign in to your cloud account again",
	"export_large": "Cloud folder too large", "export_record": "Saved, but the subtitle list was not updated"}
var menu: Node
var editor: RefCounted
var session := -1
var revision := -1
var query := ""
var language := ""
var choice := {}
var season := 1
var episode := 1
var page := "start"
var previous := "start"
var offset := 0
var rows := []
var error := ""
var confirm := ""
var exported := ""
var focused := ""
var editing := -1
var draft := ""
var titles := []
var items := []

func _init(owner: Node) -> void:
	menu = owner
	editor = InputField.new(owner)

func state() -> Dictionary:
	return menu._state.get("subtitle_search", {})

func _show(next: String) -> void:
	page = next
	offset = 0
	confirm = ""
	exported = ""
	error = ""

func sync() -> void:
	var data := state()
	if session != int(data.get("session", -1)):
		editor.cancel()
		session = int(data.get("session", -1))
		revision = -1
		choice = {}; query = ""; language = ""; focused = ""; titles = []; items = []
		season = 1; episode = 1; editing = -1
		_show("start")
	if session < 0 or revision == int(data.revision): return
	revision = int(data.revision)
	if not data.busy.is_empty():
		error = ""
		return
	var done := str(data.get("completed", ""))
	if not data.error.is_empty():
		error = str(ERRORS.get(data.error, "Subtitle service unavailable"))
		if done == "search":
			items = []
			page = "results"
		return
	match done:
		"list":
			var hint: Dictionary = data.get("hint", {})
			choice = data.get("choice", {}).duplicate()
			query = str(choice.get("title", hint.get("query", "")))
			language = data.language
			season = int(choice.get("season", hint.get("season", -1)))
			episode = int(choice.get("episode", hint.get("episode", -1)))
			if season < 0: season = 1
			if episode < 1: episode = 1
		"titles":
			titles = data.get("titles", []).duplicate()
			_show("titles")
			if titles.is_empty(): error = "No matching titles"
		"search":
			items = data.get("items", []).duplicate(true)
			items.sort_custom(func(a, b): return _rank(a) > _rank(b))
			_show("results")
			if items.is_empty(): error = "No subtitles found"
		"download":
			focused = data.saved
			for item in items:
				if item.ref == data.ref: item.uri = focused
		"export":
			exported = str(data.get("exported", ""))
		"remove":
			confirm = ""
			for item in items:
				if not _installed(item).is_empty(): continue
				item.erase("uri")
				item.local = false

func _rank(item: Dictionary) -> int:
	var code := str(item.language).to_lower()
	var rank := 20 if code.get_slice("-", 0) == language.get_slice(",", 0) else 0
	if I18n.language == "zh_Hant" and code in ["zh-tw", "zh-hant", "zh-hk"]: rank += 4
	if I18n.language == "zh" and code in ["zh-cn", "zh-hans"]: rank += 4
	var filename := str(menu._state.get("subtitle_search_filename", "")).to_lower()
	for tag in ["web", "bluray", "1080p", "2160p", "extended", "remux"]:
		if filename.contains(tag) and str(item.release).to_lower().contains(tag): rank += 1
	return rank - (10 if item.machine else 0)

static func language_label(code: String) -> String:
	if code.contains(","):
		return language_label(code.get_slice(",", 0)) + " / " + language_label(code.get_slice(",", 1))
	match code.to_lower():
		"zh-hant", "zh-tw", "zh-hk": return "繁體中文"
		"zh-hans", "zh-cn": return "简体中文"
	for entry in TrackLanguage.choices(TrackLanguage.SUBTITLE):
		if entry.value == code: return I18n.t(entry.label)
	return code

static func label(row: Dictionary) -> String:
	var flags := (" · MT" if row.get("machine", false) else "") + (" · SDH" if row.get("hi", false) else "")
	var version := str(row.get("release", "")).strip_edges()
	return language_label(str(row.language)) + flags + (" · " + version if not version.is_empty() else "")

func _installed(item: Dictionary) -> String:
	for row in state().files:
		if row.uri == item.get("uri", "") or (row.work == item.work and row.ref == item.ref): return row.uri
	return ""

func send(data: Dictionary) -> void:
	menu.subtitle_search_requested.emit(session, data)

func close() -> void:
	confirm = ""
	if editor.active(): editor.cancel()
	editing = -1
	if state().get("busy", "") in ["titles", "search"]: send({"action": "cancel"})

func _edit(field: int) -> void:
	editing = field
	draft = query if field == EDIT else str(season if field == SEASON else episode)
	editor.begin("subtitle_search", draft, 150 if field == EDIT else 4,
		func(value): draft = value; menu.refresh(),
		func(value): _finish(value); menu.refresh(),
		func(_value): editing = -1; menu.refresh(),
		func(): return menu.visible and menu._subtitle_open and menu._subtitle_detail == "search")

func _finish(value: String) -> void:
	if editing == EDIT:
		if query != value.strip_edges():
			query = value.strip_edges()
			choice = {}; titles = []; items = []
			_show("start")
	elif value.is_valid_int():
		if editing == SEASON: season = clampi(int(value), 0, 999)
		elif editing == EPISODE: episode = clampi(int(value), 1, 9999)
	editing = -1

func _find() -> void:
	if not choice.is_empty():
		if choice.type == "tv": _show("episode")
		else: _search()
		return
	# Numeric movie names (e.g. 1917) should still get a title lookup.
	var identifier := query.trim_prefix("tmdb").strip_edges()
	if (query.begins_with("tmdb") and identifier.is_valid_int()) or (query.begins_with("tt") and query.substr(2).is_valid_int()):
		titles = [{"id": identifier, "title": query, "type": "movie"}, {"id": identifier, "title": query, "type": "tv"}]
		_show("titles")
	elif query.length() >= 2:
		send({"action": "titles", "query": query, "locale": {"zh": "zh-CN", "zh_Hant": "zh-TW", "ja": "ja-JP"}.get(I18n.language, "en-US")})
	else: error = "Enter a title or ID"

func _search(more := false) -> void:
	var data := choice.duplicate()
	if data.is_empty(): return
	if data.type == "tv":
		data.season = season; data.episode = episode
	data.language = language
	data.more = more
	data.action = "search"
	send(data)

func back() -> bool:
	if editor.active():
		editor.cancel(); editing = -1
	elif state().get("busy", "") in ["search", "titles"]: close()
	elif page in ["language", "files"]: _show(previous)
	elif page == "results" and choice.get("type") == "tv": _show("episode")
	elif page in ["episode", "results"] and not titles.is_empty():
		choice = {}
		_show("titles")
	elif page != "start" or not choice.is_empty():
		choice = {}
		_show("start")
	else: return false
	return true

func activate(target: int) -> bool:
	var saving := target >= EXPORT and target < EXPORT + PAGE
	if not saving and (target < EDIT or target >= ROW + PAGE): return false
	if editor.active(): _finish(editor.finish("subtitle_search", draft))
	if not state().busy.is_empty() and target != BACK: return true
	error = ""
	exported = ""
	if saving:
		var at := offset + target - EXPORT
		if page != "files" or at >= rows.size(): return true
		var uri := str(rows[at].uri)
		var remote := str(menu._state.get("source_uri", "")).get_slice("://", 0) in ["cloud", "smb"]
		if remote and confirm != "export:" + uri:
			confirm = "export:" + uri
		else:
			confirm = ""
			send({"action": "export", "uri": uri})
		menu.refresh()
		return true
	match target:
		EDIT, SEASON, EPISODE: _edit(target)
		FIND: _find()
		BACK: back()
		LANG, LIBRARY:
			confirm = ""
			var next := "language" if target == LANG else "files"
			if page == next: _show(previous)
			else:
				if page not in ["language", "files"]: previous = page
				_show(next)
		CONFIRM: _search()
		PREVIOUS, NEXT:
			confirm = ""
			offset = maxi(0, offset + (PAGE if target == NEXT else -PAGE))
		MORE: _search(true)
		_:
			var i := offset + target - ROW
			if i < 0 or i >= rows.size(): return true
			var row: Dictionary = rows[i]
			match page:
				"titles":
					choice = row.duplicate()
					if row.type == "tv": _show("episode")
					else: _search()
				"language":
					language = row.value
					_show("start" if previous == "results" else previous)
				"results":
					var uri := _installed(row)
					if uri.is_empty(): send({"action": "download", "ref": row.ref})
					else: focused = uri
				"files":
					if confirm == row.uri: send({"action": "remove", "uri": row.uri})
					else: confirm = row.uri
	menu.refresh()
	return true

func _button(id: int, text: String, x: float, y: float, width: float, enabled := true) -> void:
	menu._button(id, menu._fit_title(text, "", width - 0.028, menu.TEXT_BODY), Vector2(x, y), Vector2(width, 0.059), enabled)
	menu._tips[id] = text

func _caption(text: String, y: float) -> Label3D:
	return menu._label(menu._fit_title(text, "", 0.56, menu.TEXT_AUX), Vector3(0, y, 0.004), menu.TEXT_AUX)

func error_text() -> String:
	var message := I18n.t(error)
	if not message.contains("%s"): return message
	var retry_at := str(state().get("retry_at", ""))
	return message % retry_at if not retry_at.is_empty() else I18n.t("Try again later")

func _page_button(target: int, x: float, y: float, enabled: bool) -> void:
	var next := target == NEXT
	var tip := I18n.t("Next page" if next else "Previous page")
	var icon := "chevron_down" if next else "chevron_up"
	if page == "language":
		_button(target, tip, x, y, 0.214, enabled)
		var button: Dictionary = menu._buttons.back()
		var caption: Label3D = button.node.get_child(0)
		caption.text = menu._fit_title(tip, "", 0.154, menu.TEXT_BODY)
		caption.position.x = -0.020 if next else 0.020
		menu._icon(icon, Vector3(0.079 if next else -0.079, 0, 0.005), 0.046, menu.ACCENT if enabled else menu.MUTED, button.node)
	else:
		menu._button(target, "", Vector2(x, y), Vector2(0.078, 0.059), enabled, icon)
		menu._tips[target] = tip

func draw(y: float, footer: float) -> void:
	var data := state()
	var free: bool = data.busy.is_empty()
	var current := draft if editing == EDIT else query
	_button(EDIT, current if not current.is_empty() else I18n.t("Enter a title or ID"), -0.038, y, 0.50, free)
	menu._glyph(FIND, "search", Vector2(0.26, y), 0.062, free, I18n.t("Search"))
	y -= 0.078
	_button(LANG, language_label(language) if not language.is_empty() else I18n.t("Language"), -0.145, y, 0.29, free)
	_button(LIBRARY, I18n.t("Saved subtitles") + "  %d" % data.files.size(), 0.155, y, 0.27, free)
	y -= 0.077
	if not free:
		_caption(I18n.t("Saving…" if data.busy == "export" else "Loading…"), y)
	elif page == "episode":
		_caption(str(choice.title), y)
		y -= 0.077
		_button(SEASON, I18n.t("Season") + "  " + (draft if editing == SEASON else str(season)), -0.15, y, 0.27)
		_button(EPISODE, I18n.t("Episode") + "  " + (draft if editing == EPISODE else str(episode)), 0.15, y, 0.27)
		_button(CONFIRM, I18n.t("Search subtitles"), 0, y - 0.08, 0.35)
	elif page == "start" and not choice.is_empty():
		_caption(str(choice.title) + " · " + I18n.t("TV series" if choice.type == "tv" else "Movie"), y)
	rows = []
	if free:
		match page:
			"titles": rows = titles
			"results": rows = items
			"files": rows = data.files
			"language":
				if data.language.contains(","): rows.append({"value": data.language})
				for entry in TrackLanguage.choices(TrackLanguage.SUBTITLE):
					if entry.value != "auto": rows.append(entry)
	if free: offset = clampi(offset, 0, maxi(0, rows.size() - 1) / PAGE * PAGE)
	var pager_y := y - PAGE * ROW_PITCH if page == "language" else footer
	for i in range(offset, mini(rows.size(), offset + PAGE)):
		var row: Dictionary = rows[i]
		var id := ROW + i - offset
		var enabled := true
		var title := ""
		var icon := ""
		match page:
			"titles":
				var year := int(row.get("year", 0))
				title = I18n.t("TV series" if row.type == "tv" else "Movie") + (" · %d" % year if year > 0 else "") + " · " + str(row.title)
			"language": title = language_label(row.value)
			"files":
				title = str(row.format).to_upper() + " · " + label(row)
				_caption(title, y + 0.008)
				for track in menu._subtitle_tracks():
					if track.get("source_uri") == row.uri and int(track.id) in [menu._state.get("subtitle_track", 0), menu._state.get("secondary_subtitle_track", 0)]:
						enabled = false
				if not enabled and confirm == row.uri: confirm = ""
				var action := "Delete subtitle?" if confirm == row.uri else "Delete"
				if not enabled: action = "Switch subtitles to delete"
				_button(id, I18n.t(action), -0.131, y - 0.044, 0.318, enabled)
				menu._tips[id] += " · " + title
				var saving := confirm == "export:" + str(row.uri)
				var save_id := EXPORT + i - offset
				_button(save_id, I18n.t("Confirm" if saving else "Save beside video"), 0.166, y - 0.044, 0.248)
				menu._tips[save_id] += " · " + title
				if saving: menu._buttons.back().base_color = menu.SELECTED
				y -= 0.104
				continue
			"results":
				title = str(row.format).to_upper() + " · " + label(row)
				icon = "check" if not _installed(row).is_empty() else ("next" if row.local else "download")
		_button(id, title, 0.0, y, 0.58, enabled)
		if not icon.is_empty():
			var node: Node3D = menu._buttons.back().node
			var text: Label3D = node.get_child(0)
			text.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			text.position.x = -0.27
			text.text = menu._fit_title(title, "", 0.49, menu.TEXT_BODY)
			menu._icon(icon, Vector3(0.255, 0, 0.005), 0.028, menu.ACCENT if enabled else menu.MUTED, node)
		y -= ROW_PITCH
	if not error.is_empty(): _caption(error_text(), footer + 0.056).modulate = menu.WARNING
	elif page == "files" and confirm.begins_with("export:"): _caption(I18n.t("Confirm this is your private folder"), footer + 0.056).modulate = menu.WARNING
	elif page == "files" and not confirm.is_empty() and confirm in data.get("exports", {}).values():
		_caption(I18n.t("The copy beside the video will stay"), footer + 0.056)
	elif page == "files" and not exported.is_empty(): _caption(I18n.t("Saved") + " · " + exported, footer + 0.056)
	elif page == "results" and not choice.is_empty():
		var caption := str(choice.title)
		if choice.type == "tv": caption += " · S%02dE%02d" % [season, episode]
		elif int(choice.get("year", 0)) > 0: caption += " · %d" % int(choice.year)
		_caption(caption, footer + 0.056)
	if page != "start" or not choice.is_empty() or data.busy in ["search", "titles"]:
		menu._glyph(BACK, "back", Vector2(-0.26, footer), 0.054, true, I18n.t("Back"))
	if free and page == "results":
		_button(MORE, I18n.t("More sources"), -0.085, footer, 0.25)
	if rows.size() > PAGE:
		var centre := 0.0 if page == "language" else 0.178
		var spacing := 0.183 if page == "language" else 0.086
		_page_button(PREVIOUS, centre - spacing, pager_y, offset > 0)
		_page_button(NEXT, centre + spacing, pager_y, offset + PAGE < rows.size())
		var counter := "%d/%d" % [1 + offset / PAGE, 1 + (rows.size() - 1) / PAGE]
		menu._label(counter, Vector3(centre, pager_y, 0.004), menu.TEXT_AUX)
