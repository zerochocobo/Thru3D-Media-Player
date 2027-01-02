extends RefCounted
## Resolution, frame rate and codec of files that were already opened for something else: played,
## given a library picture, scanned into the local media library or shown in picture mode. Nothing
## here opens a file (2026-12-04, list rows show what is known, they never probe).
##
## Kept like the library pictures: written to disk only where Privacy.cache_allowed lets a picture
## be written, otherwise held for this run; emptied with them (Thumbnails.clear_in_background).
## An entry stops answering once the listing's size or modified time differs from the recorded one.
const Privacy := preload("res://scripts/media_privacy.gd")
const FILE := "user://media_facts.bin"
const VERSION := 1
const LIMIT := 20000
const SAVE_DELAY_MS := 3000
const FIELDS := ["width", "height", "fps", "codec", "duration_ms", "size", "modified", "hdr", "kind"]

static var _entries: Dictionary = {} # uri -> facts plus "t" (last use) and "p" (may be written)
static var _loaded := false
static var _save_at := 0
static var _clock := 0
static var revision := 0
static var path := FILE # tests point this elsewhere

static func _ensure() -> void:
	if _loaded: return
	_loaded = true
	var file := FileAccess.open(path, FileAccess.READ)
	if not file: return
	var stored: Variant = file.get_var()
	if not stored is Dictionary or int(stored.get("version", 0)) != VERSION or not stored.get("entries") is Dictionary: return
	for uri: Variant in stored.entries:
		var value: Variant = stored.entries[uri]
		if uri is String and value is Dictionary:
			value.p = true
			_entries[uri] = value
			_clock = maxi(_clock, int(value.get("t", 0)))

## What is known of this file, or {}. size and modified come from the listing (-1 when unknown).
static func lookup(uri: String, size: int = -1, modified: int = -1) -> Dictionary:
	if uri.is_empty(): return {}
	_ensure()
	var entry: Dictionary = _entries.get(uri, {})
	if entry.is_empty(): return {}
	if size > 0 and int(entry.get("size", -1)) > 0 and size != int(entry.size): return {}
	if modified > 0 and int(entry.get("modified", -1)) > 0 and modified != int(entry.modified): return {}
	return entry

## Adds what was learned to what is known; a changed size or modified time starts the entry over.
static func remember(uri: String, facts: Dictionary) -> bool:
	if uri.is_empty(): return false
	if int(facts.get("width", 0)) <= 0 and float(facts.get("fps", 0.0)) <= 0.0: return false
	_ensure()
	var entry: Dictionary = _entries.get(uri, {}).duplicate()
	for field in ["size", "modified"]:
		if int(facts.get(field, -1)) > 0 and int(entry.get(field, -1)) > 0 and int(facts[field]) != int(entry[field]): entry.clear(); break
	var changed := false
	for field in FIELDS:
		if not facts.has(field): continue
		var value: Variant = facts[field]
		if (value is String and value.is_empty()) or ((value is int or value is float) and float(value) <= 0.0): continue
		if entry.get(field) != value: entry[field] = value; changed = true
	_clock += 1
	entry.t = _clock
	var persist := Privacy.cache_allowed(uri)
	if entry.get("p", false) != persist: changed = true
	entry.p = persist
	_entries[uri] = entry
	if _entries.size() > LIMIT: _trim()
	if changed:
		revision += 1
		if _save_at == 0: _save_at = Time.get_ticks_msec() + SAVE_DELAY_MS
	return changed

static func _trim() -> void:
	var order := _entries.keys()
	order.sort_custom(func(a, b): return int(_entries[a].get("t", 0)) < int(_entries[b].get("t", 0)))
	for uri in order.slice(0, _entries.size() - LIMIT): _entries.erase(uri)

static func forget(uri: String) -> void:
	_ensure()
	if _entries.erase(uri):
		revision += 1
		_save_at = Time.get_ticks_msec() + SAVE_DELAY_MS

static func relocate(old_uri: String, new_uri: String) -> void:
	_ensure()
	if old_uri == new_uri or not _entries.has(old_uri): return
	var entry: Dictionary = _entries[old_uri]
	_entries.erase(old_uri)
	entry.p = Privacy.cache_allowed(new_uri)
	_entries[new_uri] = entry
	revision += 1
	_save_at = Time.get_ticks_msec() + SAVE_DELAY_MS

## With the library pictures: everything, or only what is not on this device.
static func clear(network_only: bool = false) -> void:
	_ensure()
	for uri: String in _entries.keys():
		if not network_only or not Privacy.is_local(uri): _entries.erase(uri)
	revision += 1
	_save()

