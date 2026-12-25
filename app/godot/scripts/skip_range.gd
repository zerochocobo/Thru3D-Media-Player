extends RefCounted
## Skips the opening and the ending of an episode. The lengths are set by hand and kept per folder
## (skip_range_memory.gd); a folder not set yet offers the lengths used last, switched off.
##
## The opening is skipped by starting after it. Reaching the ending by playing counts as the end of
## the film: the next one opens, or this one stops there. Whoever seeks into either part sees it.
const Memory := preload("res://scripts/skip_range_memory.gd")
const DiscTitles := preload("res://scripts/disc_titles.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const INTRO := "skip_intro"
const OUTRO := "skip_outro"
const LENGTHS := [INTRO, OUTRO]
const SWITCH := "skip_range"
const HERE := "skip_here"
const LONGEST_S := Memory.LONGEST_MS / 1000
## What the switch holds for: the files next to this one, or it alone where neighbours are unknown.
const SCOPES := {"folder": "Skip in this folder", "video": "Skip in this video"}
## A film must keep at least this much between the two, or it is no episode and plays whole.
const LEAST_LEFT_MS := 30000
## Starting is exact, but the first position reported can be a little early.
const LANDED_MS := 1500
const NOTICE_MS := 2500

var player: Node3D
var memory := Memory.new()
var uri := ""
var enabled := false
var intro_ms := 0
var outro_ms := 0
## Lengths used last, in any folder.
var last := Vector2i.ZERO
## Set while its page is open: the marks move under the playing picture and must not end it.
var editing := false
## The ending was reached by playing and the player has not moved on yet.
var ended := false
var _allowed := false
var _armed := false
## Start after the opening, once the film's length says it is long enough.
var _opening := false
var _from_start := false
var _edited := false
var _location := {}
var _metadata := {}
var _notice := ""
var _notice_until := 0

func _init(owner: Node3D) -> void: player = owner

static func disc(source: String) -> bool:
	var leaf := MediaUri.filename(source)
	return leaf.get_extension().to_lower() == "iso" or leaf.to_upper() == "BDMV" or DiscTitles.folder_index(leaf)

## [fresh] is a film the viewer opened; an internal reopen of the same one keeps everything.
func begin(source: String, location: Dictionary, metadata: Dictionary, fresh: bool, allowed: bool) -> void:
	if not fresh and source == uri: _armed = false; return
	uri = source; enabled = false; intro_ms = last.x; outro_ms = last.y
	ended = false; editing = false; _armed = false; _opening = false; _from_start = false; _edited = false
	_notice_until = 0
	_allowed = fresh and allowed and not disc(source) and not source.begins_with("airplayvideo://")
	if not _allowed: return
	_location = location.duplicate(true); _metadata = {"season_id": str(metadata.get("season_id", ""))}
	memory.place(uri, _location, _metadata)
	_load()

func _load() -> void:
	var saved := memory.lookup(uri)
	if saved.is_empty(): return
	enabled = saved.enabled; intro_ms = saved.intro_ms; outro_ms = saved.outro_ms

## Where a film asked for at [start_ms] really starts. A resumed film keeps its place.
func opening(start_ms: int, known_duration: int = 0) -> int:
	_from_start = start_ms <= 0 and _allowed
	if not _from_start or not enabled or intro_ms <= 0 or (known_duration > 0 and not fits(known_duration)): return start_ms
	_opening = true
	return intro_ms

func skipping_opening() -> bool: return _opening

## A player that cannot choose its start before opening seeks there instead.
func open_late(start_ms: int) -> void:
	opening(start_ms, player.control.duration_ms)

func fits(duration: int) -> bool: return duration >= intro_ms + outro_ms + LEAST_LEFT_MS

## The film can be cut, whatever the switch says.
func available() -> bool:
	return _allowed and uri == player.local_uri and player.cast_token <= 0 and player.disc.playing < 0 and not player.disc.menu_session \
		and player.bookmark_seekable()

func active() -> bool:
	return enabled and available() and fits(player.control.duration_ms)

## Where this film begins and ends for the viewer.
func start_ms() -> int: return intro_ms if active() else 0
func end_ms() -> int: return player.control.duration_ms - (outro_ms if active() else 0)

## Closed or moved on in the ending: the film has been seen.
func over(position_ms: int) -> bool:
	return outro_ms > 0 and active() and position_ms >= end_ms()

func scope() -> String: return "video" if memory.folder(uri).is_empty() else "folder"

func snapshot() -> Dictionary:
	return {"scope": scope(), "available": available(), "enabled": enabled, "active": active(), "intro_ms": intro_ms, "outro_ms": outro_ms,
		"start_ms": start_ms(), "end_ms": end_ms(), "intro_here": here(INTRO), "outro_here": here(OUTRO)}

func caption(now: int) -> String: return _notice if now < _notice_until and uri == player.local_uri else ""

func _tell(text: String) -> void:
	_notice = text; _notice_until = Time.get_ticks_msec() + NOTICE_MS

## Setting a length switches skipping on; nothing jumps in the film that is playing.
func set_length(key: String, seconds: float) -> void:
	if not is_finite(seconds): return
	var value := int(clampf(roundf(seconds), 0.0, LONGEST_S)) * 1000
	if key == INTRO: intro_ms = value
	elif key == OUTRO: outro_ms = value
	else: return
	enabled = true; _touched()

func set_enabled(value: bool) -> void:
	enabled = value; _touched()

func _touched() -> void:
	_edited = true; _armed = false; ended = false; _opening = false

## Seconds from the film's start (or to its end) at the picture shown now; -1 where that is too long to be either.
func here(key: String) -> int:
	var position: int = player.control.display_position_ms()
	var seconds := roundi((position if key == INTRO else player.control.duration_ms - position) / 1000.0)
	return seconds if available() and seconds >= 0 and seconds <= LONGEST_S else -1

func take_here(key: String) -> bool:
	if key not in [INTRO, OUTRO] or here(key) < 0: return false
	set_length(key, here(key))
	return true

func commit() -> bool:
	if not _edited: return true
	last = Vector2i(intro_ms, outro_ms)
	if not player._remember_file: return true
	memory.remember(uri, {"enabled": enabled, "intro_ms": intro_ms, "outro_ms": outro_ms})
	return memory.save()

func discard() -> void:
	enabled = false; intro_ms = last.x; outro_ms = last.y
	_touched(); _edited = false

## Android names a USB drive only after the film has started.
func usb_identity(identity: String) -> void:
	if not _allowed or uri != player.local_uri or not memory.register_usb_identity(uri, identity): return
	memory.place(uri, _location, _metadata)
	if _edited: commit(); return
	var before := enabled
	_load()
	if enabled and not before and _from_start and intro_ms > 0: _opening = true

## A decoder that starts the film over by itself has begun at its first frame.
func replay() -> void:
	_opening = active() and intro_ms > 0

func manual_seek() -> void:
	ended = false; _armed = false; _opening = false; _from_start = false

func _settling() -> bool:
	return player._waiting_first or not player._pending_revision.is_empty() or player.control.pending or player.control.in_flight > 0

## The player asks this where it would ask whether the last frame has been shown.
func finished() -> bool:
	return ended and player.requested_play and not _settling() and uri == player.local_uri

func tick() -> void:
	if not _allowed or not enabled or uri != player.local_uri or player.media.state in ["closed", "failed"]: return
	if ended and not player.requested_play: ended = false
	var duration: int = player.control.duration_ms
	if duration <= 0 or not available(): return
	if not fits(duration):
		# A short clip beside the episodes was started at the opening's length, perhaps past its own end.
		if _opening: _opening = false; player.seek_absolute(0, player.SeekPolicy.EXACT, true)
		return
	if _settling() or player._is_frozen(): return
	var position: int = player.control.observed_position_ms
	if _opening:
		_opening = false
		if position >= intro_ms - LANDED_MS or player.seek_absolute(intro_ms, player.SeekPolicy.EXACT, true): _tell("Intro skipped")
		return
	if outro_ms <= 0 or position < duration - outro_ms:
		_armed = outro_ms > 0; ended = false
		return
	if editing or player.bookmark_loop.active: _armed = false; return
	if not _armed or not player.requested_play or player.media.state == "ended": return
	_armed = false
	if player.loop_enabled:
		player.seek_absolute(intro_ms, player.SeekPolicy.EXACT, true)
		return
	ended = true
	player.playback_completed.emit()

## Nothing follows: stop where the ending starts. Pressing play goes on into it.
func hold() -> void:
	if not ended: return
	ended = false
	if player.requested_play: player.toggle_play()
	_tell("Outro skipped")
