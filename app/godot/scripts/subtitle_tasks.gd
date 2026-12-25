extends RefCounted
const Methods := preload("res://scripts/platform_methods.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Memory := preload("res://scripts/file_listening_memory.gd")
const Protocol := preload("res://scripts/comic_translation_protocol.gd")
const Client := preload("res://scripts/comic_translation.gd")
const WorkGate := preload("res://scripts/translation_work_gate.gd")
const I18n := preload("res://scripts/i18n.gd")
const Service := preload("res://scripts/translation_service.gd")
## Why a picked film was not added. A drive still lists a moved folder by its ID, so these
## come up for films that are on the screen but no longer open from there.
const MOVED := ["source_missing", "not_found", "file_changed", "location_expired"]
const ADD_ERRORS := {"model_missing": "Download speech model", "queue_full": "The subtitle queue is full",
	"login_required": "Sign in to your cloud account again.", "access_denied": "Media access was denied.",
	"cloud_timeout": "The cloud drive did not respond in time. Try again later.", "network_timeout": "Reading media timed out."}
var video: Node3D
var translator: RefCounted
var mode := "original"
var policy := "playback"
var report := {}
var _poll := 0
var _work := {}
var _stamp := ""
var _sent := {}
var notice := ""

static func add_error_text(code: String) -> String:
	if code in MOVED: return I18n.t("The video is no longer where it was")
	return I18n.t(ADD_ERRORS.get(code, "Unable to read audio from the source"))

func _init(owner: Node3D) -> void:
	video = owner
	translator = Client.new(owner, false)
	translator.priority = 0; translator.request_spacing_ms = 2000
	translator.llm_allowed = true; translator.use = "film"

func load_settings(settings: ConfigFile) -> void:
	mode = str(settings.get_value("subtitle_tasks", "mode", "original"))
	policy = str(settings.get_value("subtitle_tasks", "policy", "playback"))
	if mode not in ["original", "translated"]: mode = "original"
	if policy not in ["playback", "idle"]: policy = "playback"

func option(key: String, value: Variant, settings: ConfigFile) -> bool:
	match key:
		"subtitle_task_mode":
			if value not in ["original", "translated"]: return false
			mode = value; settings.set_value("subtitle_tasks", "mode", mode)
		"subtitle_task_policy":
			if value not in ["playback", "idle"]: return false
			policy = value; settings.set_value("subtitle_tasks", "policy", policy)
		_: return false
	return true

func supported() -> bool: return Methods.supports(video.platform, "subtitle_tasks_request")

func command(value: Dictionary) -> bool:
	if not supported() or (value.get("operation") == "enqueue" and video.listening.is_cast_source()): return false
	if value.get("operation") == "retranslate":
		# Nothing remembered here may answer for the lines about to be asked again.
		translator.reset(true); _sent.clear(); _stamp = ""
		if video.listening.has_method("forget_translations"): video.listening.forget_translations()
	var accepted: bool = video.platform.subtitle_tasks_request(JSON.stringify(value))
	notice = "" if accepted else I18n.t("Unable to add subtitle task")
	_poll = 0
	return accepted

func effective_target() -> String:
	return video.listening.target if mode == "translated" and Protocol.listening_language(video.listening.source) != video.listening.target else ""

func enqueue() -> bool:
	if video.listening.is_cast_source() or not video.listening.available(): return false
	var uri: String = video.local_uri
	return command({"operation": "enqueue", "session_id": video.media.session_id,
		"media": Memory.key_for(uri), "title": video.display_name, "backend": video.listening.backend(), "language": video.listening.source,
		"target": effective_target(),
		"persist": Privacy.persist_allowed(uri), "network": not Privacy.is_local(uri)})

## A film picked in the library, not open: the headset reads its length and audio track itself.
func enqueue_file(uri: String, title: String) -> bool:
	if not supported() or uri.get_slice("://", 0) not in ["file", "smb", "cloud", "medialib", "dlna"]: return false
	var target: String = video.listening.target if mode == "translated" and Protocol.listening_language(video.listening.source) != video.listening.target else ""
	return command({"operation": "enqueue_uri", "uri": uri, "media": Memory.key_for(uri), "title": title.left(256),
		"backend": video.listening.preferred, "language": video.listening.source, "target": target,
		"persist": Privacy.persist_allowed(uri), "network": not Privacy.is_local(uri)})

func tick() -> void:
	if not supported() or Time.get_ticks_msec() < _poll: return
	_poll = Time.get_ticks_msec() + 300
	var details: Dictionary = video.media.playback.get("details", {})
	var track := -1
	for row: Dictionary in details.get("audio_tracks", []):
		if int(row.get("id", -2)) == int(details.get("audio_track_id", -1)): track = int(row.get("stream_index", -1))
	command_context({"operation": "context", "session_id": video.media.session_id, "policy": policy, "memory": Privacy.file_settings,
		"media": _current_media(), "network": video.listening.is_cast_source() or not Privacy.is_local(video.local_uri),
		"playing": str(details.get("paused", "yes")) == "no", "buffering": str(details.get("paused_for_cache", "no")) == "yes",
		"listening": video.listening.active(), "backend": video.listening.backend(), "language": video.listening.source, "track": track,
		"playlist": int(video.disc.playing), "position": video.listening.playback_position(float(details.get("position_seconds", 0))),
		"lead": video.listening.lead})
	var next: Variant = JSON.parse_string(video.platform.subtitle_tasks_status())
	if next is Dictionary: report = next
	_translate()

func command_context(value: Dictionary) -> void:
	video.platform.subtitle_tasks_request(JSON.stringify(value))

func _translate() -> void:
	var next: Variant = JSON.parse_string(video.platform.subtitle_translation_work())
	if not next is Dictionary: next = {}
	var stamp := str([next.get("id"), next.get("cache_instance"), next.get("target")])
	if stamp != _stamp:
		translator.reset(true); _sent.clear(); _stamp = stamp
	_work = next
	translator.enabled = not _work.is_empty()
	if not translator.enabled: return
	var source := Protocol.listening_language(str(_work.language))
	var target := str(_work.target)
	var rows: Array = _work.get("cues", [])
	# A malformed or overlong result must remain retryable, never count as translated.
	if rows.any(func(row): return Protocol.normalize(str(row.text), Protocol.cue_language(row, source)).length() > 1000):
		command({"operation": "translation_error", "id": _work.id}); translator.reset(); return
	# The viewer's model gets what surrounds these lines and time to answer a long batch.
	translator.film_before = _work.get("before", []); translator.film_after = _work.get("after", [])
	translator.request_timeout = 45.0 if Service.ready() else 12.0
	translator.observe_sentences(rows, source, target)
	# Failed lines retry once their provider cools down; only a lasting outage
	# stops the film for a manual retry.
	if (WorkGate.legacy and translator.failing()) or translator.consecutive_failures >= 5:
		command({"operation": "translation_error", "id": _work.id}); translator.reset(); return
	translator.tick(true)
	store(video.platform, _work, rows, translator, _sent)

static func store(platform: Object, identity: Dictionary, cues: Array, client: RefCounted, sent: Dictionary) -> void:
	if not Methods.supports(platform, "subtitle_translation_store") or str(identity.get("cache_key", "")).is_empty(): return
	var rows := []
	for cue: Dictionary in cues:
		var raw := str(cue.get("text", ""))
		var lang := Protocol.cue_language(cue, client.source)
		if lang == client.target: continue
		var key := Protocol.cache_key(Protocol.normalize(raw, lang), lang, client.target)
		var text := str(client.cache.get(key, {}).get("text", ""))
		if not text.is_empty() and sent.get([lang, raw]) != text and str(cue.get("translation", "")) != text:
			rows.append({"text": raw, "translation": text, "language": str(cue.get("language", "")), "engine": str(client.cache.get(key, {}).get("engine", ""))})
	if rows.is_empty(): return
	if platform.subtitle_translation_store(JSON.stringify({"cache_key": identity.cache_key, "cache_instance": identity.cache_instance, "target": client.target, "rows": rows})):
		for row: Dictionary in rows: sent[[Protocol.cue_language(row, client.source), row.text]] = row.translation
	while sent.size() > 2048: sent.erase(sent.keys()[0])

static func seed(cues: Array, client: RefCounted, source: String, target: String) -> void:
	# With the viewer's own model in use, saved lines from another service, model
	# or style note are translated again; "~" marks ones this setup already passed on.
	var wanted: String = Service.engine(client.use) if client.llm_allowed else ""
	if client.llm_only and wanted.is_empty(): return
	for cue: Dictionary in cues:
		var translated := str(cue.get("translation", ""))
		if translated.is_empty(): continue
		var lang := Protocol.cue_language(cue, source)
		if lang == target: continue
		var engine := str(cue.get("engine", ""))
		if client.llm_only and engine != wanted: continue
		if not wanted.is_empty() and engine.trim_suffix("~") != wanted: continue
		var key := Protocol.cache_key(Protocol.normalize(str(cue.text), lang), lang, target)
		if not client.cache.has(key): client.cache[key] = {"text": translated, "provider": "cache", "engine": engine}

func _current_media() -> String:
	return "" if video.listening.is_cast_source() else Memory.key_for(video.local_uri)

func sense_in_use() -> bool:
	for job: Dictionary in report.get("jobs", []):
		if job.get("backend") == "sensevoice" and job.state in ["queued", "listening", "paused"]: return true
	return false

func packs_in_use() -> Array:
	var used := []
	for job: Dictionary in report.get("jobs", []):
		if job.get("backend", "moonshine") == "moonshine" and job.state in ["queued", "listening", "paused"]:
			used.append(job.language)
	return used

func snapshot() -> Dictionary:
	var current := {}
	var media := _current_media()
	for job: Dictionary in report.get("jobs", []):
		if job.get("backend", "moonshine") != video.listening.backend(): continue
		if not media.is_empty() and job.media == media and job.language == video.listening.source and job.target == effective_target() and job.get("current", true) and job.state != "cancelled": current = job; break
	return {"subtitle_tasks": report, "listening_packs_in_use": packs_in_use(), "sense_in_use": sense_in_use(), "subtitle_task_mode": mode, "subtitle_task_policy": policy,
		"subtitle_task": current, "subtitle_task_supported": supported() and not video.listening.is_cast_source(), "subtitle_task_notice": "" if video.listening.is_cast_source() else notice,
		"listening_source": video.listening.source, "listening_target": video.listening.target, "listening_lead": video.listening.lead}.merged(video.listening.model_state())

static func caption(job: Dictionary) -> String:
	var state := str(job.get("state", "queued"))
	var reason := str(job.get("reason", ""))
	var label: String = {"queued": "Queued", "listening": "Transcribing", "translating": "Translating", "paused": "Paused", "complete": "Complete", "cancelled": "Cancelled", "error": "Retry required"}.get(state, "Queued")
	if reason in ["playback_priority", "resources", "paused"]: label = "Waiting for playback" if reason == "playback_priority" else ("Waiting for resources" if reason == "resources" else "Paused")
	if state == "error": label = {"source_unavailable": "Unable to read audio from the source", "source_incomplete": "Audio ended unexpectedly", "source_changed": "Source changed; add the task again", "model_missing": "Download speech model", "model_changed": "Speech model changed; add the task again", "cache_write_error": "Unable to save subtitle cache", "cache_full": "Subtitle cache is full", "translation_error": "Translation failed; retry"}.get(reason, label)
	var result := I18n.t(label)
	if state == "listening" and reason.is_empty():
		result = I18n.t({"models": "Checking speech model…", "model_load": "Loading speech model…", "audio_open": "Opening audio…"}.get(str(job.get("phase", "")), "Transcribing"))
	if state in ["listening", "queued"]: result += " · %d%%" % int(job.get("progress", 0))
	if state == "translating": result += " · %d/%d" % [int(job.get("translated", 0)), int(job.get("total", 0))]
	return result
