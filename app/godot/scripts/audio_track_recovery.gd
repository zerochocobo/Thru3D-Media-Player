extends RefCounted
## One instance per native media source. Seeks and processing revisions keep its serial.
## Recovery is driven only by the decoder's confirmed failures, never by silence or a missing clock.
const I18n := preload("res://scripts/i18n.gd")
const REASONS := ["ambisonic", "unsupported", "duplicate", "unknown", "too_many"]
const NOTICE_MS := 4000
var _serial := 0
var _failed := {}
var _confirmed := 0
var _manual := 0
var _previous := 0
var _notice := ""
var _until := 0

func manual(id: int) -> void:
	_manual = id
	_previous = _confirmed
	_notice = ""

func rejected(id: int) -> void:
	_failed[id] = true

func notify(switched: bool) -> void:
	_notice = "Audio track unavailable. Switched tracks." if switched else "This audio track can't be played."
	_until = 0 # Start the interval when a first picture has actually become visible.

func caption(now: int) -> String:
	if _notice.is_empty(): return ""
	if _until == 0: _until = now + NOTICE_MS
	if now >= _until: _notice = ""; return ""
	return I18n.t(_notice)

func observe(details: Dictionary, requested: int, preferences: Array, language_of: Callable) -> Dictionary:
	var actual := int(details.get("audio_track_id", 0))
	var failure: Variant = details.get("audio_failure")
	if not failure is Dictionary or failure.is_empty():
		if actual > 0 and requested in [-1, actual] and details.get("audio_clock_available", false):
			_confirmed = actual
			_failed.erase(actual) # A manual retry may succeed after a format change.
		return {}
	var serial := int(failure.get("serial", 0))
	var id := int(failure.get("track_id", 0))
	var reason := str(failure.get("reason", ""))
	if id <= 0 or serial <= _serial or reason not in REASONS: return {}
	_serial = serial
	# A manual switch may already have been queued against an older native snapshot.
	# mpv can drop the failed track before reporting it, leaving actual = 0.
	if requested not in [-1, id] or (actual > 0 and actual != id): return {}
	rejected(id)
	var choices: Array[int] = []
	if not details.get("required_primary_audio", false):
		var tracks: Array = details.get("audio_tracks", [])
		var source := _track(tracks, id)
		if id == _manual and _usable(_track(tracks, _previous)):
			choices.append(_previous)
		if not source.is_empty() and not source.get("external", false):
			var language := str(language_of.call(source)).get_slice("_", 0)
			var same: Array[int] = []
			var secondary: Array[int] = []
			for candidate in tracks:
				if not candidate is Dictionary or not _usable(candidate) or candidate.get("external", false): continue
				var next := int(candidate.id)
				if next in choices or not _same_programme(source, candidate): continue
				var code := str(language_of.call(candidate)).get_slice("_", 0)
				if requested == -1 and not preferences.is_empty() and code == preferences[0] and code != language:
					choices.append(next)
				elif code == language:
					if source.get("original", false) and candidate.get("original", false): choices.append(next)
					else: same.append(next)
				elif id != _manual and preferences.size() > 1 and code == preferences[1]: secondary.append(next)
			choices.append_array(same)
			choices.append_array(secondary)
		choices.append(0) # Keep an ordinary video running when no compatible audio remains.
	return {"track_id": id, "reason": reason, "choices": choices}

func _usable(track: Dictionary) -> bool:
	var id := int(track.get("id", 0))
	return id > 0 and not _failed.has(id) and track.get("layout_supported", true)

static func _track(tracks: Array, id: int) -> Dictionary:
	for track in tracks:
		if track is Dictionary and int(track.get("id", 0)) == id: return track
	return {}

static func _same_programme(a: Dictionary, b: Dictionary) -> bool:
	if a.get("program_id", -1) != b.get("program_id", -1): return false
	for role in ["commentary", "visual_impaired", "hearing_impaired"]:
		if a.get(role, false) != b.get(role, false): return false
	# Some MKVs only identify an alternate programme in the track title.
	return _alternate(a) == _alternate(b)

static func _alternate(track: Dictionary) -> String:
	var title := str(track.get("title", "")).to_lower()
	for marker in ["commentary", "评论", "評論", "讲评", "講評", "コメンタリー"]:
		if marker in title: return "commentary"
	for marker in ["audio description", "descriptive audio", "口述影像", "视障", "視障", "音声ガイド"]:
		if marker in title: return "description"
	return ""
