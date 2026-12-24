extends "res://scripts/modern_ui/library.gd"
## Both layouts share the same restricted navigation and the existing directory stack.
var pc_secondary_picker := false

func _visible_media_row(row: Dictionary) -> bool:
	if subtitle_picker_mode and not row.get("folder",false) and row.get("kind")=="subtitle" \
			and str(row.get("title","")).get_extension().to_lower() in preload("res://pcvr/captions.gd").BITMAP:
		return not pc_secondary_picker and section==Section.LOCAL and SubtitleSources.valid_uri(row.get("uri"))
	return super._visible_media_row(row)

func _navigation_items() -> Array:
	if platform and platform.has_method("media_server_request"):
		return [Section.RECENT, Section.LOCAL, Section.SMB, Section.DLNA, Section.MEDIA_SERVER, Section.CLOUD, Section.WEB, Section.TOOLBOX, Section.SETTINGS]
	return [Section.RECENT, Section.LOCAL, Section.SETTINGS]

# Keep the shared request credit until upload, so a fast server cannot
# queue more than COVER_REQUESTS full images waiting for one render frame.
var _poster_uploads := {}
var _uploading := false

func accept_cover(id: int, image: Image) -> void:
	if server_browser.pending.get(id,{}).get("action")!="cover": return
	_poster_uploads[id] = image
	if _uploading: return
	_uploading = true
	while not _poster_uploads.is_empty():
		await get_tree().process_frame
		if not is_inside_tree(): break
		for key in _poster_uploads.keys():
			var next: Image = _poster_uploads[key]
			_poster_uploads.erase(key)
			if _upload_cover(key,next): break
	_poster_uploads.clear()
	_uploading = false

func _upload_cover(id: int, image: Image) -> bool:
	var req: Dictionary = server_browser.pending.get(id,{})
	if req.get("action")!="cover": return false
	server_browser.pending.erase(id)
	if req.generation!=server_browser.generation or req.server_id!=server_browser.server.get("id",""): return false
	var key: String = server_browser._request_image_key(req)
	server_browser._prefetch.erase(key)
	server_browser._fill(key,server_browser._hold_texture(key,image))
	platform.update_posters()
	return true

func mask_passwords() -> void:
	if archives.opened and (archives.managing or archives.history or not archives.password.is_empty() or archives.message=="Archive password required or incorrect"):
		archives.close()
		if visible: refresh()
	if account_panel.view == "hidden_key": account_panel.lifecycle("pause")
	if _editor_revealed or account_panel.revealed or collections.revealed or translation_settings.form.revealed:
		translation_settings.form.revealed = false
		_editor_revealed = false
		account_panel.revealed = false
		collections.revealed = false
		if visible: refresh()

func _picker_sections() -> Array:
	if film_picker_mode or subtitle_picker_mode and platform and platform.has_method("fetch_caption"): return super._picker_sections()
	return [Section.LOCAL]

func _experience_browse_mode() -> bool:
	return super._experience_browse_mode() and not film_picker_mode

func _activate(target: int) -> void:
	if target >= NAV_BASE and target < NAV_BASE + NAV.size():
		var allowed := _navigation_items() if _file_browsing_plain() else _picker_sections()
		if target - NAV_BASE not in allowed: return
	super._activate(target)

func _load_section() -> void:
	if section not in _navigation_items(): section = Section.LOCAL
	# Offer this PC as soon as the shared list opens, even without a LAN.
	if section==Section.SMB and _smb_found.is_empty() and platform and platform.has_method("smb_local_host"):
		var host: String = platform.smb_local_host()
		_smb_found = [{"name":host,"host":host}]
	super._load_section()

func _rebuild_rows() -> void:
	super._rebuild_rows()
	if section==Section.SETTINGS:
		rows.assign(rows.filter(preload("res://pcvr/capabilities.gd").supports_row))
		# A caption goes with the settings under it.
		var captioned := func(i: int) -> bool: return not rows[i].get("section",false) or (i+1<rows.size() and not rows[i+1].get("section",false))
		rows.assign(range(rows.size()).filter(captioned).map(func(i): return rows[i]))
		focus_index = clampi(focus_index,0,maxi(0,rows.size()-1))

# The colour the streaming app shows the room through, beside the choice between room and scene.
func _video_alpha_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries := super._video_alpha_rows(settings)
	const KeyRoom := preload("res://pcvr/key_room.gd")
	if not settings.has(KeyRoom.SETTING): return entries
	var row := _choice_row("Room passthrough color",KeyRoom.SETTING,settings[KeyRoom.SETTING],
		KeyRoom.COLORS.keys().map(func(id): return {"value":id,"label":KeyRoom.LABELS[id]}))
	row.info = KeyRoom.HELP
	var after := entries.find_custom(func(entry): return entry.get("key")=="alpha_keep_background")
	entries.insert(after+1,row)
	return entries

# A saved report is already on this computer, so there is nothing to share on
# Wi-Fi, and there is no Android crash report to copy to Download.
func _diagnostic_rows(state: Dictionary) -> Array:
	var accepted := []
	for row in super._diagnostic_rows(state):
		var request: Array = row.setting if row.get("setting") is Array else []
		if request in [["diagnostic_log","share"],["diagnostic_log","stop"]] or row.get("key")=="diagnostic_crash_save": continue
		if request==["diagnostic_log","save"]: row.erase("tip")
		accepted.append(row)
	return accepted
