extends RefCounted
## One movie at a time. Only "list" is automatic, and it reads the private store offline.
const Methods := preload("res://scripts/platform_methods.gd")
const Sources := preload("res://scripts/subtitle_sources.gd")
const I18n := preload("res://scripts/i18n.gd")
var video: Node
var state := {}
var revision := 0
var sequence := 0

func _init(owner: Node) -> void:
	video = owner

func reset() -> void:
	if state.is_empty(): return
	state = {}
	revision += 1

func observe() -> void:
	var id: int = video.media.session_id
	if id == state.get("session", -1): return
	reset()
	if video.cast_token > 0 or video.disc.menu_session or not Methods.supports(video.platform, "mpv_subtitle_search"): return
	if video.local_uri.get_slice("://", 0) not in ["file", "content", "usb", "smb", "cloud", "medialib", "dlna"]: return
	if not video.media.playback.get("details", {}).has("subtitle_tracks"): return
	var langs: Array = video._track_order.subtitle
	var language := ",".join(langs) if not langs.is_empty() else str(I18n.language).get_slice("_", 0)
	state = {"session": id, "language": language, "files": [], "busy": "", "error": "", "saved": "", "revision": revision}
	_send({"action": "list", "name": video.subtitle_picker_filename().left(512)})

func _send(data: Dictionary) -> void:
	if data.action == "search":
		data.remember = video._remember_file and preload("res://scripts/media_privacy.gd").persist_allowed(video.local_uri)
	sequence += 1
	state.busy = data.action
	state.error = ""
	state.saved = ""
	if not video.platform.mpv_subtitle_search(state.session, sequence, JSON.stringify(data)):
		state.busy = ""
		state.error = "export_failed" if data.action == "export" else "unavailable"
	revision += 1
	state.revision = revision

func request(session: int, data: Dictionary) -> void:
	if state.is_empty() or session != state.session or not video.media.accepts(session): return
	var action := str(data.get("action", ""))
	if action == "cancel":
		if state.busy not in ["search", "titles"]: return
		sequence += 1
		video.platform.mpv_subtitle_search(session, sequence, "")
		state.busy = ""
		state.completed = ""
		revision += 1
		state.revision = revision
	elif state.busy.is_empty() and action in ["titles", "search", "download", "remove", "select", "export"]:
		if action in ["remove", "select", "export"]:
			var uri := str(data.get("uri", ""))
			if not Sources.stored(uri) or not state.files.any(func(row): return row.uri == uri): return
			if action == "select":
				video.select_subtitle_uri(uri, false, video.dual_subtitles.editing_secondary)
				return
			if action == "remove" and (video._subtitle_load_request > 0 or in_use(uri)): return
			data = {"action": action, "uri": uri}
		_send(data)
	video.changed.emit()

func in_use(uri: String) -> bool:
	for track in video.subtitle_tracks():
		if track.get("source_uri", "") == uri and int(track.id) in [video.dual_subtitles.primary_id(), video.dual_subtitles.state.requested_track]:
			return true
	return false

func receive(session: int, result: Dictionary) -> void:
	if session != state.get("session", -1) or int(result.get("request", -1)) != sequence or state.busy.is_empty(): return
	state.completed = state.busy
	state.busy = ""
	state.error = str(result.get("error", ""))
	state.retry_at = str(result.get("retry_at", ""))
	state.saved = str(result.get("saved", ""))
	state.exported = str(result.get("exported", ""))
	state.ref = str(result.get("ref", ""))
	for field in ["files", "choice", "hint", "titles", "items", "exports"]:
		if result.has(field): state[field] = result[field]
	if result.has("files"):
		state.ready = true
		# A deleted file or a different disc title must not hold up the other channel.
		var saved: Dictionary = video.track_memory.lookup(video.local_uri)
		var dirty := false
		for channel in ["subtitle", "secondary_subtitle"]:
			for bank in [video._track_restore, video._track_choices, saved]:
				var uri := str(bank.get(channel, {}).get("uri", ""))
				if Sources.stored(uri) and not state.files.any(func(row): return row.uri == uri):
					bank.erase(channel)
					if is_same(bank, saved): dirty = true
		if dirty and video._remember_file:
			if saved.is_empty(): video.track_memory.purge_keys([video.track_memory.entry_key(video.local_uri)])
			else: video.track_memory.remember(video.local_uri, saved)
			video.track_memory.save()
	revision += 1
	state.revision = revision
	video.changed.emit()
