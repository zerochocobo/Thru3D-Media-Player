extends RefCounted
## The surround choice of the video being played: its own when one was made for it, else the one in the
## app settings. Plain stereo sends nothing to the player, so its sound is only mixed down.
const SoundField := preload("res://scripts/sound_field.gd")
const Memory := preload("res://scripts/file_sound_field_memory.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const METHOD := "set_mpv_surround"
var memory := Memory.new()
var preference := SoundField.DEFAULT
var choice := SoundField.DEFAULT
var scene := "" # The one around the viewer, as scene_sound.gd names it; empty where a film has no room.
var available := false # The playing track has surround channels.
var active := false
var error := ""
var _uri := ""
var _own := false # Chosen for this video, so the app setting no longer moves it.
var _session := 0
var _sent := ""
var _serial := 0

static func supported(platform: Object) -> bool: return PlatformMethods.supports(platform, METHOD)

func _wanted() -> String: return SoundField.wanted(choice, scene)

## [restore] is false when the player reopens the same video by itself; its choice then stands.
func begin(uri: String, restore: bool) -> void:
	available = false; active = false; error = ""
	if not restore and uri == _uri: return
	_uri = uri; _own = false; choice = preference
	if restore: _recall()

func _recall() -> void:
	choice = memory.choice(_uri, preference)
	_own = not memory.lookup(_uri).is_empty()

func set_preference(value: String) -> void:
	preference = SoundField.normalize(value)
	if not _own: choice = preference

func choose(value: String, remember: bool) -> void:
	choice = SoundField.normalize(value); _own = true; error = ""
	if remember and not memory.store(_uri, choice, preference):
		Log.record("file_sound_field_save_failed", {"error": memory.last_error})

func identify(identity: String, remember: bool) -> void:
	var early := choice
	if not memory.register_usb_identity(_uri, identity) or not remember: return
	if _own: memory.store(_uri, early, preference)
	else: _recall()

## Called for every frame and before playback starts: a session is told once, and again after a change.
func send(platform: Object, session: int) -> void:
	if session != _session: _session = session; _sent = ""; _serial = 0
	if session <= 0 or _wanted() == _sent or not supported(platform): return
	var serial := int(platform.set_mpv_surround(session, SoundField.order(_wanted())))
	if serial <= 0: return
	_sent = _wanted(); _serial = serial
	Log.record("surround_sound", {"place": _sent if not _sent.is_empty() else SoundField.STEREO, "own": _own})

## Whether this session's sound has places around the viewer.
func placed(session: int) -> bool: return session > 0 and session == _session and not _sent.is_empty()
func in_scene() -> bool: return not _sent.is_empty() and _sent == scene

func observe(details: Dictionary) -> bool:
	if not details.has("surround_available"): return false
	var before := [available, active, error]
	available = details.surround_available == true
	active = details.get("surround_active", false) == true
	if int(details.get("surround_serial", 0)) == _serial: error = str(details.get("surround_error", "")) if not _wanted().is_empty() else ""
	if not error.is_empty() and error != before[2]: Log.record("surround_sound_failed", {"error": error, "place": _sent, "layout": str(details.get("audio_input_layout", ""))})
	return before != [available, active, error]
