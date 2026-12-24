extends RefCounted

## Automatic starts have no menu click to refresh the displayed switch.
signal auto_started

const Methods := preload("res://scripts/platform_methods.gd")
const Protocol := preload("res://scripts/comic_translation_protocol.gd")
const TranslationClient := preload("res://scripts/comic_translation.gd")
const Memory := preload("res://scripts/file_listening_memory.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const I18n := preload("res://scripts/i18n.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")
const CastCapabilities := preload("res://scripts/cast_capabilities.gd")
const WorkGate := preload("res://scripts/translation_work_gate.gd")
const Service := preload("res://scripts/translation_service.gd")
const Settings := preload("res://scripts/translation_settings.gd")
const SECTION := "live_interpretation"
const AUTO_START_MODES := ["off", "missing", "always"]
const FAILURES := ["listening_error", "unsupported_audio", "source_busy", "source_error", "audio_error"]
const Model := preload("res://scripts/listening_model.gd")
const Packs := preload("res://scripts/listening_packs.gd")
const PACK_LANGS := [{"value":"de","label":"German"}, {"value":"es","label":"Spanish"}, {"value":"ar","label":"Arabic"}]
const BUILTIN := "moonshine"
const SENSE := "sensevoice"
const BASE_LANGS := [{"value":"ja","label":"Japanese"}, {"value":"zh","label":"Mandarin"}, {"value":"en","label":"English"}]
const EXTRA_LANGS := [{"value":"ko","label":"Korean"}, {"value":"yue","label":"Cantonese"}]
var video: Node3D
var memory := Memory.new()
var enabled := false
var auto_start := "off"
var translation_only := true
# A new video's preference, pending track discovery or already running. A manual choice supersedes it.
var _auto_mode := "off"
var model: Model
var packs: Packs
var _downloaded := []
var _pack_files := []
var _pack_action := ""
var _pack_code := ""
var _pack_cast := 0
var _pack_select := false
var _cast_language := ""
var _failed_packs := {}
var preferred := BUILTIN
## The SenseVoice download has been put to the viewer once; tools that prefer it ask no more.
var offered := false
var _languages := {BUILTIN:"ja"}
var _action := ""
var _installed := false
var _has_files := false
var _select_when_ready := false
var _progress := -1
var _request := 0
var source: String:
	get:
		if is_cast_source():
			if not _cast_language.is_empty(): return _cast_language
			var last := str(_languages[BUILTIN])
			return last if last in ["ja", "en", "zh"] else "ja"
		return str(_languages.get(backend(), "ja"))
	set(value):
		if is_cast_source(): _cast_language = value
		else: _languages[backend()] = value

var target := "" # Explicit opt-in to online translation; empty keeps original speech.
var lead := 12
var translator: RefCounted
var report := {}
var _source := ""
var _payload := ""
var _session := 0
var _epoch := -1
var _poll_at := 0
var _received_at := 0
var _stored := {}
var _cache_instance := -1
var _cast_token := 0
var _source_session := 0
var _failure_state := ""
var _failure_until := 0
# Presentation-only debounce; never participates in recognition or readiness.
var _empty_caption_since := -1
var _caption_epoch := -1
var _caption_position := -1.0
var _mirror_sequence := -1
var _mirror_cues: Array = []
# Diagnostics only (keys, never text): whether a line was translated when it first showed.
var _shown := {}
var _missed := {}
var _stats_logged_at := 0

# Cast sessions remain on the verified built-in path until real sender tests.
func backend() -> String:
	return BUILTIN if is_cast_source() else preferred

static func languages(id: String) -> Array:
	return BASE_LANGS + (EXTRA_LANGS if id == SENSE else PACK_LANGS)

static func supports_language(id: String, lang: String) -> bool:
	return languages(id).any(func(row): return row.value == lang)

func attach_model(folder: String) -> void:
	if folder.is_empty() or model != null: return
	model = Model.new(folder)
	video.add_child(model)
	packs = Packs.new(folder.get_base_dir().path_join("listening"))
	video.add_child(packs)
	_refresh_installation()
	_refresh_packs()

func _refresh_packs() -> void:
	if not packs: return
	_downloaded = Packs.catalog.keys().filter(func(code): return not _failed_packs.has(code) and packs.installed(code))
	_pack_files = Packs.catalog.keys().filter(func(code): return packs.has_files(code))

func _needs_pack(code: String) -> bool:
	return packs != null and Packs.catalog.has(code) and not _downloaded.has(code)

func downloading() -> bool:
	return (model and model.busy()) or (packs and packs.busy())

func _refresh_installation() -> void:
	_installed = model.installed()
	_has_files = _installed or model.has_files()

func model_state() -> Dictionary:
	return {"listening_auto_start": auto_start, "listening_translation_only": translation_only,
		"listening_model_available": model != null and not is_cast_source(), "listening_model":backend(),
		"listening_pack_action":_pack_action, "listening_pack_code":_pack_code, "listening_packs":_downloaded,
		"listening_pack_files":_pack_files, "listening_cast":is_cast_source(),
		"listening_model_action":_action, "listening_model_error":model.states.get(Model.ID,{}).get("error","") if model else "",
		"listening_model_installed":_installed, "listening_model_files":_has_files, "listening_model_progress":_progress,
		"listening_model_offered":offered or _installed or preferred == SENSE}

# Both menus use the same language names as the selector, including before download.
static func model_hint(id: String) -> String:
	var names := PackedStringArray()
	var optional := PackedStringArray()
	for option in languages(id):
		if id == BUILTIN and Packs.catalog.has(option.value): optional.append(I18n.t(option.label))
		else: names.append(I18n.t(option.label))
	var separator := "、" if I18n.language in ["zh", "zh_Hant", "ja"] else ", "
	if id == SENSE: return "SenseVoice · 240 MB\n" + separator.join(names)
	return "Moonshine\n" + I18n.t("Built-in") + " · " + separator.join(names) + "\n" + I18n.t("Download") + " · " + separator.join(optional)

static func model_choices(state: Dictionary) -> Array:
	match state.get("listening_model_action", ""):
		"confirm": return [{"value":"install","label":"✓  240 MB","literal":true,"hint":model_hint(SENSE)},{"value":"dismiss","label":"Cancel"}]
		"remove": return [{"value":"erase","label":"Remove"},{"value":"dismiss","label":"Cancel"}]
		"loading": return [{"value":"stop","label":"%d%%   ·   %s" % [maxi(0, int(state.get("listening_model_progress",0))), I18n.t("Cancel")],"literal":true}]
	var label := "SenseVoice" if state.get("listening_model_installed",false) else "SenseVoice ↓"
	if state.get("listening_model_action","") == "failed": label = I18n.t("Retry") + " ↓"
	return [{"value":BUILTIN,"label":"Moonshine","literal":true,"hint":model_hint(BUILTIN)},
		{"value":SENSE,"label":label,"literal":true,"hint":model_hint(SENSE)}]

static func model_title(state: Dictionary) -> String:
	match state.get("listening_model_action", ""):
		"confirm": return "Download SenseVoice?"
		"remove": return "Remove SenseVoice?"
		"remove_failed": return "Delete failed"
		"loading": return "SenseVoice"
		"failed": return "Not enough storage" if state.get("listening_model_error","") == "Not enough storage" else "Download failed"
	return "Speech recognition model"

func _select(id: String) -> void:
	var last := str(_languages.get(id, _languages[BUILTIN]))
	if not supports_language(id, last):
		# No compatible remembered choice. Commit the switch after an explicit selection.
		_action = "choose"
		return
	if id == BUILTIN and _needs_pack(last):
		# A removed pack must not lock a SenseVoice user out of offline English or Japanese.
		if preferred != BUILTIN: _action = "choose_moonshine"
		else: _ask_pack(last)
		return
	_languages[id] = last
	preferred = id
	_action = ""
	if is_cast_source(): return
	_request += 1
	_reset_output()

func _model_option(value: String) -> bool:
	if model == null or is_cast_source(): return false
	if _pack_action == "loading": return false
	_pack_action = ""
	match value:
		BUILTIN, SENSE:
			if model.busy(): return false
			offered = true
			_refresh_installation()
			if value == SENSE and not _installed: _action = "confirm"
			else: _select(value)
		"install":
			if _action != "confirm": return false
			_select_when_ready = true
			_action = "loading" if model.start() else "failed"
			_progress = 0
		"stop":
			_select_when_ready = false
			model.cancel(Model.ID)
		"dismiss": _action = ""
		"remove":
			if model.busy() or preferred != BUILTIN: return false
			_action = "remove"
		"erase":
			if _action != "remove" or preferred != BUILTIN: return false
			_action = "" if model.remove() else "remove_failed"
			_refresh_installation()
		_: return false
	return true

# Also polled from the library with no film open. Completion never enables ASR.
func poll_download() -> bool:
	if _pack_action == "loading": return _poll_pack()
	if _action != "loading": return false
	if model.busy():
		var percent := model.percent()
		if percent == _progress: return false
		_progress = percent
		return true
	_progress = -1
	_refresh_installation()
	var state: Dictionary = model.states.get(Model.ID,{})
	_action = "failed" if state.get("state","") in [Model.FAILED, Model.WITHDRAWN] else ""
	# A confirmed model choice belongs to the player even if a different
	# film is open by completion. A cast keeps its own live reader intact.
	if state.get("state") == Model.READY and _installed and _select_when_ready: _select(SENSE)
	_select_when_ready = false
	return true

static func language_name(code: String) -> String:
	for row in BASE_LANGS + PACK_LANGS + EXTRA_LANGS:
		if row.value == code: return I18n.t(row.label)
	return code

static func source_field(state: Dictionary) -> Dictionary:
	var field := {"title":"Original language", "key":"listening_source", "value":state.get("listening_source", "ja"), "choices":[]}
	var code := str(state.get("listening_pack_code", ""))
	var action := str(state.get("listening_pack_action", ""))
	var cast := bool(state.get("listening_cast", false))
	var id := str(state.get("listening_model", BUILTIN))
	if not cast and state.get("listening_model_action") in ["choose", "choose_moonshine"]:
		id = SENSE if state.listening_model_action == "choose" else BUILTIN
		field.title = "SenseVoice" if id == SENSE else "Moonshine"
		field.value = I18n.t("Choose language")
	if not action.is_empty():
		var label := language_name(code)
		var cancel := {"value":"dismiss","label":"Cancel"}
		field.title = label
		if action == "loading":
			var percent := maxi(0, int(state.get("listening_model_progress", 0)))
			field.choices = [{"value":"stop","label":"%d%% · %s" % [percent, I18n.t("Cancel")],"literal":true}]
		elif action == "remove":
			field.choices = [{"value":"erase","label":"Remove"},cancel]
		else:
			var size := int(ceil(float(Packs.catalog[code].bytes) / 1000000.0))
			var title := I18n.t("Download") if action == "confirm" else I18n.t("Retry")
			if action != "confirm": field.title += " · " + I18n.t(action)
			field.choices = [{"value":"install","label":"%s · %d MB" % [title, size],"literal":true},cancel]
		return field
	for row in (BASE_LANGS if cast else languages(id)):
		if id == BUILTIN and state.has("listening_packs") and Packs.catalog.has(row.value) and not state.listening_packs.has(row.value):
			var size := int(ceil(float(Packs.catalog[row.value].bytes) / 1000000.0))
			field.choices.append({"value":row.value,"label":"%s ↓ %d MB" % [I18n.t(row.label),size],"literal":true})
		else: field.choices.append(row)
	return field

func _ask_pack(code: String) -> void:
	_action = ""
	_pack_action = "confirm"
	_pack_code = code
	_pack_cast = _cast_token

func _remove_pack(code: String) -> bool:
	if not packs or is_cast_source() or _pack_action == "loading" or _action == "loading" or downloading() or not _pack_files.has(code): return false
	if preferred == BUILTIN and source == code: return false
	_action = ""
	_pack_code = code
	_pack_action = "remove"
	return true

func _source_option(value: String) -> bool:
	if _action == "loading": return false
	if _pack_action == "loading":
		if value != "stop": return false
		_pack_select = false
		packs.cancel(_pack_code)
		return true
	if not _pack_action.is_empty():
		match value:
			"dismiss": _pack_action = ""
			"install":
				if _pack_action == "remove" or not packs.start(_pack_code): return false
				_pack_select = true
				_pack_action = "loading"
				_progress = 0
			"erase":
				if _pack_action != "remove" or is_cast_source() or (preferred == BUILTIN and source == _pack_code): return false
				_pack_action = ""
				if not packs.remove(_pack_code): _action = "remove_failed"
				_refresh_packs()
			_: return false
		return true
	if _action in ["choose", "choose_moonshine"] and not is_cast_source():
		var id := SENSE if _action == "choose" else BUILTIN
		if not supports_language(id, value) or (id == SENSE and not _installed): return false
		if id == BUILTIN and _needs_pack(value):
			_ask_pack(value)
			return true
		_languages[id] = value
		_select(id)
		return true
	if not supports_language(backend(),value) or (is_cast_source() and value not in ["zh","en","ja"]): return false
	if backend() == BUILTIN and _needs_pack(value):
		_ask_pack(value)
		return true
	_action = ""
	if source != value: _request += 1
	source = value
	_reset_output()
	return true

func _poll_pack() -> bool:
	if packs.busy():
		var percent := mini(99, int(packs.progress(_pack_code) * 100.0))
		if percent == _progress: return false
		_progress = percent
		return true
	_progress = -1
	var result: Dictionary = packs.states.get(_pack_code, {})
	_pack_action = ""
	if result.get("state") == Packs.READY: _failed_packs.erase(_pack_code)
	_refresh_packs()
	if _pack_select and result.get("state") == Packs.READY and _downloaded.has(_pack_code):
		if _pack_cast == 0:
			_languages[BUILTIN] = _pack_code
			_select(BUILTIN)
		elif _cast_token == _pack_cast and is_cast_source():
			_cast_language = _pack_code
			_request += 1
			_reset_output()
	elif _pack_select and _pack_cast == _cast_token:
		_pack_action = "Not enough storage" if result.get("error") == "Not enough storage" else "Download failed"
	_pack_select = false
	return true

## A film being translated again: lines kept in memory must not be stored back as its answer.
func forget_translations() -> void:
	translator.reset(true); _stored.clear(); _cache_instance = -1; _poll_at = 0

func _reset_output() -> void:
	_failure_state = ""; _failure_until = 0
	translator.reset(true); _stored.clear(); report = {}; _epoch = -1; _payload = ""
	_cache_instance = -1; _poll_at = 0; _shown.clear(); _missed.clear()

func is_mirror() -> bool:
	return _source.begins_with("airplayvideo://")

func _init(owner: Node3D) -> void:
	video = owner
	translator = TranslationClient.new(owner, false)
	translator.priority = 2
	translator.request_spacing_ms = 2000
	translator.request_timeout = 4.0 # Bing then Edge stays inside the shortest lookahead
	translator.cache_limit = 2000
	translator.llm_allowed = true; translator.use = "live"

func load_settings(settings: ConfigFile) -> void:
	var mode: Variant = settings.get_value(SECTION, "auto_start", "off")
	auto_start = mode if mode is String and mode in AUTO_START_MODES else "off"
	var display: Variant = settings.get_value(SECTION, "translation_only", true)
	translation_only = display if display is bool else true
	var old := str(settings.get_value(SECTION, "source", "ja"))
	_languages = {BUILTIN:old if supports_language(BUILTIN, old) else "ja"}
	var last := str(settings.get_value(SECTION, "sense_source", ""))
	if last == "auto":
		last = _languages[BUILTIN] if supports_language(SENSE, _languages[BUILTIN]) else "ja"
		settings.set_value(SECTION, "sense_source", last)
	if supports_language(SENSE, last): _languages[SENSE] = last
	preferred = SENSE if model and settings.get_value(SECTION,"model",BUILTIN) == SENSE else BUILTIN
	if preferred == SENSE and not _languages.has(SENSE):
		if supports_language(SENSE, _languages[BUILTIN]): _languages[SENSE] = _languages[BUILTIN]
		else: preferred = BUILTIN
	offered = settings.get_value(SECTION, "model_offered", false) == true or preferred == SENSE
	target = str(settings.get_value(SECTION, "target", ""))
	if target not in Protocol.LANGUAGES: target = ""
	var value: Variant = settings.get_value(SECTION, "lead", 12)
	lead = int(value) if (value is int or value is float) and float(value) in [8.0, 12.0, 20.0] else 12

# Global preferences must not create a new per-film entry when the model changes.
func save(settings: ConfigFile, remember_activation: bool = true) -> void:
	settings.set_value(SECTION,"source",_languages[BUILTIN])
	if _languages.has(SENSE): settings.set_value(SECTION,"sense_source",_languages[SENSE])
	settings.set_value(SECTION,"model",preferred)
	settings.set_value(SECTION,"model_offered",offered)
	for key in ["target", "lead", "auto_start", "translation_only"]: settings.set_value(SECTION, key, get(key))
	if settings.has_section_key(SECTION, "enabled"): settings.erase_section_key(SECTION, "enabled")
	if remember_activation and _auto_mode == "off" and not is_cast_source() and memory.remember(_source, {"enabled": enabled}): memory.save()

## The renderer clears ownership before closing its player. Keep the old source
## ephemeral until reset_source, including any pending save in that interval.
func is_cast_source() -> bool:
	return _cast_token > 0 or video.cast_token > 0

func reset_source(uri: String = "", allow_auto: bool = true) -> void:
	if is_mirror() and Methods.supports(video.platform, "airplay_receiver_captions"):
		video.platform.airplay_receiver_captions(_cast_token, "")
	var token := int(video.cast_token) if not uri.is_empty() else 0
	var session := int(video.media.session_id) if not uri.is_empty() else 0
	var same := not uri.is_empty() and uri == _source and token == _cast_token and (token == 0 or session == _source_session)
	_source = uri; _payload = ""; _session = 0; _epoch = -1; report = {}
	_cast_token = token; _source_session = session
	_failure_state = ""; _failure_until = 0; _poll_at = 0; _received_at = 0; _cache_instance = -1
	translator.reset(true)
	translator.stats = {}; translator.stats_mark = Time.get_ticks_msec(); _shown.clear(); _missed.clear()
	_stored.clear()
	_mirror_sequence = -1; _mirror_cues.clear()
	if not same:
		_cast_language = ""
		if _action != "loading": _action = ""
		if _pack_action != "loading": _pack_action = ""
		var saved := {} if uri.is_empty() or is_cast_source() else memory.lookup(uri)
		enabled = saved.get("enabled", false)
		_auto_mode = "off"
		if allow_auto and not uri.is_empty() and not is_cast_source() and auto_start != "off":
			# A saved On overrides missing-only, but still uses the selected service exclusively.
			if enabled: _auto_mode = "always"
			elif saved.is_empty(): _auto_mode = auto_start
		translator.llm_only = enabled and _auto_mode != "off" and Service.config.mode == "llm"

func capture_reopen() -> Dictionary:
	return {"enabled": enabled, "auto_mode": _auto_mode, "llm_only": translator.llm_only}

func restore_reopen(state: Dictionary) -> void:
	enabled = state.enabled
	_auto_mode = state.auto_mode
	translator.llm_only = state.llm_only

static func needs_translation(language: String, destination: String) -> bool:
	return not destination.is_empty() and Protocol.listening_language(language) != destination

## Called after the player's saved track and language preferences have had first choice.
func try_auto_start() -> void:
	if _auto_mode == "off" or enabled or is_cast_source() or not available(): return
	if _auto_mode == "missing":
		if video.dual_subtitles.primary_id() > 0:
			_auto_mode = "off"
			return
		if video.subtitle_selection_pending(): return
	var own_model: bool = Service.config.mode == "llm"
	if (own_model and needs_translation(source, target) and not Service.ready()) or (backend() == SENSE and not _installed) \
			or (backend() == BUILTIN and _needs_pack(source)):
		_auto_mode = "off"
		return
	enabled = true
	translator.llm_only = own_model
	_reset_output()
	auto_started.emit()
	video.changed.emit()

## A late sidecar can replace automatic captions without writing a per-film opt-out.
func subtitle_selected(track_id: int, manual: bool) -> void:
	if not manual and (_auto_mode != "missing" or track_id <= 0): return
	_auto_mode = "off"
	if not enabled: return
	set_option("listening_enabled", false)
	if manual and not is_cast_source() and memory.remember(_source, {"enabled": false}): memory.save()

## Switching providers is explicit. A failure or cooldown never changes the selected service.
func choose_service(id: String) -> bool:
	var changed := Service.choose(id)
	if enabled and _auto_mode != "off" and (changed or (id == "microsoft" and translator.llm_only)):
		forget_translations()
		translator.llm_only = Service.config.mode == "llm"
		return true
	return changed

func available() -> bool:
	if not _allowed() or video.media.playback.get("details", {}).get("audio_tracks", []).is_empty(): return false
	if not is_cast_source(): return true
	if is_mirror(): return Methods.supports(video.platform, "airplay_receiver_captions")
	return (_source.begins_with("http://") or _source.begins_with("https://")) and CastCapabilities.capabilities(video).get("seek", false)

## MPV processing revisions replace the presentation session over the same Host.
## Only the successful player revision may transfer this binding; arbitrary new
## sessions still fail _allowed() until reset_source establishes their identity.
func processing_revised(previous_session: int, next_session: int) -> void:
	if _cast_token > 0 and video.cast_token == _cast_token and _source_session == previous_session \
		and _source == video.local_uri and next_session > 0 and video.media.session_id == next_session:
		_source_session = next_session

## The track list is briefly empty while a seek restarts the demuxer. It gates
## switching on only, so a running session keeps its loaded speech model.
func _allowed() -> bool:
	if video.media.session_id <= 0 or video.disc.menu_session or not Methods.supports(video.platform, "set_mpv_listening"): return false
	return not is_cast_source() or (_cast_token > 0 and video.cast_token == _cast_token and video.media.session_id == _source_session)

func set_option(key: String, value: Variant) -> bool:
	match key:
		"listening_auto_start":
			if not value is String or value not in AUTO_START_MODES: return false
			auto_start = value
			return true
		"listening_translation_only":
			if not value is bool: return false
			translation_only = value
			return true
		"listening_model": return _model_option(str(value))
		"listening_enabled":
			if not value is bool or (value and not available()): return false
			if value and backend() == BUILTIN and _needs_pack(source):
				if _pack_action != "loading" and _action != "loading": _ask_pack(source)
				return true
			_auto_mode = "off"
			translator.llm_only = false
			enabled = value
			if not value: translator.enabled = false
		"listening_source": return _source_option(str(value))
		"listening_pack_remove": return _remove_pack(str(value))
		"listening_target":
			if value != "" and value not in Protocol.LANGUAGES: return false
			target = value
		"listening_lead":
			if not (value is int or value is float) or float(value) not in [8.0, 12.0, 20.0]: return false
			lead = int(value)
		_: return false
	_reset_output()
	return true

func active() -> bool: return enabled and _allowed()

func _configure(wanted: bool) -> bool:
	if is_mirror():
		var language := source if wanted else ""
		if _payload != "mirror:" + language:
			if not video.platform.airplay_receiver_captions(_cast_token, language): return false
			_payload = "mirror:" + language
			_mirror_sequence = -1; _mirror_cues.clear()
		_session = video.media.session_id
		return true
	# Recognized original text is stored per video only where per-file settings may persist.
	var media := "" if is_cast_source() else Memory.key_for(_source)
	var payload := JSON.stringify({"enabled": wanted, "backend":backend(), "request": _request, "language": source, "lead": lead, "target": target,
		"media": media, "persist": not media.is_empty() and Privacy.persist_allowed(_source), "network": is_cast_source() or not Privacy.is_local(_source)})
	if payload != _payload or _session != video.media.session_id:
		# A seek starts a new player session over the same video: keep its
		# translations and the anonymous Bing session (reset_source clears both).
		if _session != video.media.session_id: report = {}; translator.reset(WorkGate.legacy)
		if video.platform.set_mpv_listening(video.media.session_id, payload):
			_payload = payload; _session = video.media.session_id
		else: return false
	return true

func _stop_cast(state: String = "") -> void:
	set_option("listening_enabled", false)
	_failure_state = state; _failure_until = Time.get_ticks_msec() + 6000
	_configure(false)

func _failure_notice() -> String:
	return I18n.t(status_label(_failure_state)) if is_cast_source() and _allowed() and Time.get_ticks_msec() < _failure_until else ""

# Deletes this film's recognized text (kept from an earlier recognizer); live
# subtitles then rebuild it and full-film pre-generation becomes available again.
func discard_cache() -> void:
	if video.media.session_id <= 0 or not Methods.supports(video.platform, "discard_listening_cache"): return
	if video.platform.discard_listening_cache(video.media.session_id): report = {}; _poll_at = 0

func tick() -> void:
	if not Methods.supports(video.platform, "set_mpv_listening") or video.media.session_id <= 0: return
	if is_cast_source() and enabled and not _allowed(): _stop_cast()
	var wanted := active()
	if not _configure(wanted) and wanted:
		if is_cast_source(): _stop_cast("listening_error")
		else: report = {"state":"listening_error"}
		return
	if not wanted:
		if translator.enabled: translator.enabled = false; translator.reset(true)
		report = {}; return
	if Time.get_ticks_msec() < _poll_at: return
	_poll_at = Time.get_ticks_msec() + 100
	var incoming: Variant = JSON.parse_string(video.platform.airplay_receiver_caption_status(_cast_token) if is_mirror() else video.platform.get_mpv_listening(video.media.session_id))
	if not incoming is Dictionary: return
	if is_mirror(): incoming = _mirror_report(incoming)
	elif int(incoming.get("request",_request)) != _request or incoming.get("backend",BUILTIN) != backend() or incoming.get("language", source) != source: return
	if incoming.get("state") == "model_missing":
		if backend() == SENSE and _installed: _refresh_installation()
		elif backend() == BUILTIN and _downloaded.has(source):
			_failed_packs[source] = true
			_refresh_packs()
	report = incoming
	if is_cast_source() and str(report.get("state", "")) in FAILURES:
		_stop_cast(str(report.state)); return
	if int(report.get("cache_instance", -1)) != _cache_instance:
		_cache_instance = int(report.get("cache_instance", -1)); _stored.clear()
	_received_at = Time.get_ticks_msec()
	var epoch := int(report.get("epoch", -1))
	if epoch != _epoch:
		_epoch = epoch; translator.reset() # Retain bounded translations when seeking within this video.
		translator.stats_mark = Time.get_ticks_msec()
	var translate := needs_translation(source, target)
	translator.enabled = translate
	var cues: Array = report.get("cues", [])
	if translate:
		var began := Time.get_ticks_usec()
		# The toolbox can also switch a running Microsoft session to a personal model.
		if _auto_mode != "off" and not translator.llm_only and Service.config.mode == "llm":
			forget_translations()
			translator.llm_only = true
		Tasks.seed(cues, translator, Protocol.listening_language(source), target)
		translator.observe_sentences(cues, Protocol.listening_language(source), target)
		translator.urgent_keys = _due_untranslated(cues)
		translator.urgent = not translator.urgent_keys.is_empty()
		translator.tick(true)
		Tasks.store(video.platform, report, cues, translator, _stored)
		_cost("tick_us", Time.get_ticks_usec() - began)
		_observe_shown(cues)
	_log_minute(translate)
	# Readiness controls subtitle availability only; the video keeps playing.
	# A failed provider falls back to original text.
	var pending: bool = not translator.current.is_empty() or not translator.jobs.is_empty()
	if _auto_mode != "off" and translator.cooldown_ms() > 0: pending = false
	if translator.llm_only and (not Service.ready() or WorkGate.legacy): pending = false
	if not is_mirror() and report.get("buffered", false) and (not translate or not pending):
		video.platform.listening_ready(video.media.session_id, epoch)

## Live speech cannot be read ahead. Present each new result against the active
## player's clock; retain it across polling and processing revisions, never on disk.
func _mirror_report(incoming: Dictionary) -> Dictionary:
	var position: float = video.control.observed_position_ms / 1000.0
	var sequence := int(incoming.get("sequence", -1))
	if sequence != _mirror_sequence:
		_mirror_sequence = sequence
		var lines := PackedStringArray()
		for cue: Dictionary in incoming.get("cues", []):
			var line := str(cue.get("text", "")).strip_edges()
			if not line.is_empty(): lines.append(line)
		if not lines.is_empty(): _mirror_cues = [{"start": position, "end": position + 6.0, "text": " ".join(lines)}]
	return {"state": incoming.get("state", "off"), "phase": "recognition", "epoch": incoming.get("generation", 0), "cues": _mirror_cues,
		"position": position, "playing": true, "buffered": true, "cache_persistent": false}

## Lines showing now or within 4 s that still lack a translation, by cache key.
func _due_untranslated(cues: Array) -> Dictionary:
	var due := {}
	var position := playback_position(float(report.get("position", 0.0)))
	for cue: Dictionary in cues:
		var language := Protocol.cue_language(cue, source)
		if language == target: continue
		if float(cue.get("start", -1)) >= position + 4.0: break
		if float(cue.get("end", -1)) <= position or str(cue.get("text", "")).is_empty(): continue
		var key := Protocol.cache_key(Protocol.normalize(str(cue.text), language), language, target)
		if not translator.cache.has(key): due[key] = true
	return due

func _cost(name: String, usec: int) -> void: translator._time(name, usec)

func _observe_shown(cues: Array) -> void:
	var now := Time.get_ticks_msec()
	var position := playback_position(float(report.get("position", 0.0)))
	for cue: Dictionary in cues:
		var language := Protocol.cue_language(cue, source)
		if language == target: continue
		if position < float(cue.get("start", -1)) or position >= float(cue.get("end", -1)) or str(cue.get("text", "")).is_empty(): continue
		var key := Protocol.cache_key(Protocol.normalize(str(cue.text), language), language, target)
		if _shown.has(key) or _shown.size() >= 4096: continue
		_shown[key] = true
		var hit: bool = translator.cache.has(key)
		translator._sample("due", [1 if hit else 0, now - translator.stats_mark])
		if not hit: _missed[key] = now
	for key: String in _missed.keys():
		if translator.cache.has(key): translator._sample("miss_wait_ms", now - int(_missed[key])); _missed.erase(key)
		elif now - int(_missed[key]) > 120000: _missed.erase(key)

## Once a minute while live subtitles are on, translated or not: the native
## recognizer's own state (stage, why it holds, cache, threads), never text.
func _log_minute(translate: bool) -> void:
	var now := Time.get_ticks_msec()
	if now - _stats_logged_at < 60000: return
	_stats_logged_at = now
	var details := {"listening": listening_digest(report)}
	if translate:
		var stats: Dictionary = translator.stats
		var due: Array = stats.get("due", [])
		details.merge({"requests": stats.get("requests", {}), "ok": stats.get("ok", {}),
			"failures": stats.get("failures", {}), "mismatch": stats.get("mismatch", 0), "preempted": stats.get("preempted", 0),
			"lines": stats.get("line_ms", []).size(), "shown": due.size(), "shown_translated": due.reduce(func(sum, row): return sum + int(row[0]), 0),
			"legacy": WorkGate.legacy, "service": Service.diagnostics()})
	DiagnosticLog.record("live_translation", details)

## Diagnostic digest of a native listening report: fixed keys and numbers only.
static func listening_digest(value: Dictionary) -> Dictionary:
	var number := func(key: String, fallback: float, step: float) -> float:
		var item: Variant = value.get(key)
		return snappedf(float(item), step) if (item is float or item is int) and is_finite(float(item)) else fallback
	var flag := func(key: String) -> bool: return value.get(key) is bool and value[key]
	var word := func(key: String) -> String: return str(value.get(key, "")).left(32) if value.get(key) is String else ""
	var cues: Variant = value.get("cues")
	var digest := {"backend": word.call("backend"), "language": word.call("language"), "state": word.call("state") if value.has("state") else "none", "phase": word.call("phase"), "hold": word.call("hold"),
		"epoch": int(number.call("epoch", -1, 1)), "model_progress": int(number.call("model_progress", -1, 1)),
		"model_loads": int(number.call("model_loads", 0, 1)), "engine": number.call("model_instance", 0, 1) != 0.0,
		"buffered": flag.call("buffered"), "playing": flag.call("playing"),
		"ahead": number.call("ahead", 0, 0.1), "cached_ahead": snappedf(number.call("cached_until", 0, 0.1) - number.call("position", 0, 0.1), 0.1),
		"cues": (cues as Array).size() if cues is Array else -1,
		"late_clocks": int(number.call("late_clocks", 0, 1)), "max_clock_age": number.call("max_clock_age", 0, 0.01),
		"age": number.call("age", 0, 0.01), "tick_age": number.call("tick_age", -1, 0.01),
		"worker_s": number.call("worker_s", 0, 0.1), "hold_s": number.call("hold_s", 0, 0.1),
		"cache_loaded": flag.call("cache_loaded"), "cache_persistent": flag.call("cache_persistent"), "cache_complete": flag.call("cache_complete")}
	for key in ["restarts", "holds"]:
		var counts := {}
		if value.get(key) is Dictionary:
			for name: Variant in (value[key] as Dictionary).keys().slice(0, 16):
				var count: Variant = value[key][name]
				if name is String and (count is int or count is float): counts[(name as String).left(32)] = int(count)
		digest[key] = counts
	return digest

## -1 when no line shows at [position], 0 when it shows untranslated, 1 when translated.
func translation_at(position: float) -> int:
	if not active() or not is_finite(position): return -1
	for cue: Dictionary in report.get("cues", []):
		if position < float(cue.get("start", -1)) or position >= float(cue.get("end", -1)): continue
		var language := Protocol.cue_language(cue, source)
		if language == target: return 1
		var key := Protocol.cache_key(Protocol.normalize(str(cue.get("text", "")), language), language, target)
		return 0 if str(translator.cache.get(key, {}).get("text", "")).strip_edges().is_empty() else 1
	return -1

func text_at(position: float) -> String:
	var began := Time.get_ticks_usec()
	var result := _text_at(position)
	if not result.is_empty(): _cost("text_us", Time.get_ticks_usec() - began)
	return result

# The two lines share one Label3D paragraph. Isolate Arabic at display time
# so its punctuation follows its own direction, without changing cache keys.
static func _bilingual_line(text: String, language: String) -> String:
	var line := text.replace("\n", " ")
	return "\u2067" + line + "\u2069" if language == "ar" else line

func _text_at(position: float) -> String:
	if not active() or not is_finite(position): return ""
	for cue: Dictionary in report.get("cues", []):
		if position < float(cue.get("start", -1)) or position >= float(cue.get("end", -1)): continue
		var original := str(cue.get("text", ""))
		var language := Protocol.cue_language(cue, source)
		if target.is_empty() or language == target: return original
		var key := Protocol.cache_key(Protocol.normalize(original, language), language, target)
		var translated := str(translator.cache.get(key, {}).get("text", ""))
		if translated.strip_edges().is_empty(): return original
		var line := _bilingual_line(translated, target)
		return line if translation_only else line + "\n" + _bilingual_line(original, language)
	return ""

func playback_position(fallback: float) -> float:
	# Use the native audible clock, including user audio sync and playback speed.
	# Stop extrapolating stale reports instead of showing future subtitles.
	var elapsed := (Time.get_ticks_msec() - _received_at) / 1000.0 + float(report.get("age", 0.0))
	if not report.has("position") or elapsed < 0 or elapsed > 0.5: return fallback
	return float(report.position) + (elapsed * float(report.get("speed", 1.0)) if report.get("playing", false) else 0.0)

static func status_label(value: String) -> String:
	return {"preparing": "Preparing live subtitles…", "catching_up": "Live subtitles catching up…", "ready": "Live subtitles",
		"model_missing": "Download speech model", "listening_error": "Live subtitles unavailable", "unsupported_audio": "Audio track unavailable",
		"source_busy": "Source connection limit reached. Try again shortly.",
		"source_error": "Unable to read audio from the source", "audio_error": "Unable to open the audio track"}.get(value, "")

func snapshot() -> Dictionary:
	var notice := _failure_notice()
	var can_start := available() or active()
	var cast_entry := is_cast_source() and _allowed() and (is_mirror() or _source.begins_with("http://") or _source.begins_with("https://"))
	var hint := ""
	if cast_entry and not can_start:
		hint = "Audio track unavailable" if video.media.playback.get("details", {}).get("audio_tracks", []).is_empty() else "Available for seekable videos"
	var position := playback_position(float(report.get("position", 0.0)))
	return {"listening_available": can_start, "listening_visible": can_start or cast_entry, "listening_unavailable_hint": hint,
		"listening_enabled": active(), "listening_source": source, "listening_live_source": is_mirror(), "listening_llm_only": translator.llm_only,
		"listening_target": target, "listening_lead": lead, "listening_state": _failure_state if not notice.is_empty() else report.get("state", "off"),
		"listening_notice": notice,
		"listening_caption": preparation_caption(), "listening_status_caption": status_caption(position),
		"listening_detail_caption": detail_caption(position), "listening_cache_complete": report.get("cache_complete", false),
		"listening_cache_persistent": report.get("cache_persistent", false), "listening_translation_complete": report.get("translation_complete", false),
		"listening_cache_outdated": report.get("cache_outdated", false)}.merged(model_state())

func preparation_caption() -> String:
	if not active() or report.get("state", "preparing") not in ["preparing", "catching_up"]: return ""
	var phase := str(report.get("phase", "models"))
	if phase == "task": return I18n.t("Pre-generating · %d%%") % clampi(int(report.get("cache_progress", 0)), 0, 100)
	if phase == "models":
		var progress := int(report.get("model_progress", -1))
		return I18n.t("Checking speech model…") + (" · %d%%" % progress if progress >= 0 else "")
	if phase == "model_load": return I18n.t("Loading speech model…")
	if phase == "audio_open": return I18n.t("Opening audio…")
	if report.get("buffered", false) and needs_translation(source, target):
		var queued: int = translator.pending_count()
		return I18n.t("Translating · %d pending") % queued if queued > 0 else I18n.t("Preparing translation…")
	return I18n.t("Recognizing speech…")

## Head-locked status while the control bar is hidden: what is happening when
## no subtitle shows, and why a shown subtitle is still untranslated.
func status_caption(position: float) -> String:
	if not active():
		_empty_caption_since = -1
		return _failure_notice()
	var epoch := int(report.get("epoch", -1))
	if epoch != _caption_epoch or absf(position - _caption_position) > 2.0:
		_empty_caption_since = -1
	_caption_epoch = epoch; _caption_position = position
	var state := str(report.get("state", ""))
	if state in FAILURES:
		_empty_caption_since = -1
		return I18n.t(status_label(state))
	var shown := translation_at(position)
	if shown >= 0: _empty_caption_since = -1
	# Current text wins over preparation of future lines. These observations do
	# not change the native ready handshake, queue, or subtitle display timing.
	if shown == 1 or (shown == 0 and not needs_translation(source, target)): return ""
	if shown < 0:
		var preparing := preparation_caption()
		if not preparing.is_empty():
			_empty_caption_since = -1
			return preparing
		if state != "ready": return I18n.t(status_label(state))
		for cue: Dictionary in report.get("cues", []):
			if float(cue.get("start", -1)) > position and not str(cue.get("text", "")).is_empty():
				_empty_caption_since = -1
				return I18n.t("Waiting for next subtitle")
		if _empty_caption_since == -1: _empty_caption_since = Time.get_ticks_msec()
		return I18n.t("No text recognized for this segment") if Time.get_ticks_msec() - _empty_caption_since >= 4000 else ""
	if needs_translation(source, target):
		if translator.llm_only and not Service.ready(): return I18n.t("Some lines untranslated · showing original")
		var waiting: int = translator.cooldown_ms()
		if waiting > 0 and translator.pending_count() > 0:
			return I18n.t("Translation busy · retrying in %d s, showing original") % ceili(waiting / 1000.0)
		if translator.failing(): return I18n.t("Some lines untranslated · showing original")
		var pending: int = translator.pending_count()
		if pending > 0: return I18n.t("Translating · %d pending") % pending + (" · " + Service.label() if Service.ready() else "")
		if shown == 0: return I18n.t("Some lines untranslated · showing original")
	return ""

## Read-only report summary. Audio progress is not a promise of subtitle coverage.
func detail_caption(position: float) -> String:
	if not active(): return ""
	var originals := 0
	var translations := 0
	var translate := needs_translation(source, target)
	for cue: Dictionary in report.get("cues", []):
		if float(cue.get("end", -1)) <= position or str(cue.get("text", "")).is_empty(): continue
		originals += 1
		var language := Protocol.cue_language(cue, source)
		var key := Protocol.cache_key(Protocol.normalize(str(cue.text), language), language, target)
		if translate and not str(translator.cache.get(key, {}).get("text", "")).is_empty(): translations += 1
	var lines := I18n.t("Upcoming · %d original / %d translated") % [originals, translations] if translate else I18n.t("Upcoming · %d original") % originals
	return I18n.t("Audio processed · %d s ahead") % maxi(0, int(report.get("ahead", 0.0))) + "\n" + lines

static func preference_rows(state: Dictionary) -> Array[Dictionary]:
	var hint := ""
	if needs_translation(state.get("listening_source", "ja"), state.get("listening_target", "")):
		if Service.choice() == "microsoft": hint = "Text sent to Microsoft"
		else: hint = "API charges may apply" if Service.ready() else "Not finished"
	return [
		{"title": "Start automatically", "field": {"key": "listening_auto_start", "value": state.get("listening_auto_start", "off"),
			"hint": hint, "choices": [{"value": "off", "label": "Off"}, {"value": "missing", "label": "If no subtitles"},
			{"value": "always", "label": "Always"}]}},
		{"title": "Subtitle display", "field": {"key": "listening_translation_only", "value": state.get("listening_translation_only", true),
			"choices": [{"value": false, "label": "Bilingual"}, {"value": true, "label": "Translation only"}]}}
	]

static func rows(state: Dictionary) -> Array:
	if not state.get("listening_visible", state.get("listening_available", false)): return []
	var result := [{"title": "Live captions", "field": {"key": "listening_enabled", "value": state.get("listening_enabled", false), "switch": true, "hint": "Live captions",
		"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}}]
	if state.get("listening_model_available", false):
		result.append({"title": model_title(state), "field":{"key":"listening_model","value":state.listening_model,"choices":model_choices(state)}})
	var field := source_field(state)
	result.append({"title": field.title, "field": field})
	var restricted: bool = state.get("listening_llm_only", false)
	var hint := "Recognized text is sent to your own model" if Service.ready() else "Recognized text is sent to Microsoft"
	if restricted and not Service.ready(): hint = "Some lines untranslated · showing original"
	result.append({"title": "Translation", "field": {"key": "listening_target", "value": state.get("listening_target", ""), "hint": hint, "choices": [{"value": "", "label": "No translation"}] + Protocol.target_choices()}})
	# Keep language-pack confirmations at full width. The two normal dropdowns share a line.
	if field.choices.size() > 2:
		result[-2].column = 1
		result[-1].column = 2
	if not str(state.get("listening_target", "")).is_empty():
		# Which service translates, and a switch to the others saved in the toolbox.
		result.append({"title": "Translation service", "field": {"key": "translation_engine", "value": Service.choice(), "dropdown": true,
			"display_value": I18n.t("Test required" if restricted else "Not finished: subtitles go to Microsoft"), "choices": Service.choices()}})
	if Service.ready() and not str(state.get("listening_target", "")).is_empty():
		var styles := []
		for id: String in Service.Protocol.STYLE_IDS:
			if id != "custom" or not str(Service.config.style_custom).is_empty(): styles.append({"value": id, "label": Settings.STYLE_LABELS[id]})
		result.append({"title": "Style", "field": {"key": "translation_style", "value": Service.config.style, "dropdown": true, "choices": styles}})
	var preferences := preference_rows(state)
	result.append(preferences[0])
	if not state.get("listening_live_source", false):
		result[-1].column = 1
		result.append({"title": "Audio lookahead", "column": 2, "field": {"key": "listening_lead", "value": state.get("listening_lead", 12), "choices": [
			{"value": 8, "label": "8 s"}, {"value": 12, "label": "12 s"}, {"value": 20, "label": "20 s"}]}})
	result.append(preferences[1])
	if state.get("listening_enabled", false) and state.has("listening_detail_caption"): result.append({"listening_detail": true})
	if state.get("subtitle_task_supported", false) and state.get("listening_enabled", false):
		result.append({"subtitle_task": true})
		if not state.get("subtitle_task", {}).is_empty() or state.get("listening_cache_complete", false) or not str(state.get("subtitle_task_notice", "")).is_empty(): result.append({"subtitle_task_status": true})
	return result