## The favorites lock: what was only held for this run goes.
static func clear_memory() -> void:
	for uri: String in _entries.keys():
		if not _entries[uri].get("p", false): _entries.erase(uri)
	revision += 1

static func poll() -> void:
	if _save_at > 0 and Time.get_ticks_msec() >= _save_at: _save()

static func finish() -> void:
	if _save_at > 0: _save()

static func _save() -> void:
	_save_at = 0
	if not _loaded: return
	var kept := {}
	for uri: String in _entries:
		var entry: Dictionary = _entries[uri]
		if not entry.get("p", false): continue
		var copy := entry.duplicate(); copy.erase("p")
		kept[uri] = copy
	if kept.is_empty():
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
		return
	var pending := path + ".pending"
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if not file: return
	file.store_var({"version": VERSION, "entries": kept})
	file.close()
	DirAccess.rename_absolute(pending, path)

## Drops everything held, for tests: the next use reads the file again.
static func reset_for_test(test_path: String) -> void:
	path = test_path
	_entries.clear(); _loaded = false; _save_at = 0; _clock = 0

## What playback reports of the open file (mpv_source.cpp snapshot details), as facts.
static func from_playback(details: Dictionary, format: Dictionary) -> Dictionary:
	var stream: Dictionary = details.get("video_stream", {}) if details.get("video_stream") is Dictionary else {}
	var width := str(stream.get("width", "")).to_int()
	var height := str(stream.get("height", "")).to_int()
	if width <= 0 or height <= 0:
		width = int(format.get("width", 0)); height = int(format.get("height", 0))
	if format.get("insv", false) and int(format.get("source_width", 0)) > 0: # one lens a track: the panorama's size
		width = int(format.source_width); height = int(format.source_height)
	var fps := str(details.get("container_fps", "")).to_float()
	if fps <= 0.0: fps = str(stream.get("fps", "")).to_float()
	var result := {"kind": "video", "width": width, "height": height, "fps": snappedf(fps, 0.001) if fps > 0.0 and fps < 1000.0 else 0.0,
		"codec": str(stream.get("codec", "")), "duration_ms": int(str(details.get("duration_seconds", "")).to_float() * 1000.0),
		"size": str(details.get("file_size", "")).to_int(), "hdr": hdr_name(details)}
	return result

static func hdr_name(details: Dictionary) -> String:
	if not str(details.get("dolby_vision_profile", "")).is_empty(): return "Dolby Vision"
	match str(details.get("color_transfer", "")):
		"pq": return "HDR10"
		"hlg": return "HLG"
	return ""

## "3840×2160 · 60 fps", or whichever half is known; "" when nothing is.
static func caption(facts: Dictionary, with_fps: bool = true) -> String:
	var parts: Array[String] = []
	if int(facts.get("width", 0)) > 0 and int(facts.get("height", 0)) > 0:
		parts.append("%d×%d" % [int(facts.width), int(facts.height)])
	var fps := float(facts.get("fps", 0.0))
	# Whole numbers in a list (the user's call, 2026-12-04): 29.97 reads as 30; the info page keeps the exact rate.
	if with_fps and fps > 0.0 and facts.get("kind", "video") == "video": parts.append("%d fps" % maxi(1, roundi(fps)))
	return " · ".join(parts)

## "4K" to "16K" for a film of at least that, "" below and where the size is not known. A VR film goes by its whole
## width, as such films are named; a flat one with both eyes side by side (wider than any film) by one eye.
const DEFINITIONS := [[14500, "16K"], [11000, "12K"], [9500, "10K"], [7400, "8K"], [6500, "7K"], [5600, "6K"], [4700, "5K"], [3700, "4K"]]
static func definition(facts: Dictionary) -> String:
	var width := int(facts.get("width", 0))
	var height := int(facts.get("height", 0))
	if width <= 0 or height <= 0 or facts.get("kind", "video") != "video": return ""
	var shape := float(width) / height
	if shape > 3.0: width /= 2
	elif shape < 0.75: width = height # held upright
	for step in DEFINITIONS:
		if width >= step[0]: return step[1]
	# A 4:3 film on a 4K disc is cut to 2880×2160.
	return "4K" if height >= 2100 and shape >= 1.2 and shape <= 3.0 else ""

## 23.976, 29.97, 60: three decimals at most, no trailing zeros.
static func fps_text(fps: float) -> String:
	return ("%.3f" % fps).rstrip("0").trim_suffix(".")
