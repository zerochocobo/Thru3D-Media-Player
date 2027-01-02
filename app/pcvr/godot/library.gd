extends "res://scripts/modern_ui/library.gd"
## Both layouts share the same restricted navigation and the existing directory stack.
var pc_secondary_picker := false
const Controls := preload("res://pcvr/controls.gd")

func _init() -> void:
	super()
	controls_page = Controls.new(self)

## Two settings of the mouse stand above the key list.
func _mapping_page() -> bool: return controls_page.active() and controls_page.mode == Controls.MAPPING
func _lines() -> int: return Controls.LINES if _mapping_page() else super()
func _bar_span() -> Vector2: return Vector2(Controls.TOP + 0.05, Controls.LINES * 0.10) if _mapping_page() else super()

func _visible_media_row(row: Dictionary) -> bool:
	if subtitle_picker_mode and not row.get("folder",false) and row.get("kind")=="subtitle" \
			and str(row.get("title","")).get_extension().to_lower() in preload("res://pcvr/captions.gd").BITMAP:
		return not pc_secondary_picker and SubtitleSources.valid_uri(row.get("uri"))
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
	if extension_picker_mode: return [Section.LOCAL]
	return super._picker_sections() if platform and platform.has_method("fetch_caption") else [Section.LOCAL]

## An unpacked browser extension: its folder is the thing to pick, so folders are all that is listed.
const EXTENSION_PICKER_SCOPE := "extension-picker:last-location"
var extension_picker_mode := false

func pick_extension() -> void:
	if not _file_browsing_plain(): return
	_capture_file_picker_context()
	voice_picker_mode = true
	scene_picker_mode = true
	extension_picker_mode = true
	_local_stack.clear()
	_open_picker_location(EXTENSION_PICKER_SCOPE)
	section = Section.LOCAL
	_start_file_picker()

## Back on the page. The browser asks there before it adds anything.
func _finish_extension_picker(path := "") -> void:
	if not path.is_empty(): _remember_picker_location(EXTENSION_PICKER_SCOPE)
	_restore_audio_import_context()
	status = ""
	web_browser.open()
	if path.is_empty(): web_browser.toggle_overlay("extensions")
	else: platform.web_browser_command(JSON.stringify({"action":"extension_folder","path":path,"window":web_browser.focused_window}))

func finish_voice_picker(uri: String = "", title: String = "", bytes: int = -1) -> void:
	if extension_picker_mode: _finish_extension_picker()
	else: super(uri,title,bytes)

func _restore_audio_import_context() -> void:
	extension_picker_mode = false
	super()

func _header_title() -> String:
	return I18n.t("Choose the extension's folder") if extension_picker_mode and not archives.browsing else super()

static func _extension_folder(entry: Variant) -> bool:
	return entry is Dictionary and not entry.get("volume",false) and FileAccess.file_exists(str(entry.get("id","")).path_join("manifest.json"))

func _entry_rows(entries: Array) -> Array:
	var made := super(entries)
	if not extension_picker_mode: return made
	made = made.filter(func(row): return row.get("folder",false))
	for row in made:
		if _extension_folder(row.container): row.icon = "puzzle"
	return made

func _choose(row: Dictionary) -> void:
	if extension_picker_mode and _extension_folder(row.get("container")): _finish_extension_picker(str(row.container.id))
	else: super(row)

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

func _process(delta: float) -> void:
	super(delta)
	if name_page.captures and name_page.captures.video.pc_exports.names_ready(name_page.shown()): refresh()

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

# The notices lie beside the program (tools/pcvr/licenses.py): a file, a whole archive or one name in it.
func _desktop_license_text(id: String) -> String:
	var listed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/licenses.json"))
	var folder := OS.get_environment("PCVR_NOTICES") if OS.is_debug_build() and OS.has_environment("PCVR_NOTICES") else OS.get_executable_path().get_base_dir()
	var texts := PackedStringArray()
	for entry in listed if listed is Array else []:
		if entry.id==id:
			for name: String in entry.get("files",[]): texts.append_array(_notices(folder,name))
	return "\n\n".join(texts)

func _notices(folder: String,name: String) -> PackedStringArray:
	var result := PackedStringArray()
	var archive := name.get_slice(".zip",0)+".zip"
	if not name.begins_with(archive):
		var text := FileAccess.get_file_as_string(folder.path_join(name))
		return [text.strip_edges()] if not text.is_empty() else result
	var zip := ZIPReader.new()
	if zip.open(folder.path_join(archive))!=OK: return result
	var wanted := name.trim_prefix(archive).trim_prefix("/")
	for member in zip.get_files():
		if member.ends_with("/") or member.get_extension() in ["json","patch"] or not wanted.is_empty() and not member.match(wanted): continue
		result.append((member.get_file()+"\n\n" if wanted.is_empty() else "")+zip.read_file(member).get_string_from_utf8().strip_edges())
	zip.close()
	return result

# Loudspeakers of this PC, under the choice between plain stereo and surround.
func _track_language_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries := super._track_language_rows(settings)
	const Surround := preload("res://pcvr/surround.gd")
	if not settings.has(Surround.SPEAKERS): return entries
	var after := entries.find_custom(func(entry): return entry.get("key")==Surround.SoundField.KEY)
	entries.insert(after+1 if after>=0 else entries.size(),{"title":I18n.t(Surround.SPEAKERS_TITLE),"key":Surround.SPEAKERS,"switch":true,"choices":[],
		"value":bool(settings[Surround.SPEAKERS]),"hint":Surround.SPEAKERS_INFO if Surround.around() else Surround.SPEAKERS_MISSING})
	return entries
